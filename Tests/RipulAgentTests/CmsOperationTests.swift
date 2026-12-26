import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

final class CmsOperationTests: XCTestCase {
    typealias Runner = CmsApiOperationRunner
    typealias Row = Runner.Row
    typealias Failure = Runner.Failure

    private func json(_ text: String) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8))
    }

    private actor Server {
        var requests = [Runner.Request]()
        private var pending: CheckedContinuation<Void, Never>?
        private var start: CheckedContinuation<Void, Never>?
        var paused = true

        func accept(_ request: Runner.Request) async -> Row {
            requests.append(request)
            if paused {
                paused = false
                start?.resume()
                start = nil
                await withCheckedContinuation { pending = $0 }
            }
            return ["ok": .bool(true), "amount": .number(Double(requests.count))]
        }
        func started() async {
            if pending != nil { return }
            await withCheckedContinuation { start = $0 }
        }
        func resume() { pending?.resume(); pending = nil }
        func resumeAtOnce() { paused = false }
        func count() -> Int { requests.count }
    }

    private let read = """
    {"schemaVersion":1,"slug":"read","kind":"read","inputs":[{"name":"id","type":"integer","required":true}],
     "allowedOrigins":["test"],"cache":{"scope":"amounts","key":{"ref":"$input.id"},"ttlSeconds":60},
     "steps":[{"id":"fetch","kind":"http","method":"GET","originId":"test","path":"/records/{id}",
       "pathParams":{"id":{"ref":"$input.id"}},"successPath":"ok","extract":{"amount":{"paths":["amount"],"type":"integer"}}}],
     "output":{"ref":"$steps.fetch.amount"}}
    """
    private let write = """
    {"schemaVersion":1,"slug":"write","kind":"write","inputs":[{"name":"id","type":"integer","required":true}],
     "allowedOrigins":["test"],"conflictLock":{"scope":"edit","partition":"records","exactKey":{"ref":"$input.id"}},
     "steps":[{"id":"change","kind":"http","method":"PUT","originId":"test","path":"/records",
               "body":{"id":{"ref":"$input.id"}},"successPath":"ok"},
              {"id":"evict","kind":"invalidate","scopes":[{"cache":"amounts","key":{"ref":"$input.id"}}],
               "queries":["totals","list"]}],"output":true}
    """

    func testScopedCacheDeduplicationExpiryBypassAndInvalidation() async throws {
        let server = Server()
        var now = Date()
        var invalidations = [[String]]()
        let runner = try Runner(functions: [], apiOperations: [json(read), json(write)],
            host: .init(origin: "test", clock: { now }, send: { await server.accept($0) }),
            invalidate: { invalidations.append($0) })
        let one: Row = ["id": .number(1)], two: Row = ["id": .string("2")]
        async let a = runner.run("read", inputs: one, writing: false)
        async let b = runner.run("read", inputs: one, writing: false)
        await server.started()
        await server.resume()
        let results = try await [a, b]
        XCTAssertEqual(results, [.number(1),.number(1)])
        _ = try await runner.run("read", inputs: two, writing: false)
        _ = try await runner.run("write", inputs: one, writing: true)
        XCTAssertEqual(invalidations, [["list","totals"]])
        let cached = try await runner.run("read", inputs: two, writing: false)
        let refreshed = try await runner.run("read", inputs: one, writing: false)
        XCTAssertEqual(cached, .number(2))
        XCTAssertEqual(refreshed, .number(4))
        now.addTimeInterval(61)
        let expired = try await runner.run("read", inputs: one, writing: false)
        let fresh = try await runner.run("read", inputs: one, writing: false, bypassCache: true)
        XCTAssertEqual(expired, .number(5))
        XCTAssertEqual(fresh, .number(6))
    }

    /// A plan is told the time on the phone's own clock too, and what was read in another zone is asked for again.
    func testAfterAFlightItsAnswersAreInTheNewZone() async throws {
        let server = Server()
        await server.resumeAtOnce()
        var zone = TimeZone(identifier: "Europe/London")!
        let clock = Date(timeIntervalSince1970: 1_798_244_100) // 26 December 2026, 00:15 in UTC
        let runner = try Runner(functions: [], apiOperations: [json(read)],
                                host: .init(origin: "test", clock: { clock }, zone: { zone }, send: { await server.accept($0) }))
        let one: Row = ["id": .number(1)]
        let first = try await runner.run("read", inputs: one, writing: false), again = try await runner.run("read", inputs: one, writing: false)
        XCTAssertEqual([first, again], [.number(1), .number(1)])
        XCTAssertEqual(runner.context()["nowLocal"], .string("2026-12-26T00:15:00Z"))
        zone = TimeZone(identifier: "America/New_York")!
        let there = try await runner.run("read", inputs: one, writing: false), kept = try await runner.run("read", inputs: one, writing: false)
        XCTAssertEqual([there, kept], [.number(2), .number(2)])
        XCTAssertEqual(runner.context()["nowIso"], .string("2026-12-26T00:15:00Z"))
        XCTAssertEqual(runner.context()["nowLocal"], .string("2026-12-25T19:15:00-05:00"))
        XCTAssertEqual(runner.context()["timeZone"], .string("America/New_York"))
    }

    /// And which app it runs in, for a server that keeps the one somebody has. What the site says itself stands.
    func testAPlanKnowsTheAppItRunsIn() throws {
        func said(_ session: Row) throws -> [CmsJSON?] {
            let context = try Runner(functions: [], apiOperations: [json(read)], host: .init(origin: "test", session: session, send: { _ in throw URLError(.cancelled) })).context()
            return [context["appVersion"], context["appBuild"]]
        }
        let own = ["CFBundleShortVersionString", "CFBundleVersion"].map { (Bundle.main.object(forInfoDictionaryKey: $0) as? String).map(CmsJSON.string) }
        XCTAssertEqual(try said([:]), own)
        XCTAssertEqual(try said(["appVersion": .string("3.2"), "appBuild": .string("7")]), [.string("3.2"), .string("7")])
    }

    /// Somebody editing an entry when the site is published saves through the library they opened it with. What that
    /// changed is out of date in the one the pages read from by then, whether it is the next or the one after.
    func testWhatAnOlderLibraryChangesTheNewerOneAsksForAgain() async throws {
        let server = Server(), operations = [try json(read), try json(write)]
        func library() throws -> Runner {
            try Runner(functions: [], apiOperations: operations, host: .init(origin: "test", send: { await server.accept($0) }))
        }
        let older = try library(), newer = try library(), newest = try library()
        let one: Row = ["id": .number(1)], two: Row = ["id": .number(2)]
        async let opened = older.run("read", inputs: one, writing: false)
        await server.started()
        await server.resume()
        _ = try await opened
        await older.replaced(by: newer)
        await newer.replaced(by: newest)
        let before = try await newest.run("read", inputs: one, writing: false)
        let other = try await newest.run("read", inputs: two, writing: false)
        XCTAssertEqual([before, other], [.number(2), .number(3)])
        _ = try await older.run("write", inputs: one, writing: true)
        let after = try await newest.run("read", inputs: one, writing: false)
        let untouched = try await newest.run("read", inputs: two, writing: false)
        XCTAssertEqual(after, .number(5), "asked for again")
        XCTAssertEqual(untouched, .number(3), "still what it was")
    }

    func testWriteGuardAppliesDuringFlight() async throws {
        let server = Server()
        let runner = try Runner(functions: [], apiOperations: [json(write)],
                                host: .init(origin: "test", send: { await server.accept($0) }))
        let id: Row = ["id": .number(1)]
        async let first = runner.run("write", inputs: id, writing: true)
        await server.started()
        do { _ = try await runner.run("write", inputs: id, writing: true); XCTFail("Overlapping write") }
        catch { XCTAssertEqual(error as? Failure, .blocked) }
        await server.resume()
        _ = try await first
        let count = await server.count()
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testUncertainWriteStaysBlockedAcrossPagesOnlyForSameHostAndSite() async throws {
        var sends = 0
        let transport: Runner.Send = { _ in
            sends += 1
            throw URLError(.networkConnectionLost)
        }
        let plan = try json(write)
        func page(_ host: Runner.Host, _ site: String) throws -> Runner {
            var config = CmsClientConfig(getToken: { nil })
            config.operationHost = host
            let page = CmsRuntime(cmsId: site, client: CmsClient(config: config))
            try page.bindOperations([plan], sessions: nil, functions: nil)
            return try XCTUnwrap(page.operationRunner)
        }
        let session = Runner.Host(origin: "test", send: transport)
        let other = Runner.Host(origin: "test", send: transport)
        for (host, site, expected) in [(session,"one",Failure.uncertain), (session,"one",.blocked),
                                       (session,"two",.uncertain), (other,"one",.uncertain)] {
            let runner = try page(host, site)
            do { _ = try await runner.run("write", inputs: ["id": .number(7)], writing: true); XCTFail() }
            catch { XCTAssertEqual(error as? Failure, expected) }
        }
        XCTAssertEqual(sends, 3)
    }

    /// Whoever asked first gets the newer answer: not their own late one, and not a failure. As an app
    /// starts, several of its pages can each insist on a fresh answer to one question.
    func testAReadOvertakenByANewerOneGetsItsAnswer() async throws {
        for bypass in [false, true] {
            let server = Server()
            let runner = try Runner(functions: [], apiOperations: [json(read)],
                                    host: .init(origin: "test", send: { await server.accept($0) }))
            let id: Row = ["id": .number(1)]
            let first = Task { try await runner.run("read", inputs: id, writing: false, bypassCache: bypass) }
            await server.started()
            let second = try await runner.run("read", inputs: id, writing: false, bypassCache: true)
            XCTAssertEqual(second, .number(2))
            await server.resume()
            let answer = try await first.value
            XCTAssertEqual(answer, .number(2), "the late one was 1")
            let cached = try await runner.run("read", inputs: id, writing: false)
            XCTAssertEqual(cached, .number(2), "a late reply cannot refill the cache")
        }
    }

    func testReadCannotNestWriteOrCycleAndPrivateInputsCannotEnterExpressions() throws {
        let call = """
        {"schemaVersion":1,"kind":"read","slug":"parent","allowedOrigins":["test"],"inputs":[],
         "steps":[{"id":"call","kind":"operation","operationSlug":"write","inputs":{"id":1}}],"output":true}
        """
        let host = Runner.Host(origin: "test") { _ in XCTFail("Invalid plan reached transport"); return [:] }
        for name in ["write", "parent", "absent"] {
            let parent = try json(call.replacingOccurrences(of: "write", with: name))
            XCTAssertThrowsError(try Runner(functions: [], apiOperations: [parent, json(write)], host: host))
        }
        let leaked = try json(read.replacingOccurrences(of: "\"required\":true", with: "\"private\":true"))
        XCTAssertThrowsError(try Runner(functions: [], apiOperations: [leaked], host: host))
        let writeInRead = try json(read.replacingOccurrences(of: "\"GET\"", with: "\"POST\""))
        XCTAssertThrowsError(try Runner(functions: [], apiOperations: [writeInRead], host: host))
    }

    func testTypedPathsAndRedactionBeforeProjection() async throws {
        let op = try json("""
        {"schemaVersion":1,"kind":"read","slug":"lookup","allowedOrigins":["test"],
         "inputs":[{"name":"code","type":"string","required":true},{"name":"active","type":"boolean","defaultValue":true}],
         "steps":[{"id":"get","kind":"http","originId":"test","path":"/items/{code}","method":"GET",
         "pathParams":{"code":{"ref":"$input.code"}},"query":{"active":{"ref":"$input.active"}},
         "extractRoot":"result","extract":{"list":{"paths":["missing","rows"],"type":"array"}},
         "redactPaths":["result.rows.*.hidden"],"assert":[{"field":"list","op":"array"}]}],
         "output":{"ref":"$steps.get.list"}}
        """)
        var sends = 0
        let runner = try Runner(functions: [], apiOperations: [op], host: .init(origin: "test") { request in
            sends += 1
            XCTAssertEqual(request.path, "/items/A%20B")
            XCTAssertEqual(request.query["active"], "true")
            return ["result": .object(["rows": .array([.object(["hidden": .string("local"), "id": .number(1)])])])]
        })
        for invalid in [CmsJSON.string("../"), .string("%2f"), .string(".."), .bool(true), .null] {
            do { _ = try await runner.run("lookup", inputs: ["code": invalid], writing: false); XCTFail() }
            catch { XCTAssertEqual(error as? Failure, .invalidInput) }
        }
        let output = try await runner.run("lookup", inputs: ["code": .string("A B")], writing: false)
        XCTAssertEqual(output, .array([.object(["id": .number(1)])]))
        XCTAssertEqual(sends, 1)
        XCTAssertTrue(CmsOperationValues.equal(.string("2026-07-10T13:00:00+01:00"),
                                                .string("2026-07-10T12:00:00.000Z"), "instant"))
    }

    func testResumeOnlyTheRefusedStepAndNeverReplayCreate() async throws {
        let op = try json("""
        {"schemaVersion":1,"slug":"create","kind":"write","allowedOrigins":["test"],
         "conflictLock":{"scope":"items","partition":"active","exactKey":12},
         "inputs":[{"name":"note","type":"string","private":true}],
         "resume":{"mismatchMessage":"Use the same draft."},"steps":[
         {"id":"create","kind":"http","method":"POST","path":"/items","originId":"test","body":{},
          "localFields":[{"input":"note","targetPath":"item.note","omitWhenEmpty":false}],
          "extract":{"id":{"paths":["id"],"type":"positiveInt"}}},
         {"id":"finish","kind":"http","method":"PUT","originId":"test","path":"/items/{id}",
          "pathParams":{"id":{"ref":"$steps.create.id"}},"body":{},"successPath":"ok","onRefused":"checkpoint"}],
         "output":{"ref":"$steps.create.id"}}
        """)
        var methods = [String]()
        let edit = try json("""
        {"schemaVersion":1,"slug":"edit","kind":"write","allowedOrigins":["test"],
         "inputs":[{"name":"id","type":"integer","required":true}],
         "conflictLock":{"scope":"items","partition":"active","exactKey":{"ref":"$input.id"}},
         "steps":[{"id":"change","kind":"http","method":"PATCH","path":"/items/{id}","originId":"test",
          "pathParams":{"id":{"ref":"$input.id"}},"body":{}}],"output":true}
        """)
        let runner = try Runner(functions: [], apiOperations: [op,edit], host: .init(origin: "test") { request in
            methods.append(request.method)
            if request.method == "PATCH" { return [:] }
            if request.method == "POST" {
                XCTAssertEqual(request.body?.object("item")?["note"], .string(""))
                return ["id": .number(12)]
            }
            XCTAssertEqual(request.path, "/items/12")
            return ["ok": .bool(methods.filter { $0 == "PUT" }.count == 2)]
        })
        for (note, expected) in [("",Failure.checkpoint), ("changed",Failure.blocked)] {
            do { _ = try await runner.run("create", inputs: ["note":.string(note)], writing: true); XCTFail() }
            catch { XCTAssertEqual(error as? Failure, expected) }
        }
        do { _ = try await runner.run("edit", inputs: ["id":.number(12)], writing: true); XCTFail("Edited unfinished item") }
        catch { XCTAssertEqual(error as? Failure, .blocked) }
        _ = try await runner.run("edit", inputs: ["id":.number(13)], writing: true)
        let result = try await runner.run("create", inputs: ["note": .string("")], writing: true)
        XCTAssertEqual(result, .number(12))
        _ = try await runner.run("edit", inputs: ["id":.number(12)], writing: true)
        XCTAssertEqual(methods, ["POST","PUT","PATCH","PUT","PATCH"])
    }

    func testSkippedOrRejectedConfirmationRetainsWriteGuard() async throws {
        let op = try json("""
        {"schemaVersion":1,"slug":"change","kind":"write","allowedOrigins":["test"],
         "inputs":[{"name":"check","type":"boolean","required":true}],
         "steps":[{"id":"save","kind":"http","method":"PUT","path":"/items/1","originId":"test",
                   "body":{},"marksAcknowledged":true,"extract":{"rows":{"paths":["rows"],"type":"array"}}},
                  {"id":"verify","kind":"confirm","when":{"op":"eq","left":{"ref":"$input.check"},"right":true},
                   "collection":{"ref":"$steps.save.rows"},"unique":true,"match":[{"field":"id","equals":1}]}],
         "output":true}
        """)
        for check in [false, true] {
            var sends = 0
            var approvals = 0
            let host = Runner.Host(origin: "test", confirm: { _, _, _ in
                approvals += 1
                throw URLError(.cannotParseResponse)
            }) { _ in
                sends += 1
                return ["rows": .array([.object(["id": .number(1)])])]
            }
            let runner = try Runner(functions: [], apiOperations: [op], host: host)
            for expected in [Failure.unconfirmed, .blocked] {
                do { _ = try await runner.run("change", inputs: ["check": .bool(check)], writing: true); XCTFail() }
                catch { XCTAssertEqual(error as? Failure, expected) }
            }
            XCTAssertEqual(approvals, check ? 1 : 0)
            XCTAssertEqual(sends, 1)
        }
    }

    func testLargeProjectionInOrder() async throws {
        let fn = CmsFunctionDef(id: "map", slug: "map_page", name: "Page", inputs: [.init(name: "rows", type: "json")],
                                resultType: "string", code: "function compute(input){return JSON.stringify({rows:input.rows.map(x=>x.id)})}")
        let host = Runner.Host(origin: "test") { _ in XCTFail(); return [:] }
        let runner = try Runner(functions: [fn], apiOperations: [], host: host)
        let items: [CmsJSON] = (0..<160).map { .object(["id": .number(Double($0)), "text": .string(String(repeating:"x",count:1024))]) }
        let projected = try await runner.project(fn.slug, items: items, input: "rows", output: "rows", batchSize: 12)
        XCTAssertEqual(projected, (0..<160).map { .number(Double($0)) })
    }

    func testProjectionSortsAcrossBatchesAndDropsTemporaryKeys() throws {
        let fn = CmsFunctionDef(id: "m", slug: "map", name: "Map",
            inputs: [.init(name: "items", type: "json")], resultType: "string",
            code: "function compute(input){return JSON.stringify(input);}")
        let spec: Runner.Row = ["input": .string("items"), "size": .number(2),
            "outputs": .array([.string("rows")]), "sortKeys": .object(["rows": .string("position")])]
        let projection = try CmsOperationProjection(.object(spec), fn)
        let rows: [CmsJSON] = ["c","b","a","b"].enumerated().map { i, value in
            .object(["position": .string(value), "item": .number(Double(i))])
        }
        let result = try projection.run(["items": .array(rows)]) { .object(["rows": $0["items"]!]) }
        let expected = [2,1,3,0].map { CmsJSON.object(["item": .number(Double($0))]) }
        XCTAssertEqual(result.objectValue?["rows"], .array(expected))
        XCTAssertThrowsError(try projection.run(["items": .array(rows)]) { _ in .object(["rows": .array([.object([:])])]) })
        var malformed = spec
        malformed["sortKeys"] = .object(["unknown": .string("position")])
        XCTAssertThrowsError(try CmsOperationProjection(.object(malformed), fn))
    }

    func testLibraryBatchesNestedGroupsBeforeSandboxAndPreservesHeaders() async throws {
        let catalog = CmsFunctionDef(id: "cat", slug: "api_operations", name: "Registry",
            inputs: [.init(name: "origin", type: "string"), .init(name: "key", type: "string")],
            resultType: "string", code: """
            function compute(input) {
              if (input.key === "index") return JSON.stringify({schemaVersion:1,apiOperations:["list"],
                projections:{map_rows:{input:"groups",outputs:["headers","lines"],size:5,
                  header:["category.id"],presence:["category.other","other"],
                  children:[{path:"nested.rows",columns:["id","units"],required:true}]}}});
              return JSON.stringify({schemaVersion:1,slug:"list",kind:"read",inputs:[],allowedOrigins:[input.origin],
                steps:[{kind:"http",id:"fetch",originId:input.origin,method:"GET",path:"/items",
                  extract:{groups:{type:"array",paths:["groups"]}}},
                  {kind:"function",id:"page",functionSlug:"map_rows",inputs:{groups:{ref:"$steps.fetch.groups"}}}],
                output:{ref:"$steps.page"}});
            }
            """)
        let mapping = CmsFunctionDef(id: "map", slug: "map_rows", name: "Project",
            inputs: [.init(name: "groups", type: "json")], resultType: "string", code: """
            function compute(input) {
              if (JSON.stringify(input).includes("excluded") || input.groups.length > 5) throw Error();
              const out = {headers:[], lines:[]};
              for (const row of input.groups) {
                const id = row.parent["category.id"];
                if (row.item) out.lines.push([id,row.item.id,row.item.units]);
                else out.headers.push([id,row.present["category.other"],row.present.other]);
              }
              return JSON.stringify(out);
            }
            """)
        let large = CmsJSON.string(String(repeating: "excluded", count: 2000))
        let lines: [CmsJSON] = (0..<121).map { .object(["id":.number(Double($0)), "units":.number(9), "memo":large]) }
        var data: CmsJSON = .array(lines)
        let host = Runner.Host(origin: "example") { _ in
            ["groups": .array([.object(["category": .object(["id":.number(32), "other":large]),
                                        "nested":.object(["rows": data])]),
                               .object(["category":.object(["id":.number(45)]),"other":large,
                                        "nested":.object(["rows": .array([])])])])]
        }
        let library = try Runner(siteFunctions: [catalog, mapping], host: host)
        let result = try await library.run("list", inputs: [:], writing: false)
        XCTAssertEqual(result.objectValue?["headers"], .array([
            .array([.number(32), .bool(true), .bool(false)]),
            .array([.number(45), .bool(false), .bool(true)])
        ]))
        let expected: [CmsJSON] = (0..<121).map { .array([.number(32),.number(Double($0)),.number(9)]) }
        XCTAssertEqual(result.objectValue?["lines"], .array(expected))
        for invalid in [CmsJSON.object([:]), .null] {
            data = invalid
            do { _ = try await library.run("list", inputs: [:], writing: false); XCTFail("Invalid child collection") }
            catch { XCTAssertEqual(error as? Failure, .invalidReply) }
        }
        let preferred = try Runner(siteFunctions: [catalog, mapping], apiOperations: [json(read)], host: host)
        XCTAssertFalse(preferred.supports("list", writing: false))
        XCTAssertFalse(preferred.supports("read", writing: false), "A different origin is not available on this session")
        let matching = try Runner(siteFunctions: [catalog, mapping], apiOperations: [json(read)],
                                  host: .init(origin: "test") { _ in XCTFail("No request for availability"); return [:] })
        XCTAssertTrue(matching.supports("read", writing: false))
        XCTAssertFalse(matching.supports("list", writing: false))
        XCTAssertFalse(matching.supports("read", writing: true))
    }

    func testProjectedDatesUseTheSourceZoneAtEachInstant() throws {
        let function = CmsFunctionDef(id: "events", slug: "events", name: "Events",
            inputs: [.init(name: "items", type: "json")], resultType: "string", code: "")
        let rule = """
        {"input":"items","size":2,"outputs":["times"],"header":["id"],
         "children":[{"path":"events","columns":["at"],"dates":{"at":"America/New_York"}}]}
        """
        let spec = try CmsOperationProjection(json(rule), function)
        let input: Row = ["items": .array([.object(["id": .number(1), "events": .array([
            .object(["at": .string("2026-03-08T06:59:59.567Z")]),
            .object(["at": .string("2026-03-08T07:00:00Z")])
        ])])])]
        let data = try spec.run(input) { fields in
            let rows = try CmsOperationValues.objects(fields["items"])
            return .object(["times":.array(rows.compactMap { $0.object("item")?["at"] })])
        }
        XCTAssertEqual(data.objectValue?["times"], .array([.string("2026-03-08T01:59:59.567-05:00"),
                                                           .string("2026-03-08T03:00:00.000-04:00")]))
        // The zone the phone is in, whichever that is as it is read.
        let device = try CmsOperationProjection(json(rule.replacingOccurrences(of: "America/New_York", with: "device")), function)
        for (zone, times) in [("Europe/Madrid", ["2026-03-08T07:59:59.567+01:00", "2026-03-08T08:00:00.000+01:00"]),
                              ("Australia/Sydney", ["2026-03-08T17:59:59.567+11:00", "2026-03-08T18:00:00.000+11:00"])] {
            let answer = try device.run(input, device: TimeZone(identifier: zone)!) { fields in
                .object(["times": .array(try CmsOperationValues.objects(fields["items"]).compactMap { $0.object("item")?["at"] })])
            }
            XCTAssertEqual(answer.objectValue?["times"], .array(times.map(CmsJSON.string)), zone)
        }
        for invalid in ["not-a-zone", ""] {
            let replacement = rule.replacingOccurrences(of: "America/New_York", with: invalid)
            XCTAssertThrowsError(try CmsOperationProjection(json(replacement), function))
        }
    }

    func testReferenceLibraryValidation() throws {
        let host = Runner.Host(origin: "test") { _ in XCTFail(); return [:] }
        let root = try CmsRecordEditSessionTests.fixture("cmsApiComposition")
        let funcs = try JSONDecoder().decode([CmsFunctionDef].self, from: JSONEncoder().encode(root["functions"]))
        let plans = try CmsOperationValues.objects(root["apiOperations"]).map(CmsJSON.object)
        let library = try Runner(functions: funcs, apiOperations: plans, host: host)
        XCTAssertEqual(library.operations.count, 3)
    }
}

