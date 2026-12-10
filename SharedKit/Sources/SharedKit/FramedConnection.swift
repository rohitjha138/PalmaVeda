import Foundation
import Network

/// Wire format: UInt32 big-endian length, then that many bytes.
struct FramedConnection {
    let raw: NWConnection

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)  // encryption is ours, see SecureSession
        parameters.includePeerToPeer = true                // AWDL: works with no router or internet
        return parameters
    }

    func send(_ body: Data) {
        var packet = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(body)
        raw.send(content: packet, completion: .contentProcessed { [raw] error in
            if error != nil { raw.cancel() }
        })
    }

    /// Calls back with nil on EOF, error, or a length outside 1...max.
    func receive(max: Int, _ done: @escaping (Data?) -> Void) {
        raw.receive(minimumIncompleteLength: 4, maximumLength: 4) { [raw] header, _, _, _ in
            guard let header, header.count == 4 else { return done(nil) }
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length <= max else { return done(nil) }
            raw.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, _ in
                done(body?.count == length ? body : nil)
            }
        }
    }
}
