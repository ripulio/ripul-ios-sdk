import XCTest
@testable import RipulAgentCore

/// The rules behind the session list's batch Tag action: which tags the editor
/// starts with, and how one session's tags change when the batch is saved.
@available(iOS 26.0, macOS 26.0, *)
final class SessionBatchTagsTests: XCTestCase {
    private func session(_ id: String, tags: [String]) -> UnifiedSession {
        UnifiedSession(id: id, title: id, lastUsed: Date(), gitBranch: nil, messageCount: nil,
                       projectName: nil, provider: nil, providerLabel: nil, machineName: nil,
                       tags: tags, ripulSession: nil)
    }

    func testCommonTagsAreEverySessionsTagsInFirstSessionOrder() {
        let sessions = [
            session("a", tags: ["wac", "ios", "plan:secret"]),
            session("b", tags: ["WAC", "iOS", "android"]),
            session("c", tags: ["wac", "ios"]),
        ]
        XCTAssertEqual(BatchSessionTagsEditor.commonUserTags(in: sessions), ["wac", "ios"])
    }

    func testCommonTagsEmptyWhenNothingIsShared() {
        let sessions = [
            session("a", tags: ["wac"]),
            session("b", tags: ["android"]),
        ]
        XCTAssertEqual(BatchSessionTagsEditor.commonUserTags(in: sessions), [])
        XCTAssertEqual(BatchSessionTagsEditor.commonUserTags(in: []), [])
    }

    func testMergeAddsAndRemovesWithoutTouchingOtherTags() {
        let merged = BatchSessionTagsEditor.mergedTags(
            existing: ["wac", "mine", "plan:secret"],
            added: ["new"],
            removed: ["wac"]
        )
        XCTAssertEqual(merged, ["plan:secret", "mine", "new"])
    }

    func testMergeDedupesCaseInsensitivelyAndKeepsExistingSpelling() {
        let merged = BatchSessionTagsEditor.mergedTags(
            existing: ["WAC", "iOS"],
            added: ["wac", "ios", "android"],
            removed: []
        )
        XCTAssertEqual(merged, ["WAC", "iOS", "android"])
    }

    func testMergeRemovalIsCaseInsensitive() {
        let merged = BatchSessionTagsEditor.mergedTags(
            existing: ["WAC", "iOS"],
            added: [],
            removed: ["wac"]
        )
        XCTAssertEqual(merged, ["iOS"])
    }

    func testMergeCapsTotalTagsAndKeepsInternalOnesFirst() {
        let existing = ["plan:secret"] + (1...19).map { "tag\($0)" }
        let merged = BatchSessionTagsEditor.mergedTags(
            existing: existing,
            added: ["extra"],
            removed: []
        )
        XCTAssertEqual(merged.count, 20)
        XCTAssertEqual(merged.first, "plan:secret")
        XCTAssertFalse(merged.contains("extra"))
    }
}