extension CmsOperationTests {
    private func index(_ name: String, _ source: String) -> CmsFunctionDef {
        .init(id: name, slug: name, name: name, inputs: [
            .init(name: "origin", type: "string"), .init(name: "key", type: "string")
        ], resultType: "string", code: "function compute(input) { return JSON.stringify(" + source + "); }")
    }

    func testImportedLibraryOpensFreshContextsAndOnlyProjectsPublicFields() async throws {
        let catalog = index("api_operations", "{schemaVersion:1,imports:['inventory']}")
        let inventory = index("inventory", """
            input.key === 'index' ? {
              schemaVersion:1, open:'open_store', apiOperations:['open_store','list'],
              environment:{region:'north'},
              projections:{project:{input:'items',outputs:['rows'],size:1,maxRows:2,
                scalars:['id','item','item.name','tags.0.code'], nonempty:['connection']}}
            } : input.key === 'open_store' ? {
              schemaVersion:1, slug:'open_store', kind:'read', inputs:[], allowedOrigins:[input.origin],
              steps:[{kind:'http',id:'get',method:'GET',originId:input.origin,path:'/inventory',
                      extract:{rows:{paths:['items'],type:'array'}}},
                     {kind:'function',id:'project',functionSlug:'project',inputs:{items:{ref:'$steps.get.rows'}}}],
              output:{session:{entries:{ref:'$steps.project.rows'}},metadata:{name:'Store'}}
            } : {
              schemaVersion:1, slug:'list', kind:'read', inputs:[], allowedOrigins:[input.origin],
              steps:[{kind:'function',id:'rows',functionSlug:'project',inputs:{items:{ref:'$session.entries'}}}],
              output:{ref:'$session.entries'}
            }
            """)
        let project = CmsFunctionDef(id: "project", slug: "project", name: "Map",
            inputs: [.init(name: "items", type: "json")], resultType: "string", code: """
            function compute(input) {
              if(input.items.length !== 1 || JSON.stringify(input).includes('private')) throw Error();
              return JSON.stringify({rows:input.items});
            }
            """)
        let template = try Runner(siteFunctions: [catalog, inventory, project], origin: "shop")
        XCTAssertEqual(template.environment.string("region"), "north")
        var calls = 0
        func host(_ id: Double, size: Int = 1, origin: String = "shop", session: Row = [:]) -> Runner.Host {
            .init(origin: origin, session: session) { request in
                XCTAssertEqual(request.path, "/inventory")
                XCTAssertEqual(request.method, "GET")
                calls += 1
                let secret = CmsJSON.string(String(repeating: "private", count: 11000))
                let line = CmsJSON.object(["id": .number(id), "item": .object(["name": .string("Paper"), "other": secret]),
                    "connection": secret, "tags": .array([.object(["code": .string("A"), "address": secret])])])
                return ["items": .array(Array(repeating: line, count: size))]
            }
        }
        do { _ = try await template.open(host: host(1, origin: "other")); XCTFail("Wrong origin") } catch {}
        XCTAssertEqual(calls, 0)
        let one = try await template.open(host: host(1, size: 2))
        let two = try await template.open(host: host(2))
        XCTAssertEqual(one.metadata.string("name"), "Store")
        let first = try await one.library.run("list", inputs: [:], writing: false)
        XCTAssertEqual(first, .array(Array(repeating: .object(["id": .number(1), "item.name": .string("Paper"),
                       "tags.0.code": .string("A"), "connection": .bool(true)]), count: 2)))
        await one.library.close()
        do { _ = try await one.library.run("list", inputs: [:], writing: false); XCTFail("Closed") } catch {}
        let second = try await two.library.run("list", inputs: [:], writing: false)
        XCTAssertEqual(second.arrayValue?.first?.objectValue?["id"], .number(2))
        XCTAssertEqual(calls, 2)
        do { _ = try await template.open(host: host(1, size: 3)); XCTFail("Too many rows") } catch {}
        do { _ = try await template.open(host: host(1, session: ["entries": .null])); XCTFail("Overrode host") } catch {}
        do { _ = try await two.library.open(host: host(1)); XCTFail("Rebound active copy") } catch {}
        XCTAssertEqual(calls, 4)
    }

