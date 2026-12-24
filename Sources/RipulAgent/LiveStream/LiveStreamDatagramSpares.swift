import Accelerate
import Foundation

/// Spare pieces for a picture cut into packets. With at least as many spares
/// as pieces lost, whichever they were, the viewer makes the missing ones
/// itself, instead of waiting a round trip for them to be sent again. On a
/// link that loses one packet in thirty, nearly every picture waits otherwise:
/// each is a dozen or more packets, and follows the one before it.
///
/// Each spare is a sum of the block's pieces over the field of 256 elements,
/// weighted by a row of a Cauchy matrix, any square part of which can be
/// solved: a Reed-Solomon erasure code. A large picture is dealt into blocks
/// like cards, so that packets lost in a row fall into different ones.
enum LiveStreamDatagramSpares {
    /// Pieces in a block at most.
    static let largestBlock = 48
    /// Spares to a block at most: past this the network is better served by a lower rate.
    static let mostSpares = 5
    /// How often a block may still come up short.
    static let acceptable = 0.01

    static func blocks(pieces: Int) -> Int { max(1, (pieces + largestBlock - 1) / largestBlock) }

    /// The pieces of block `block`, in order: every `blocks`th.
    static func indices(block: Int, blocks: Int, pieces: Int) -> StrideTo<Int> { stride(from: block, to: pieces, by: blocks) }

    /// How many spares each block of a picture this size needs when `loss` of all packets go
    /// missing, for one in a hundred or fewer to come up short. None for a loss too small to matter.
    static func count(pieces: Int, loss: Double) -> Int {
        guard loss >= 0.002, pieces > 0 else { return 0 }
        let loss = min(loss, 0.5), size = Double((pieces + blocks(pieces: pieces) - 1) / blocks(pieces: pieces))
        for spares in 0...mostSpares {
            // The chance that more than `spares` of them are lost.
            let sent = size + Double(spares)
            var chance = pow(1 - loss, sent), enough = chance
            for lost in 0..<spares {
                chance *= (sent - Double(lost)) / Double(lost + 1) * loss / (1 - loss)
                enough += chance
            }
            if 1 - enough <= acceptable { return spares }
        }
        return mostSpares
    }

    // MARK: Making and mending

