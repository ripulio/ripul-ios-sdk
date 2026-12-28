import RipulTestSupport
import XCTest
@testable import RipulCmsCore
@testable import RipulCmsUI

/// The rules of finishing a form later, from the table the website and the server read
/// (chrome-extension/packages/shared-types/src/cmsKeptForms.cases.json), and this phone's own copies.
@MainActor
final class CmsKeptFormsTests: XCTestCase {
    private func table() throws -> [String: CmsJSON] {
        let raw = try RepositoryFixtures.sharedTable("cmsKeptForms.cases.json", from: #filePath)
        return try JSONDecoder().decode([String: CmsJSON].self, from: JSONSerialization.data(withJSONObject: raw))
    }
    private func cases(_ name: String) throws -> [[String: CmsJSON]] {
        let list = try XCTUnwrap(table()[name]?.arrayValue).compactMap(\.objectValue)
        XCTAssertFalse(list.isEmpty, name)
        return list
    }
    private func names(_ json: CmsJSON?) -> [String]? { json?.arrayValue?.compactMap(\.stringValue) }
    private func inputs(_ json: CmsJSON?) throws -> [CmsActionInputDef] {
        let typed = json?.arrayValue?.map { CmsJSON.object(["type": .string("string")].merging($0.objectValue ?? [:]) { $1 }) }
        return try JSONDecoder().decode([CmsActionInputDef].self, from: JSONEncoder().encode(typed))
    }
    private func input(_ name: String, _ type: String = "string") -> CmsActionInputDef { .init(name: name, type: type) }
    private func date(_ json: CmsJSON?) throws -> Date { try XCTUnwrap(json?.stringValue.flatMap(CmsKeptForms.time)) }

    func testHowLongOneIsKept() throws {
        for c in try cases("days") {
            XCTAssertEqual(CmsKeptForms.days(c["setting"]), c.double("expect").map { Int($0) }, "\(c)")
        }
        for c in try cases("until") {
            XCTAssertEqual(CmsKeptForms.until(try XCTUnwrap(c.string("changedAt")), days: Int(try XCTUnwrap(c.double("days")))), c.string("expect"))
        }
        for c in try cases("runOut") {
            XCTAssertEqual(CmsKeptForms.hasRunOut(try XCTUnwrap(c.string("until")), now: try date(c["now"])), c.bool("expect"), "\(c)")
        }
    }

    func testWhatOneBelongsTo() throws {
        for c in try cases("keys") {
            let name = c.string("name") ?? "", o = try XCTUnwrap(c.object("opening"))
            let opening = CmsKeptForms.Opening(mutation: try XCTUnwrap(o.string("mutation")), opened: o.object("opened") ?? [:],
                                               unseen: names(o["unseen"]) ?? [], adds: o.bool("adds") == true)
            XCTAssertEqual(opening.key, c.string("expect"), name)
            XCTAssertEqual(opening.record, c.object("record")?.compactMapValues(\.stringValue), name)
        }
    }

    func testWhatIsKept() throws {
        for c in try cases("neverKept") {
            XCTAssertEqual(CmsKeptForms.neverKept(try XCTUnwrap(inputs(.array([try XCTUnwrap(c["input"])])).first)), c.bool("expect"), "\(c)")
        }
        for c in try cases("keepable") {
            let name = c.string("name") ?? "", fields = try inputs(c["inputs"]), values = c.object("values") ?? [:]
            XCTAssertEqual(CmsKeptForms.keepable(fields, values, leave: names(c["leave"]) ?? []), c.object("expect"), name)
            if let lost = names(c["lost"]) { XCTAssertEqual(CmsKeptForms.opened(fields, values, leave: names(c["leave"]) ?? []).lost, lost, name) }
        }
    }

    func testPicturesOverTheLimitStay() throws {
        for c in try cases("forServer") {
            let photo = CmsJSON.object(["name": .string("a.jpg"), "dataUrl": .string("data:" + String(repeating: "x", count: Int(try XCTUnwrap(c.double("picture")))))])
            func values(_ list: [String]?) -> CmsKeptForms.Row { Dictionary(uniqueKeysWithValues: [("notes", CmsJSON.string("Gate"))] + (list ?? []).map { ($0, photo) }) }
            var form = CmsKeptForm(key: "a.new", mutation: "a", title: "A", startedAt: "", changedAt: "", until: "", opened: values(names(c["opened"])), values: values(names(c["values"])))
            form.sentAt = "x"
            let sent = CmsKeptForms.forServer(form), name = c.string("name") ?? ""
            XCTAssertNil(sent.sentAt)
            XCTAssertEqual(sent.missing, names(c["missing"]), name)
            XCTAssertEqual(sent.missingOpened, names(c["missingOpened"]), name)
            XCTAssertEqual(sent.values["notes"], .string("Gate"))
            XCTAssertEqual(sent.values.count, 1 + (names(c["values"]) ?? []).count - (sent.missing ?? []).count, name)
        }
    }

    func testWhichCopyCounts() throws {
        for c in try cases("copies") {
            let name = c.string("name") ?? "", here = CmsKeptForm(c["here"])
            let there: CmsKeptForms.There = c["there"] == nil ? .unknown : CmsKeptForm(c["there"]).map { .form($0) } ?? .none
            let got = CmsKeptForms.newest(here, there, now: try date(c["now"]))
            switch c.string("expect") {
            case "here"?: XCTAssertEqual(got, here, name)
            case "there"?:
                XCTAssertEqual(got?.changedAt, c.object("there")?.string("changedAt"), name)
                XCTAssertEqual(got?.sentAt, got?.changedAt, name)
                if let values = c.object("values") { XCTAssertEqual(got?.values, values, name) }
                if c["missing"] != nil { XCTAssertEqual(got?.missing ?? [], names(c["missing"]) ?? [], name) }
            default: XCTAssertNil(got, name)
            }
        }
    }

    func testTheRowsOfTheList() throws {
        for c in try cases("rows") {
            func forms(_ key: String) -> [CmsKeptForm]? { c[key]?.arrayValue?.compactMap { CmsKeptForm($0) } }
            let rows = CmsKeptForms.rows(forms("here") ?? [], forms("there"), now: try date(c["now"]))
            XCTAssertEqual(rows.map { [$0.string("key") ?? "", $0.string("title") ?? ""] }, (c["expect"]?.arrayValue ?? []).map { names($0) ?? [] }, c.string("name") ?? "")
            for row in rows { XCTAssertEqual(Set(row.keys), ["key", "mutation", "title", "started_at", "changed_at"]) }
        }
    }

    // MARK: This phone's part

    func testAnswersGoIntoWhatIsKeptAndBackTheSame() throws {
        let fields = try inputs(.array([
            .object(["name": "place", "type": "string"]), .object(["name": "hours", "type": "float", "defaultValue": .number(4)]),
            .object(["name": "urgent", "type": "boolean", "defaultValue": .bool(true)]), .object(["name": "day", "type": "date"]),
            .object(["name": "at", "type": "timestamp"]), .object(["name": "tags", "type": "tags"]),
            .object(["name": "jobs", "type": "list", "fields": .array([.object(["name": "what", "type": "string"])]), "removedItems": .object(["flag": "_destroy"])]),
        ]))
        let draft: [String: CmsActionForm.Draft] = [
            "place": .text("Pier"), "hours": .text(""), "urgent": .bool(false), "day": .date(nil),
            "at": .date(CmsKeptForms.time("2026-12-03T09:30:00Z")), "tags": .tags(["a", "b"]),
            "jobs": .list([["id": .number(1), "what": .string("Paint")]], removed: [["id": .number(2)]]),
        ]
        let kept = CmsKeptForms.values(fields, draft: draft)
        XCTAssertEqual(kept["hours"], .null, "a blank one is said to be, so that its default doesn't come back")
        XCTAssertEqual(CmsKeptForms.values(fields, draft: draft, than: draft), [:], "a record keeps only what was changed")
        var back = CmsKeptForms.draft(fields, values: kept)
        guard case .list(let items, let removed)? = back["jobs"] else { return XCTFail("a list") }
        XCTAssertEqual(items, [["id": .number(1), "what": .string("Paint")]])
        XCTAssertEqual(removed.map { $0["id"] }, [.number(2)])
        back["jobs"] = draft["jobs"]
        XCTAssertEqual(back, draft)
    }

    func testTheFormSaysItCanBeFinishedLater() throws {
        func form(_ json: String) throws -> CmsFormDef { try JSONDecoder().decode(CmsFormDef.self, from: Data(json.utf8)) }
        XCTAssertNil(try form("{}").finishLaterDays)
        XCTAssertEqual(try form(#"{"finishLater":true}"#).finishLaterDays, 30)
        let week = try form(#"{"finishLater":{"days":7},"sections":[{"items":["place",{"row":["day"]}]}]}"#)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(week)).finishLaterDays, 7)
        XCTAssertEqual(CmsKeptFormSource.unseen(week, given: ["id", "place", "day"]), ["id"])
        XCTAssertEqual(CmsKeptFormSource.unseen(try form("{}"), given: ["id", "place"]), ["id"], "without a layout only an id is out of sight")
        XCTAssertEqual(CmsRowFormSpec(.object(["mutationSlug": "visit_save", "kept": "{key}"]))?.kept, "{key}")
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("form.finishLater@1"))
    }

    func testTheStoreKeepsEachPersonsOwn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func form(_ key: String, until: String = "2099-01-01T00:00:00.000Z") -> CmsKeptForm {
            .init(key: key, mutation: "visit_save", title: "Visit", startedAt: "2026-12-01T09:00:00.000Z", changedAt: "2026-12-02T09:00:00.000Z", until: until,
                  opened: ["id": .number(7)], values: ["place": .string("Pier")])
        }
        let store = CmsKeptFormStore(root: root)
        await store.write("site|ada", form("visit_save.new"))
        await store.write("site|ada", form("old.new", until: "2026-01-01T00:00:00.000Z"))
        let again = CmsKeptFormStore(root: root)
        let listed = await again.list("site|ada"), whole = await again.read("site|ada", "visit_save.new"), others = await again.list("site|bo")
        XCTAssertEqual(listed.map(\.key), ["visit_save.new"], "one that has run out goes as the store is first read")
        XCTAssertEqual(listed.first?.values, [:], "a list holds no answers")
        XCTAssertEqual(whole, form("visit_save.new"))
        XCTAssertEqual(others, [])
        await again.drop("site|ada", "visit_save.new")
        let gone = await again.read("site|ada", "visit_save.new")
        XCTAssertNil(gone)
    }

    func testWhenItWasStarted() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let now = try XCTUnwrap(CmsKeptForms.time("2026-12-28T12:00:00Z")), british = Locale(identifier: "en_GB")
        func said(_ iso: String) -> String { CmsKeptFormLine.moment(iso, now: now, calendar: calendar, locale: british) }
        XCTAssertEqual(said("2026-12-28T10:15:00.000Z"), "today at 10:15")
        XCTAssertEqual(said("2026-12-27T23:15:00.000Z"), "yesterday at 23:15")
        XCTAssertEqual(said("2026-12-03T10:15:00.000Z"), "on 3 December at 10:15")
        XCTAssertEqual(said("2025-12-03T10:15:00.000Z"), "on 3 December 2025 at 10:15")
    }
}
