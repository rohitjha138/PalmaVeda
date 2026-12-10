import CryptoKit
import Foundation
import CoreMedia
import VideoToolbox
import Network
import Testing
@testable import SharedKit

private let host = Curve25519.Signing.PrivateKey()
private let phone = Curve25519.Signing.PrivateKey()

private func pair() throws -> (SecureSession, SecureSession, String, String) {
    let client = ClientHandshake(identity: phone, hostIdentity: nil)
    let server = try HostHandshake(identity: host, client: client.hello)
    let (clientSession, auth, hostIdentity, clientCode) = try client.finish(server.hello, deviceName: "Test iPhone")
    let (hostSession, identity, device, hostCode) = try server.finish(authFrame: auth)
    #expect(identity == phone.publicKey.rawRepresentation)
    #expect(hostIdentity == host.publicKey.rawRepresentation)
    #expect(device == "Test iPhone")
    return (clientSession, hostSession, clientCode, hostCode)
}

/// Polls while letting the main queue (where Network.framework calls back) run.
@MainActor private func eventually(_ seconds: Double = 15, _ condition: () -> Bool) async throws -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

@Test func roundTripReplayTamperAndMatchingCodes() throws {
    var (client, server, clientCode, hostCode) = try pair()
    #expect(clientCode == hostCode)
    #expect(clientCode.count == 7)  // "123 456"
    let frame = try client.seal(message: Command.type("hello"))
    #expect(try server.open(Command.self, from: frame) == .type("hello"))
    #expect(throws: (any Error).self) { try server.open(frame) }          // replay
    var tampered = try client.seal(Data("x".utf8))
    tampered[tampered.startIndex] ^= 1
    #expect(throws: (any Error).self) { try server.open(tampered) }
    var (_, other, _, otherCode) = try pair()
    #expect(otherCode != hostCode)                                         // fresh keys, fresh code
    #expect(throws: (any Error).self) { try other.open(frame) }            // wrong key
}

@Test func impostorHostIsRejectedOncePaired() throws {
    let client = ClientHandshake(identity: phone, hostIdentity: host.publicKey.rawRepresentation)
    let impostor = try HostHandshake(identity: Curve25519.Signing.PrivateKey(), client: client.hello)
    #expect(throws: CryptoError.self) { try client.finish(impostor.hello, deviceName: "x") }
}

@Test func pairingNonceMustMatchCommitment() throws {
    let client = ClientHandshake(identity: phone, hostIdentity: nil)
    var hello = client.hello
    hello.commitment = Data(repeating: 7, count: 32)  // a middleman swapping the commitment
    let server = try HostHandshake(identity: host, client: hello)
    #expect(throws: (any Error).self) { _ = try client.finish(server.hello, deviceName: "x") }  // signature no longer verifies
    hello.commitment = Data(repeating: 7, count: 31)
    #expect(throws: (any Error).self) { _ = try HostHandshake(identity: host, client: hello) }
}

