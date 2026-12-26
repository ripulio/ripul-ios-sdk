import XCTest
@testable import RipulAgentCore
@testable import RipulLiveStream

final class LiveStreamDatagramSparesTests: XCTestCase {
    private func payload(_ count: Int) -> Data {
        var seed: UInt64 = 99
        return Data((0..<count).map { _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: seed >> 40)
        })
    }

    /// Whichever pieces go missing, as many spares bring them back, byte for byte.
    func testAnyPiecesUpToTheSparesAreMended() throws {
        let size = 1000
        for total in [1, 999, 1000, 1001, 7_300, 47_999, 48_001, 131_072] {
            let whole = payload(total), pieces = (total + size - 1) / size
            let blocks = LiveStreamDatagramSpares.blocks(pieces: pieces)
            for block in 0..<blocks {
                let indices = Array(LiveStreamDatagramSpares.indices(block: block, blocks: blocks, pieces: pieces))
                for lost in 1...min(5, indices.count) {
                    let spares = LiveStreamDatagramSpares.make(whole, block: block, blocks: blocks, pieces: pieces, size: size, count: 5)
                    for round in 0..<6 {
                        var missing = Set<Int>()
                        var generator = SystemRandomNumberGenerator()
                        while missing.count < lost { missing.insert(indices.randomElement(using: &generator)!) }
                        let have = Dictionary(uniqueKeysWithValues: indices.filter { !missing.contains($0) }.map {
                            ($0, whole[($0 * size)..<min(($0 + 1) * size, total)])
                        })
                        // Any of the spares will do, not only the first.
                        let rows = Array(0..<5).shuffled().prefix(lost)
                        let made = try XCTUnwrap(LiveStreamDatagramSpares.mend(
                            pieces: have, spares: Dictionary(uniqueKeysWithValues: rows.map { ($0, spares[$0]) }),
                            block: block, blocks: blocks, pieces: pieces, size: size), "\(total) bytes, \(lost) lost, round \(round)")
                        XCTAssertEqual(Set(made.keys), missing)
                        for (index, piece) in made {
                            let truth = whole[(index * size)..<min((index + 1) * size, total)]
                            XCTAssertEqual(piece.prefix(truth.count), truth)
                            XCTAssertTrue(piece.dropFirst(truth.count).allSatisfy { $0 == 0 }, "Padding is padding")
                        }
                    }
                }
            }
        }
    }

    func testTooFewSparesMendNothing() {
        let whole = payload(10_000)
        let spares = LiveStreamDatagramSpares.make(whole, block: 0, blocks: 1, pieces: 10, size: 1000, count: 1)
        let have = Dictionary(uniqueKeysWithValues: (2..<10).map { ($0, whole[($0 * 1000)..<(($0 + 1) * 1000)]) })
        XCTAssertNil(LiveStreamDatagramSpares.mend(pieces: have, spares: [0: spares[0]], block: 0, blocks: 1, pieces: 10, size: 1000))
    }

    func testHowManyDependsOnTheLossAndTheSize() {
        XCTAssertEqual(LiveStreamDatagramSpares.count(pieces: 20, loss: 0), 0, "None on a link that loses nothing")
        XCTAssertEqual(LiveStreamDatagramSpares.count(pieces: 20, loss: 0.001), 0)
        let one = LiveStreamDatagramSpares.count(pieces: 17, loss: 0.01), three = LiveStreamDatagramSpares.count(pieces: 17, loss: 0.03)
        XCTAssertEqual(one, 2)
        XCTAssertEqual(three, 3)
        XCTAssertLessThanOrEqual(LiveStreamDatagramSpares.count(pieces: 48, loss: 0.4), LiveStreamDatagramSpares.mostSpares)
        XCTAssertEqual(LiveStreamDatagramSpares.count(pieces: 1, loss: 0.03), 1, "A one-packet picture goes twice")
    }

    func testMakingThemIsQuick() {
        let whole = payload(20_000)
        let began = Date()
        for _ in 0..<60 { _ = LiveStreamDatagramSpares.make(whole, block: 0, blocks: 1, pieces: 20, size: 1000, count: 3) }
        print("SPARES a second of 60 pictures of 20 KB, 3 spares each: \(Int(Date().timeIntervalSince(began) * 1000)) ms of a core (debug build)")
    }
}
