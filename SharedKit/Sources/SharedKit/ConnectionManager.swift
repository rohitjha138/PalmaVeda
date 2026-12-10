import Combine
import CryptoKit
import Foundation
import CoreMedia
import Network

/// A Mac running PalmaVeda on this network, found by Bonjour.
public struct DiscoveredMac: Identifiable, Equatable {
    public let id: String          // Bonjour service name = fingerprint of the Mac's identity key
    public let name: String
    public let endpoint: NWEndpoint

    public init(id: String, name: String, endpoint: NWEndpoint) { self.id = id; self.name = name; self.endpoint = endpoint }
}

/// Lists Macs on this network (Wi-Fi or peer-to-peer) for first-time pairing. Main queue.
public final class MacBrowser: ObservableObject {
    @Published public private(set) var macs: [DiscoveredMac] = []
    private var browser: NWBrowser?

    public init() {}

    public func start() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: PalmaVedaProtocol.serviceType, domain: nil),
                                using: FramedConnection.parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.macs = results.compactMap { result in
                guard case let .service(id, _, _, _) = result.endpoint else { return nil }
                var name = "Mac"
                if case let .bonjour(txt) = result.metadata, let value = txt["name"] { name = value }
                return DiscoveredMac(id: id, name: name, endpoint: result.endpoint)
            }
            .sorted { $0.name < $1.name }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
    }
}

/// Controller side. Bonjour (LAN / AWDL) first, then the tailnet address, then back off and retry.
/// All calls and callbacks are on the main queue.
public final class ConnectionManager: ObservableObject {
    public enum Route: String, Sendable { case local, remote }
    public enum State: Equatable, Sendable { case idle, discovering, connecting(Route), connected(Route), waiting }

    @Published public private(set) var state = State.idle
    @Published public private(set) var status: MacStatus?
    @Published public private(set) var apps: [AppInfo] = []
    @Published public var lastError: String?
    /// The Mac screen's size in pixels while `mirroring` is on; nil until the first picture arrives.
    @Published public private(set) var screenSize: CGSize?
    /// Each decoded-ready video frame while `mirroring` is on. Feed it to an AVSampleBufferDisplayLayer.
    public var onVideo: ((CMSampleBuffer) -> Void)?
    private var videoFormat: CMVideoFormatDescription?
    /// During first pairing: the number the Mac should also be showing.
    @Published public private(set) var pairingCode: String?

    /// Set while a mirror view is open. Survives reconnects: re-sent on every new connection.
    public var mirroring = false {
        didSet {
            if !mirroring { screenSize = nil; videoFormat = nil }
            send(.screen(mirroring))
        }
    }

    private var mac: PairedMac?
    private var pairingWith: DiscoveredMac?
    private var identity: Curve25519.Signing.PrivateKey?
    private var deviceName = ""
    private var onUpdate: ((PairedMac) -> Void)?
    private var browser: NWBrowser?
    private var link: FramedConnection?
    private var channel: SecureSession?
    private var monitor: NWPathMonitor?
    private var network: String?
    private var attempt = 0      // bumped to make callbacks from older attempts no-ops
    private var failures = 0

    public init() {}

    /// Connects to an already-paired Mac and keeps reconnecting. `onUpdate` fires when the record changes
    /// (for example the Mac's remote address), so the caller can save it.
    public func start(mac: PairedMac, identity: Curve25519.Signing.PrivateKey, deviceName: String,
                      onUpdate: @escaping (PairedMac) -> Void = { _ in }) {
        stop()
        self.mac = mac
        self.identity = identity
        self.deviceName = deviceName
        self.onUpdate = onUpdate
        watchNetwork()
        discover()
    }

    /// First-time pairing. The Mac shows Allow / Don't Allow with the same `pairingCode` as the phone.
    /// On Allow, `onUpdate` receives the new record and the manager carries on as if `start` was called.
    public func pair(with found: DiscoveredMac, identity: Curve25519.Signing.PrivateKey, deviceName: String,
                     onUpdate: @escaping (PairedMac) -> Void) {
        stop()
        self.identity = identity
        self.deviceName = deviceName
        self.onUpdate = onUpdate
        pairingWith = found
        connect(found.endpoint, route: .local)
    }

    public func stop() {
        attempt += 1
        tearDown()
        monitor?.cancel()
        monitor = nil
        network = nil
        mac = nil
        pairingWith = nil
        pairingCode = nil
        state = .idle
        status = nil
        apps = []
        screenSize = nil
        videoFormat = nil
    }

    public func send(_ command: Command) {
        guard case .connected = state, let link, let frame = try? channel?.seal(message: command) else { return }
        link.send(frame)
    }

    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let current = "\(path.status) \(path.gateways)"
            defer { network = current }
            if network != nil && network != current && mac != nil { discover() }  // network changed: re-pick the route
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func tearDown() {
        browser?.cancel()
        browser = nil
        link?.raw.cancel()
        link = nil
        channel = nil
    }

