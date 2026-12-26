import XCTest
@testable import RipulAgentCore
@testable import RipulUI

enum SlideProbeSampleCaller {
    @inline(never)
    static func outerCaller() -> [UInt] {
        setterCaller()
    }

    @inline(never)
    static func setterCaller() -> [UInt] {
        ChatSlideProbeStacks.captureCallerAddresses(dropFirst: 1)
    }
}

final class ChatSlideProbeTests: XCTestCase {
    func testCaptureCallerAddressesDoesNotPopulateSymbolCacheUntilResolved() {
        ChatSlideProbeStacks.clearCacheForTesting()
        let addresses = SlideProbeSampleCaller.outerCaller()
        XCTAssertFalse(addresses.isEmpty)
        XCTAssertEqual(ChatSlideProbeStacks.cachedFrameCountForTesting(), 0)

        // Resolving against RipulAgentTests/RipulAgent symbols demangles and strips glue.
        let summary = ChatSlideProbeStacks.callerSummary(addresses: addresses)
        XCTAssertNotEqual(summary, "?")
        XCTAssertTrue(
            summary.contains("setterCaller") && summary.contains("outerCaller"),
            "Expected demangled caller in summary, got: \(summary)"
        )
        XCTAssertFalse(summary.contains("ChatSlideProbe"))
        XCTAssertGreaterThan(ChatSlideProbeStacks.cachedFrameCountForTesting(), 0)

        let mark = ChatSlideProbeStacks.Mark(at: 1.0, label: "turnState", callerAddresses: addresses)
        XCTAssertTrue(mark.isAppWork)
        XCTAssertTrue(ChatSlideProbeStacks.resolve(mark).hasPrefix("turnState<-"))

        let probeNote = ChatSlideProbeStacks.Mark(at: 1.0, label: "release open chat")
        XCTAssertFalse(probeNote.isAppWork)
        XCTAssertEqual(ChatSlideProbeStacks.resolve(probeNote), "release open chat")
    }
}
