import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

final class CmsBatchTests: XCTestCase {
    typealias Row = CmsApiOperationRunner.Row
    let spec = CmsRangeBatchSpec(parentFields: ["room", "equipment"], availability: "calendar",
                                 submit: "reserve", reconcile: "receipt")
    let nights: CmsListItems = [
        ["start": .string("22:00"), "end": .string("02:00"),
         "days": .array([.string("2099-11-29"), .string("2099-11-30")])],
        ["start": .string("08:00"), "end": .string("12:00"), "days": .array([.string("2099-12-02")])]
    ]

    func request(_ room: String, rows: CmsListItems, equipment: String = "screen",
                 month: String = "2099-11-01") throws -> CmsRangeRequest {
        try XCTUnwrap(CmsRangeRequest(spec, values: ["room": .string(room), "equipment": .string(equipment),
                 "price": .number(12)], month: XCTUnwrap(CmsDatePredicate.date(fromIso: month)), rows: rows))
    }

    private actor Studio {
        var attempts = [String: Int]()
        var checks = 0
        /// Sent, and never arrived.
        var lost = Set<String>()
        var pending: CheckedContinuation<Void, Never>?
        var signal: CheckedContinuation<Void, Never>?
        func waitForFirst() async {
            if pending == nil { await withCheckedContinuation { signal = $0 } }
        }
        func resume() { pending?.resume(); pending = nil }
        func handle(_ request: CmsApiOperationRunner.Request) async throws -> Row {
            if request.path == "/calendar" {
                let room = request.query["room"]
                if room == "old" {
                    signal?.resume()
                    await withCheckedContinuation { pending = $0 }
                }
                let day = room == "old" ? "2099-11-29" : "2099-11-30"
                return ["excluded": .array(room == "mixed" ? [] : [.string(day)])]
            }
            if request.path == "/receipt", let key = request.query["key"], lost.remove(key) != nil {
                return ["key": .string(key), "status": .string("refused")]
            }
            if request.path == "/receipt" {
                checks += 1
                let key = checks == 1 ? "different" : request.query["key"]!
                return ["key": .string(key), "status": .string("confirmed")]
            }
            let key = try XCTUnwrap(request.body?.string("key"))
            let day = try XCTUnwrap(request.body?.string("day"))
            attempts[day, default: 0] += 1
            if day == "2099-11-30" && attempts[day] == 1 { throw CmsApiOperationRunner.Failure.refused }
            if day == "2099-12-02" { throw URLError(.timedOut) }
            if day == "2099-12-05" && attempts[day] == 1 { lost.insert(key); throw URLError(.timedOut) }
            return ["status": .string("confirmed"), "key": .string(key)]
        }
    }

    private func library(_ studio: Studio) throws -> CmsApiOperationRunner {
        let json = """
        [
        {"schemaVersion":1,"slug":"calendar","kind":"read","allowedOrigins":["rooms"],
         "inputs":[{"name":"parents","type":"json"},{"name":"days","type":"json"},
                   {"name":"from","type":"string"},{"name":"to","type":"string"}],
         "steps":[{"id":"get","kind":"http","originId":"rooms","method":"GET","path":"/calendar",
           "query":{"room":{"ref":"$input.parents.room"},"start":{"ref":"$input.from"},"end":{"ref":"$input.to"}},
           "extract":{"excluded":{"paths":["excluded"]}}}],"output":{"ref":"$steps.get"}},
        {"schemaVersion":1,"slug":"reserve","kind":"write","allowedOrigins":["rooms"],
         "inputs":[{"name":"parents","type":"json"},{"name":"item","type":"json"},{"name":"key","type":"string"}],
         "conflictLock":{"scope":"booking","partition":{"ref":"$input.parents.room"},"exactKey":{"ref":"$input.key"}},
         "steps":[{"id":"post","kind":"http","originId":"rooms","method":"POST","path":"/reserve",
           "body":{"day":{"ref":"$input.item.days.0"},"key":{"ref":"$input.key"}},
           "extract":{"key":{"paths":["key"]},"status":{"paths":["status"]}}}],"output":{"ref":"$steps.post"}},
        {"schemaVersion":1,"slug":"receipt","kind":"read","allowedOrigins":["rooms"],
         "inputs":[{"name":"parents","type":"json"},{"name":"item","type":"json"},{"name":"key","type":"string"}],
         "steps":[{"id":"get","kind":"http","originId":"rooms","method":"GET","path":"/receipt",
           "query":{"key":{"ref":"$input.key"}},
           "extract":{"key":{"paths":["key"]},"status":{"paths":["status"]}}}],"output":{"ref":"$steps.get"}}
        ]
        """
        let plans = try JSONDecoder().decode([CmsJSON].self, from: Data(json.utf8))
        return try .init(functions: [], apiOperations: plans,
                         host: .init(origin: "rooms", send: { try await studio.handle($0) }))
    }

