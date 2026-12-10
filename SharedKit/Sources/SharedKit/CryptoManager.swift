import CryptoKit
import Foundation
import Security

public enum CryptoError: Error { case badSignature, untrustedPeer, badMessage, keychain(OSStatus) }

/// One direction-separated ChaCha20-Poly1305 channel. Nonces are implicit counters, so a replayed,
/// reordered or dropped frame fails authentication. Requires an ordered transport (TCP).
public struct SecureSession {
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var data = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { data.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: data)
    }

    /// Returns ciphertext || 16-byte tag.
    public mutating func seal(_ plaintext: Data) throws -> Data {
        let box = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: Self.nonce(sent))
        sent += 1
        return box.ciphertext + box.tag
    }

    public mutating func open(_ frame: Data) throws -> Data {
        guard frame.count >= 16 else { throw CryptoError.badMessage }
        let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: frame.dropLast(16), tag: frame.suffix(16))
        let plaintext = try ChaChaPoly.open(box, using: receiveKey)
        received += 1
        return plaintext
    }

    public mutating func seal<T: Encodable>(message: T) throws -> Data { try seal(JSONEncoder().encode(message)) }
    public mutating func open<T: Decodable>(_ type: T.Type, from frame: Data) throws -> T {
        try JSONDecoder().decode(type, from: open(frame))
    }
}

public struct ClientHello: Codable { public var version: Int; public var identity: Data; public var ephemeral: Data; public var commitment: Data }
public struct HostHello: Codable { public var identity: Data; public var ephemeral: Data; public var signature: Data }
struct ClientAuth: Codable { var signature: Data; var deviceName: String; var nonce: Data }

private enum Role: String { case host, client }

/// Every field is a fixed 32 bytes (CryptoKit rejects other lengths), so concatenation is unambiguous.
private func transcript(clientID: Data, clientEphemeral: Data, commitment: Data, hostID: Data, hostEphemeral: Data) -> Data {
    Data("palmaveda-v1".utf8) + clientID + clientEphemeral + commitment + hostID + hostEphemeral
}

private func signed(_ role: Role, _ transcript: Data) -> Data { Data(role.rawValue.utf8) + transcript }

/// Six digits both screens show during first pairing. The phone commits to `nonce` before it sees the Mac's keys
/// and reveals it after, so a middleman can't try keys until the two numbers happen to match.
private func matchingCode(_ transcript: Data, _ nonce: Data) -> String {
    let n = SHA256.hash(data: Data("palmaveda-code".utf8) + transcript + nonce).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    let digits = String(format: "%06u", n % 1_000_000)
    return digits.prefix(3) + " " + digits.suffix(3)
}

private func session(_ role: Role, _ secret: SharedSecret, _ transcript: Data) -> SecureSession {
    func key(_ label: String) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(SHA256.hash(data: transcript)),
                                       sharedInfo: Data(label.utf8), outputByteCount: 32)
    }
    let c2h = key("palmaveda c2h"), h2c = key("palmaveda h2c")
    return role == .client ? SecureSession(sendKey: c2h, receiveKey: h2c) : SecureSession(sendKey: h2c, receiveKey: c2h)
}

public struct ClientHandshake {
    private let identity: Curve25519.Signing.PrivateKey
    private let hostIdentity: Data?
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    public var hello: ClientHello {
        ClientHello(version: PalmaVedaProtocol.version, identity: identity.publicKey.rawRepresentation,
                    ephemeral: ephemeral.publicKey.rawRepresentation, commitment: Data(SHA256.hash(data: nonce)))
    }

    /// `hostIdentity` is the key saved at pairing, or nil when pairing for the first time.
    public init(identity: Curve25519.Signing.PrivateKey, hostIdentity: Data?) {
        self.identity = identity
        self.hostIdentity = hostIdentity
    }

    public func finish(_ host: HostHello, deviceName: String)
        throws -> (SecureSession, authFrame: Data, hostIdentity: Data, code: String) {
        if let hostIdentity, hostIdentity != host.identity { throw CryptoError.untrustedPeer }  // not our Mac
        let text = transcript(clientID: hello.identity, clientEphemeral: hello.ephemeral, commitment: hello.commitment,
                              hostID: host.identity, hostEphemeral: host.ephemeral)
        let hostKey = try Curve25519.Signing.PublicKey(rawRepresentation: host.identity)
        guard hostKey.isValidSignature(host.signature, for: signed(.host, text)) else { throw CryptoError.badSignature }
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: host.ephemeral)
        var channel = session(.client, try ephemeral.sharedSecretFromKeyAgreement(with: peer), text)
        let auth = ClientAuth(signature: try identity.signature(for: signed(.client, text)), deviceName: deviceName, nonce: nonce)
        let frame = try channel.seal(message: auth)
        return (channel, frame, host.identity, matchingCode(text, nonce))
    }
}

public struct HostHandshake {
    public let hello: HostHello
    private let clientIdentity: Data
    private let commitment: Data
    private let text: Data
    private var channel: SecureSession

    public init(identity: Curve25519.Signing.PrivateKey, client: ClientHello) throws {
        guard client.version == PalmaVedaProtocol.version, client.commitment.count == 32 else { throw CryptoError.badMessage }
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: client.identity)
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: client.ephemeral)
        clientIdentity = client.identity
        commitment = client.commitment
        text = transcript(clientID: client.identity, clientEphemeral: client.ephemeral, commitment: client.commitment,
                          hostID: identity.publicKey.rawRepresentation, hostEphemeral: ephemeral.publicKey.rawRepresentation)
        channel = session(.host, try ephemeral.sharedSecretFromKeyAgreement(with: peer), text)
        hello = HostHello(identity: identity.publicKey.rawRepresentation, ephemeral: ephemeral.publicKey.rawRepresentation,
                          signature: try identity.signature(for: signed(.host, text)))
    }

    /// Proves the client owns `clientIdentity`. Whether to trust it is the caller's decision.
    public func finish(authFrame: Data) throws -> (SecureSession, clientIdentity: Data, deviceName: String, code: String) {
        var channel = channel
        let auth = try channel.open(ClientAuth.self, from: authFrame)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: clientIdentity)
        guard key.isValidSignature(auth.signature, for: signed(.client, text)) else { throw CryptoError.badSignature }
        guard Data(SHA256.hash(data: auth.nonce)) == commitment else { throw CryptoError.badMessage }
        return (channel, clientIdentity, String(auth.deviceName.prefix(60)), matchingCode(text, auth.nonce))
    }
}

public func fingerprint(_ publicKey: Data) -> String {
    SHA256.hash(data: publicKey).prefix(8).map { String(format: "%02x", $0) }.joined()
}


/// The Secure Enclave only holds P-256 keys, so Curve25519 keys live in the Keychain, this device only.
public enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.rohitjha138.palmaveda",
         kSecAttrAccount as String: account]
    }

    public static func load(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CryptoError.keychain(status) }
        return result as? Data
    }

    public static func save(_ data: Data, _ account: String) throws {
        var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(account)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CryptoError.keychain(status) }
    }

    public static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }

    /// Creates the identity on first run. A read error throws rather than silently replacing the key.
    public static func identity() throws -> Curve25519.Signing.PrivateKey {
        if let data = try load("identity") { return try Curve25519.Signing.PrivateKey(rawRepresentation: data) }
        let key = Curve25519.Signing.PrivateKey()
        try save(key.rawRepresentation, "identity")
        return key
    }
}