    func testImportsCannotCycleMaskExplicitPlansOrOpenWithAWrite() throws {
        let root = index("api_operations", "{schemaVersion:1,imports:['extra']}")
        let nested = index("extra", "{schemaVersion:1,imports:['api_operations']}")
        let duplicate = index("api_operations", "{schemaVersion:1,imports:['extra','extra']}")
        let empty = index("extra", "{schemaVersion:1}")
        let write = index("extra", """
            input.key === 'index' ? {schemaVersion:1,open:'change',apiOperations:['change']} :
            {schemaVersion:1,kind:'write',slug:'change',inputs:[],allowedOrigins:[input.origin],
             steps:[{kind:'http',id:'send',originId:input.origin,method:'POST',path:'/products'}],output:true}
            """)
        let host = Runner.Host(origin:"shop") { _ in XCTFail("Unbound catalogue made a request"); return [:] }
        for definitions in [[root], [root, nested], [duplicate, empty], [root, write]] {
            XCTAssertThrowsError(try Runner(siteFunctions: definitions, host: host))
        }
        XCTAssertThrowsError(try Runner(siteFunctions: [root, write], apiOperations: [json(read)], origin: "test"))
    }
}

extension CmsOperationTests {
    func testExpandedRootHasIndependentLimitsAndKeepsLegacyCatalogPinned() throws {
        func root(_ version: Int, count: Int, imports: Int) -> CmsFunctionDef {
            let name = version == 2 ? "api_operations_v2" : "api_operations"
            return index(name, """
                input.key === 'index' ? {schemaVersion:\(version),
                  imports:Array.from({length:\(imports)},(_,i)=>'part_'+i),
                  apiOperations:Array.from({length:\(count)},(_,i)=>'read_'+i),
                  environment:{version:\(version)}} :
                  {slug:input.key,schemaVersion:1,allowedOrigins:[input.origin],kind:'read',inputs:[],
                   steps:[{kind:'http',method:'GET',id:'fetch',originId:input.origin,path:'/items'}],output:true}
                """)
        }
        let leaves = (0..<65).map { index("part_\($0)", "{schemaVersion:1}") }
        func load(_ roots: [CmsFunctionDef]) throws -> Runner {
            try Runner(siteFunctions: roots + leaves, host: .init(origin: "store") { _ in XCTFail(); return [:] })
        }
        let old = root(1, count: 64, imports: 8)
        let first = try load([old])
        let next = try load([old, root(2, count: 512, imports: 64)])
        XCTAssertEqual(first.operations.count, 64)
        XCTAssertFalse(first.supports("read_64", writing: false))
        XCTAssertEqual(first.environment.double("version"), 1)
        XCTAssertEqual(next.environment.double("version"), 2)
        XCTAssertEqual(next.operations.count, 512)
        XCTAssertTrue(next.supports("read_511", writing: false))
        XCTAssertThrowsError(try load([root(1, count: 65, imports: 0)]))
        XCTAssertThrowsError(try load([root(1, count: 0, imports: 9)]))
        XCTAssertThrowsError(try load([old, root(2, count: 513, imports: 0)]))
        XCTAssertThrowsError(try load([old, root(2, count: 0, imports: 65)]))
        XCTAssertThrowsError(try load([old, index("api_operations_v2", "{schemaVersion:1}")]))
        XCTAssertThrowsError(try load([old, index("api_operations_v2", "{schemaVersion:2,imports:['api_operations_v2']}")]))
    }

