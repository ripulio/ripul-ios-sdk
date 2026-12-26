import XCTest
@testable import RipulAgentCore

/// A project's coordinator (D12 in Projects, Peter, 25 November 2026: "Start Coordinator"): where it starts, what it is
/// first told, and what the server sends of it.
@MainActor
final class ProjectCoordinatorTests: XCTestCase {
    private func chat(_ id: String, on mac: String?, in folder: String?) -> UnifiedSession {
        UnifiedSession(id: "claude-cli:\(id)", title: id, lastUsed: Date(timeIntervalSince1970: 1_794_400_000),
                       gitBranch: "main", messageCount: 1, projectName: "ripul", projectPath: folder,
                       provider: "claude-cli", providerLabel: "Claude Code", machineName: mac, machineId: mac,
                       matchKeys: ["claude-cli:\(id)", "cli_\(id)"], ripulSession: nil)
    }

    private static let seen: String = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }()

    private func mac(_ id: String, local: Bool = false, online: Bool = true, meta: [String: String] = [:],
                     shared: Bool? = nil) -> RemoteMachine {
        var meta = meta
        if local { meta["isLocal"] = "true" }
        return RemoteMachine(machineId: id, displayName: id, userId: "owner", roomId: "room-\(id)",
                             registeredAt: "2026-11-01T00:00:00.000Z",
                             lastSeenAt: online ? Self.seen : "2026-11-01T00:00:00.000Z",
                             meta: meta, shared: shared)
    }

    func testItStartsWhereMostOfTheProjectsChatsWork() {
        let sessions = [
            chat("a", on: "studio", in: "/Users/p/Documents/ripul"),
            chat("b", on: "studio", in: "/Users/p/Documents/ripul"),
            chat("c", on: "studio", in: "/Users/p/Documents/ripul/.claude/worktrees/x"),
            chat("d", on: "mini", in: "/Users/p/Documents/wac"),
            // Not in the project: never counted.
            chat("e", on: "mini", in: "/Users/p/elsewhere"),
            chat("f", on: "mini", in: "/Users/p/elsewhere"),
            chat("g", on: "mini", in: "/Users/p/elsewhere"),
        ]
        let place = ProjectCoordinator.place(chatIds: ["cli_a", "cli_b", "c", "cli_d", "cli_gone"], sessions: sessions,
                                             macs: [mac("mini"), mac("studio")])
        XCTAssertEqual(place, .init(machineId: "studio", folder: "/Users/p/Documents/ripul"))
    }

    func testAMacThatCannotRunItIsPassedOverAndATieGoesToTheFirstByName() {
        let sessions = [chat("a", on: "macbook", in: "/m"), chat("b", on: "mini", in: "/n"), chat("c", on: "studio", in: "/s")]
        // The MacBook is not among the usable Macs (offline, say); the mini and the Studio tie.
        let place = ProjectCoordinator.place(chatIds: ["cli_a", "cli_b", "cli_c"], sessions: sessions,
                                             macs: [mac("studio"), mac("mini")])
        XCTAssertEqual(place, .init(machineId: "mini", folder: "/n"))
    }

    func testWithNoneOfItsChatsOnAUsableMacItStartsOnThisMacInItsOwnFolder() {
        let sessions = [chat("a", on: "macbook", in: "/m")]
        XCTAssertEqual(ProjectCoordinator.place(chatIds: ["cli_a"], sessions: sessions, macs: [mac("mini"), mac("studio", local: true)]),
                       .init(machineId: "studio", folder: nil))
        XCTAssertEqual(ProjectCoordinator.place(chatIds: [], sessions: [], macs: [mac("mini"), mac("studio")]),
                       .init(machineId: "mini", folder: nil), "no Mac this app runs on: the first")
        XCTAssertNil(ProjectCoordinator.place(chatIds: ["cli_a"], sessions: sessions, macs: []))
    }

    func testOnlyThePersonsOwnOnlineMacsThatRunChatsCount() {
        let cache = UserDefaultsSessionCache(suiteName: "io.ripul.tests.coordinator.\(UUID().uuidString)")
        cache.set(["switched-off"], forKey: "ripulDisabledMachineIds")
        let macs = ProjectCoordinator.macs([
            mac("studio"),
            mac("offline", online: false),
            mac("teammates", shared: true),
            mac("chrome", meta: ["hostKind": "browser"]),
            mac("switched-off"),
        ], cache: cache)
        XCTAssertEqual(macs.map(\.machineId), ["studio"])
    }

    func testItsFirstMessageSaysWhatACoordinatorDoes() {
        let prompt = ProjectCoordinator.prompt(for: "Wac 3.1")
        XCTAssertTrue(prompt.hasPrefix("You are the coordinator of the project “Wac 3.1”. Its briefing ends this message"))
        for words in ["the project tool's progress and chats", "spawn_agent", "the decision tool", "a card marked as a decision"] {
            XCTAssertTrue(prompt.contains(words), words)
        }
        XCTAssertFalse(prompt.contains("\\\n"), "the line joins are Swift's, not the message's")
        XCTAssertEqual(ProjectCoordinator.title(for: "Wac 3.1"), "Wac 3.1 coordinator")
    }

    func testTheCardAndPageReadTheCoordinatorTheServerSends() throws {
        let summary = try JSONDecoder().decode(ProjectSummary.self, from: Data("""
        {"id":"prj","name":"Wac 3.1","createdAt":1,"decisions":2,"chats":3,"coordinatorChatId":"cli_coord",
         "coordinatorTitle":"Wac 3.1 coordinator"}
        """.utf8))
        XCTAssertEqual(summary.coordinatorChatId, "cli_coord")
        XCTAssertEqual(summary.coordinatorTitle, "Wac 3.1 coordinator")
        let definition = try JSONDecoder().decode(ProjectDefinition.self, from: Data("""
        {"id":"prj","name":"Wac 3.1","rules":[],"createdAt":1,"updatedAt":2,"areas":[],"decisions":0,"questions":0,
         "chats":[{"chatId":"cli_coord","addedAt":1}],"coordinatorChatId":"cli_coord"}
        """.utf8))
        XCTAssertEqual(definition.coordinatorChatId, "cli_coord")
        XCTAssertNil(definition.coordinatorTitle)
        let older = try JSONDecoder().decode(ProjectSummary.self, from: Data("""
        {"id":"prj","name":"Wac 3.1","createdAt":1,"decisions":2,"chats":3}
        """.utf8))
        XCTAssertNil(older.coordinatorChatId, "a server before 25 November 2026 sends none")
    }
}