    /// `count` spares for the pieces of one block, each `size` bytes; a short last piece counts as
    /// if it went on in zeros.
    static func make(_ payload: Data, block: Int, blocks: Int, pieces: Int, size: Int, count: Int) -> [Data] {
        var made = [[UInt8]](repeating: [UInt8](repeating: 0, count: size), count: count)
        payload.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for (column, index) in indices(block: block, blocks: blocks, pieces: pieces).enumerated() {
                let piece = UnsafeRawBufferPointer(rebasing: bytes[(index * size)..<min((index + 1) * size, bytes.count)])
                for row in 0..<count { add(piece, times: weight(row: row, column: column), to: &made[row]) }
            }
        }
        return made.map { Data($0) }
    }

    /// The missing pieces of a block, by index, from the rest and enough of its spares (by row);
    /// nil when there aren't enough. Each comes `size` bytes long, padding and all.
    static func mend(pieces have: [Int: Data], spares: [Int: Data], block: Int, blocks: Int, pieces: Int, size: Int) -> [Int: Data]? {
        let columns = Array(indices(block: block, blocks: blocks, pieces: pieces))
        let missing = columns.indices.filter { have[columns[$0]] == nil }
        guard !missing.isEmpty else { return [:] }
        guard spares.count >= missing.count else { return nil }
        let rows = spares.keys.sorted().prefix(missing.count)
        // What each spare says of the missing pieces alone.
        var sums: [[UInt8]] = rows.map { row in
            var sum = [UInt8](spares[row]!)
            for (column, index) in columns.enumerated() {
                guard let piece = have[index] else { continue }
                piece.withUnsafeBytes { add($0, times: weight(row: row, column: column), to: &sum) }
            }
            return sum
        }
        guard sums.allSatisfy({ $0.count == size }) else { return nil }
        var matrix = rows.map { row in missing.map { weight(row: row, column: $0) } }
        // Gauss and Jordan, in a field where subtracting is adding.
        for pivot in missing.indices.lazy.map({ $0 - missing.startIndex }) {
            guard let swap = (pivot..<matrix.count).first(where: { matrix[$0][pivot] != 0 }) else { return nil }
            matrix.swapAt(pivot, swap)
            sums.swapAt(pivot, swap)
            let inverse = divide(1, matrix[pivot][pivot])
            matrix[pivot] = matrix[pivot].map { multiply($0, inverse) }
            scale(&sums[pivot], by: inverse)
            for row in matrix.indices where row != pivot && matrix[row][pivot] != 0 {
                let factor = matrix[row][pivot]
                for column in matrix[row].indices { matrix[row][column] ^= multiply(matrix[pivot][column], factor) }
                let source = sums[pivot]
                source.withUnsafeBytes { add($0, times: factor, to: &sums[row]) }
            }
        }
        return Dictionary(uniqueKeysWithValues: missing.enumerated().map { (columns[$1], Data(sums[$0])) })
    }

    // MARK: The field

    private static let tables: (exp: [UInt8], log: [Int]) = {
        var exp = [UInt8](repeating: 0, count: 512), log = [Int](repeating: 0, count: 256)
        var value = 1
        for power in 0..<255 {
            exp[power] = UInt8(value)
            exp[power + 255] = UInt8(value)
            log[value] = power
            value <<= 1
            if value & 0x100 != 0 { value ^= 0x11D }
        }
        return (exp, log)
    }()

    private static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        a == 0 || b == 0 ? 0 : tables.exp[tables.log[Int(a)] + tables.log[Int(b)]]
    }

    private static func divide(_ a: UInt8, _ b: UInt8) -> UInt8 {
        a == 0 ? 0 : tables.exp[tables.log[Int(a)] + 255 - tables.log[Int(b)]]
    }

    /// Cauchy: one over the sum of two numbers that are never the same.
    private static func weight(row: Int, column: Int) -> UInt8 { divide(1, UInt8(128 + row) ^ UInt8(column)) }

    /// Every product with each factor, made once: 64 KB.
    private static let products: [[UInt8]] = (0..<256).map { factor in
        (0..<256).map { multiply(UInt8($0), UInt8(factor)) }
    }

    /// Adds `piece` times `factor` to `sum`. The lookups are vImage's and the adding is done eight
    /// bytes at a time: a loop over bytes took a build without optimisation, as a Mac host under
    /// development is, over two seconds for each second of video.
    private static func add(_ piece: UnsafeRawBufferPointer, times factor: UInt8, to sum: inout [UInt8]) {
        let count = min(piece.count, sum.count)
        guard count > 0, factor != 0, let from = piece.baseAddress else { return }
        withUnsafeTemporaryAllocation(byteCount: (count + 7) & ~7, alignment: 8) { product in
            product.storeBytes(of: 0, toByteOffset: product.count - 8, as: UInt64.self)
            look(up: from, into: product.baseAddress!, count: count, factor: factor)
            sum.withUnsafeMutableBytes { sum in
                let words = count / 8
                for word in 0..<words {
                    let offset = word * 8
                    sum.storeBytes(of: sum.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                                   ^ product.load(fromByteOffset: offset, as: UInt64.self), toByteOffset: offset, as: UInt64.self)
                }
                for index in (words * 8)..<count { sum[index] ^= product[index] }
            }
        }
    }

    private static func scale(_ sum: inout [UInt8], by factor: UInt8) {
        let count = sum.count
        sum.withUnsafeMutableBytes { look(up: UnsafeRawPointer($0.baseAddress!), into: $0.baseAddress!, count: count, factor: factor) }
    }

    private static func look(up from: UnsafeRawPointer, into to: UnsafeMutableRawPointer, count: Int, factor: UInt8) {
        var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from), height: 1, width: vImagePixelCount(count), rowBytes: count)
        var target = vImage_Buffer(data: to, height: 1, width: vImagePixelCount(count), rowBytes: count)
        vImageTableLookUp_Planar8(&source, &target, products[Int(factor)], vImage_Flags(kvImageDoNotTile))
    }
}