    func testLiteralSelectorsKeepSiblingOutOfFunctionAndCache() async throws {
        let catalog = index("api_operations_v2", """
        input.key === 'index' ? {schemaVersion:2,apiOperations:['list'],
          projections:{pick:{input:'items',size:1,outputs:['rows'],scalars:['metadata.invoice.line.id',
             {as:'exact',path:['metadata','invoice.line','id']},
             {as:'absent',path:['metadata','no.such.key']},
             {as:'code',path:['labels','0','item.code']}]}}} :
          {schemaVersion:1,slug:'list',kind:'read',inputs:[],allowedOrigins:[input.origin],
           cache:{scope:'catalogue',key:'one'},
           steps:[{kind:'http',method:'GET',id:'get',originId:input.origin,path:'/list',
               extract:{all:{paths:[['result.list']],type:'array'}}},
              {kind:'function',id:'pick',functionSlug:'pick',inputs:{items:{ref:['$steps','get','all']}}}],
           output:{ref:['$steps','pick','rows']}}
        """)
        let pick = CmsFunctionDef(id: "pick", slug: "pick", name: "Project", inputs: [.init(name: "items", type: "json")],
            resultType: "string", code: """
            function compute(input) {
              const row=input.items[0];
              if(Object.keys(row).length!==3 || row.metadata || row.absent || JSON.stringify(input).includes('hidden')) throw Error();
              return JSON.stringify({rows:input.items});
            }
            """)
        let record: Row = ["metadata": .object([
            "invoice.line": .object(["id": .number(7)]),
            "invoice": .object(["line": .object(["id": .number(42)])]),
            "sibling": .string(String(repeating: "hidden", count: 15000))
        ]), "labels": .array([.object(["item.code": .string("A")])])]
        var requests = 0
        let runner = try Runner(siteFunctions: [catalog, pick], host: .init(origin: "test") { _ in
            requests += 1
            return ["result.list": .array([.object(record)])]
        })
        for _ in 0..<2 {
            let rows = try await runner.run("list", inputs: [:], writing: false)
            XCTAssertEqual(rows, .array([.object(["exact":.number(7),"metadata.invoice.line.id":.number(42),"code":.string("A")])]))
        }
        XCTAssertEqual(requests, 1)
    }