    func testKeyDoesNotDependOnSelectionOrderOrGroupSizeAndDoesIdentifyEqualPriceEquipment() throws {
        let request = try request("east", rows: nights)
        XCTAssertEqual(request.to, "2099-12-01")
        XCTAssertEqual(request.days.count, 3)
        let items = try request.children(nights)
        XCTAssertEqual(try request.children(nights.reversed()).map(\.key).sorted(), items.map(\.key).sorted())
        let other = try self.request("east", rows: nights, equipment: "board")
        XCTAssertNotEqual(try other.children(nights).first?.key, items.first?.key)
        var clash = nights
        clash[1]["days"] = .array([.string("2099-12-01")])
        clash[1]["start"] = .string("01:00")
        XCTAssertThrowsError(try self.request("east", rows: clash).children(clash))
    }

    @MainActor
    func testParentChangeDiscardsLateAvailabilityAndSubmitChecksAgain() async throws {
        let studio = Studio(), batch = CmsRangeBatch()
        let runner = try library(studio)
        let old = try request("old", rows: nights)
        let task = Task { await batch.load(old) { runner } }
        await studio.waitForFirst()
        let latest = try request("new", rows: nights, month: "2099-12-01")
        await batch.load(latest) { runner }
        await studio.resume()
        await task.value
        XCTAssertEqual(batch.exclusions, ["2099-11-30"])
        XCTAssertEqual(latest.to, "2100-01-01")
        await batch.load(try request("mixed", rows: nights)) { runner }
        XCTAssertTrue(batch.exclusions.isEmpty)
        let result = try await batch.submit(latest, rows: nights, runner: runner)
        XCTAssertEqual(result.unavailable, 1)
        let writes = await studio.attempts
        XCTAssertNil(writes["2099-11-30"])
    }

    @MainActor
    func testMixedRepliesRetryOnlyRefusalsAndRequireMatchingReceiptBeforeUnlock() async throws {
        let studio = Studio(), batch = CmsRangeBatch()
        let runner = try library(studio)
        let first = try await batch.submit(request("mixed", rows: nights), rows: nights, runner: runner)
        XCTAssertEqual(first.confirmed, 1)
        XCTAssertEqual(first.refused, 1)
        XCTAssertEqual(first.unresolved, 1)
        XCTAssertEqual(first.remaining.first?["days"], .array([.string("2099-11-30")]))
        let second = try await batch.submit(request("mixed", rows: first.remaining), rows: first.remaining, runner: runner)
        XCTAssertEqual(second.confirmed, 1)
        XCTAssertEqual(second.unresolved, 1)
        let reopened = CmsRangeBatch()
        let last = try await reopened.submit(request("mixed", rows: second.remaining), rows: second.remaining, runner: runner)
        XCTAssertTrue(last.remaining.isEmpty)
        let writes = await studio.attempts, reads = await studio.checks
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(writes, ["2099-11-29": 1, "2099-11-30": 2, "2099-12-02": 1])
    }

    /// One that never arrived is looked for, not sent again on that tap. It wasn't turned down, so nothing says it was.
    @MainActor
    func testWhatACheckDoesNotFindCanBeSentAgainOnTheNextTap() async throws {
        let studio = Studio(), batch = CmsRangeBatch(), runner = try library(studio)
        let rows: CmsListItems = [["start": .string("08:00"), "end": .string("12:00"), "days": .array([.string("2099-12-05")])]]
        func save() async throws -> CmsRangeBatch.Result { try await batch.submit(request("mixed", rows: rows), rows: rows, runner: runner) }
        let sent = try await save()
        XCTAssertEqual([sent.unresolved, sent.absent, sent.refused], [1, 0, 0])
        let looked = try await save()
        XCTAssertEqual([looked.unresolved, looked.absent, looked.refused], [0, 1, 0])
        XCTAssertEqual(looked.remaining, rows)
        var writes = await studio.attempts
        XCTAssertEqual(writes, ["2099-12-05": 1])
        let again = try await save()
        XCTAssertEqual(again.confirmed, 1)
        XCTAssertTrue(again.remaining.isEmpty)
        writes = await studio.attempts
        XCTAssertEqual(writes, ["2099-12-05": 2])
    }
}
