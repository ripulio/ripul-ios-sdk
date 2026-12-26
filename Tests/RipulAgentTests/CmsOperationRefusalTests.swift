import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulLiveStream

/// A host may say why the service turned a change away. The words reach the person, and the
/// change is a plain refusal everywhere else: nothing was written, so it may be tried again.
final class CmsOperationRefusalTests: XCTestCase {
    private typealias Runner = CmsApiOperationRunner
    private typealias Row = Runner.Row

    private func json(_ text: String) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8))
    }

    private func write(_ plan: String = "", _ step: String = "") -> String {
        """
        {"schemaVersion":1,"slug":"write","kind":"write","inputs":[{"name":"id","type":"integer","required":true}],
         "allowedOrigins":["test"]\(plan),"conflictLock":{"scope":"edit","partition":"records","exactKey":{"ref":"$input.id"}},
         "steps":[{"id":"change","kind":"http","method":"PUT","originId":"test","path":"/records",
                   "body":{"id":{"ref":"$input.id"}},"successPath":"ok"\(step)}],"output":true}
        """
    }

    func testTheWordsReachThePersonAndTheChangeMayBeTriedAgain() async throws {
        var refuse = true, sends = 0
        let runner = try Runner(functions: [], apiOperations: [json(write())], host: .init(origin: "test", send: { _ in
            sends += 1
            if refuse { throw Runner.Refusal("Hours must be between 0 and 744.") }
            return ["ok": .bool(true)]
        }))
        do { _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true); XCTFail("Accepted a refusal") }
        catch {
            XCTAssertEqual(error as? Runner.Refusal, Runner.Refusal("Hours must be between 0 and 744."))
            XCTAssertEqual(error.localizedDescription, "Hours must be between 0 and 744.")
            XCTAssertTrue(Runner.refused(error))
            XCTAssertEqual(runner.lastFailureTrace(for: "write")?.failureCode, "refused")
        }
        refuse = false
        let done = try await runner.run("write", inputs: ["id": .number(1)], writing: true)
        XCTAssertEqual(done, .bool(true))
        XCTAssertEqual(sends, 2)
    }

    func testARefusalWithWordsKeepsACheckpointAsAPlainOneDoes() async throws {
        let second = write(#","resume":{"mismatchMessage":"Use the same draft."}"#, #","onRefused":"checkpoint""#)
        for refusal in [Runner.Failure.refused as Error, Runner.Refusal("Not now.")] {
            let runner = try Runner(functions: [], apiOperations: [json(second)],
                                    host: .init(origin: "test", send: { _ in throw refusal }))
            do { _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true); XCTFail("Accepted a refusal") }
            catch { XCTAssertEqual(error as? Runner.Failure, .checkpoint) }
        }
    }

    /// One that looks again before each change has nothing to hold after a lost reply, and runs by itself with nobody there to
    /// open the app again.
    func testOneThatStartsAfreshLeavesNothingLockedAfterALostReply() async throws {
        for (plan, second) in [(#","resume":{"fresh":true}"#, "done"), ("", "blocked")] {
            var lost = true
            let runner = try Runner(functions: [], apiOperations: [json(write(plan))], host: .init(origin: "test", send: { _ in
                if lost { throw URLError(.timedOut) }
                return ["ok": .bool(true)]
            }))
            do { _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true); XCTFail("Nothing was lost") }
            catch { XCTAssertEqual(error as? Runner.Failure, .uncertain) }
            lost = false
            do {
                _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true)
                XCTAssertEqual(second, "done")
            } catch { XCTAssertEqual("\(error as? Runner.Failure ?? .refused)", second) }
        }
        XCTAssertThrowsError(try Runner(functions: [], apiOperations: [json(write(#","resume":{"fresh":true}"#, #","onRefused":"checkpoint""#))],
                                        host: .init(origin: "test", send: { _ in [:] })), "carrying on and starting afresh are two things")
    }

    /// Several things at once, by itself: one the service turns away doesn't stop the others, and a lost reply does.
    func testOneOfSeveralThatIsTurnedAwayDoesNotStopTheRest() async throws {
        func child(_ plan: String) -> String { write(plan).replacingOccurrences(of: #""slug":"write""#, with: #""slug":"one""#) }
        let steps = (1...3).map { #"{"id":"do\#($0)","kind":"operation","operationSlug":"one","inputs":{"id":\#($0)},"softFail":true}"# }
        let all = """
        {"schemaVersion":1,"slug":"all","kind":"write","inputs":[],"allowedOrigins":["test"],"resume":{"fresh":true},
         "steps":[\(steps.joined(separator: ","))],"output":{"first":{"ref":"$steps.do1"},"second":{"ref":"$steps.do2"},"third":{"ref":"$steps.do3"}}}
        """
        for (plan, error, stops) in [(#","resume":{"fresh":true}"#, Runner.Failure.refused as Error, false),
                                     (#","resume":{"fresh":true}"#, URLError(.timedOut), true), ("", Runner.Failure.refused, true)] {
            var sent = [Double]()
            let runner = try Runner(functions: [], apiOperations: [json(child(plan)), json(all)], host: .init(origin: "test", send: { request in
                let id = request.body?.double("id") ?? 0
                sent.append(id)
                if id == 2 { throw error }
                return ["ok": .bool(true)]
            }))
            do {
                let result = try await runner.run("all", inputs: [:], writing: true)
                XCTAssertEqual(result, .object(["first": .bool(true), "second": .object(["ok": .bool(false)]), "third": .bool(true)]))
                XCTAssertFalse(stops)
            } catch { XCTAssertTrue(stops) }
            XCTAssertEqual(sent, stops ? [1, 2] : [1, 2, 3])
        }
    }

    /// A save that tells somebody else of it once it is confirmed: whatever becomes of that, it was saved.
    func testASaveBesideAnotherNeverDecidesWhetherItWorked() async throws {
        let told = write(#","resume":{"fresh":true}"#).replacingOccurrences(of: #""slug":"write""#, with: #""slug":"tell""#)
            .replacingOccurrences(of: "/records", with: "/messages")
        func save(_ beside: String) -> String {
            """
            {"schemaVersion":1,"slug":"save","kind":"write","inputs":[{"name":"id","type":"integer","required":true}],"allowedOrigins":["test"],
             "steps":[{"id":"change","kind":"http","method":"PUT","originId":"test","path":"/records","body":{"id":{"ref":"$input.id"}},"successPath":"ok"},
              {"id":"again","kind":"http","method":"GET","originId":"test","path":"/records","extract":{"rows":{"type":"array","paths":["rows"]}}},
              {"id":"sure","kind":"confirm","collection":{"ref":"$steps.again.rows"},"match":[{"field":"id","equals":{"ref":"$input.id"}}]},
              {"id":"told","kind":"operation","operationSlug":"tell","inputs":{"id":{"ref":"$input.id"}}\(beside)}],
             "output":{"told":{"ref":"$steps.told"}}}
            """
        }
        let no = CmsJSON.object(["told": .object(["ok": .bool(false)])]), yes = CmsJSON.object(["told": .bool(true)])
        let cases: [(String, Error?, CmsJSON?)] = [
            (#","aside":true"#, nil, yes), (#","aside":true"#, Runner.Failure.refused, no), (#","aside":true"#, URLError(.timedOut), no),
            // Without the word a lost reply is the plan's own. Done, one that starts afresh leaves nothing in doubt, however it was called.
            (#","softFail":true"#, URLError(.timedOut), nil), (#","softFail":true"#, nil, yes), ("", nil, yes),
        ]
        for (beside, trouble, expected) in cases {
            let runner = try Runner(functions: [], apiOperations: [json(told), json(save(beside))], host: .init(origin: "test", send: { request in
                if request.path == "/messages", let trouble { throw trouble }
                return ["ok": .bool(true), "rows": .array([.object(["id": .number(7)])])]
            }))
            do {
                let result = try await runner.run("save", inputs: ["id": .number(7)], writing: true)
                XCTAssertEqual(result, expected)
                let second = try await runner.run("save", inputs: ["id": .number(7)], writing: true)
                XCTAssertEqual(second, expected, "and nothing stays locked")
            } catch { XCTAssertNil(expected, "\(beside) \(error)") }
        }
        // One that holds something after a lost reply can't be left to itself.
        let held = try Runner(functions: [], apiOperations: [json(told.replacingOccurrences(of: #","resume":{"fresh":true}"#, with: "")), json(save(#","aside":true"#))],
                              host: .init(origin: "test", send: { _ in ["ok": .bool(true), "rows": .array([.object(["id": .number(7)])])] }))
        do { _ = try await held.run("save", inputs: ["id": .number(7)], writing: true); XCTFail("It holds a lock") } catch {}
    }

    /// A plan's own words for why it goes no further (`stops`): they reach the person through whatever called it, nothing
    /// after them is sent, nothing stays locked, and no trace holds them.
    func testAPlanStopsInItsOwnWords() async throws {
        let words = "Couldn’t tell Harbour Museum your shift needs cover. Try again."
        let look = CmsFunctionDef(id: "look", slug: "look", name: "Look", inputs: [.init(name: "id", type: "number")], resultType: "string",
                                  code: "function compute({id}){return JSON.stringify(id===2?{why:\"\(words)\"}:{why:null,ok:true})}")
        func plan(_ slug: String, _ steps: String, _ more: String = "") -> String {
            #"{"schemaVersion":1,"slug":"\#(slug)","kind":"write","inputs":[{"name":"id","type":"integer","required":true}],"allowedOrigins":["test"]\#(more),"steps":[\#(steps)],"output":{"done":true}}"#
        }
        let ask = #"{"id":"look","kind":"function","functionSlug":"look","inputs":{"id":{"ref":"$input.id"}},"stops":"why"}"#
        func put(_ id: String) -> String { #"{"id":"\#(id)","kind":"http","method":"PUT","originId":"test","path":"/\#(id)","body":{},"successPath":"ok"}"# }
        let fresh = #","resume":{"fresh":true}"#
        // After something of its own was sent, only one that may simply be run again can say so.
        let child = plan("clear", put("first") + "," + ask, fresh)
        XCTAssertThrowsError(try Runner(functions: [look], apiOperations: [json(plan("clear", put("first") + "," + ask))], host: .init(origin: "test", send: { _ in [:] })))
        XCTAssertNoThrow(try Runner(functions: [look], apiOperations: [json(plan("clear", ask + "," + put("first")))], host: .init(origin: "test", send: { _ in [:] })))
        let save = plan("save", #"{"id":"clear","kind":"operation","operationSlug":"clear","inputs":{"id":{"ref":"$input.id"}}},"# + put("second"))
        var sent = [String]()
        let runner = try Runner(functions: [look], apiOperations: [json(child), json(save)], host: .init(origin: "test", send: { sent.append($0.path); return ["ok": .bool(true)] }))
        do { _ = try await runner.run("save", inputs: ["id": .number(2)], writing: true); XCTFail("It went on") }
        catch { XCTAssertEqual(error as? Runner.Refusal, Runner.Refusal(words)) }
        XCTAssertEqual(sent, ["/first"])
        for slug in ["save", "clear"] {
            let trace = try XCTUnwrap(runner.lastFailureTrace(for: slug))
            XCTAssertEqual(trace.failureCode, "refused")
            XCTAssertFalse(trace.safeDetail?.contains("Museum") == true)
        }
        _ = try await runner.run("save", inputs: ["id": .number(1)], writing: true)
        XCTAssertEqual(sent, ["/first", "/first", "/second"])
    }

    /// What is wrong with a file, or whose purchase it is, is in the answer that says no. A plan that reads `success`
    /// itself asks its host for that answer; one that names it as its `successPath` leaves the refusing to the host.
    func testAPlanThatReadsSuccessAsksForTheAnswerThatSaysNo() async throws {
        var asked: [Bool] = []
        func run(_ step: String) async throws -> CmsJSON {
            let plan = """
            {"schemaVersion":1,"slug":"look","kind":"write","inputs":[],"allowedOrigins":["test"],
             "steps":[{"id":"sent","kind":"http","method":"POST","originId":"test","path":"/files","body":{},"marksAcknowledged":true,\(step)}],
             "output":{"ref":"$steps.sent"}}
            """
            let runner = try Runner(functions: [], apiOperations: [json(plan)], host: .init(origin: "test", send: { request in
                asked.append(request.readsSuccess)
                return ["success": .bool(false), "notice": .string("Other headings"), "total": .number(0)]
            }))
            return try await runner.run("look", inputs: [:], writing: true)
        }
        let found = try await run(#""extract":{"saved":{"paths":["success"],"type":"boolean","optional":true},"why":{"paths":["notice"],"optional":true}}"#)
        XCTAssertEqual(found, .object(["saved": .bool(false), "why": .string("Other headings")]))
        _ = try await run(#""extract":{"total":{"paths":["total"]}}"#)
        do { _ = try await run(#""successPath":"success","extract":{"saved":{"paths":["success"]}}"#); XCTFail("Accepted a refusal") }
        catch { XCTAssertTrue(Runner.refused(error)) }
        XCTAssertEqual(asked, [true, false, false])
    }

    /// The connection ended it, and it looks at what is there first: a host may let it wait and send it again, as one that never left
    /// the phone. The words the trace has already are kept.
    func testAHostIsToldWhenASaveThatMayBeSentAgainLostItsConnection() async throws {
        struct Broken: Error {}
        let fresh = #","resume":{"fresh":true}"#
        let cases: [(String, Error, Bool)] = [(fresh, URLError(.timedOut), true), (fresh, URLError(.networkConnectionLost), true),
                                              (fresh, URLError(.notConnectedToInternet), true), (fresh, Broken(), false),
                                              (fresh, Runner.Failure.refused, false), ("", URLError(.timedOut), false)]
        for (plan, trouble, waits) in cases {
            var fails = true
            let child = write(plan).replacingOccurrences(of: #""slug":"write""#, with: #""slug":"one""#)
            let parent = #"{"schemaVersion":1,"slug":"all","kind":"write","inputs":[],"allowedOrigins":["test"],"resume":{"fresh":true},"steps":[{"id":"do","kind":"operation","operationSlug":"one","inputs":{"id":3}}],"output":true}"#
            let runner = try Runner(functions: [], apiOperations: [json(write(plan)), json(child), json(parent)], host: .init(origin: "test", send: { _ in
                if fails { throw trouble }
                return ["ok": .bool(true)]
            }))
            do { _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true); XCTFail("Nothing went wrong") } catch {}
            XCTAssertEqual(runner.lostToConnection("write"), waits, "\(plan) \(trouble)")
            let sent = !Runner.refused(trouble) && !CmsOfflineError.isPreSendNetworkError(trouble)
            XCTAssertEqual(runner.mayHaveChanged("write"), sent, "\(trouble)")
            XCTAssertEqual(runner.lastFailureTrace(for: "write")?.stepId, "change")
            do { _ = try await runner.run("all", inputs: [:], writing: true); XCTFail("Nothing went wrong") } catch {}
            XCTAssertEqual(runner.lostToConnection("all"), CmsOfflineError.isConnectionError(trouble), "through what it calls")
            XCTAssertEqual(runner.mayHaveChanged("all"), sent, "\(trouble)")
            fails = false
            guard waits else { continue }
            _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true)
            XCTAssertFalse(runner.lostToConnection("write"), "it is done")
        }
        XCTAssertFalse(CmsOfflineError.isConnectionError(URLError(.badServerResponse)))
        XCTAssertFalse(CmsOfflineError.isConnectionError(Broken()))
    }

    /// The same when what came back was lost as it was read again, after the save itself was answered.
    func testALostReadingBackIsTheConnectionsToo() async throws {
        let plan = """
        {"schemaVersion":1,"slug":"save","kind":"write","inputs":[],"allowedOrigins":["test"],"resume":{"fresh":true},
         "steps":[{"id":"change","kind":"http","method":"PUT","originId":"test","path":"/records","body":{},"successPath":"ok","marksAcknowledged":true},
          {"id":"again","kind":"http","method":"GET","originId":"test","path":"/records","extract":{"rows":{"type":"array","paths":["rows"]}}}],"output":true}
        """
        let runner = try Runner(functions: [], apiOperations: [json(plan)], host: .init(origin: "test", send: { request in
            if request.method == "GET" { throw URLError(.timedOut) }
            return ["ok": .bool(true)]
        }))
        do { _ = try await runner.run("save", inputs: [:], writing: true); XCTFail("Nothing was lost") }
        catch { XCTAssertEqual(error as? Runner.Failure, .unconfirmed) }
        XCTAssertTrue(runner.lostToConnection("save"))
    }

    /// What it sent may have got through, so what it was about to clear is read again, as after an answer. A refusal changed nothing.
    func testASaveWhoseAnswerIsLostClearsWhatItWasAboutTo() async throws {
        let read = """
        {"schemaVersion":1,"slug":"list","kind":"read","inputs":[{"name":"id","type":"integer","required":true}],"allowedOrigins":["test"],
         "cache":{"scope":"list","key":{"ref":"$input.id"},"ttlSeconds":300},
         "steps":[{"id":"rows","kind":"http","method":"GET","originId":"test","path":"/records","query":{"id":{"ref":"$input.id"}}}],"output":true}
        """
        // The second of what it clears is named by an answer that never came.
        let clear = #",{"id":"clear","kind":"invalidate","queries":["records"],"scopes":[{"cache":"list","key":{"ref":"$input.id"}},{"cache":"other","key":{"ref":"$steps.change.id"}}]}"#
        let save = write(#","resume":{"fresh":true}"#).replacingOccurrences(of: #""successPath":"ok"}"#,
                                                                           with: #""successPath":"ok","extract":{"id":{"paths":["id"]}}}"# + clear)
        for (trouble, asks, told) in [(URLError(.timedOut) as Error, 2, [["records"]]), (Runner.Failure.refused, 1, []), (URLError(.cannotFindHost), 1, [])] {
            var reads = 0, invalidated = [[String]]()
            let runner = try Runner(functions: [], apiOperations: [json(read), json(save)], host: .init(origin: "test", send: { request in
                guard request.method == "GET" else { throw trouble }
                reads += 1
                return ["ok": .bool(true)]
            }), invalidate: { invalidated.append($0) })
            _ = try await runner.run("list", inputs: ["id": .number(1)], writing: false)
            do { _ = try await runner.run("write", inputs: ["id": .number(1)], writing: true); XCTFail("Nothing went wrong") } catch {}
            _ = try await runner.run("list", inputs: ["id": .number(1)], writing: false)
            XCTAssertEqual(reads, asks, "\(trouble)")
            XCTAssertEqual(invalidated, told, "\(trouble)")
        }
    }

    /// Two saves in a row, and the service turns the second away. The first is there, so it isn't that nothing was done, nor that nobody
    /// knows. One that keeps its place says it is in doubt, as before.
    func testOneThatIsTurnedAwayPartOfTheWaySaysSo() async throws {
        for (plan, expected) in [(#","resume":{"fresh":true}"#, Runner.Failure.checkpoint), ("", .uncertain)] {
            let both = """
            {"schemaVersion":1,"slug":"both","kind":"write","inputs":[],"allowedOrigins":["test"]\(plan),"feedback":{"checkpoint":"Part of it was saved."},
             "steps":[{"id":"first","kind":"http","method":"PUT","originId":"test","path":"/first","body":{},"successPath":"ok"},
              {"id":"second","kind":"http","method":"PUT","originId":"test","path":"/second","body":{},"successPath":"ok"}],"output":true}
            """
            let runner = try Runner(functions: [], apiOperations: [json(both)], host: .init(origin: "test", send: { request in
                if request.path == "/second" { throw Runner.Refusal("Not that.") }
                return ["ok": .bool(true)]
            }))
            do { _ = try await runner.run("both", inputs: [:], writing: true); XCTFail("The second was turned away") }
            catch { XCTAssertEqual(error as? Runner.Failure, expected) }
            XCTAssertFalse(runner.lostToConnection("both"))
            XCTAssertTrue(runner.mayHaveChanged("both"))
            XCTAssertEqual(runner.feedback(for: "both", failure: .checkpoint), "Part of it was saved.")
        }
    }

    func testOnlyADefiniteAnswerIsARefusal() {
        XCTAssertTrue(Runner.refused(Runner.Failure.refused))
        for other in [Runner.Failure.uncertain, .unconfirmed, .blocked, .checkpoint] { XCTAssertFalse(Runner.refused(other)) }
        XCTAssertFalse(Runner.refused(URLError(.timedOut)))
    }
}
