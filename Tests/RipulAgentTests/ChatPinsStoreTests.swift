import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class ChatPinsStoreTests: XCTestCase {
    func testSmartPinTitlePrefersHeadingAndStripsContext() {
        let heading = "<reply-to id=\"old\">quoted</reply-to>\n## Release rollout checklist\n1. Ship iOS\n2. Check OTA"
        XCTAssertEqual(ChatPinsStore.smartPinTitle(from: heading), "Release rollout checklist")

        let bold = "**Staging keys**: expire on Friday"
        XCTAssertEqual(ChatPinsStore.smartPinTitle(from: bold), "Staging keys: expire on Friday")

        let long = String(repeating: "a", count: 80)
        let titled = ChatPinsStore.smartPinTitle(from: long)
        XCTAssertEqual(titled.count, ChatPinsStore.maxTitleLength)
        XCTAssertTrue(titled.hasSuffix("…"))

        XCTAssertEqual(ChatPinsStore.smartPinTitle(from: "<reply-to id=\"a\">x</reply-to>\n   "), "A message")
    }

    func testCleanPinExcerptPreservesParagraphsAndCapsLength() {
        let raw = "<reply-to id=\"a\">old</reply-to>\n  First   line\r\n\r\n\r\n  Second   line  "
        XCTAssertEqual(ChatPinsStore.cleanPinExcerpt(from: raw), "First line\n\nSecond line")

        let long = String(repeating: "x", count: 700)
        let cleaned = ChatPinsStore.cleanPinExcerpt(from: long)
        XCTAssertEqual(cleaned.count, ChatPinsStore.maxExcerptLength)
        XCTAssertTrue(cleaned.hasSuffix("…"))
    }

    func testParseShortcutsSupportsNotesExcerptsAndArtefactIdNewestFirst() {
        let raw: [[String: Any]] = [
            [
                "id": "sc_art",
                "title": "Pricing calculator",
                "url": "https://demo.ripul.io/popup#/artefacts/art_42",
                "kind": "artefact",
                "key": true,
                "author": "agent",
                "createdAt": "2026-12-17T10:00:00.000Z",
            ],
            [
                "id": "sc_msg",
                "title": "Release checklist",
                "kind": "message",
                "anchor": ["correlationId": "msg_1", "ts": 1500],
                "excerpt": "1. Build iOS\n2. Check OTA",
                "sender": "Claude",
                "pinnedBy": "Peter",
                "pinnedById": "human-peter",
                "key": false,
                "author": "person",
                "createdAt": "2026-12-17T10:05:00.000Z",
            ],
            [
                "id": "sc_note",
                "title": "Staging header",
                "kind": "note",
                "excerpt": "X-Ripul-Env: staging",
                "pinnedBy": "Peter",
                "key": true,
                "author": "person",
                "createdAt": "2026-12-17T10:10:00.000Z",
            ],
        ]

        let parsed = AgentBridge.parseShortcuts(raw)
        XCTAssertEqual(parsed.map(\.id), ["sc_note", "sc_msg", "sc_art"])

        let note = parsed[0]
        XCTAssertTrue(note.isNote)
        XCTAssertTrue(note.isTextPin)
        XCTAssertTrue(note.hasReadableExcerpt)
        XCTAssertEqual(note.excerpt, "X-Ripul-Env: staging")
        XCTAssertEqual(note.subtitle, "Pinned note · Peter")

        let msg = parsed[1]
        XCTAssertTrue(msg.isMessage)
        XCTAssertTrue(msg.isTextPin)
        XCTAssertTrue(msg.hasReadableExcerpt)
        XCTAssertEqual(msg.anchor?.correlationId, "msg_1")
        XCTAssertEqual(msg.excerpt, "1. Build iOS\n2. Check OTA")

        let art = parsed[2]
        XCTAssertTrue(art.isArtefact)
        XCTAssertEqual(art.artefactId, "art_42")
        XCTAssertEqual(art.subtitle, "Ripul Artefact")
    }
}
