import XCTest
@testable import RipulAgent

/// Which tall messages split into parts, and what each part carries (`splitTallMessages`).
/// On Peter's Duo (23 November 2026) a relayed agent task split into parts that didn't line up,
/// with its avatar at the first join and its delivery note under every part.
final class NativeChatMessagePartsTests: XCTestCase {
    /// Paragraphs, lists, tables and code: well over the split threshold at a phone's width.
    private let tall: String = (1...24).map { i -> String in
        switch i % 6 {
        case 2: return "Steps:\n\n- one item that runs on a while\n- another item\n- a third"
        case 4: return "| Arm | Busy ms |\n|---|---|\n| a | 200 |\n| b | 207 |"
        case 5: return "```swift\nlet value = measure(row: 1, width: 440) // a line of code\n```"
        default: return "**Finding \(i).** " + String(repeating: "A sentence long enough to wrap at a phone's width. ", count: 4)
        }
    }.joined(separator: "\n\n")

    private func message(_ id: String, own: Bool = true, group: Bool = false) -> NativeChatMessage {
        var m = NativeChatMessage(id: id, chatId: "c", role: .user, content: tall, timestamp: 1)
        m.isOwnMessage = own
        m.isGroupChat = group
        return m
    }

    func testOwnTallMessageSplitsAndOnlyTheLastPartCarriesItsDeliveryNote() {
        var m = message("own")
        m.deliveryStatus = "Steered into the running task."
        let parts = NativeChatMessageParts.split(m)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.filter { $0.deliveryStatus != nil }.map(\.id), [parts.last!.id])
        XCTAssertEqual(parts.map(\.content).joined(separator: "\n\n"), tall)
    }

    func testIncomingGroupMessagesStayWhole() {
        var task = message("task", own: false, group: true)
        task.senderLabel = "Chat loading performance (sent a task)"
        task.deliveryStatus = "The reply goes back to Chat loading performance automatically."
        XCTAssertEqual(NativeChatMessageParts.split(task).map(\.id), ["task"])
        var person = message("person", own: false, group: true)
        person.senderLabel = "A person"
        XCTAssertEqual(NativeChatMessageParts.split(person).map(\.id), ["person"])
    }

    func testOwnMessageInAGroupStillSplits() {
        XCTAssertGreaterThan(NativeChatMessageParts.split(message("mine", group: true)).count, 1)
    }

    func testMessagesWithMoreThanWordsStayWhole() {
        var tagged = message("tagged")
        tagged.contextTags = [NativeContextTag(tagName: "file", label: "a.swift", content: "x")]
        XCTAssertEqual(NativeChatMessageParts.split(tagged).count, 1)
        var noted = message("noted")
        noted.isNote = true
        XCTAssertEqual(NativeChatMessageParts.split(noted).count, 1)
    }
}
