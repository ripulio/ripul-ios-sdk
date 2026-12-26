import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulThemeKit
@testable import RipulCmsEngine
import RipulTestSupport

/// A step that asks another CMS site, held to the web's rules by
/// `chrome-extension/packages/shared-types/src/cmsSiteStep.cases.json`.
final class CmsSiteStepTests: XCTestCase {
    private typealias Runner = CmsApiOperationRunner
    private typealias Row = Runner.Row

    private func table() throws -> Row {
        try JSONDecoder().decode(Row.self, from: Data(contentsOf: RepositoryFixtures.sharedTypes("cmsSiteStep.cases.json", from: #filePath)))
    }

    private func sites(_ table: Row) throws -> [String: CmsSiteAsk.Site] {
        try XCTUnwrap(table.object("sites")).mapValues(CmsSiteAsk.Site.init)
    }

    func testWhatIsAsked() throws {
        let table = try table(), sites = try sites(table), scope = try XCTUnwrap(table.object("scope"))
        let cases = try CmsOperationValues.objects(table["asks"])
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let name = item.string("name") ?? "?", step = try XCTUnwrap(item.object("step"))
            let ask = try? { () -> CmsSiteAsk in
                try CmsSiteAsk.validate(step, writing: item.bool("writing") == true)
                return try CmsSiteAsk(step, scope, sites: sites)
            }()
            guard let wanted = item.object("ask") else { XCTAssertNil(ask, name); continue }
            XCTAssertEqual(ask?.site, sites["staffing"], name)
            XCTAssertEqual(ask?.slug, wanted.string("slug"), name)
            XCTAssertEqual(ask?.writes, wanted.bool("writes"), name)
            XCTAssertEqual(ask?.params, wanted.object("params"), name)
        }
    }

    func testWhatThePlanIsGiven() throws {
        for item in try CmsOperationValues.objects(table()["replies"]) {
            let name = item.string("name") ?? "?"
            let step = CmsSiteAsk.reply(try XCTUnwrap(item.object("step")))
            let given = try? CmsOperationHTTP.project(step, [:], raw: XCTUnwrap(item.object("reply")))
            XCTAssertEqual(given, item["gives"] == .null ? nil : item["gives"], name)
        }
    }

    func testNoSiteThatCouldNotBeAskedSafely() throws {
        for site in try CmsOperationValues.objects(table()["badSites"]) { XCTAssertThrowsError(try CmsSiteAsk.Site(.object(site))) }
    }

    func testTheServicesAnswer() throws {
        func answer(_ status: Int, _ text: String) throws -> Row { try CmsSiteService.answer(status: status, Data(text.utf8)) }
        XCTAssertEqual(try answer(200, #"{"rows":[]}"#), ["rows": .array([])])
        for (status, text) in [(403, "{}"), (400, #"{"ok":false,"error":"a statement"}"#), (429, ""), (200, #"{"ok":false}"#), (200, #"{"error":"x"}"#)] {
            XCTAssertThrowsError(try answer(status, text)) { XCTAssertEqual($0 as? Runner.Failure, .refused, "\(status) \(text)") }
        }
        // Nobody can say whether these ran.
        for (status, text) in [(408, "{}"), (502, "<html>"), (200, "nothing readable")] {
            XCTAssertThrowsError(try answer(status, text)) { XCTAssertEqual($0 as? Runner.Failure, .invalidReply, "\(status) \(text)") }
        }
    }

    // MARK: In a plan

    private func library(_ step: Row, writing: Bool = false, listed: Bool = true, more: Row = [:],
                         ask: @escaping Runner.AskSite) throws -> Runner {
        var step = step
        step["id"] = .string("there")
        step["kind"] = .string("site")
        let plan: Row = ["schemaVersion": .number(1), "slug": .string("ask"), "kind": .string(writing ? "write" : "read"),
                         "allowedOrigins": .array([.string("museum")]), "inputs": .array([]), "steps": .array([.object(step)]),
                         "output": .object(["ref": .string("$steps.there")])]
        var index: Row = ["schemaVersion": .number(2), "apiOperations": .array([.string("ask")])]
        if listed { index["sites"] = try table()["sites"] }
        let text = try String(decoding: JSONEncoder().encode(["index": CmsJSON.object(index), "ask": .object(plan)]), as: UTF8.self)
        let root = CmsFunctionDef(id: "root", slug: "api_operations_v2", name: "Root",
                                  inputs: [.init(name: "origin", type: "string"), .init(name: "key", type: "string")],
                                  resultType: "string", code: "function compute(input) { return JSON.stringify((\(text))[input.key]); }")
        return try Runner(siteFunctions: [root], host: .init(origin: "museum", askSite: ask, send: { _ in
            XCTFail("The site's own backend was asked")
            return [:]
        }))
    }

    func testAPlanAsksItAndNothingElse() async throws {
        var asked = [CmsSiteAsk]()
        let runner = try library(["site": .string("staffing"), "query": .string("published_shifts"), "params": .object(["code": .string("TR-7")])]) {
            asked.append($0)
            return ["rows": .array([.object(["id": .number(5)])])]
        }
        let answer = try await runner.run("ask", inputs: [:], writing: false)
        XCTAssertEqual(answer, .object(["rows": .array([.object(["id": .number(5)])])]))
        XCTAssertEqual(asked.map(\.path), ["/v1/cms-definitions/cms_staffing/queries/published_shifts/run"])
        XCTAssertThrowsError(try library(["site": .string("staffing"), "query": .string("switches")], listed: false) { _ in [:] },
                             "a library that names a site it doesn't list never opens")
    }

    /// A no is a no, and can be tried again. No answer to a mutation isn't: it may have run.
    func testARefusalAndAnUnknownEndOfAMutation() async throws {
        let step: Row = ["site": .string("staffing"), "mutation": .string("answer_change")]
        for (thrown, expected) in [(Runner.Failure.refused, Runner.Failure.refused), (.invalidReply, .uncertain)] {
            let runner = try library(step, writing: true) { _ in throw thrown }
            do { _ = try await runner.run("ask", inputs: [:], writing: true); XCTFail("It ran") }
            catch { XCTAssertEqual(error as? Runner.Failure, expected) }
            XCTAssertEqual(runner.lastFailureTrace(for: "ask")?.target, "staffing answer_change")
        }
    }

    /// A widget reads with the app closed, from a pack: the sites its reads ask go with it, and no others.
    func testAWidgetsReadsTakeTheSitesTheyAsk() async throws {
        let app = try library(["site": .string("staffing"), "query": .string("switches")]) { _ in [:] }
        let pack = try XCTUnwrap(app.pack(["ask"]))
        XCTAssertEqual(pack.sites?.keys.sorted(), ["staffing"])
        let kept = try JSONDecoder().decode(CmsReadPack.self, from: JSONEncoder().encode(pack))
        XCTAssertEqual(kept, pack)
        XCTAssertEqual(try Runner(pack: kept) { _ in [:] }.sites, app.sites)
    }
}