    /// Some servers leave a list out of the answer when there is nothing in it. One the plan says may be missing is then empty; one it
    /// doesn't say that of still stops the plan.
    func testAListThatWasLeftOutIsEmptyWhereItMayBeMissing() async throws {
        let catalog = index("api_operations_v2", """
        input.key === 'index' ? {schemaVersion:2,apiOperations:['bills','needed'],
          projections:{lines:{input:'items',size:2,outputs:['rows'],scalars:['id']}}} :
          {schemaVersion:1,slug:input.key,kind:'read',inputs:[],allowedOrigins:[input.origin],
           steps:[{kind:'http',method:'GET',id:'get',originId:input.origin,path:'/bills',
               extract:{all:{paths:['bills'],type:'array',optional:input.key==='bills'}}},
              {kind:'function',id:'lines',functionSlug:'lines',inputs:{items:{ref:'$steps.get.all'}}}],
           output:{ref:'$steps.lines'}}
        """)
        let lines = CmsFunctionDef(id: "lines", slug: "lines", name: "Lines", inputs: [.init(name: "items", type: "json")], resultType: "string",
            code: "function compute(input){ if(!input.items.length) throw Error(); return JSON.stringify({rows:input.items}); }")
        var reply: Row = [:]
        let runner = try Runner(siteFunctions: [catalog, lines], host: .init(origin: "test") { _ in reply })
        let none = try await runner.run("bills", inputs: [:], writing: false)
        XCTAssertEqual(none, .object(["rows": .array([])]))
        do { _ = try await runner.run("needed", inputs: [:], writing: false); XCTFail("it was needed") } catch {}
        reply = ["bills": .array([.object(["id": .number(7)])])]
        let one = try await runner.run("bills", inputs: [:], writing: false)
        XCTAssertEqual(one, .object(["rows": .array([.object(["id": .number(7)])])]))
        reply = ["bills": .string("none")]
        do { _ = try await runner.run("bills", inputs: [:], writing: false); XCTFail("that is no list") } catch {}
    }

