import XCTest
@testable import RipulAgentCore
import RipulCmsEngine

@MainActor final class SessionTitleOrderingTests: XCTestCase {
    private func tab(_ title: String, version: Double?, source: String = "user") -> ChatSession {
        ChatSession(id: "chat", sourceChatId: "chat", displayName: title, createdAt: Date(),
                    displayNameSource: source, displayNameRenamedAt: version)
    }
    private func row(_ title: String, version: Double?) -> UnifiedSession {
        UnifiedSession(id: "chat", title: title, lastUsed: Date(), gitBranch: nil, messageCount: nil,
                       projectName: nil, provider: "claude-cli", providerLabel: "Claude", machineName: "Mac",
                       titleFromScan: true, titleRenamedAt: version, ripulSession: nil)
    }
    func testAStaleTabCannotUndoTheScanOrAConfirmedRename() throws {
        let scanned = row("New manual name", version: 200)
        XCTAssertFalse(scanned.acceptsLocalTitle(tab("Old manual name", version: 100)))
        XCTAssertFalse(scanned.acceptsLocalTitle(tab("Automatic summary", version: nil, source: "auto")))
        let newest = tab("Newest manual name", version: 300)
        XCTAssertTrue(scanned.acceptsLocalTitle(newest))
        let rematched = scanned.withRipulSession(newest, title: newest.displayName)
        XCTAssertTrue(rematched.titleFromScan, "Changing a name does not orphan a scanned row")
        XCTAssertEqual(rematched.titleRenamedAt, 300)
        let cached = try JSONDecoder().decode(UnifiedSession.self, from: JSONEncoder().encode(rematched))
        XCTAssertFalse(cached.acceptsLocalTitle(tab("Old manual name", version: 200)))
    }
    func testAnExplicitRenameBeatsAnAutomaticScan() {
        XCTAssertTrue(row("Generated title", version: nil).acceptsLocalTitle(tab("Chosen name", version: 10)))
    }
    /// A rescan merges each row over the last; the precedence must survive it.
    func testARescanKeepsWhereTheNameCameFrom() {
        let merged = row("Generated title", version: 300).coalescing(over: row("Older title", version: 200))
        XCTAssertTrue(merged.titleFromScan)
        XCTAssertEqual(merged.titleRenamedAt, 300)
        XCTAssertFalse(merged.acceptsLocalTitle(tab("Automatic summary", version: nil, source: "auto")))
    }

    /// Legacy `openRemoteSession` tabs wrote machine-name fallbacks ("Studio")
    /// into `cliDisplayName` with no rename timestamp (`version == 0`), which
    /// masked real host AI titles ("User issues") when paired via SHA-256 UUID.
    func testUnversionedLocalUserTitleCannotMaskHostScanAiTitle() {
        let deptId = "dept_de0419de3286b605825d60e0a3e9dd3e9a1e99e0f2cdfd93a7d6d7492c739ee8"
        let cliUuid = UnifiedSession.cliUuid(for: deptId)
        let remote = RemoteSessionInfo(
            id: "claude-cli:\(cliUuid)",
            sourceChatId: cliUuid,
            displayName: "User issues",
            createdAt: Date(timeIntervalSinceNow: -3600),
            lastModified: Date(),
            isRunning: false,
            projectName: "ripul",
            cwd: "/Users/dev/Documents/ripul",
            gitBranch: "main",
            messageCount: 100,
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-5-5",
            hostChatId: "cli_\(cliUuid)",
            machineId: "machine-studio",
            aiTitle: "User issues"
        )
        let poisonedTab = ChatSession(
            id: deptId,
            sourceChatId: deptId,
            displayName: "Studio",
            createdAt: Date(timeIntervalSinceNow: -1800),
            remoteMachineName: "Studio",
            remoteMachineId: "machine-studio",
            provider: "claude-cli",
            hostChatId: deptId,
            displayNameSource: "user",
            displayNameRenamedAt: 0
        )

        let rows = UnifiedSession.build(
            from: [remote],
            localSessions: [poisonedTab],
            machineNames: [remote.id: "Studio"]
        )
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].title, "User issues", "Host AI title must beat unversioned legacy tab title")
        XCTAssertEqual(rows[0].ripulSession?.id, deptId)
        XCTAssertFalse(rows[0].acceptsLocalTitle(poisonedTab))

        // A genuine user rename (version > 0) still wins immediately.
        let realRename = ChatSession(
            id: deptId,
            sourceChatId: deptId,
            displayName: "My custom title",
            createdAt: Date(timeIntervalSinceNow: -1800),
            remoteMachineName: "Studio",
            remoteMachineId: "machine-studio",
            provider: "claude-cli",
            hostChatId: deptId,
            displayNameSource: "user",
            displayNameRenamedAt: 1796160000000
        )
        let renamedRows = UnifiedSession.build(
            from: [remote],
            localSessions: [realRename],
            machineNames: [remote.id: "Studio"]
        )
        XCTAssertEqual(renamedRows[0].title, "My custom title")
        XCTAssertTrue(rows[0].acceptsLocalTitle(realRename))
    }
}
