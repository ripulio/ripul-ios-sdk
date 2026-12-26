import XCTest
@testable import RipulAgentCore
import RipulThemeKit
@testable import RipulCmsEngine

/// Reads alike, one after another: as an app opens, its pages ask the same few questions. The server's twin, case for case, is
/// `chrome-extension/packages/api/src/cmsOperations/sharedReads.test.ts`.
final class CmsSharedReadsTests: XCTestCase {
    private typealias Runner = CmsApiOperationRunner

    /// A library that reads somebody's shifts by month and changes one, and the service it asks.
    private final class Cafe: @unchecked Sendable {
        var asked = [String](), at = Date(timeIntervalSince1970: 1_798_000_000), failure: Error?
        private var library: Runner!

        init(_ root: String) throws {
            func read(_ slug: String) -> String {
                """
                {"schemaVersion":1,"slug":"\(slug)","kind":"read","allowedOrigins":["cafe"],"inputs":[{"name":"month","type":"string","required":true}],
                 "steps":[{"kind":"http","id":"list","method":"GET","originId":"cafe","path":"/shifts.json","query":{"month":{"ref":"$input.month"}},
                           "extract":{"n":{"type":"number","paths":["n"]}}}],"output":{"n":{"ref":"$steps.list.n"}}}
                """
            }
            let plans = """
            {"index":{"schemaVersion":2,"apiOperations":["shifts","totals","change"]\(root)},"shifts":\(read("shifts")),"totals":\(read("totals")),
             "change":{"schemaVersion":1,"slug":"change","kind":"write","allowedOrigins":["cafe"],"inputs":[{"name":"on","type":"boolean","required":true}],
                       "resume":{"fresh":true},"steps":[{"kind":"http","id":"save","method":"PUT","originId":"cafe","path":"/shift.json","body":{},"extract":{},
                       "marksAcknowledged":true,"when":{"op":"eq","left":{"ref":"$input.on"},"right":true}}],"output":{"done":true}}}
            """
            let code = "function compute(input) { return JSON.stringify((\(plans))[input.key]) }"
            let function = CmsFunctionDef(id: "root", slug: "api_operations_v2", name: "Root", inputs: [.init(name: "origin", type: "string"), .init(name: "key", type: "string")],
                                          resultType: "string", code: code)
            library = try Runner(siteFunctions: [function], host: .init(origin: "cafe", clock: { [unowned self] in at }) { [unowned self] request in
                asked.append([request.method, request.path, request.query["month"]].compactMap { $0 }.joined(separator: " "))
                if let failure { throw failure }
                return ["n": .number(Double(asked.count))]
            })
        }

        func read(_ slug: String, _ month: String = "2026-12", bypass: Bool = false) async throws -> Double? {
            try await library.run(slug, inputs: ["month": .string(month)], writing: false, bypassCache: bypass).objectValue?.double("n")
        }

        func change(_ on: Bool) async throws { _ = try await library.run("change", inputs: ["on": .bool(on)], writing: true) }
    }

    func testTheyShareWhatTheFirstWasToldForAsLongAsTheLibrarySays() async throws {
        let cafe = try Cafe(#","shareReads":30"#)
        let first = try await cafe.read("shifts"), second = try await cafe.read("totals"), another = try await cafe.read("totals", "2027-01")
        XCTAssertEqual([first, second, another], [1, 1, 2])
        XCTAssertEqual(cafe.asked, ["GET /shifts.json 2026-12", "GET /shifts.json 2027-01"])
        cafe.at += 31
        let later = try await cafe.read("totals")
        XCTAssertEqual(later, 3)
    }

    func testTheyAskAgainOnceSomethingWasSentAndNotForASaveThatSentNothing() async throws {
        let cafe = try Cafe(#","shareReads":30"#)
        _ = try await cafe.read("shifts")
        try await cafe.change(false)
        let same = try await cafe.read("totals")
        try await cafe.change(true)
        let newer = try await cafe.read("totals")
        XCTAssertEqual([same, newer], [1, 3])
    }

    func testOneThatSkipsTheCacheAsksAndTheNextSharesIts() async throws {
        let cafe = try Cafe(#","shareReads":30"#)
        _ = try await cafe.read("shifts")
        let own = try await cafe.read("shifts", bypass: true), next = try await cafe.read("totals")
        XCTAssertEqual([own, next], [2, 2])
    }

    func testTheyShareBeingTurnedAwayAndNeverAReplyThatWasLost() async throws {
        let cafe = try Cafe(#","shareReads":30"#)
        func fails(_ slug: String, _ month: String) async -> Runner.Failure? {
            do { _ = try await cafe.read(slug, month); return nil } catch { return error as? Runner.Failure }
        }
        cafe.failure = Runner.Failure.refused
        for slug in ["shifts", "totals"] { let said = await fails(slug, "2026-12"); XCTAssertEqual(said, .refused) }
        XCTAssertEqual(cafe.asked.count, 1)
        cafe.failure = Runner.Failure.invalidReply
        for slug in ["shifts", "totals"] { let said = await fails(slug, "2027-01"); XCTAssertEqual(said, .invalidReply) }
        XCTAssertEqual(cafe.asked.count, 3)
    }

    func testEachAsksWhereTheLibrarySaysNothingAndAMinuteIsTheMost() async throws {
        let cafe = try Cafe("")
        let first = try await cafe.read("shifts"), second = try await cafe.read("totals")
        XCTAssertEqual([first, second], [1, 2])
        XCTAssertThrowsError(try Cafe(#","shareReads":61"#))
    }
}
