import Foundation
import CryptoKit

/// Each direction counts independently. Give every new session a fresh 32-byte
/// key; never recreate a seal with a key that has already sent packets.
/// The caller confines this object to the same queue as its link.
public final class LiveStreamDatagramSeal {
    public static let maximumSize = 1200
    public static let overhead = 24
    public private(set) var nextPacketNumber: UInt64 = 0
    private let sending: SymmetricKey
    private let receiving: SymmetricKey
    private var largest: UInt64?
    private var seen = [UInt64](repeating: UInt64.max, count: 4096)

    public enum Failure: Error { case invalidKey, tooLarge, exhausted }

    public init(key: Data, side: LiveStreamSeal.Side) throws {
        guard key.count == 32 else { throw Failure.invalidKey }
        func draw(_ direction: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key),
                salt: Data("ripul.screen.datagram".utf8),
                info: Data("\(direction) v1".utf8), outputByteCount: 32)
        }
        sending = draw(side == .viewer ? "viewer to source" : "source to viewer")
        receiving = draw(side == .viewer ? "source to viewer" : "viewer to source")
    }

    public func seal(_ payload: Data) throws -> Data {
        guard payload.count <= Self.maximumSize - Self.overhead else { throw Failure.tooLarge }
        guard nextPacketNumber < UInt64.max else { throw Failure.exhausted }
        let number = nextPacketNumber
        // Consume even if the platform operation fails: a nonce is never retried.
        nextPacketNumber += 1
        let box = try ChaChaPoly.seal(payload, using: sending, nonce: Self.nonce(number))
        var output = Data()
        output.datagramAppend(number)
        output.append(box.ciphertext)
        output.append(box.tag)
        return output
    }

    /// Authentication precedes the replay-window update, so a damaged packet
    /// cannot prevent a later, intact copy from being accepted.
    public func open(_ datagram: Data) -> (number: UInt64, payload: Data)? {
        guard datagram.count >= Self.overhead, datagram.count <= Self.maximumSize else { return nil }
        var reader = LiveStreamDatagramReader(datagram)
        guard let number = reader.integer(8), number < UInt64.max else { return nil }
        if let largest, number <= largest, largest - number >= 4096 { return nil }
        let slot = Int(number % 4096)
        guard seen[slot] != number else { return nil }
        do {
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(number),
                ciphertext: datagram.dropFirst(8).dropLast(16), tag: datagram.suffix(16))
            let payload = try ChaChaPoly.open(box, using: receiving)
            seen[slot] = number
            largest = max(largest ?? number, number)
            return (number, payload)
        } catch { return nil }
    }

    private static func nonce(_ number: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data(repeating: 0, count: 4)
        bytes.datagramAppend(number)
        return try ChaChaPoly.Nonce(data: bytes)
    }
}

// Small, bounds-checked reads avoid alignment assumptions and work with Data slices.
struct LiveStreamDatagramReader {
    let data: Data
    var offset = 0
    init(_ data: Data) { self.data = data }
    var remaining: Int { data.count - offset }
    mutating func integer(_ count: Int) -> UInt64? {
        guard count <= remaining, count >= 0, count <= 8 else { return nil }
        var result: UInt64 = 0
        for byte in data.dropFirst(offset).prefix(count) { result = (result << 8) | UInt64(byte) }
        offset += count
        return result
    }
    mutating func bytes(_ count: Int) -> Data? {
        guard count >= 0, count <= remaining else { return nil }
        defer { offset += count }
        return Data(data.dropFirst(offset).prefix(count))
    }
}

extension Data {
    mutating func datagramAppend(_ value: UInt64, bytes: Int = 8) {
        for shift in (0..<bytes).reversed() { append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
    mutating func datagramFrame(_ kind: UInt8, _ body: Data) {
        append(kind)
        datagramAppend(UInt64(body.count), bytes: 2)
        append(body)
    }
}
