import XCTest
@testable import RipulAgentCore

/// An explicit request (a link, Siri) for the chat a window's launch restore is already opening.
/// On the Test iPhone 12 (24 November 2026, obs_mwuaqhsl) `ripul://open-chat` came about 300 ms
/// into a cold launch's restore of the same chat: the request was dropped as a repeat, the restore
/// landed without sliding the chat in, and the list the request had shown stayed in front. With
/// `requestFollowsRestore` (on by default) the request makes its own selection after the restore's, with the tab
/// the restore prepared: no second open of the chat.
@MainActor
final class SessionRestoreRequestTests: XCTestCase {
    private static let switchKey = "ripul.sessions.requestFollowsRestoreOff"
    private var savedSwitch: Any?

    override func setUp() async throws {
        savedSwitch = UserDefaults.standard.object(forKey: Self.switchKey)
    }

    override func tearDown() async throws {
        if let savedSwitch { UserDefaults.standard.set(savedSwitch, forKey: Self.switchKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.switchKey) }
    }

    private final class Source: RipulSessionDataSource {
        var snapshot = RipulSessionSourceSnapshot(machines: [], sessionsByMachineID: [:])
        /// The first open waits here until released, as a restore still opening does.
        var released = false
        var opens: [String] = []
        func load() async throws -> RipulSessionSourceSnapshot { snapshot }
        func open(_ session: UnifiedSession, bridge: AgentBridge) async throws -> ChatSession {
            opens.append(session.metadataKey)
            if opens.count == 1 {
                while !released { try await Task.sleep(nanoseconds: 5_000_000) }
            }
            return ChatSession(id: session.metadataKey, sourceChatId: session.metadataKey,
                               displayName: session.title, createdAt: session.lastUsed)
        }
    }