    func testNestedLiteralColumnsSelectOnlyTheRequestedValues() throws {
        let map = CmsFunctionDef(id: "map", slug: "map", name: "Map", inputs: [.init(name: "items", type: "json")],
                                 resultType: "string", code: "function compute(input){return '{}'}")
        let projection = try CmsOperationProjection(json("""
            {"input":"items","size":1,"outputs":["rows"],
             "header":[{"as":"owner","path":["owner.id"]}],
             "presence":[{"as":"flag","path":["details","has.value"]}],
             "children":[{"path":{"as":"lines","path":["detail.lines"]},"required":true,
                          "columns":[{"as":"selected","path":["metadata","invoice.line","id"]}]}]}
            """), map)
        let items = try json("""
            [{"owner.id":42,"details":{"has.value":"hidden"},
              "detail.lines":[{"metadata":{"invoice.line":{"id":7},"sibling":"hidden"}}]}]
            """)
        let result = try projection.run(["items":items]) { args in
            .object(["rows":try XCTUnwrap(args["items"])])
        }
        let expected = try json("""
            {"rows":[{"parent":{"owner":42},"present":{"flag":true}},
                     {"parent":{"owner":42},"collection":"lines","item":{"selected":7}}]}
            """)
        XCTAssertEqual(result, expected)
    }

