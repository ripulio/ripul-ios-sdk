import Foundation
import Darwin

/// Just enough of RFC 8489 to discover the address a UDP binding exposes.
/// A response must also come from the server the caller sent its request to;
/// a transaction match alone does not authenticate a server.
public enum LiveStreamSTUN {
    private static let cookie: [UInt8] = [0x21, 0x12, 0xa4, 0x42]

    public static func request() -> (message: Data, transaction: Data) {
        var generator = SystemRandomNumberGenerator()
        let transaction = Data((0..<12).map { _ in UInt8.random(in: 0...255, using: &generator) })
        var message = Data([0, 1, 0, 0] + cookie)
        message.append(transaction)
        return (message, transaction)
    }

    public static func isMessage(_ message: Data) -> Bool {
        guard message.count >= 20 else { return false }
        var reader = LiveStreamDatagramReader(message)
        guard let type = reader.integer(2), type & 0xc000 == 0,
              let length = reader.integer(2), length % 4 == 0,
              length == message.count - 20,
              reader.bytes(4) == Data(cookie) else { return false }
        return true
    }

    public static func mappedAddress(in message: Data, transaction: Data) -> (host: String, port: UInt16)? {
        guard transaction.count == 12, isMessage(message) else { return nil }
        var reader = LiveStreamDatagramReader(message)
        guard reader.integer(2) == 0x0101 else { return nil }
        _ = reader.bytes(6)
        guard reader.bytes(12) == transaction else { return nil }
        var mapped: (host: String, port: UInt16)?
        var obscured: (host: String, port: UInt16)?
        while reader.remaining > 0 {
            guard let type = reader.integer(2), let length = reader.integer(2),
                  let value = reader.bytes(Int(length)),
                  reader.bytes((4 - Int(length) % 4) % 4) != nil else { return nil }
            if type == 0x0020, obscured == nil { obscured = address(value, mask: cookie + transaction) }
            if type == 0x0001, mapped == nil { mapped = address(value, mask: nil) }
        }
        return obscured ?? mapped
    }

    private static func address(_ data: Data, mask: [UInt8]?) -> (host: String, port: UInt16)? {
        var reader = LiveStreamDatagramReader(data)
        guard reader.integer(1) != nil, let family = reader.integer(1),
              let encodedPort = reader.integer(2), family == 1 || family == 2,
              let bytes = reader.bytes(family == 1 ? 4 : 16), reader.remaining == 0 else { return nil }
        var address = [UInt8](bytes)
        if let mask { for index in address.indices { address[index] ^= mask[index] } }
        var host = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let success = address.withUnsafeBytes { buffer in
            inet_ntop(family == 1 ? AF_INET : AF_INET6, buffer.baseAddress, &host, socklen_t(host.count)) != nil
        }
        guard success else { return nil }
        return (String(cString: host), UInt16(encodedPort) ^ (mask == nil ? 0 : 0x2112))
    }
}
