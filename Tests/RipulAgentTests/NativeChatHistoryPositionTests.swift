#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

@MainActor
final class NativeChatHistoryPositionTests: XCTestCase {
    func testOlderWindowKeepsHostedReadingPositionWithReuseDisabled() async throws {
        try await checkReadingPosition(reuse: false)
    }

    func testOlderWindowKeepsHostedReadingPositionWithReuseEnabled() async throws {
        try await checkReadingPosition(reuse: true)
    }

    private func checkReadingPosition(reuse: Bool) async throws {
        let originalReuse = NativeChatPerformance.debugReuseOlderPageRows
        let defaults = UserDefaults.standard
        let keys = [NativeChatPerformance.allKey, NativeChatPerformance.key(.incrementalRows)]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            NativeChatPerformance.debugReuseOlderPageRows = originalReuse
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            NativeChatPerformance.notifyChanged()
        }
        for key in keys { defaults.set(true, forKey: key) }
        NativeChatPerformance.notifyChanged()
        NativeChatPerformance.debugReuseOlderPageRows = reuse

        func message(_ id: String, _ time: Double) -> [String: Any] {
            ["messageId": id, "chatId": "history-position", "role": "assistant", "timestamp": time,
             "content": "**\(id)**\n\nA paragraph with enough words to wrap in a real chat row.\n\nAnother paragraph keeps row heights different from the tool rows."]
        }
        func tool(_ id: String, _ time: Double) -> [String: Any] {
            ["messageId": id, "chatId": "history-position", "role": "assistant", "timestamp": time,
             "toolCall": ["id": id, "toolName": "Read", "label": "Read", "rendererName": "Read", "status": "success"]]
        }
        let seed = [message("retained-start", 100)] + (0..<40).flatMap { index in
            [message("message-\(index)", 10_000 + Double(index * 2)),
             tool("tool-\(index)", 10_001 + Double(index * 2))]
        }
        let store = NativeChatMessageStore()
        store.applyBackfill(seed, truncatedCount: 100, chatId: "history-position", historyWindowStart: 10_000)
        let host = UIHostingController(rootView: NativeChatView(store: store, bridge: nil,
            topInset: 8, bottomInset: 8, foldedBottomInset: nil, fold: nil, syncsMainChat: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 900))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        defer {
            store.holdsOlderPages = nil
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            try await Task.sleep(for: .milliseconds(250))
            host.view.layoutIfNeeded()
        }
        func findScroller(_ view: UIView) -> NativeChatListScroller? {
            if let list = view as? NativeChatListScroller { return list }
            return view.subviews.lazy.compactMap { findScroller($0) }.first
        }
        try await settle()
        let list = try XCTUnwrap(findScroller(host.view))
        XCTAssertGreaterThan(list.bounds.height, 500)
        store.scrollCommands.send(.restore(NativeChatScrollPosition(chatId: "history-position",
            webRowId: "message-15", offset: 100, following: false)))
        try await settle()
        let before = NativeChatScrollRig.visibleRows(in: list)
        let anchor = try XCTUnwrap(before.first { $0.id == "message-15" })
        XCTAssertEqual(anchor.frame.minY, 100, accuracy: 1, "The fixture must start at a real reading anchor")
        XCTAssertGreaterThan(before.count, 3)
        let originalHost = try XCTUnwrap(list.childHostForTesting(anchor.id))
        let oldOffset = list.contentOffset.y
        let oldRows = store.rows
        func assertReadingPosition(_ stage: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let currentRows = NativeChatScrollRig.visibleRows(in: list)
            XCTAssertEqual(currentRows.map(\.id), before.map(\.id),
                           "\(stage): the same content must remain on screen", file: file, line: line)
            for prior in before {
                let current = try XCTUnwrap(currentRows.first { $0.id == prior.id }, file: file, line: line)
                XCTAssertEqual(current.frame.minY, prior.frame.minY, accuracy: 1,
                               "\(stage): \(prior.id)", file: file, line: line)
                XCTAssertEqual(current.frame.height, prior.frame.height, accuracy: 1,
                               "\(stage): \(prior.id)", file: file, line: line)
            }
            XCTAssertTrue(list.childHostForTesting(anchor.id) === originalHost,
                          "\(stage): the existing reading row must keep its host", file: file, line: line)
        }

        // Exercise the held-page path using the real production chat and its row
        // feed. The hold is deliberate; this is a position test, not a timed coast.
        store.holdsOlderPages = { true }
        let page = (0..<12).flatMap { index in
            [message("older-\(index)", 1_000 + Double(index * 2)),
             tool("older-tool-\(index)", 1_001 + Double(index * 2))]
        }
        store.applyPatch(page, truncatedCount: 76, chatId: "history-position", historyWindowStart: 1_000)
        XCTAssertTrue(store.hasHeldOlderPages)
        try await settle()
        XCTAssertEqual(store.rows, oldRows, "Held history must not publish before release")
        // Row estimates above the viewport can settle while the page is held.
        // Check the reading position, allowing its corresponding offset correction.
        try assertReadingPosition("while held")
        let heldOffset = list.contentOffset.y
        store.holdsOlderPages = { false }
        store.releaseHeldOlderPages()
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertGreaterThan(store.rows.count, oldRows.count)

        // Check through subsequent row measurements, not just the first commit.
        for _ in 0..<3 {
            try await settle()
            try assertReadingPosition("after release")
        }
        XCTAssertGreaterThan(list.contentOffset.y, heldOffset + 500,
                             "The test must exercise offset compensation for a substantial older page")
        print("[HISTORYPOSITION] reuse=\(reuse) visibleRows=\(before.count) initialOffset=\(oldOffset) heldOffset=\(heldOffset) releasedOffset=\(list.contentOffset.y)")
    }
}
#endif
