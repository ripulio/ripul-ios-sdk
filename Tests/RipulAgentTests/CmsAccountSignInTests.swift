import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

/// Signing in with a site's own accounts, against replies in the shapes the worker's route gives
/// (chrome-extension/packages/api/src/siteKeys/siteBackendSignIn.ts).
@MainActor
final class CmsAccountSignInTests: XCTestCase {
    private actor Store: CmsAccountSessionStore {
        var kept: [String: [CmsAccountSession]] = [:]
        func load(_ name: String) -> [CmsAccountSession] { kept[name] ?? [] }
        func save(_ sessions: [CmsAccountSession], _ name: String) { kept[name] = sessions }
    }

    /// As the Keychain is with nobody known to keep anything for.
    private struct Nowhere: CmsAccountSessionStore {
        func load(_ name: String) async -> [CmsAccountSession] { [] }
        func save(_ sessions: [CmsAccountSession], _ name: String) async {}
    }

    private final class Server: @unchecked Sendable {
        var replies: [(Int, String)]
        private(set) var asked: [URLRequest] = []
        init(_ replies: [(Int, String)]) { self.replies = replies }
        func send(_ request: URLRequest) throws -> (Data, URLResponse) {
            asked.append(request)
            guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
            let (status, body) = replies.removeFirst()
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        func body(_ index: Int) -> NSDictionary? { asked[index].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } }
    }

    private let phone = CmsAccountSignInForm(title: "Sign in", submitLabel: "Send code", fields: [.init(name: "phone", label: "Mobile number", type: "tel")])
    private let store = Store()

    private func signIn(_ server: Server) -> CmsAccountSignIn {
        CmsAccountSignIn(form: phone, siteKey: "pk_test", site: URL(string: "https://people.example"), baseUrl: "https://server.test", store: store, editor: { "editor" }) { try server.send($0) }
    }

    private func prompt(_ flow: String, error: String? = nil) -> String {
        """
        {\(error.map { "\"error\":\"\($0)\"," } ?? "")"flow":"\(flow)","prompt":{"message":"Enter the 6-digit code we sent.","field":{"name":"code","label":"Code","pattern":"^[0-9]{6}$"},"resendAfterSeconds":30}}
        """
    }
    private let done = #"{"done":true,"token":"rss_1","expiresAt":"2099-01-01T00:00:00.000Z","sub":"made-up:7"}"#

    func testANumberThenItsCodeSignsIn() async throws {
        let server = Server([(200, prompt("flow-1")), (200, done)]), signIn = signIn(server)
        await signIn.start(["phone": " 07700 900000 "])
        guard case .prompt(let asked) = signIn.challenge else { return XCTFail("the code is asked for") }
        XCTAssertTrue(asked.field.isDigits)
        XCTAssertNotNil(signIn.resendAt, "another code has to wait")
        await signIn.answer("123456")
        XCTAssertEqual(signIn.session?.sub, "made-up:7")
        XCTAssertNil(signIn.challenge)
        let token = await signIn.token(), kept = await store.load("pk_test")
        XCTAssertEqual(token, "rss_1")
        XCTAssertEqual(kept.first, signIn.session, "kept for next time")
        XCTAssertEqual(server.body(0), ["siteKey": "pk_test", "fields": ["phone": "07700 900000"]])
        XCTAssertEqual(server.body(1), ["siteKey": "pk_test", "flow": "flow-1", "answer": "123456"])
        XCTAssertEqual(server.asked[0].url?.absoluteString, "https://server.test/v1/portal/site-sign-in")
        XCTAssertEqual(server.asked.map { $0.value(forHTTPHeaderField: "Origin") }, ["https://people.example", "https://people.example"], "the server refuses a sign-in from anywhere but the site")
    }