/// Real sockets on this machine: Allow-on-Mac pairing, commands, mirroring, auto-reconnect, and a refused stranger.
@MainActor @Test func endToEndOverLoopback() async throws {
    var port: UInt16 = 0
    var askedCode: String?
    var allow = true
    let server = HostServer(identity: host, name: "Test Mac", trusted: []) { command in
        switch command {
        case .listApps: .apps([AppInfo(id: "a", name: "A", running: true)])
        case .status: .status(MacStatus(cpu: 0, memory: 0, battery: nil, charging: false, thermal: "nominal",
                                        ssid: nil, keepingAwake: false, locked: false, remoteHost: "127.0.0.1"))
        default: .ok
        }
    }
    server.onReady = { port = $0 }
    server.onPairingRequest = { _, code, decide in askedCode = code; decide(allow) }
    try server.start(port: 0)
    defer { server.stop() }
    #expect(try await eventually(5) { port != 0 })

    let found = DiscoveredMac(id: fingerprint(host.publicKey.rawRepresentation), name: "Test Mac",
                              endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
    let client = ConnectionManager()
    defer { client.stop() }
    var saved: PairedMac?
    client.pair(with: found, identity: phone, deviceName: "Test iPhone") { saved = $0 }
    #expect(try await eventually { client.state == .connected(.local) })
    #expect(askedCode != nil)
    #expect(saved?.hostIdentity == host.publicKey.rawRepresentation)
    #expect(try await eventually(5) { saved?.remoteHost == "127.0.0.1" })  // learned from the Mac, no setup

    client.send(.listApps)
    #expect(try await eventually(5) { client.apps.count == 1 })

    // Mirroring: demand reaches the host, a new viewer gets a keyframe first, then the stream flows.
    var demand = false
    var keyframeAsks = 0
    var samples = 0
    server.onScreenDemandChange = { demand = $0 }
    server.onKeyframeNeeded = { keyframeAsks += 1 }
    client.onVideo = { _ in samples += 1 }
    client.mirroring = true
    #expect(try await eventually(5) { demand && keyframeAsks == 1 })
    let frames = try encodedFrames(count: 3)
    server.pushFrame(frames[1])                     // a delta before any keyframe: not sent
    for frame in frames { server.pushFrame(frame) } // keyframe, then deltas
    #expect(try await eventually(5) { samples == 3 })
    #expect(client.screenSize == CGSize(width: 64, height: 48))
    server.pushFrame(VideoFrame(data: Data(repeating: 0xAB, count: 4_000_000), parameterSets: [Data([1])]))  // big keyframe fits
    try await Task.sleep(for: .seconds(1))
    #expect(client.state == .connected(.local))
    client.send(.keyframe)                          // phone lost its picture
    #expect(try await eventually(5) { keyframeAsks == 2 })
    client.mirroring = false
    #expect(try await eventually(5) { !demand })

    // Next launch: the saved record reconnects with no prompt.
    askedCode = nil
    let again = ConnectionManager()
    defer { again.stop() }
    again.start(mac: try #require(saved), identity: phone, deviceName: "Test iPhone")
    #expect(try await eventually { if case .connected = again.state { true } else { false } })
    #expect(askedCode == nil)

    // Strangers get a limited number of tries per minute; the paired phone is never limited.
    allow = false
    for _ in 0..<HostServer.strangerLimit {
        let s = ConnectionManager()
        s.pair(with: found, identity: Curve25519.Signing.PrivateKey(), deviceName: "Spam") { _ in }
        _ = try await eventually { s.lastError != nil }
        s.stop()
    }
    askedCode = nil
    let blocked = ConnectionManager()
    defer { blocked.stop() }
    blocked.pair(with: found, identity: Curve25519.Signing.PrivateKey(), deviceName: "Blocked") { _ in }
    #expect(try await eventually { blocked.lastError != nil })
    #expect(askedCode == nil)  // refused before any prompt
    let owner = ConnectionManager()
    defer { owner.stop() }
    owner.start(mac: try #require(saved), identity: phone, deviceName: "Test iPhone")
    #expect(try await eventually { if case .connected = owner.state { true } else { false } })

    // A stranger is refused when the owner clicks Don't Allow.
    #expect(server.trusted == [phone.publicKey.rawRepresentation])
}

/// Real hardware HEVC frames of a 64x48 picture that changes each frame. The first is a keyframe.
private func encodedFrames(count: Int) throws -> [VideoFrame] {
    var frames: [VideoFrame] = []
    let done = DispatchSemaphore(value: 0)
    let encoder = VideoEncoder { frames.append($0); if frames.count == count { done.signal() } }
    for index in 0..<count {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pixels)
        let buffer = try #require(pixels)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0), Int32(index * 60), CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * 48)
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1), 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * 24)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        encoder.encode(buffer, keyframe: false)
    }
    #expect(done.wait(timeout: .now() + 5) == .success)
    return frames
}

/// Encoder output survives the wire and decodes back into pictures.
@Test func hevcFramesRoundTripAndDecode() throws {
    let frames = try encodedFrames(count: 3)
    #expect(frames.map(\.isKeyframe) == [true, false, false])
    let wire = try frames.map { try JSONDecoder().decode(VideoFrame.self, from: JSONEncoder().encode($0)) }
    #expect(wire == frames)
    let format = try #require(wire[0].makeFormat())
    #expect(CMVideoFormatDescriptionGetDimensions(format).width == 64)
    var session: VTDecompressionSession?
    #expect(VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                         imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &session) == noErr)
    let decoder = try #require(session)
    defer { VTDecompressionSessionInvalidate(decoder) }
    var decoded = 0
    for frame in wire {
        let sample = try #require(frame.sampleBuffer(format: format))
        VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            if status == noErr, let image, CVPixelBufferGetWidth(image) == 64 { decoded += 1 }
        }
    }
    VTDecompressionSessionWaitForAsynchronousFrames(decoder)
    #expect(decoded == 3)
}
