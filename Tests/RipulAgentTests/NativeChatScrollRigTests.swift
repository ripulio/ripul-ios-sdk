#if DEBUG
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
#if os(iOS)
import SwiftUI
import UIKit
#endif

@MainActor
final class NativeChatScrollRigTests: XCTestCase {
    #if os(iOS)
    func testVisibleRowsUseViewportCoordinatesAndExcludeHiddenOrOffscreenRows() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 440, height: 792))
        scroll.contentSize = CGSize(width: 440, height: 20_000)
        scroll.contentOffset.y = 10_000
        func add(_ id: String, y: CGFloat, height: CGFloat, hidden: Bool = false) -> UIView {
            let row = NativeChatListRowMarkerView(rowId: id, content: AnyView(EmptyView()))
            row.frame = CGRect(x: 8, y: y, width: 424, height: height)
            row.isHidden = hidden
            scroll.addSubview(row)
            return row
        }
        let anchor = add("anchor", y: 10_100, height: 700)
        let previous = add("previous", y: 9_970, height: 122)
        _ = add("offscreen", y: 15_000, height: 100)
        _ = add("hidden", y: 10_300, height: 44, hidden: true)
        let rows = NativeChatScrollRig.visibleRows(in: scroll)
        XCTAssertEqual(rows.map(\.id), ["previous", "anchor"])
        XCTAssertEqual(rows.map { $0.frame.minY }, [-30, 100])
        // A distant height estimate changes global coordinates, but the same
        // row content remains at the same screen position.
        scroll.contentOffset.y += 280
        anchor.frame.origin.y += 280
        previous.frame.origin.y += 280
        let shifted = NativeChatScrollRig.visibleRows(in: scroll)
        XCTAssertEqual(shifted.map(\.id), rows.map(\.id))
        XCTAssertEqual(shifted.map(\.frame), rows.map(\.frame))
    }
    #endif

    func testFixtureHasIdenticalWireInputWithoutActivatingLiveFixture() throws {
        NativeChatFixture.stop()
        let input = try NativeChatScrollRigInput.fixture(copies: 12)
        XCTAssertFalse(NativeChatFixture.isActive)
        XCTAssertEqual(input.fingerprint, try NativeChatScrollRigInput(data: input.data).fingerprint)
        XCTAssertEqual(input.fingerprint, try NativeChatScrollRigInput.fixture(copies: 12).fingerprint)
        let ids = input.messages.compactMap { $0["messageId"] as? String }
        XCTAssertEqual(ids.count, Set(ids).count)
        let isolated = NativeChatMessageStore()
        isolated.applyBackfill(input.messages, chatId: input.chatId)
        let normal = NativeChatMessageStore()
        NativeChatFixture.load("tools", into: normal, chatId: input.chatId, stream: nil, repeat: 12)
        defer { NativeChatFixture.stop() }
        XCTAssertEqual(isolated.rows.map(\.id), normal.rows.map(\.id))
        // Adjacent tools intentionally collapse into summary rows. The long
        // fixture must exceed the retained row band, not an assumed wire count.
        XCTAssertGreaterThan(isolated.rows.count, 200)
    }

    func testReplayMatchesFinalWireStateAndQuietStoreStaysUnchanged() throws {
        let input = try NativeChatScrollRigInput.fixture(copies: 2)
        let live = NativeChatMessageStore(), quiet = NativeChatMessageStore(), expected = NativeChatMessageStore()
        for store in [live, quiet] { store.applyBackfill(input.messages, chatId: input.chatId) }
        let originalIDs = quiet.rows.map(\.id)
        for event in input.events { NativeChatScrollRigInput.apply(event.wire, to: live, chatId: input.chatId) }
        let last = try XCTUnwrap(input.events.last?.wire["messages"] as? [[String: Any]])
        expected.applyBackfill(input.messages + last, chatId: input.chatId)
        XCTAssertEqual(live.rows.map(\.id), expected.rows.map(\.id))
        XCTAssertEqual(live.messages.map(\.content), expected.messages.map(\.content))
        XCTAssertEqual(quiet.rows.map(\.id), originalIDs)
    }

    func testReplayCarriesHistoryWindowAndCountsThroughTheScrollHold() {
        let store = NativeChatMessageStore()
        let seed: [[String: Any]] = [
            ["messageId": "start", "role": "assistant", "content": "Start", "timestamp": 100],
            ["messageId": "tail", "role": "assistant", "content": "Tail", "timestamp": 10_000],
        ]
        NativeChatScrollRigInput.apply(["kind": "backfill", "messages": seed,
                                       "truncatedCount": 20, "historyWindowStart": 10_000], to: store, chatId: "c")
        store.holdsOlderPages = { true }
        NativeChatScrollRigInput.apply(["kind": "patch", "messages": [[
            "messageId": "history", "role": "assistant", "content": "History", "timestamp": 5_000]],
            "truncatedCount": 10, "historyWindowStart": 5_000], to: store, chatId: "c")
        XCTAssertTrue(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.map(\.id), ["start", "tail"])
        XCTAssertEqual(store.truncatedCount, 20)
        store.releaseHeldOlderPages()
        XCTAssertEqual(store.messages.map(\.id), ["start", "history", "tail"])
        XCTAssertEqual(store.truncatedCount, 10)
    }

    func testChangingHistoryOrReplayChangesFingerprint() throws {
        let input = try NativeChatScrollRigInput.fixture(copies: 1)
        var wire = try XCTUnwrap(JSONSerialization.jsonObject(with: input.data) as? [String: Any])
        var messages = input.messages
        messages[0]["content"] = "Changed content"
        wire["messages"] = messages
        let changed = try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire))
        XCTAssertNotEqual(input.fingerprint, changed.fingerprint)
        wire = try XCTUnwrap(JSONSerialization.jsonObject(with: input.data) as? [String: Any])
        wire["events"] = [] as [[String: Any]]
        XCTAssertNotEqual(input.fingerprint, try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire)).fingerprint)
    }

    func testRejectsRemoteAssetsAndOutOfOrderReplay() throws {
        let input = try NativeChatScrollRigInput.fixture(copies: 1)
        var wire = try XCTUnwrap(JSONSerialization.jsonObject(with: input.data) as? [String: Any])
        var messages = input.messages
        messages[0]["imageAttachments"] = [["url": "https://example.invalid/image.png"]]
        wire["messages"] = messages
        XCTAssertThrowsError(try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire)))
        wire["messages"] = input.messages
        wire["events"] = input.events.reversed().map { ["at": $0.at, "wire": $0.wire] as [String: Any] }
        XCTAssertThrowsError(try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire)))
    }

    func testRejectsIncompleteCaptureAndWrongPayloadForEventKind() throws {
        let input = try NativeChatScrollRigInput.fixture(copies: 1)
        var wire = try XCTUnwrap(JSONSerialization.jsonObject(with: input.data) as? [String: Any])
        wire["captureTruncated"] = true
        XCTAssertThrowsError(try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire)))
        wire["captureTruncated"] = false
        wire["events"] = [["at": 1.0, "wire": ["kind": "patch", "message": input.messages[0]]]]
        XCTAssertThrowsError(try NativeChatScrollRigInput(data: JSONSerialization.data(withJSONObject: wire)))
    }
}
#endif