    private func discover() {
        guard let mac else { return }
        attempt += 1
        let current = attempt
        tearDown()
        state = .discovering

        let wanted = fingerprint(mac.hostIdentity)
        let browser = NWBrowser(for: .bonjour(type: PalmaVedaProtocol.serviceType, domain: nil), using: FramedConnection.parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, current == attempt, state == .discovering else { return }
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint, name == wanted {
                    return connect(result.endpoint, route: .local)
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser

        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, current == attempt, state == .discovering else { return }
            connectRemote()
        }
    }

    // shortcut: remote mode relies on Tailscale/Headscale running on both devices, add an embedded tunnel only if that is not enough
    private func connectRemote() {
        guard let mac, let host = mac.remoteHost, let port = NWEndpoint.Port(rawValue: mac.port) else { return retry() }
        connect(.hostPort(host: NWEndpoint.Host(host), port: port), route: .remote)
    }

    private func connect(_ endpoint: NWEndpoint, route: Route) {
        attempt += 1
        let current = attempt
        tearDown()
        state = .connecting(route)
        let pairing = pairingWith != nil

        let link = FramedConnection(raw: NWConnection(to: endpoint, using: FramedConnection.parameters))
        self.link = link
        let fail = { [weak self] in
            guard let self, current == attempt else { return }
            if pairing {
                let wasAsking = pairingCode != nil
                stop()
                lastError = wasAsking ? "The Mac didn't allow this device." : "Couldn't reach that Mac. Is PalmaVeda running on it?"
            } else if route == .local && state == .connecting(.local) {
                connectRemote()
            } else {
                retry()
            }
        }
        link.raw.stateUpdateHandler = { [weak self] newState in
            guard let self, current == attempt else { return }
            switch newState {
            case .ready: handshake(link, route: route, attempt: current, fail: fail)
            case .failed: fail()
            default: break
            }
        }
        link.raw.start(queue: .main)
        // Pairing waits for someone to click Allow on the Mac (the Mac gives up after 60 s).
        DispatchQueue.main.asyncAfter(deadline: .now() + (pairing ? 65 : 5)) { [weak self] in
            guard let self, current == attempt, state == .connecting(route) else { return }
            fail()
        }
    }

    private func handshake(_ link: FramedConnection, route: Route, attempt current: Int, fail: @escaping () -> Void) {
        guard let identity else { return fail() }
        let handshake = ClientHandshake(identity: identity, hostIdentity: mac?.hostIdentity)
        guard let first = try? JSONEncoder().encode(handshake.hello) else { return fail() }
        link.send(first)
        link.receive(max: PalmaVedaProtocol.maxHandshakeFrame) { [weak self] data in
            guard let self, current == attempt else { return }
            guard let data, let host = try? JSONDecoder().decode(HostHello.self, from: data),
                  let (channel, auth, hostIdentity, code) = try? handshake.finish(host, deviceName: deviceName) else { return fail() }
            self.channel = channel
            if let found = pairingWith {
                guard fingerprint(hostIdentity) == found.id else { return fail() }  // answered by a different Mac
                pairingCode = code
            }
            link.send(auth)
            receive(link, route: route, hostIdentity: hostIdentity, attempt: current, fail: fail)
        }
    }

    private func receive(_ link: FramedConnection, route: Route, hostIdentity: Data, attempt current: Int,
                         fail: @escaping () -> Void) {
        link.receive(max: PalmaVedaProtocol.maxFrame) { [weak self] data in
            guard let self, current == attempt else { return }
            guard let data, let reply = try? channel?.open(Reply.self, from: data) else {
                if state == .connecting(route) && pairingWith == nil {
                    lastError = "This Mac no longer trusts this device. Forget the Mac here and pair again."
                }
                return fail()
            }
            if state != .connected(route) {  // first reply is the host's "ready"
                if let found = pairingWith {
                    let paired = PairedMac(name: found.name, hostIdentity: hostIdentity)
                    mac = paired
                    pairingWith = nil
                    pairingCode = nil
                    watchNetwork()
                    onUpdate?(paired)
                }
                state = .connected(route)
                failures = 0
                lastError = nil
                browser?.cancel()
                send(.status)
                if mirroring { send(.screen(true)) }
            }
            switch reply {
            case .ok: break
            case .status(let value):
                status = value
                if var mac, mac.remoteHost != value.remoteHost, value.remoteHost != nil {
                    mac.remoteHost = value.remoteHost
                    self.mac = mac
                    onUpdate?(mac)
                }
            case .apps(let value): apps = value
            case .frame(let frame):
                send(.frameAck)
                guard mirroring else { break }
                if let format = frame.makeFormat() {
                    videoFormat = format
                    let size = CMVideoFormatDescriptionGetDimensions(format)
                    let new = CGSize(width: Int(size.width), height: Int(size.height))
                    if screenSize != new { screenSize = new }
                }
                if let videoFormat, let sample = frame.sampleBuffer(format: videoFormat) { onVideo?(sample) }
            case .error(let message): lastError = message
            }
            receive(link, route: route, hostIdentity: hostIdentity, attempt: current, fail: fail)
        }
    }

    private func retry() {
        attempt += 1
        let current = attempt
        tearDown()
        state = .waiting
        failures += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + min(pow(2, Double(failures)), 30)) { [weak self] in
            guard let self, current == attempt else { return }
            discover()
        }
    }
}
