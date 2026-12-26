import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// The ledger's in-memory copies: a read is seen at once by every reader of the
/// same cache, lands in the cache afterwards, and a chat's names are stamped
/// with one write.
final class SessionReadLedgerMemoryTests: XCTestCase {
    private func cache() -> UserDefaultsSessionCache {
        UserDefaultsSessionCache(suiteName: "io.ripul.tests.ledgermemory.\(UUID().uuidString)")
    }

    private func waitForStored(_ cache: RipulSessionCache, key: String, file: StaticString = #filePath, line: UInt = #line) -> Data? {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if let data = cache.data(forKey: key) { return data }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("nothing stored under \(key)", file: file, line: line)
        return nil
    }

    func testStampsAreSeenAtOnceAndStoredAfter() throws {
        let store = cache()
        SessionReadLedger(cache: store).stampRead(chatIds: ["cli_abc", "chat_1_2"])
        let stamps = SessionReadLedger(cache: store).readStamps
        XCTAssertNotNil(stamps["abc"])
        XCTAssertNotNil(stamps["chat_1_2"])
        let data = try XCTUnwrap(waitForStored(store, key: "ripulSessionReadAt"))
        let stored = try JSONDecoder().decode([String: Date].self, from: data)
        XCTAssertEqual(Set(stored.keys), ["abc", "chat_1_2"])
    }

    func testClearingSeveralNamesLeavesTheOthersWaiting() throws {
        let store = cache()
        let ledger = SessionReadLedger(cache: store)
        ledger.setWaiting([
            AgentBridge.WaitingSession(chatId: "cli_abc", title: "A", at: Date()),
            AgentBridge.WaitingSession(chatId: "chat_9_9", title: "B", at: Date().addingTimeInterval(-5)),
        ])
        ledger.clearWaiting(chatIds: ["abc", "tab-x"])
        XCTAssertEqual(SessionReadLedger(cache: store).waiting.map(\.chatId), ["chat_9_9"])
        let data = try XCTUnwrap(waitForStored(store, key: "ripulWaitingSessions"))
        let deadline = Date().addingTimeInterval(2)
        var stored = try JSONDecoder().decode([AgentBridge.WaitingSession].self, from: data)
        while stored.count != 1, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            stored = try JSONDecoder().decode([AgentBridge.WaitingSession].self, from: store.data(forKey: "ripulWaitingSessions") ?? data)
        }
        XCTAssertEqual(stored.map(\.chatId), ["chat_9_9"])
    }

    func testANewCacheStartsFromWhatItStores() {
        let first = cache()
        SessionReadLedger(cache: first).stampRead(chatIds: ["only-in-first"])
        let second = cache()
        XCTAssertTrue(SessionReadLedger(cache: second).readStamps.isEmpty)
    }
}
