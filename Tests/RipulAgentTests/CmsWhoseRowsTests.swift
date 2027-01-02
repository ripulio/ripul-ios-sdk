import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// A site that signs people in by an emailed code, on a phone that two people use: what one of them read, chose, and changed with no signal is not the
/// other's. Android's twin is `CmsKeptRowsTest.whatOnePersonReadAndChangedIsNotTheNextOnes`.
@MainActor
final class CmsWhoseRowsTests: XCTestCase {
    private let ada = "ada@example.invalid", ben = "ben@example.invalid"
    private var folder: URL!
    private var runtime: CmsRuntime!
    private let connection = CmsConnectivityMonitor(startMonitoring: false)
    /// Whom the site takes the phone for.
    private var who = "a visitor"
    /// Whose answers are held back.
    private var held: Set<String> = []
    private var holdsSaves = false
    /// A save on its way loses its connection.
    private var losesSaves = false
    private var reads: [String] = []
    private var saves: [String] = []
    private var saved: [String] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("whose-\(UUID().uuidString)", isDirectory: true)
        runtime = site()
    }

    override func tearDown() async throws {
        runtime = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func site() -> CmsRuntime {
        let client = CmsClient(config: CmsClientConfig(getToken: { nil }, baseUrl: "https://boats.invalid", origin: "https://boats.invalid"))
        let runtime = CmsRuntime(cmsId: "cms_boats", client: client, connectivity: connection, outboxDirectory: folder)
        runtime.queryDefs = ["bookings": CmsQueryDef(slug: "bookings")]
        runtime.mutationDefs = ["cancel": try! JSONDecoder().decode(CmsMutationDef.self, from: Data("""
            {"slug":"cancel","name":"Cancel","action":{"enabled":true,"offline":{"mode":"queue"}}}
            """.utf8)), "rename": try! JSONDecoder().decode(CmsMutationDef.self, from: Data("""
            {"slug":"rename","name":"Rename","successMessage":"Renamed","action":{"enabled":true}}
            """.utf8))]
        runtime.queryExecutor = { [weak self] _, slug, _ in
            let who = self?.who ?? ""
            self?.reads.append(who)
            while self?.held.contains(who) == true { try await Task.sleep(for: .milliseconds(5)) }
            return CmsQueryResult(rows: [["boat": .string("\(slug) for \(who)")]], schema: [])
        }
        runtime.mutationExecutor = { [weak self] slug, _ in
            let who = self?.who ?? ""
            self?.saves.append(who)
            while self?.holdsSaves == true { try await Task.sleep(for: .milliseconds(5)) }
            if self?.losesSaves == true { throw URLError(.networkConnectionLost) }
            self?.saved.append("\(slug) as \(who)")
            return CmsClient.MutationRunResult(affectedRows: 1)
        }
        return runtime
    }

    /// As the page does it: what others read is put away, then the site is asked as the new one.
    private func becomes(_ email: String?) async {
        runtime.putAwayWhatOthersRead(than: email)
        who = email ?? "a visitor"
        await runtime.personChanged(to: email)
    }

    private var boats: [String]? { runtime.rowsShown("bookings")?.compactMap { $0.string("boat") } }

    private func wait(_ why: String, line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), why, line: line)
    }

    private func changeWithNoSignal() async {
        connection.setTestingOverride(false)
        _ = await runtime.runMutation("cancel", params: nil)
        XCTAssertEqual(runtime.outbox.pendingCount, 1, "it waits for a connection")
        await runtime.outbox.waitForPersistence()
    }

    func testWhatOnePersonReadAndChangedIsNotTheNextOnes() async throws {
        await becomes(ada)
        runtime.ensureLoaded("bookings")
        try await wait("Ada's") { boats == ["bookings for \(ada)"] }
        runtime.setSelectedRows("bookings", rows: runtime.rowsShown("bookings") ?? [])
        await changeWithNoSignal()

        held = ["a visitor"]
        connection.setTestingOverride(true)
        runtime.putAwayWhatOthersRead(than: nil)
        XCTAssertNil(boats, "gone at once, before anything new has come")
        XCTAssertNil(runtime.selectedRow("bookings"))
        XCTAssertEqual(runtime.outbox.pendingCount, 0)
        await becomes(nil)
        XCTAssertNil(boats)
        held = []
        try await wait("a visitor's") { boats == ["bookings for a visitor"] }

        await becomes(ben)
        try await wait("Ben's") { boats == ["bookings for \(ben)"] }
        XCTAssertEqual(saves, [], "what Ada changed isn't sent as somebody else")

        await becomes("Ada@Example.invalid")
        try await wait("once Ada is back it goes up as Ada's") { saved == ["cancel as Ada@Example.invalid"] }
        try await wait("and that was all") { runtime.outbox.pendingCount == 0 }
    }

    func testAnAnswerForSomebodyElseNeverLands() async throws {
        await becomes(ada)
        held = [ada]
        runtime.ensureLoaded("bookings")
        try await wait("it is asked for") { reads == [ada] }
        await becomes(ben)
        try await wait("Ben's") { boats == ["bookings for \(ben)"] }
        held = []
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(boats, ["bookings for \(ben)"], "Ada's came last, and is not for Ben")
    }

    func testSomebodyWhoSignsInHalfWayGoesOnFromWhereTheyWere() async throws {
        runtime.ensureLoaded("bookings")
        try await wait("a visitor's") { boats == ["bookings for a visitor"] }
        runtime.setSelectedRows("bookings", rows: runtime.rowsShown("bookings") ?? [])
        held = [ada]
        await becomes(ada)
        XCTAssertEqual(boats, ["bookings for a visitor"], "what anybody may see stays until Ada's is in")
        XCTAssertNotNil(runtime.selectedRow("bookings"), "and so does what was chosen")
        held = []
        try await wait("Ada's") { boats == ["bookings for \(ada)"] }
        XCTAssertNotNil(runtime.selectedRow("bookings"))
    }

    func testTheSamePersonKeepsEverything() async throws {
        await becomes(ada)
        runtime.ensureLoaded("bookings")
        try await wait("Ada's") { boats == ["bookings for \(ada)"] }
        await changeWithNoSignal()
        await becomes("ADA@example.invalid")
        XCTAssertEqual(boats, ["bookings for \(ada)"])
        XCTAssertEqual(reads.count, 1, "nothing is asked for again")
        XCTAssertEqual(runtime.outbox.pendingCount, 1)
    }

    /// The answer comes after they have gone, or after they are back: either way the change was made once.
    func testAChangeOnItsWayIsMadeOnce() async throws {
        for isBack in [false, true] {
            (saves, saved, holdsSaves) = ([], [], true)
            await becomes(ada)
            await changeWithNoSignal()
            connection.setTestingOverride(true)
            try await wait("it is on its way") { saves == [ada] }
            await becomes(nil)
            XCTAssertEqual(runtime.outbox.pendingCount, 0, "nobody else's to see")
            if isBack { await becomes(ada) }
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(saves, [ada], "nothing more is sent until it has come back")
            holdsSaves = false
            try await wait("it arrived") { saved == ["cancel as \(ada)"] }
            try await Task.sleep(for: .milliseconds(60))
            await becomes(ada)
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertEqual(saved, ["cancel as \(ada)"], "back: \(isBack)")
            XCTAssertEqual(runtime.outbox.pendingCount, 0)
            await becomes(nil)
        }
    }

    /// Pressed twice before leaving: the second hasn't had its turn. It isn't made as whoever is here by then. Android's twin is
    /// `CmsWhoseRowsTest.aSaveThatHasntHadItsTurnIsNotMadeAsTheNext`.
    func testASaveThatHasntHadItsTurnIsNotMadeAsTheNext() async throws {
        await becomes(ada)
        holdsSaves = true
        let first = Task { await runtime.runMutation("rename", params: ["to": .string("Swift")]) }
        try await wait("it is on its way") { saves == [ada] }
        let waits = Task { await runtime.runMutation("cancel", params: nil) }, cannot = Task { await runtime.runMutation("rename", params: ["to": .string("Swallow")]) }
        await Task.yield()
        await becomes(ben)
        holdsSaves = false
        guard case .done(_, let told) = await first.value else { return XCTFail("it was on its way") }
        XCTAssertEqual(told, "", "Ben isn't told of it")
        guard case .done = await waits.value else { return XCTFail("it waits for Ada") }
        guard case .failed(let words) = await cannot.value else { return XCTFail("it can't wait, so it wasn't made") }
        XCTAssertEqual(words, "This wasn’t saved: you were signed out first.")
        XCTAssertEqual(saved, ["rename as \(ada)"], "nothing of Ada's is made as Ben")
        XCTAssertEqual(runtime.outbox.pendingCount, 0, "and nothing of Ada's waits under Ben's name")

        await becomes(ada)
        try await wait("once Ada is back it goes up as Ada's") { saved == ["rename as \(ada)", "cancel as \(ada)"] }
    }

    /// Its connection goes after they have: it waits for them, and not under the next one's name.
    func testASaveThatIsLostAfterTheyHaveGoneWaitsForThem() async throws {
        await becomes(ada)
        (holdsSaves, losesSaves) = (true, true)
        let save = Task { await runtime.runMutation("cancel", params: nil) }
        try await wait("it is on its way") { saves == [ada] }
        await becomes(ben)
        holdsSaves = false
        _ = await save.value
        XCTAssertEqual(runtime.outbox.pendingCount, 0)
        XCTAssertEqual(saved, [])
        losesSaves = false
        connection.setTestingOverride(true)
        await becomes(ada)
        try await wait("once Ada is back it goes up as Ada's") { saved == ["cancel as \(ada)"] }
    }

    /// What is kept of theirs outside the pages goes as they do: widgets go by this.
    func testOnlyAPersonLeavingIsADeparture() async throws {
        await becomes(ada)
        XCTAssertEqual(runtime.departures, 0, "a visitor signed in")
        await becomes("ADA@example.invalid")
        XCTAssertEqual(runtime.departures, 0, "the same person")
        await becomes(ben)
        XCTAssertEqual(runtime.departures, 1)
        await becomes(nil)
        XCTAssertEqual(runtime.departures, 2)
    }

    /// A slow read of one person's waiting changes that ends after the next has taken over.
    func testWhatWaitsIsReadForWhoeverIsHere() async throws {
        await becomes(ada)
        await changeWithNoSignal()
        let outbox = CmsOfflineOutbox(scopeKey: "nobody", baseDirectory: folder)
        outbox.handOver(to: runtime.outbox.scopeKey)
        let reading = Task { await outbox.restoreKept() }
        for _ in 0..<3 { await Task.yield() }
        outbox.handOver(to: "ben")
        await outbox.restoreKept()
        await reading.value
        XCTAssertEqual(outbox.pendingCount, 0)
        outbox.handOver(to: runtime.outbox.scopeKey)
        await outbox.restoreKept()
        XCTAssertEqual(outbox.pendingCount, 1, "Ada's is still there for Ada")
    }

    /// Through the page's own loader: the rows are gone while the site is still being asked who the new one is, and come back as them.
    func testTheirRowsAreGoneBeforeTheSiteSaysWhoSomebodyIs() async throws {
        Door.open()
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [Door.self]
        var config = CmsClientConfig(getToken: { nil }, baseUrl: "https://boats.invalid", origin: "https://boats.invalid")
        config.urlSession = URLSession(configuration: session)
        let loader = CmsPageLoader(cmsId: "cms_\(UUID().uuidString)", clientConfig: config, visitorSiteKey: "pk_boats")
        let tokens = [ada: String(repeating: "ad", count: 32), ben: String(repeating: "be", count: 32)]
        var entering = ada
        let signIn = CmsSiteSignIn(siteKey: "pk_boats", origin: "https://boats.invalid", baseUrl: "https://boats.invalid", store: CmsMemorySiteSessionStore(),
                                   send: { request in
            let expires = ISO8601DateFormatter().string(from: Date().addingTimeInterval(86_400))
            let body = #"{"sent":true,"token":"\#(tokens[entering] ?? "")","email":"\#(entering)","expiresAt":"\#(expires)"}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        func enter(_ email: String) async throws {
            entering = email
            try await signIn.sendCode(to: email)
            try await signIn.verify(code: "123456")
        }
        runtime = loader.runtime
        runtime.siteSignIn = signIn
        runtime.queryExecutor = { [weak client = loader.runtime.client] _, slug, _ in
            let token = await client?.siteSessionToken?()
            return CmsQueryResult(rows: [["boat": .string("\(slug) for \(tokens.first { $0.value == token }?.key ?? "a visitor")")]], schema: [])
        }

        try await enter(ada)
        await loader.siteSignInChanged()
        runtime.ensureLoaded("bookings")
        try await wait("Ada's") { boats == ["bookings for \(ada)"] }

        Door.shut()
        try await enter(ben)
        let change = Task { await loader.siteSignInChanged() }
        try await wait("the site is asked who Ben is") { Door.waiting > 0 }
        XCTAssertNil(boats, "Ada's aren't shown while it is")
        Door.open()
        await change.value
        try await wait("Ben's") { boats == ["bookings for \(ben)"] }

        await signIn.signOut()
        await loader.siteSignInChanged()
        try await wait("a visitor's") { boats == ["bookings for a visitor"] }
    }
}

/// The site's answer to who somebody is, which can be held back.
private final class Door: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var held: [() -> Void] = []
    private static var isShut = false

    static var waiting: Int { lock.withLock { held.count } }
    static func shut() { lock.withLock { isShut = true } }
    static func open() {
        let all = lock.withLock { defer { (held, isShut) = ([], false) }; return held }
        all.forEach { $0() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let answer = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"isMember":true}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        let waits = Self.lock.withLock { Self.isShut ? { Self.held.append(answer); return true }() : false }
        if !waits { answer() }
    }
}
