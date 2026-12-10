import CryptoKit
import Foundation
import Network

/// Mac side. Accepts connections, authenticates them, runs commands, pushes screen frames. All on the main queue.
public final class HostServer {
    private final class Peer {
        let link: FramedConnection
        var channel: SecureSession
        var watching = false
        var inFlight = 0
        var needsKeyframe = true
        init(link: FramedConnection, channel: SecureSession) { self.link = link; self.channel = channel }
    }

    private let identity: Curve25519.Signing.PrivateKey
    private let name: String
    private let handler: (Command) -> Reply
    private var listener: NWListener?
    private var pending: [ObjectIdentifier: NWConnection] = [:]
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var asking: ObjectIdentifier?   // one Allow prompt at a time, so the LAN can't spam the owner
    /// Handshakes from unpaired devices in the last minute. Capped so nobody can retry until the
    /// matching numbers happen to line up. Paired devices are never limited.
    private var strangerAttempts: [Date] = []
    static let strangerLimit = 10
    private var screenWanted = false
    private var keyframeScheduled = false
    private var lastKeyframeRequest = Date.distantPast
    static let maxInFlight = 6  // ~0.2 s of video at 30 fps

    public private(set) var trusted: Set<Data>
    public var onTrustChange: (Set<Data>) -> Void = { _ in }
    public var onConnectionsChange: (Int) -> Void = { _ in }
    public var onReady: (UInt16) -> Void = { _ in }
    public var onError: (String) -> Void = { _ in }
    /// True while at least one phone is watching: start capture. False: stop it.
    public var onScreenDemandChange: (Bool) -> Void = { _ in }
    /// A viewer needs a full picture: encode one now, from the last captured screen if nothing changes.
    public var onKeyframeNeeded: () -> Void = {}
    /// A device that isn't paired yet wants in. Show the code and call `decide` (Allow = true). Default: refuse.
    public var onPairingRequest: (_ device: String, _ code: String, _ decide: @escaping (Bool) -> Void) -> Void = { $2(false) }

    public init(identity: Curve25519.Signing.PrivateKey, name: String, trusted: Set<Data>, handler: @escaping (Command) -> Reply) {
        self.identity = identity
        self.name = name
        self.trusted = trusted
        self.handler = handler
    }

    public func start(port: UInt16 = PalmaVedaProtocol.defaultPort) throws {
        let listener = try NWListener(using: FramedConnection.parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
        listener.service = NWListener.Service(name: fingerprint(identity.publicKey.rawRepresentation),
                                              type: PalmaVedaProtocol.serviceType,
                                              txtRecord: NWTXTRecord(["name": name]).data)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready: self?.onReady(listener?.port?.rawValue ?? port)
            case .failed(let error): self?.onError("Listener failed: \(error)")
            default: break
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        pending.values.forEach { $0.cancel() }
    }

    public func unpairAll() {
        trusted = []
        onTrustChange(trusted)
        pending.values.forEach { $0.cancel() }
    }

    /// Each frame builds on the one before, so a viewer that misses one waits for the next keyframe.
    /// A slow link skips frames (and asks for a keyframe) instead of building up delay.
    public func pushFrame(_ frame: VideoFrame) {
        for peer in peers.values where peer.watching {
            if peer.needsKeyframe && !frame.isKeyframe { continue }
            guard peer.inFlight < Self.maxInFlight else {
                peer.needsKeyframe = true
                requestKeyframe()
                continue
            }
            peer.needsKeyframe = false
            peer.inFlight += 1
            send(.frame(frame), to: peer)
        }
    }

    /// At most one keyframe a second, so a struggling link can't turn into a stream of keyframes.
    private func requestKeyframe() {
        guard !keyframeScheduled else { return }
        keyframeScheduled = true
        let wait = max(0, 1 - Date().timeIntervalSince(lastKeyframeRequest))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            keyframeScheduled = false
            lastKeyframeRequest = Date()
            if peers.values.contains(where: { $0.watching && $0.needsKeyframe }) { onKeyframeNeeded() }
        }
    }

    private func updateScreenDemand() {
        let wanted = peers.values.contains { $0.watching }
        guard wanted != screenWanted else { return }
        screenWanted = wanted
        onScreenDemandChange(wanted)
    }

    private func send(_ reply: Reply, to peer: Peer) {
        guard let frame = try? peer.channel.seal(message: reply) else { return peer.link.raw.cancel() }
        peer.link.send(frame)
    }

    private func accept(_ raw: NWConnection) {
        guard pending.count < 8 else { return raw.cancel() }
        let id = ObjectIdentifier(raw)
        let link = FramedConnection(raw: raw)
        pending[id] = raw
        raw.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed: raw.cancel()
            case .cancelled:
                guard let self else { return }
                pending[id] = nil
                peers[id] = nil
                if asking == id { asking = nil }
                onConnectionsChange(peers.count)
                updateScreenDemand()
            default: break
            }
        }
        raw.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, peers[id] == nil, asking != id { raw.cancel() }  // handshake took too long
        }

        link.receive(max: PalmaVedaProtocol.maxHandshakeFrame) { [weak self] data in
            guard let self, let data,
                  let hello = try? JSONDecoder().decode(ClientHello.self, from: data),
                  trusted.contains(hello.identity) || allowStranger(),
                  let handshake = try? HostHandshake(identity: identity, client: hello),
                  let reply = try? JSONEncoder().encode(handshake.hello) else { return raw.cancel() }
            link.send(reply)
            link.receive(max: PalmaVedaProtocol.maxHandshakeFrame) { [weak self] frame in
                guard let self, let frame,
                      let (channel, client, device, code) = try? handshake.finish(authFrame: frame) else { return raw.cancel() }
                let admit = { [weak self] in
                    guard let self, pending[id] != nil else { return }
                    let peer = Peer(link: link, channel: channel)
                    peers[id] = peer
                    send(.ok, to: peer)  // tells the phone it is in
                    onConnectionsChange(peers.count)
                    serve(peer)
                }
                if trusted.contains(client) { return admit() }
                guard asking == nil else { return raw.cancel() }
                asking = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                    if self?.asking == id { raw.cancel() }  // nobody answered
                }
                onPairingRequest(device, code) { [weak self] allowed in
                    guard let self, asking == id else { return }
                    asking = nil
                    guard allowed else { return raw.cancel() }
                    trusted.insert(client)
                    onTrustChange(trusted)
                    admit()
                }
            }
        }
    }

    private func allowStranger() -> Bool {
        let now = Date()
        strangerAttempts.removeAll { now.timeIntervalSince($0) > 60 }
        guard strangerAttempts.count < Self.strangerLimit else { return false }
        strangerAttempts.append(now)
        return true
    }

    private func serve(_ peer: Peer) {
        peer.link.receive(max: PalmaVedaProtocol.maxFrame) { [weak self] data in
            guard let self, let data, let command = try? peer.channel.open(Command.self, from: data) else {
                return peer.link.raw.cancel()
            }
            switch command {
            case .screen(let on):
                peer.watching = on
                peer.inFlight = 0
                peer.needsKeyframe = true
                updateScreenDemand()
                send(.ok, to: peer)
                if on { requestKeyframe() }
            case .frameAck:
                peer.inFlight = max(0, peer.inFlight - 1)
            case .keyframe:
                peer.needsKeyframe = true
                requestKeyframe()
            default:
                send(handler(command), to: peer)
            }
            serve(peer)
        }
    }
}