    func testLiteralRefRedactionAndLocalAttachmentHaveIdenticalBoundaries() async throws {
        let plan = try json("""
        {"schemaVersion":1,"slug":"store","kind":"write","allowedOrigins":["test"],
         "inputs":[{"name":"note","type":"string","private":true},{"name":"doc","type":"json"}],
         "steps":[{"id":"send","kind":"http","method":"PUT","path":"/doc","originId":"test",
           "body":{"id":{"ref":["$input","doc","invoice.line","id"]}},
           "localFields":[{"input":"note","targetPath":["data","invoice.line","note"]}],
           "successPath":["response.ok"],"extractRoot":["result.set"],
           "redactPaths":[["result.set","items","*","private.data"],["result.set","tags","0","private.value"]],
           "extract":{"first":{"paths":[["items","0"]]},"tag":{"paths":[["tags","0"]]}},
           "assert":[{"op":"eq","field":["first","invoice.line","id"],"value":7}]}],
         "output":{"item":{"ref":["$steps","send","first"]},"label":{"ref":"$steps.send.tag"}}}
        """)
        let publicData = try json(#"{"invoice.line":{"id":7}}"#)
        let reply = try json("""
        {"response.ok":true,"result.set":{"items":[{"invoice.line":{"id":7},"private.data":"hidden"}],
                                         "tags":[{"private.value":8,"id":42}]}}
        """)
        let runner = try Runner(functions: [], apiOperations: [plan], host: .init(origin: "test") { request in
            XCTAssertEqual(request.body?.object("data")?.object("invoice.line")?.string("note"), "device")
            XCTAssertEqual(request.body?["id"], .number(7))
            return try XCTUnwrap(reply.objectValue)
        })
        let result = try await runner.run("store", inputs: ["note": .string("device"),"doc":publicData], writing:true)
        XCTAssertEqual(result, .object(["item":publicData,"label":.object(["id":.number(42)])]))
    }

    func testRejectMalformedSegmentsAndPrivateRefsBeforeTransport() throws {
        let plan = try XCTUnwrap(json(write).objectValue)
        let privateField = try json(#"{"name":"note","type":"string","private":true}"#)
        for expr in [#"["$input","note"]"#, #"["$input","id",""]"#, #"["$input","id",0]"#,
                     #"["input","id"]"#, #"["$input","id","*"]"#, #"[]"#] {
            var bad = plan
            bad["inputs"] = .array((plan["inputs"]?.arrayValue ?? []) + [privateField])
            bad["output"] = .object(["ref":try json(expr)])
            XCTAssertThrowsError(try Runner(functions: [], apiOperations: [.object(bad)], host: .init(origin:"test") { _ in
                XCTFail(); return [:]
            }))
        }
        let mapper = CmsFunctionDef(id:"map",slug:"map",name:"Map",inputs:[.init(name:"items",type:"json")],
                                    resultType:"string",code:"function compute(input){return '{}'}")
        let collision = try json("""
          {"input":"items","outputs":["rows"],"size":2,"scalars":["id",{"path":["item.id"],"as":"id"}]}
          """)
        XCTAssertThrowsError(try CmsOperationProjection(collision, mapper))
    }

    func testConfiguredFailureMessagesLeaveWriteLocksIntact() async throws {
        var change = try XCTUnwrap(json(write).objectValue)
        change["feedback"] = .object(["refused":.string("Correct the amount."),"checkpoint":.string("Resume setup."),
                                      "blocked":.string("Check the entry."),"uncertain":.string("Check the latest balance.")])
        var sent = 0
        let runner = try Runner(functions: [], apiOperations: [.object(change)], host: .init(origin:"test") { _ in
            sent += 1
            if sent == 1 { return ["ok":.bool(false),"message":.string("untrusted")] }
            throw URLError(.timedOut)
        })
        XCTAssertEqual(runner.feedback(for:"write",failure:.checkpoint), "Resume setup.")
        for (expected, message) in [(Failure.refused,"Correct the amount."),(.uncertain,"Check the latest balance."),
                                   (.blocked,"Check the entry.")] {
            do { _ = try await runner.run("write",inputs:["id":.number(1)],writing:true); XCTFail() }
            catch let failure as Failure {
                XCTAssertEqual(failure, expected)
                XCTAssertEqual(runner.feedback(for: "write", failure: failure), message)
            }
        }
        XCTAssertEqual(sent, 2)
        change["feedback"] = .object(["blocked": .object(["ref": .string("$input.id")])])
        XCTAssertThrowsError(try Runner(functions: [], apiOperations: [.object(change)], host: .init(origin: "test") { _ in
            XCTFail(); return [:]
        }))
    }
}
