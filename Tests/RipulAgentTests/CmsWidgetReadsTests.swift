import XCTest
@testable import RipulAgentCore
@testable import RipulCmsCore
@testable import RipulCmsEngine

/// A widget reading its own rows with the app closed: what the app leaves for it, and what it
/// can and can't do with that.
final class CmsWidgetReadsTests: XCTestCase {
    private typealias Row = [String: CmsJSON]

    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }

    private func function(_ slug: String, _ inputs: [String], _ body: String) -> CmsFunctionDef {
        CmsFunctionDef(id: "fn_" + slug, slug: slug, name: "Named " + slug, description: "Described", inputs: inputs.map { .init(name: $0, type: "json") },
                       resultType: "string", code: "function compute({ \(inputs.joined(separator: ", ")) }) { \(body) }",
                       tests: [.init(name: "One", input: [:], expect: .null)])
    }

    private static let ends = #""inputs": [{ "name": "values", "type": "json" }, { "name": "state", "type": "json" }, { "name": "newId", "type": "string" }]"#

    /// A library with a read that leans on another, a read nothing asks for, and a write.
    private func library(session: Row = [:], send: @escaping CmsApiOperationRunner.Send = { _ in throw CmsApiFailure.refused }) throws -> CmsApiOperationRunner {
        let functions = [
            function("shift_rows", ["jobs", "items"], "return JSON.stringify({ rows: items.map((i) => ({ job: jobs.find((j) => j.id === i.job).name, starts: i.starts, rate: 12 })) })"),
            function("other_rows", ["items"], "return JSON.stringify({ rows: items })"),
            function("patient_rows", ["month"], "return JSON.stringify(month.ok === false ? { error: 'No month' } : { rows: month })"),
        ]
        let plans = try [
            #"{ "schemaVersion": 1, "slug": "month", "kind": "read", "allowedOrigins": ["shop"], "inputs": [], "steps": [{ "id": "list", "kind": "http", "method": "GET", "originId": "shop", "path": "/api/shifts.json", "query": { "from": { "ref": "$session.from" } }, "successPath": "success", "extract": { "items": { "type": "array", "paths": ["shifts"] } } }], "output": { "ref": "$steps.list.items" } }"#,
            #"{ "schemaVersion": 1, "slug": "upcoming", "kind": "read", "allowedOrigins": ["shop"], \#(Self.ends), "steps": [{ "id": "month", "kind": "operation", "operationSlug": "month", "inputs": {} }, { "id": "result", "kind": "function", "functionSlug": "shift_rows", "inputs": { "jobs": { "ref": "$session.jobs" }, "items": { "ref": "$steps.month" } } }], "output": { "ref": "$steps.result" } }"#,
            #"{ "schemaVersion": 1, "slug": "patient", "kind": "read", "allowedOrigins": ["shop"], \#(Self.ends), "steps": [{ "id": "month", "kind": "operation", "operationSlug": "month", "softFail": true, "inputs": {} }, { "id": "result", "kind": "function", "functionSlug": "patient_rows", "inputs": { "month": { "ref": "$steps.month" } } }], "output": { "ref": "$steps.result" } }"#,
            #"{ "schemaVersion": 1, "slug": "others", "kind": "read", "allowedOrigins": ["shop"], \#(Self.ends), "steps": [{ "id": "result", "kind": "function", "functionSlug": "other_rows", "inputs": { "items": { "ref": "$session.notes" } } }], "output": { "ref": "$steps.result" } }"#,
            #"{ "schemaVersion": 1, "slug": "clock_in", "kind": "write", "allowedOrigins": ["shop"], \#(Self.ends), "steps": [{ "id": "save", "kind": "http", "method": "POST", "originId": "shop", "path": "/api/clock.json", "successPath": "success" }], "output": { "ref": "$steps.save" } }"#,
        ].map(json)
        return try CmsApiOperationRunner(functions: functions, apiOperations: plans, host: .init(origin: "shop", session: session, send: send))
    }

    private let session: Row = ["jobs": .array([.object(["id": .number(7), "name": .string("Cafe")])]), "from": .string("2026-12-01"),
                                "notes": .array([.object(["note": .string("private")])])]

    func testThePackHoldsWhatItsReadsLeanOnAndNothingElse() throws {
        let pack = try XCTUnwrap(library(session: session).pack(["upcoming", "not_here", "clock_in"]))
        XCTAssertEqual(pack.operations.compactMap { $0.objectValue?.string("slug") }, ["month", "upcoming"])
        XCTAssertEqual(pack.functions.map(\.slug), ["shift_rows"])
        XCTAssertNil(pack.functions.first?.tests)
        XCTAssertEqual(Set(pack.session.keys), ["jobs", "from"], "only the parts of the session those reads name")
        XCTAssertNil(try library().pack(["clock_in", "not_here"]), "a write is never packed")
    }

    func testAPackReadsAsTheAppDoes() async throws {
        let pack = try XCTUnwrap(library(session: session).pack(["upcoming"]))
        let kept = try JSONDecoder().decode(CmsReadPack.self, from: JSONEncoder().encode(pack))
        XCTAssertEqual(kept, pack)
        var asked = [CmsApiOperationRunner.Request]()
        let reader = try CmsApiOperationRunner(pack: kept) { request in
            asked.append(request)
            return ["success": .bool(true), "shifts": .array([.object(["job": .number(7), "starts": .string("2026-12-23T09:00:00Z")])])]
        }
        let rows = try await reader.rows("upcoming")
        XCTAssertEqual(rows, [["job": .string("Cafe"), "starts": .string("2026-12-23T09:00:00Z"), "rate": .number(12)]])
        XCTAssertEqual(asked.map(\.path), ["/api/shifts.json"])
        XCTAssertEqual(asked.first?.query, ["from": "2026-12-01"])
        XCTAssertFalse(reader.supports("clock_in", writing: true))
    }

    /// The widget's declaration decides which columns stay, as it does when the app writes them.
    func testAWidgetFillsItselfFromWhatTheAppLeft() async throws {
        let widget = try json(#"{ "slug": "next", "data": { "shift": { "query": "upcoming", "from": "starts" }, "later": { "of": "shift", "skip": 1 } }, "layouts": { "small": { "kind": "text", "text": "{shift.job}" } } }"#)
        let reads = try CmsWidgetReads(pack: XCTUnwrap(library(session: session).pack(["upcoming"])),
                                       widgets: ["next": .init(declaration: widget, look: .init(light: ["primary": "#82318F"]))], linkBase: "shop://ripul-page/")
        let reader = try CmsApiOperationRunner(pack: reads.pack) { _ in
            ["success": .bool(true), "shifts": .array([.object(["job": .number(7), "starts": .string("2026-12-23T09:00:00Z")])])]
        }
        let read = try await reads.snapshot("next", from: reader)
        let snapshot = try XCTUnwrap(read)
        XCTAssertEqual(snapshot.rows, ["shift": [["job": .string("Cafe"), "starts": .string("2026-12-23T09:00:00Z")]]])
        XCTAssertEqual(snapshot.look.light, ["primary": "#82318F"])
        XCTAssertEqual(snapshot.linkBase, "shop://ripul-page/")
        let gone = try await reads.snapshot("gone", from: reader)
        XCTAssertNil(gone)
    }

    func testAWidgetItCantFillIsLeftToTheApp() throws {
        let pack = try XCTUnwrap(library(session: session).pack(["upcoming", "elsewhere"]))
        func widget(_ query: String) throws -> CmsWidgetReads.Widget {
            .init(declaration: try json(#"{ "slug": "\#(query)", "data": { "row": { "query": "\#(query)" } } }"#), look: .init())
        }
        let reads = try CmsWidgetReads(pack: pack, widgets: ["next": widget("upcoming"), "other": widget("elsewhere")], linkBase: nil)
        XCTAssertEqual(Array(reads.widgets.keys), ["next"])
    }

    // MARK: Asking with the app closed

    /// A phone with the app closed: what the app left, and a backend that says how many shifts there are.
    private final class Phone: @unchecked Sendable {
        let store = CmsWidgetStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), siteId: "cms_1")
        let refresher = CmsWidgetRefresher()
        let start = Date(timeIntervalSince1970: 1_797_940_000)
        var access: CmsReadAccess? = CmsReadAccess(base: URL(string: "https://shop.invalid")!, headers: ["secret": "x"])
        var shifts = 1, asked = 0
        /// What happens while the backend is answering.
        var meanwhile: () throws -> Void = {}

        func ask(_ slug: String = "next", after seconds: TimeInterval = 0) async -> (count: Int?, next: TimeInterval?) {
            let now = start.addingTimeInterval(seconds)
            let latest = await refresher.latest(slug, placed: true, store: store, now: now, send: { _ in
                self.asked += 1
                let rows = (0..<self.shifts).map { _ in CmsJSON.object(["job": .number(7), "starts": .string("2026-12-23T09:00:00Z")]) }
                try await Task.sleep(nanoseconds: 50_000_000)
                try self.meanwhile()
                return ["success": .bool(true), "shifts": .array(rows)]
            }, access: { self.access }, refused: { self.access = nil })
            return (latest.snapshot?.rows["shift"]?.count, latest.next?.timeIntervalSince(now))
        }

        var kept: Int? { store.read("next")?.rows["shift"]?.count }
    }

    private func phone(reading query: String = "upcoming") throws -> Phone {
        let phone = Phone()
        try phone.store.save(CmsWidgetReads(pack: XCTUnwrap(library(session: session).pack([query])), widgets: ["next": .init(declaration: next(query), look: .init())], linkBase: nil),
                             CmsWidgetReads.file)
        return phone
    }

    private func next(_ query: String = "upcoming") throws -> CmsJSON {
        try json(#"{ "slug": "next", "data": { "shift": { "query": "\#(query)", "from": "starts" } }, "layouts": { "small": { "kind": "text", "text": "{shift.job}" } } }"#)
    }

    func testANewWidgetFillsItselfAndThenAsksAboutHourly() async throws {
        let phone = try phone()
        defer { phone.store.clear() }
        let first = await phone.ask()
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(phone.kept, 1)
        XCTAssertTrue((3600...4200).contains(try XCTUnwrap(first.next)))
        XCTAssertEqual(phone.store.notes(.placed), ["next": phone.start], "the app is told it is on the Home Screen")
        phone.shifts = 2
        let soon = await phone.ask(after: 600)
        XCTAssertEqual(soon.count, 1)
        XCTAssertEqual(soon.next, 3000)
        XCTAssertEqual(phone.asked, 1, "nothing is asked within the hour")
        let later = await phone.ask(after: 3700)
        XCTAssertEqual(later.count, 2)
        XCTAssertEqual(phone.kept, 2)
    }

    /// Two of one widget, each showing its own job, are asked for together.
    func testCopiesOfAWidgetGetTheSameNewRows() async throws {
        let phone = try phone()
        defer { phone.store.clear() }
        _ = await phone.ask()
        phone.shifts = 3
        async let one = phone.ask(after: 4000), other = phone.ask(after: 4000)
        let counts = await [one.count, other.count]
        XCTAssertEqual(counts, [3, 3])
        XCTAssertEqual(phone.asked, 2, "asked once for both")
    }

    func testAFailureKeepsTheRowsAndTriesAgainSooner() async throws {
        let phone = try phone()
        defer { phone.store.clear() }
        _ = await phone.ask()
        phone.meanwhile = { throw URLError(.notConnectedToInternet) }
        let failed = await phone.ask(after: 4000)
        XCTAssertEqual(failed.count, 1)
        XCTAssertEqual(failed.next, 900)
        let soon = await phone.ask(after: 4300)
        XCTAssertEqual(try XCTUnwrap(soon.next), 600, accuracy: 1)
        XCTAssertEqual(phone.asked, 2)
        XCTAssertNotNil(phone.access)
        let again = await phone.ask(after: 4900)
        XCTAssertEqual(again.next, 3600, "a second failure waits its hour")
        phone.meanwhile = {}
        phone.shifts = 2
        let better = await phone.ask(after: 8500)
        XCTAssertEqual(better.count, 2)
        phone.meanwhile = { throw URLError(.timedOut) }
        let later = await phone.ask(after: 13000)
        XCTAssertEqual(later.next, 900, "and one that worked starts afresh")
    }

    /// Some backends answer 200 to someone they no longer know, with the reason in the reply.
    func testTheAppSaysHowItsBackendRefuses() {
        let access = CmsReadAccess(base: URL(string: "https://shop.invalid")!, headers: [:],
                                   ended: [["session_ended": .bool(true)], ["success": .bool(false), "error": .string("signed_out")], [:]])
        XCTAssertTrue(access.refused(status: 401, row: nil))
        XCTAssertTrue(access.refused(status: 200, row: ["session_ended": .bool(true), "success": .bool(false)]))
        XCTAssertTrue(access.refused(status: 404, row: ["success": .bool(false), "error": .string("signed_out")]))
        XCTAssertFalse(access.refused(status: 200, row: ["success": .bool(false), "error": .string("busy")]))
        XCTAssertFalse(access.refused(status: 200, row: ["success": .bool(true)]), "no fields say nothing")
        XCTAssertFalse(access.refused(status: 403, row: nil), "a firewall says that to anyone")
        XCTAssertFalse(access.refused(status: 500, row: nil))
    }

    func testSignedInSomewhereElseItStopsAsking() async throws {
        let phone = try phone()
        defer { phone.store.clear() }
        _ = await phone.ask()
        phone.meanwhile = { throw CmsReadAccess.Refused() }
        let refused = await phone.ask(after: 4000)
        XCTAssertEqual(refused.count, 1, "it keeps what it had")
        XCTAssertNil(refused.next)
        XCTAssertNil(phone.access)
        _ = await phone.ask(after: 8000)
        XCTAssertEqual(phone.asked, 2)
    }

    /// One that carries on past a call that fails says only that it failed.
    func testAPatientReadStopsAskingToo() async throws {
        let phone = try phone(reading: "patient")
        defer { phone.store.clear() }
        _ = await phone.ask()
        XCTAssertEqual(phone.kept, 1)
        phone.meanwhile = { throw CmsReadAccess.Refused() }
        let refused = await phone.ask(after: 4000)
        XCTAssertEqual(refused.count, 1)
        XCTAssertNil(refused.next)
        XCTAssertNil(phone.access)
    }

    /// Someone else has signed in here since: theirs is not the sign-in that was refused.
    func testARefusalLeavesANewSignInAlone() async throws {
        let phone = try phone()
        defer { phone.store.clear() }
        _ = await phone.ask()
        let other = CmsReadAccess(base: URL(string: "https://shop.invalid")!, headers: ["secret": "y"])
        phone.meanwhile = { phone.access = other; throw CmsReadAccess.Refused() }
        _ = await phone.ask(after: 4000)
        XCTAssertEqual(phone.access, other)
    }

    func testRowsTheAppLeftMeanwhileStay() async throws {
        let phone = try phone(), widget = try next()
        defer { phone.store.clear() }
        _ = await phone.ask()
        phone.meanwhile = {
            phone.store.leave(.asked, "next", at: phone.start.addingTimeInterval(4001))
            try phone.store.write(CmsWidgetSnapshot(declaration: widget, rows: ["shift": []], light: [:], dark: [:], linkBase: nil), slug: "next")
        }
        let latest = await phone.ask(after: 4000)
        XCTAssertEqual(latest.count, 0)
        XCTAssertEqual(phone.kept, 0)
    }

    /// A read still on its way as someone signs out must not put their rows back.
    func testNothingComesBackAfterSigningOut() async throws {
        let phone = try phone()
        phone.meanwhile = { phone.store.clear() }
        let latest = await phone.ask()
        XCTAssertNil(latest.count)
        XCTAssertNil(phone.kept)
    }

    /// Half an answer never replaces a whole one.
    func testAReadThatFailsGivesNothing() async throws {
        let pack = try XCTUnwrap(library(session: session).pack(["upcoming"]))
        let reader = try CmsApiOperationRunner(pack: pack) { _ in ["success": .bool(false)] }
        do {
            _ = try await reader.rows("upcoming")
            XCTFail("a refused read has no rows")
        } catch {}
    }

    func testOnlyAReadOverHTTPSIsSent() async throws {
        func refused(_ base: String, _ method: String) async -> Bool {
            let access = CmsReadAccess(base: URL(string: base)!, headers: ["secret": "x"])
            do { _ = try await access.send(.init(method: method, path: "/api/shifts.json", query: [:], body: nil)); return false } catch { return error as? CmsApiFailure == .invalidOperation }
        }
        let write = await refused("https://shop.invalid", "POST"), plain = await refused("http://shop.invalid", "GET")
        XCTAssertTrue(write)
        XCTAssertTrue(plain)
    }

    func testTheAppAndItsWidgetsLeaveEachOtherNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CmsWidgetStore(root: root, siteId: "cms_1"), at = Date(timeIntervalSince1970: 1_797_940_000)
        XCTAssertEqual(store.notes(.placed), [:])
        store.leave(.placed, "rota", at: at)
        store.leave(.placed, "rota", at: at.addingTimeInterval(60))
        store.leave(.asked, "records", at: at)
        XCTAssertEqual(store.notes(.placed), ["rota": at.addingTimeInterval(60)])
        XCTAssertEqual(store.notes(.asked), ["records": at])
        XCTAssertNil(store.read("rota"), "a note is not a snapshot")
        store.clear()
        XCTAssertEqual(store.notes(.placed), [:])
    }

    /// A widget starts the app: its link comes before there is a site to open the page in.
    func testALinkWaitsForTheSite() {
        _ = CmsWidgetLink.take()
        XCTAssertFalse(CmsWidgetLink.open(URL(string: "com.googleusercontent.apps.1:/oauth2redirect")!))
        XCTAssertNil(CmsWidgetLink.take())
        XCTAssertTrue(CmsWidgetLink.open(URL(string: "shop://ripul-page/shift_now")!))
        XCTAssertEqual(CmsWidgetLink.take()?.link.page, "shift_now")
        XCTAssertNil(CmsWidgetLink.take(), "once")
        XCTAssertTrue(CmsWidgetLink.open(URL(string: "shop://ripul-page/shift_now")!))
        XCTAssertNil(CmsWidgetLink.take(now: Date().addingTimeInterval(700)), "not long after")

        var start = CmsWidgetLink(page: "clock")
        start.run = "clock_in"
        let url = start.url(base: "shop://ripul-page/")!
        CmsWidgetLink.open(url)
        XCTAssertEqual(CmsWidgetLink.take(now: Date().addingTimeInterval(20))?.late, false)
        CmsWidgetLink.open(url)
        let late = CmsWidgetLink.take(now: Date().addingTimeInterval(120))
        XCTAssertEqual(late?.link.run, "clock_in", "its page opens, and it says this wasn't done")
        XCTAssertEqual(late?.late, true, "whoever signed in meanwhile didn't ask to start a shift")
    }

    /// A button on a notification, pressed with no signal or signed out: it never acts later by itself.
    func testAPressOnANotificationIsGoodForAMinute() {
        _ = CmsWidgetLink.takeAnswer()
        var out = CmsWidgetLink(page: "clock"); out.run = "clock_out"
        let pressed = Date(timeIntervalSince1970: 1_798_200_000)
        for (after, late) in [(20.0, false), (59, false), (61, true), (599, true)] {
            CmsWidgetLink.pressed(out, when: nil, at: pressed)
            let taken = CmsWidgetLink.takeAnswer(now: pressed.addingTimeInterval(after))
            XCTAssertEqual(taken?.late, late, "\(after) s after it was pressed")
            XCTAssertEqual(taken?.link, out)
            XCTAssertNil(CmsWidgetLink.takeAnswer(now: pressed), "once")
        }
        CmsWidgetLink.pressed(out, when: nil, at: pressed)
        XCTAssertNil(CmsWidgetLink.takeAnswer(now: pressed.addingTimeInterval(601)))
    }

    func testTheWidgetsSecretIsTheAppsAlone() throws {
        let store = CmsWidgetStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), siteId: "cms_1")
        XCTAssertNil(store.key(), "only the app makes one")
        let key = try XCTUnwrap(store.key(make: true))
        XCTAssertEqual(store.key(make: true), key)
        XCTAssertEqual(store.key(), key)
        store.clear()
        XCTAssertNil(store.key(), "gone at sign-out, and so are the links made with it")
        XCTAssertNotEqual(store.key(make: true), key)
        store.clear()
    }
}
