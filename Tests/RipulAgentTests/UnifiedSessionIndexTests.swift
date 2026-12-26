import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// Finding a chat's row from the index gives the row the old scan found, and the
/// remembered CLI uuids are the ones the web and the host compute.
final class UnifiedSessionIndexTests: XCTestCase {
    private func row(_ id: String, matchKeys: [String] = [], tab: ChatSession? = nil) -> UnifiedSession {
        UnifiedSession(id: id, title: id, lastUsed: Date(), gitBranch: nil, messageCount: nil,
                       projectName: nil, provider: nil, providerLabel: nil, machineName: nil,
                       matchKeys: matchKeys, cachedIsOpen: false, ripulSession: tab)
    }

    private func tab(_ id: String, source: String, host: String? = nil) -> ChatSession {
        ChatSession(id: id, sourceChatId: source, displayName: id, createdAt: .distantPast, hostChatId: host)
    }

    func testCliUuidMatchesTheWebAndHost() {
        // From `sessionIdToCliUuid` (cliSessionUuid.ts) for the same ids.
        XCTAssertEqual(UnifiedSession.cliUuid(for: "chat_1777794279171_6"), "82ca385b-81c8-48f9-98bd-f46bb1fa5638")
        XCTAssertEqual(UnifiedSession.cliUuid(for: "remote-controller-x-chat_1_2"), "05bba7aa-d177-4165-a968-9bfd50959bc2")
        XCTAssertEqual(UnifiedSession.cliUuid(for: "owner-tab"), "aedbf8ea-e7dd-4c44-a0b9-e9a5aa50e6be")
        XCTAssertEqual(UnifiedSession.cliUuid(for: "cli_0A1B2C3D-0000-4000-8000-00000000000F"), "0a1b2c3d-0000-4000-8000-00000000000f")
        // Asked twice, the remembered answer is the computed one.
        XCTAssertEqual(UnifiedSession.cliUuid(for: "owner-tab"), UnifiedSession.computeCliUuid(for: "owner-tab"))
    }

    func testIndexFindsTheRowTheScanFound() {
        let uuid = "0a1b2c3d-0000-4000-8000-00000000000f"
        let tabs = [
            tab("tab-1", source: "chat_1_1"),
            tab("tab-2", source: "cli_\(uuid)"),
            tab("tab-3", source: "chat_3_3", host: "chat_1777794279171_6"),
            tab("tab-4", source: "nobody"),
            tab("tab-5", source: "chat_5_5"),
        ]
        let rows = [
            row("a", matchKeys: ["other"]),
            row("b", matchKeys: [uuid]),
            row("c", matchKeys: ["82ca385b-81c8-48f9-98bd-f46bb1fa5638"]),
            row("d", matchKeys: ["chat_1_1"]),
            row("e", matchKeys: ["chat_1_1"], tab: tabs[4]),
            row("f", tab: tabs[0]),
        ]
        let index = UnifiedSessionIndex(rows)
        for chat in tabs {
            XCTAssertEqual(index.row(representing: chat, in: rows)?.id, rows.first { $0.represents(chat) }?.id, chat.id)
        }
        XCTAssertEqual(index.row(representing: tabs[0], in: rows)?.id, "d")
        XCTAssertNil(index.row(representing: tabs[3], in: rows))
        XCTAssertEqual(index.firstRow(forTab: "tab-5", in: rows)?.id, "e")
    }
}