    func testTheSitesOwnPageSendsBackASession() async throws {
        let server = Server([(200, done), (200, "{}")]), signIn = signIn(server)
        let visit = try XCTUnwrap(signIn.visit(from: "ripul"))
        let asked = try XCTUnwrap(URLComponents(url: visit.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual([asked.scheme, asked.host, asked.path], ["https", "people.example", "/"])
        XCTAssertEqual(asked.queryItems?.first { $0.name == "redirect" }?.value, "ripul://site-sign-in")
        XCTAssertEqual(asked.queryItems?.first { $0.name == "app-sign-in" }?.value, CmsPKCE.challenge(for: visit.verifier), "the page is told the challenge, and never the verifier")
        XCTAssertFalse(visit.url.absoluteString.contains(visit.verifier))

        await signIn.finish(visit, with: URL(string: "ripul://site-sign-in?code=rsc_1")!)
        XCTAssertEqual(signIn.session?.token, "rss_1")
        let kept = await store.load("pk_test")
        XCTAssertEqual(kept.first, signIn.session)
        XCTAssertEqual(server.asked[0].url?.absoluteString, "https://server.test/v1/portal/site-sign-in/app/exchange")
        XCTAssertEqual(server.asked[0].value(forHTTPHeaderField: "Authorization"), "Bearer editor", "asked for by somebody who may work on sites")
        XCTAssertEqual(server.asked[0].value(forHTTPHeaderField: "Origin"), "https://people.example")
        XCTAssertEqual(server.body(0), ["siteKey": "pk_test", "redirect": "ripul://site-sign-in", "code": "rsc_1", "verifier": visit.verifier])
        XCTAssertNotEqual(signIn.visit(from: "ripul"), visit, "each visit has a verifier of its own")
    }

    func testTheLastSessionEndsOnceTheNextIsHere() async throws {
        let before = CmsAccountSession(token: "rss_0", expiresAt: "2099-01-01T00:00:00.000Z", sub: "made-up:1")
        await store.save([before], "pk_test")
        let server = Server([(400, #"{"error":"No."}"#), (200, done), (200, "{}")]), signIn = signIn(server)
        await signIn.restore()
        let visit = try XCTUnwrap(signIn.visit(from: "ripul")), back = URL(string: "ripul://site-sign-in?code=rsc_1")!
        await signIn.finish(visit, with: back)
        XCTAssertEqual(signIn.session, before, "one that fails signs nobody out")
        await signIn.finish(visit, with: back)
        XCTAssertEqual(signIn.session?.token, "rss_1")
        XCTAssertEqual(server.asked.map(\.httpMethod), ["POST", "POST", "DELETE"], "it waits only a minute, so it is fetched first")
        XCTAssertEqual(server.asked.last?.value(forHTTPHeaderField: "Authorization"), "Bearer rss_0")
        XCTAssertFalse(signIn.isBusy)
    }

    func testAnythingElseThePageSendsBackIsNoSignIn() async throws {
        let server = Server([(400, #"{"error":"That sign-in could not be finished; please sign in again."}"#)]), signIn = signIn(server)
        let visit = try XCTUnwrap(signIn.visit(from: "ripul"))
        for back in ["ripul://site-sign-in", "ripul://site-sign-in?error=x", "ripul://open-chat?code=rsc_1", "other://site-sign-in?code=rsc_1"] {
            await signIn.finish(visit, with: URL(string: back)!)
            XCTAssertNotNil(signIn.problem, back)
        }
        XCTAssertTrue(server.asked.isEmpty, "and nothing is asked of the server")
        await signIn.finish(visit, with: URL(string: "ripul://site-sign-in?code=rsc_1")!)
        XCTAssertNil(signIn.session)
        XCTAssertEqual(signIn.problem, "That sign-in could not be finished; please sign in again.")
    }

    func testAWrongCodeMayBeTypedAgain() async {
        let server = Server([(200, prompt("flow-1")), (401, prompt("flow-2", error: "That code isn't right.")), (200, done)]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.answer("000000")
        XCTAssertEqual(signIn.problem, "That code isn't right.")
        guard case .prompt = signIn.challenge else { return XCTFail("still asking for the code") }
        await signIn.answer("123456")
        XCTAssertNotNil(signIn.session)
        XCTAssertNil(signIn.problem)
        XCTAssertEqual(server.body(2)?["flow"] as? String, "flow-2", "with the new flow: each is used once")
    }

    func testARefusalStartsOverAndSaysWhy() async {
        let server = Server([(200, prompt("flow-1")), (403, #"{"error":"This account is blocked."}"#)]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.answer("123456")
        XCTAssertNil(signIn.challenge)
        XCTAssertNil(signIn.session)
        XCTAssertEqual(signIn.problem, "This account is blocked.")
    }

    func testAQuestionIsAnsweredWithOneOfItsChoices() async {
        let ask = #"{"flow":"flow-1","ask":{"message":"Welcome back, Ada. Is this you?","choices":[{"label":"Yes","value":"yes"},{"label":"No","value":"no"}]}}"#
        let server = Server([(200, ask), (200, done)]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        guard case .ask(let message, let choices) = signIn.challenge else { return XCTFail("a question") }
        XCTAssertEqual(message, "Welcome back, Ada. Is this you?")
        XCTAssertEqual(choices.map(\.label), ["Yes", "No"])
        await signIn.answer("yes")
        XCTAssertNotNil(signIn.session)
    }

    func testAnotherCodeIsAskedForInTheSameFlow() async {
        let server = Server([(200, prompt("flow-1")), (200, prompt("flow-2"))]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.resend()
        XCTAssertEqual(server.body(1), ["siteKey": "pk_test", "flow": "flow-1", "resend": true])
    }

    func testNoConnectionSaysSoAndKeepsTheQuestion() async {
        let server = Server([(200, prompt("flow-1"))]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.answer("123456")
        XCTAssertNotNil(signIn.problem)
        guard case .prompt = signIn.challenge else { return XCTFail("the code can be sent again") }
    }

    func testTheSessionIsThereNextTimeAndGoneWhenItRunsOut() async {
        await store.save([CmsAccountSession(token: "rss_1", expiresAt: "2099-01-01T00:00:00.000Z", sub: "made-up:7")], "pk_test")
        let signIn = signIn(Server([]))
        await signIn.restore()
        XCTAssertEqual(signIn.session?.sub, "made-up:7")

        await store.save([CmsAccountSession(token: "rss_1", expiresAt: "2020-01-01T00:00:00.000Z", sub: "made-up:7")], "pk_test")
        let late = self.signIn(Server([]))
        await late.restore()
        XCTAssertNil(late.session)
        let kept = await store.load("pk_test")
        XCTAssertEqual(kept, [])
    }

    func testSigningOutEndsItOnTheServerToo() async {
        let server = Server([(200, done), (200, #"{"signedOut":true}"#)]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.signOut()
        XCTAssertNil(signIn.session)
        XCTAssertEqual(server.asked[1].httpMethod, "DELETE")
        XCTAssertEqual(server.asked[1].value(forHTTPHeaderField: "Authorization"), "Bearer rss_1")
        let kept = await store.load("pk_test")
        XCTAssertEqual(kept, [])
    }

    func testSigningOutWithNoConnectionIsToldTheServerNextTime() async {
        let server = Server([(200, done)]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.signOut()  // nothing answers
        XCTAssertNil(signIn.session)
        let later = Server([(200, #"{"signedOut":true}"#)]), next = self.signIn(later)
        await next.restore()
        XCTAssertNil(next.session, "nobody is signed in again")
        XCTAssertEqual(later.asked.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer rss_1"])
        await next.restore()
        XCTAssertEqual(later.asked.count, 1, "and it is told once")
    }

    func testEveryoneSignedOutWithNoConnectionIsTold() async {
        let away = Server([(200, done)]), first = signIn(away)
        await first.start(["phone": "07700900000"])
        await first.signOut()
        let still = Server([(200, done.replacingOccurrences(of: "rss_1", with: "rss_2"))]), second = signIn(still)
        // Asked first about the one before, which it can't answer, and then to sign in.
        still.replies.insert((503, ""), at: 0)
        await second.start(["phone": "07700900001"])
        XCTAssertEqual(second.session?.token, "rss_2")
        await second.signOut()
        let ended = await store.load("pk_test ended")
        XCTAssertEqual(Set(ended.map(\.token)), ["rss_1", "rss_2"], "neither takes the other's place")
    }

    func testSigningOutIsToldThoughNothingIsKept() async {
        let server = Server([(200, done), (200, #"{"signedOut":true}"#)])
        let signIn = CmsAccountSignIn(form: phone, siteKey: "pk_test", site: URL(string: "https://people.example"), baseUrl: "https://server.test", store: Nowhere()) { try server.send($0) }
        await signIn.start(["phone": "07700900000"])
        await signIn.signOut()
        XCTAssertEqual(server.asked.last?.httpMethod, "DELETE")
        XCTAssertNil(signIn.session)
    }

    func testSigningInAgainEndsTheLastSession() async {
        let server = Server([(200, done), (200, #"{"signedOut":true}"#), (200, prompt("flow-1"))]), signIn = signIn(server)
        await signIn.start(["phone": "07700900000"])
        await signIn.start(["phone": "07700900001"])
        XCTAssertEqual(server.asked.map(\.httpMethod), ["POST", "DELETE", "POST"])
        XCTAssertNil(signIn.session)
    }

    /// The words are the web's (`signInFieldProblem` in cmsSiteSignIn.ts).
    func testWhatIsWrongWithAnAnswer() {
        let code = CmsAccountSignInForm.Field(name: "code", label: "Code", pattern: "^[0-9]{6}$", patternMessage: "Six digits, please.")
        XCTAssertEqual(code.problem(with: "  "), "Enter your code.")
        XCTAssertEqual(code.problem(with: "12"), "Six digits, please.")
        XCTAssertNil(code.problem(with: " 123456 "))
        XCTAssertEqual(CmsAccountSignInForm.Field(name: "n", label: "Name", pattern: "^A").problem(with: "B"), "Name isn't in the expected form.")
        XCTAssertEqual(CmsAccountSignInForm.Field(name: "n", label: "Name").problem(with: String(repeating: "a", count: 301)), "Name is too long.")
        XCTAssertNil(CmsAccountSignInForm.Field(name: "n", label: "Name", required: false).problem(with: ""))
        XCTAssertNil(CmsAccountSignInForm.Field(name: "n", label: "Name", pattern: "(").problem(with: "B"), "a rule that can't be read refuses nobody")
    }

    func testASiteKeySaysHowItsPeopleSignIn() throws {
        func key(_ json: String) throws -> CmsSiteKeySummary { try JSONDecoder().decode(CmsSiteKeySummary.self, from: Data(json.utf8)) }
        let signIn = #"{"provider":"opaque","originId":"o","signIn":{"title":"Sign in","fields":[{"name":"phone","label":"Mobile number","type":"tel"}],"steps":{},"credentials":{}}}"#
        XCTAssertEqual(try key(#"{"id":"sk_1","customDomains":["site.example"],"portalAuthOpaque":\#(signIn)}"#).accountSignIn?.fields.map(\.name), ["phone"])
        XCTAssertEqual(try key(#"{"id":"sk_1","portalAuth":\#(signIn)}"#).accountSignIn?.title, "Sign in")
        XCTAssertNil(try key(#"{"id":"sk_1","portalAuth":{"provider":"email"}}"#).accountSignIn)
        let odd = try key(#"{"id":"sk_1","name":"Shop","portalAuthOpaque":{"signIn":{"fields":7}}}"#)
        XCTAssertEqual(odd.name, "Shop", "one this build can't read leaves the key as it is")
        XCTAssertNil(odd.accountSignIn)
    }
}
