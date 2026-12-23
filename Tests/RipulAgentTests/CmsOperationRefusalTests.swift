import XCTest
@testable import RipulAgent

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

    func testOnlyADefiniteAnswerIsARefusal() {
        XCTAssertTrue(Runner.refused(Runner.Failure.refused))
        for other in [Runner.Failure.uncertain, .unconfirmed, .blocked, .checkpoint] { XCTAssertFalse(Runner.refused(other)) }
        XCTAssertFalse(Runner.refused(URLError(.timedOut)))
    }
}