    private func machine(_ id: String) throws -> RemoteMachine {
        let raw: [String: Any] = ["machineId": id, "displayName": "Mac", "userId": "", "roomId": "",
                                  "registeredAt": "", "lastSeenAt": "", "meta": ["hostKind": "native", "caps": "cli"]]
        return try JSONDecoder().decode(RemoteMachine.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private func row(_ id: String, machine: String) throws -> RemoteSessionInfo {
        let raw: [String: Any] = ["id": "direct:\(machine):\(id)", "sourceChatId": id, "displayName": id,
                                  "createdAt": 0, "isRunning": false, "machineId": machine, "hostChatId": id]
        return try JSONDecoder().decode(RemoteSessionInfo.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private func eventually(timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// A model listing `ids`, its source holding the first open.
    private func listed(_ ids: [String]) async throws -> (RipulSessionListModel, Source, [String: UnifiedSession]) {
        let source = Source(); let host = try machine("pin:a")
        source.snapshot = .init(machines: [host], sessionsByMachineID: [host.id: try ids.map { try row($0, machine: host.id) }])
        let cache = UserDefaultsSessionCache(suiteName: "io.ripul.tests.restore.\(UUID().uuidString)")
        let model = RipulSessionListModel(bridge: AgentBridge(), tokenProvider: { nil }, cache: cache, dataSource: source)
        await model.refresh()
        await eventually { model.unifiedSessions.count == ids.count }
        return (model, source, Dictionary(uniqueKeysWithValues: model.unifiedSessions.map { ($0.metadataKey, $0) }))
    }

    func testARequestSelectsTheChatAgainAfterItsRestore() async throws {
        UserDefaults.standard.removeObject(forKey: Self.switchKey)
        let (model, source, chats) = try await listed(["mac_one"])
        let chat = try XCTUnwrap(chats["mac_one"])
        var selections: [String] = []
        model.openSession(chat, restore: true, onSelect: { _ in selections.append("restore") }, onDismiss: {})
        await eventually { source.opens.count == 1 }
        let requested = expectation(description: "The request's own selection runs")
        model.openSession(chat, request: true, onSelect: { opened in
            XCTAssertEqual(opened.sourceChatId, "mac_one")
            selections.append("request"); requested.fulfill()
        }, onDismiss: { XCTFail("Nothing to dismiss") })
        source.released = true
        await fulfillment(of: [requested], timeout: 2)
        XCTAssertEqual(selections, ["restore", "request"], "The restore selects first, then the request, slides and all")
        XCTAssertEqual(source.opens, ["mac_one"], "The request uses the restore's tab: the chat is opened once")
        await eventually { model.openingUnifiedSessionId == nil }
        XCTAssertNil(model.openingUnifiedSessionId)
    }

    func testWithoutTheSwitchTheRequestIsDroppedAndTheRestoreLands() async throws {
        UserDefaults.standard.set(true, forKey: Self.switchKey)
        let (model, source, chats) = try await listed(["mac_one"])
        let chat = try XCTUnwrap(chats["mac_one"])
        let restored = expectation(description: "The restore selects")
        model.openSession(chat, restore: true, onSelect: { _ in restored.fulfill() }, onDismiss: {})
        await eventually { source.opens.count == 1 }
        let requested = expectation(description: "The request never selects")
        requested.isInverted = true
        model.openSession(chat, request: true, onSelect: { _ in requested.fulfill() }, onDismiss: {})
        source.released = true
        await fulfillment(of: [restored, requested], timeout: 0.5)
        XCTAssertEqual(source.opens, ["mac_one"])
    }

    func testARequestLeavesAnOpenThatIsNotARestore() async throws {
        UserDefaults.standard.removeObject(forKey: Self.switchKey)
        let (model, source, chats) = try await listed(["mac_one"])
        let chat = try XCTUnwrap(chats["mac_one"])
        let tapped = expectation(description: "The tap's open selects, sliding the chat in itself")
        model.openSession(chat, onSelect: { _ in tapped.fulfill() }, onDismiss: {})
        await eventually { source.opens.count == 1 }
        let requested = expectation(description: "The request is a repeat of the tap")
        requested.isInverted = true
        model.openSession(chat, request: true, onSelect: { _ in requested.fulfill() }, onDismiss: {})
        source.released = true
        await fulfillment(of: [tapped, requested], timeout: 0.5)
        XCTAssertEqual(source.opens, ["mac_one"])
    }

    func testARepeatedTapDuringARestoreIsStillARepeat() async throws {
        UserDefaults.standard.removeObject(forKey: Self.switchKey)
        let (model, source, chats) = try await listed(["mac_one"])
        let chat = try XCTUnwrap(chats["mac_one"])
        let restored = expectation(description: "The restore selects")
        model.openSession(chat, restore: true, onSelect: { _ in restored.fulfill() }, onDismiss: {})
        await eventually { source.opens.count == 1 }
        let repeated = expectation(description: "A plain repeat never selects")
        repeated.isInverted = true
        model.openSession(chat, onSelect: { _ in repeated.fulfill() }, onDismiss: {})
        source.released = true
        await fulfillment(of: [restored, repeated], timeout: 0.5)
        XCTAssertEqual(source.opens, ["mac_one"])
    }

    func testAnotherChatTappedDropsTheRequestWaitingOnARestore() async throws {
        UserDefaults.standard.removeObject(forKey: Self.switchKey)
        let (model, source, chats) = try await listed(["mac_one", "mac_two"])
        let one = try XCTUnwrap(chats["mac_one"]), two = try XCTUnwrap(chats["mac_two"])
        let restored = expectation(description: "The restore is replaced by the tap")
        restored.isInverted = true
        model.openSession(one, restore: true, onSelect: { _ in restored.fulfill() }, onDismiss: {})
        await eventually { source.opens.count == 1 }
        let requested = expectation(description: "The request waiting on the restore goes with it")
        requested.isInverted = true
        model.openSession(one, request: true, onSelect: { _ in requested.fulfill() }, onDismiss: {})
        let tapped = expectation(description: "The other chat opens")
        model.openSession(two, onSelect: { opened in
            XCTAssertEqual(opened.sourceChatId, "mac_two"); tapped.fulfill()
        }, onDismiss: {})
        await fulfillment(of: [tapped, restored, requested], timeout: 0.5)
        XCTAssertEqual(source.opens, ["mac_one", "mac_two"])
    }
}
