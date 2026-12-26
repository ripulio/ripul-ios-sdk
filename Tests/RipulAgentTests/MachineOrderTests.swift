import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// The relay lists Macs by their last heartbeat, newest first, so their order
/// changes between polls. The model keeps its own order and tells views only of
/// a change they show: a reorder alone redrew Home, both session lists and the
/// agent screen every 30 s (11 November 2026).
@MainActor
final class MachineOrderTests: XCTestCase {
    private final class Source: RipulSessionDataSource {
        var snapshot = RipulSessionSourceSnapshot(machines: [], sessionsByMachineID: [:])
        func load() async throws -> RipulSessionSourceSnapshot { snapshot }
        func open(_ session: UnifiedSession, bridge: AgentBridge) async throws -> ChatSession {
            ChatSession(id: session.metadataKey, sourceChatId: session.metadataKey,
                        displayName: session.title, createdAt: session.lastUsed)
        }
    }

    private static let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func machine(_ id: String, name: String, seenSecondsAgo: TimeInterval) throws -> RemoteMachine {
        let seen = Self.stamp.string(from: Date().addingTimeInterval(-seenSecondsAgo))
        let raw: [String: Any] = ["machineId": id, "displayName": name, "userId": "user", "roomId": "room-\(id)",
                                  "registeredAt": "", "lastSeenAt": seen, "meta": ["hostKind": "native", "caps": "cli"]]
        return try JSONDecoder().decode(RemoteMachine.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private func cache() -> RipulSessionCache { UserDefaultsSessionCache(suiteName: "io.ripul.tests.machines.\(UUID().uuidString)") }

    func testOnlineMacsComeFirstThenByName() throws {
        let studio = try machine("m-studio", name: "Studio", seenSecondsAgo: 5)
        let mini = try machine("m-mini", name: "Mac mini", seenSecondsAgo: 20)
        let away = try machine("m-air", name: "Air", seenSecondsAgo: 3600)
        let expected = ["m-mini", "m-studio", "m-air"]
        XCTAssertEqual(RipulSessionListModel.stableOrder([studio, away, mini]).map(\.machineId), expected)
        XCTAssertEqual(RipulSessionListModel.stableOrder([away, mini, studio]).map(\.machineId), expected)
    }

    func testMacsWithTheSameNameAreOrderedById() throws {
        let one = try machine("m-2", name: "MacBook Pro", seenSecondsAgo: 5)
        let two = try machine("m-1", name: "MacBook Pro", seenSecondsAgo: 50)
        XCTAssertEqual(RipulSessionListModel.stableOrder([one, two]).map(\.machineId), ["m-1", "m-2"])
        XCTAssertEqual(RipulSessionListModel.stableOrder([two, one]).map(\.machineId), ["m-1", "m-2"])
    }

    func testAHeartbeatThatOnlyReordersTheMacsPublishesNothing() async throws {
        let source = Source()
        source.snapshot = .init(machines: [try machine("m-book", name: "MacBook", seenSecondsAgo: 5),
                                           try machine("m-studio", name: "Studio", seenSecondsAgo: 30)],
                                sessionsByMachineID: [:])
        let model = RipulSessionListModel(bridge: AgentBridge(), tokenProvider: { nil }, cache: cache(), dataSource: source)
        await model.refresh()
        XCTAssertEqual(model.machines.map(\.machineId), ["m-book", "m-studio"])
        let revision = model.machinesRevisionUnobserved

        // The next poll: the Studio sent the newest heartbeat, so the relay lists it first.
        source.snapshot = .init(machines: [try machine("m-studio", name: "Studio", seenSecondsAgo: 1),
                                           try machine("m-book", name: "MacBook", seenSecondsAgo: 25)],
                                sessionsByMachineID: [:])
        await model.refresh()
        XCTAssertEqual(model.machinesRevisionUnobserved, revision, "A reorder alone must not redraw the screens reading the Macs")
        XCTAssertEqual(model.machines.map(\.machineId), ["m-book", "m-studio"])

        // A change a view shows still publishes.
        source.snapshot = .init(machines: [try machine("m-studio", name: "Studio", seenSecondsAgo: 1),
                                           try machine("m-book", name: "MacBook Air", seenSecondsAgo: 2)],
                                sessionsByMachineID: [:])
        await model.refresh()
        XCTAssertNotEqual(model.machinesRevisionUnobserved, revision)
    }
}
