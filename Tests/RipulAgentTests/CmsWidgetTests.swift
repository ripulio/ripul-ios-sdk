import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulCmsCore

/// A site's Home Screen widgets, worked out with no app and no network: the next
/// shift moves from a countdown, to running, to the shift after it.
final class CmsWidgetTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T09:00:00Z")!
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }

    private func nextShift() throws -> CmsWidgetDeclaration {
        try XCTUnwrap(CmsWidgetDeclaration(json(#"""
        { "slug": "next_shift", "data": { "shift": { "query": "upcoming", "from": "starts", "until": "ends" } },
          "layouts": { "small": { "kind": "stack", "children": [
            { "kind": "time", "when": { "column": "shift.phase", "equals": "before" }, "until": "{shift.starts}" },
            { "kind": "time", "when": { "column": "shift.phase", "equals": "during" }, "since": "{shift.starts}" },
            { "kind": "text", "text": "{shift.job}" },
            { "kind": "repeat", "rows": "shift", "child": { "kind": "badge", "text": "{job}" } } ] } },
          "states": { "empty": { "kind": "text", "text": "No shifts" } },
          "open": { "page": "shifts" },
          "sample": { "shift": [ { "job": "Cafe", "starts": "+3h", "ends": "+11h" } ] } }
        """#)))
    }

    /// Two shifts, in the zoneless UTC a MySQL column arrives in.
    private let rows: [String: [[String: CmsJSON]]] = ["shift": [
        ["job": .string("Cafe"), "starts": .string("2026-12-22 10:00:00"), "ends": .string("2026-12-22 18:00:00")],
        ["job": .string("Bar"), "starts": .string("2026-12-24 10:00:00"), "ends": .string("2026-12-24 12:00:00")],
    ]]

    private func at(_ time: String) -> Date { ISO8601DateFormatter().date(from: time)! }

    private func drawn(_ time: String, _ rows: [String: [[String: CmsJSON]]]) throws -> CmsPrimitive? {
        CmsWidgetTimeline.resolve(try nextShift(), rows: rows, family: "small", at: at(time))
    }

    func testTheNextShiftMovesOnByItself() throws {
        var root = try XCTUnwrap(drawn("2026-12-22T09:00:00Z", rows))
        XCTAssertEqual(root.children?.map(\.kind), ["time", "text", "badge", "badge"])
        XCTAssertEqual(root.children?[0].moment, at("2026-12-22T10:00:00Z"))
        XCTAssertEqual(root.children?[0].countsUp, false)
        XCTAssertEqual(root.children?[1].text, "Cafe")

        root = try XCTUnwrap(drawn("2026-12-22T10:00:00Z", rows))
        XCTAssertEqual(root.children?[0].countsUp, true, "at the start it counts up")

        root = try XCTUnwrap(drawn("2026-12-22T18:00:00Z", rows))
        XCTAssertEqual(root.children?.map(\.text), [nil, "Bar", "Bar"], "at its end the next takes its place")
        XCTAssertEqual(root.children?[0].countsUp, false)

        XCTAssertEqual(try drawn("2026-12-24T12:00:00Z", rows)?.text, "No shifts")
    }

    func testItDrawsAtEveryChange() throws {
        let dates = CmsWidgetTimeline.dates(try nextShift(), rows: rows, now: now, calendar: utc)
        XCTAssertEqual(dates, ["2026-12-22T09:00:00Z", "2026-12-22T10:00:00Z", "2026-12-22T18:00:00Z", "2026-12-23T00:00:00Z",
                               "2026-12-23T10:00:00Z", "2026-12-24T00:00:00Z", "2026-12-24T10:00:00Z", "2026-12-24T12:00:00Z"].map(at),
                       "each start and end, a day before the start, and midnights")
    }

    func testDaysAwayAreCountedAsPeopleCountThem() throws {
        XCTAssertEqual(CmsWidgetTimeline.days(from: at("2026-12-22T09:58:00Z"), to: at("2026-12-24T09:53:00Z"), calendar: utc), 2)
        XCTAssertEqual(CmsWidgetTimeline.days(from: at("2026-12-22T23:30:00Z"), to: at("2026-12-24T00:30:00Z"), calendar: utc), 2)
        XCTAssertEqual(CmsWidgetTimeline.days(from: at("2026-12-22T08:00:00Z"), to: at("2026-12-23T21:00:00Z"), calendar: utc), 1)
        // So the number changes at each midnight before a shift days away.
        let far = ["shift": [["starts": CmsJSON.string("2026-12-26T10:00:00Z"), "ends": .string("2026-12-26T18:00:00Z")]]]
        XCTAssertEqual(CmsWidgetTimeline.dates(try nextShift(), rows: far, now: now, calendar: utc),
                       ["2026-12-22T09:00:00Z", "2026-12-23T00:00:00Z", "2026-12-24T00:00:00Z", "2026-12-25T00:00:00Z",
                        "2026-12-25T10:00:00Z", "2026-12-26T00:00:00Z", "2026-12-26T10:00:00Z", "2026-12-26T18:00:00Z"].map(at))
    }

    func testCloseMomentsKeepTheLaterAnswer() throws {
        let rows: [String: [[String: CmsJSON]]] = ["shift": [
            ["job": .string("A"), "starts": .string("2026-12-22T08:00:00Z"), "ends": .string("2026-12-22T09:30:00Z")],
            ["job": .string("B"), "starts": .string("2026-12-22T09:30:20Z"), "ends": .string("2026-12-22T11:00:00Z")],
        ]]
        let dates = CmsWidgetTimeline.dates(try nextShift(), rows: rows, now: now, calendar: utc)
        XCTAssertEqual(Array(dates.prefix(3)), ["2026-12-22T09:00:00Z", "2026-12-22T09:30:00Z", "2026-12-22T09:31:00Z"].map(at))
    }

    func testManyRowsStayWithinTheLimit() throws {
        let many = (0..<50).map { i in
            ["job": CmsJSON.string("\(i)"), "starts": .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(Double(i) * 7200 + 600))),
             "ends": .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(Double(i) * 7200 + 4200)))]
        }
        let dates = CmsWidgetTimeline.dates(try nextShift(), rows: ["shift": many], now: now, calendar: utc)
        XCTAssertEqual(dates.count, CmsWidgetTimeline.maxEntries)
        XCTAssertEqual(dates, dates.sorted())
    }

    func testATimeIsLeftOutWithNoValueAndOnPages() throws {
        let tree = try json(#"{ "kind": "time", "until": "{starts}", "fallback": { "kind": "text", "text": "later" } }"#)
        XCTAssertNil(CmsWidgetTimeline.resolve(tree, at: now))
        XCTAssertEqual(CmsPrimitives.resolve(tree, row: ["starts": .string("2026-12-22T10:00:00Z")]).root?.text, "later",
                       "a page doesn't draw it yet, so it uses the fallback")
        XCTAssertFalse(CmsPrimitives.capabilities.contains("node.time"))
    }

    func testTimesInTextAreTheViewersAndFormatsApply() throws {
        let tree = try json(#"{ "kind": "text", "text": "{starts|yyyy-MM-dd HH:mm}" }"#)
        let zoned = CmsWidgetTimeline.resolve(tree, row: ["starts": .string("2026-07-01T10:00:00Z")], at: now)?.text
        XCTAssertNotNil(zoned)
        XCTAssertEqual(CmsWidgetTimeline.resolve(tree, row: ["starts": .string("2026-07-01 10:00:00")], at: now)?.text, zoned,
                       "a time with no zone is UTC, as the countdown reads it")
    }

    func testTheSampleIsMadeRealFromNow() throws {
        let sample = try nextShift().sampleRows(now: now)
        XCTAssertEqual(sample["shift"]?.first?["starts"], .string("2026-12-22T12:00:00Z"))
        XCTAssertEqual(sample["shift"]?.first?["job"], .string("Cafe"))
    }

    func testTheStoreWritesOnlyAChangeAndForgets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CmsWidgetStore(root: root, siteId: "cms_a")
        var snapshot = CmsWidgetSnapshot(declaration: .object(["slug": .string("s")]), rows: rows, light: ["text": "#000000FF"], dark: [:], linkBase: "app://ripul-page/")
        XCTAssertNil(store.read("s"))
        XCTAssertTrue(try store.write(snapshot, slug: "s"))
        XCTAssertFalse(try store.write(snapshot, slug: "s"), "the same again is not written, so nothing is reloaded")
        XCTAssertEqual(store.read("s"), snapshot)
        XCTAssertNil(CmsWidgetStore(root: root, siteId: "cms_b").read("s"))
        snapshot.version = CmsWidgetSnapshot.currentVersion + 1
        XCTAssertTrue(try store.write(snapshot, slug: "s"))
        XCTAssertNil(store.read("s"), "a newer shape is not guessed at")
        store.clear()
        XCTAssertNil(store.read("s"))
    }

    func testTheLookComesFromTheSnapshotOrTheBuild() throws {
        let json = try JSONDecoder().decode(CmsJSON.self, from: Data(#"""
        {"slug": "s", "look": {"light": {"primary": "#6F2D80"}, "fonts": {"bold": "AvenirNext-Bold"}}}
        """#.utf8))
        let built = CmsWidgetLook(json)
        XCTAssertEqual(built.light, ["primary": "#6F2D80"])
        XCTAssertEqual(built.dark, built.light, "with no dark colours, light serves both")
        XCTAssertEqual(built.fonts, ["bold": "AvenirNext-Bold"])
        XCTAssertEqual(CmsWidgetLook(nil), CmsWidgetLook())
        let own = CmsWidgetLook(try JSONDecoder().decode(CmsJSON.self, from: Data(#"""
        {"slug": "s", "colors": {"primary": "#82318F"}, "look": {"light": {"primary": "#6F2D80", "accent": "#12CEA8"}}}
        """#.utf8)))
        XCTAssertEqual(own.light, ["primary": "#82318F", "accent": "#12CEA8"], "a widget's own colour is over the site's")
        XCTAssertEqual(own.dark, own.light)

        // A snapshot an earlier build left has no fonts, and still reads.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            CmsWidgetSnapshot(declaration: json, rows: [:], light: ["text": "#000000FF"], dark: [:], linkBase: nil,
                              fonts: ["bold": "AvenirNext-Bold"]))) as? [String: Any])
        XCTAssertNotNil(old.removeValue(forKey: "fonts"))
        let read = try JSONDecoder().decode(CmsWidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(read.look, CmsWidgetLook(light: ["text": "#000000FF"]))
    }

    func testASourceKeepsOnlyTheRowsItsFilterAllows() throws {
        let widget = try XCTUnwrap(CmsWidgetDeclaration(json(#"""
        { "slug": "s", "data": { "running": { "query": "clock", "max": 1, "filter": { "column": "state", "in": ["Started", "Break"] } },
                                 "all": { "query": "clock", "max": 2 } } }
        """#)))
        let rows: [[String: CmsJSON]] = ["Ended", "Break", "Started"].map { ["state": .string($0)] }
        XCTAssertEqual(widget.data["running"]?.kept(rows), [["state": .string("Break")]], "the most rows is of those kept")
        XCTAssertEqual(widget.data["all"]?.kept(rows).count, 2)
    }

    /// A list beside its first row, as a rota has: the second shift on, how many more, and the day in words.
    func testASourceCanBePartOfAnother() throws {
        let rota = try XCTUnwrap(CmsWidgetDeclaration(json(#"""
        { "slug": "rota", "data": { "shift": { "query": "upcoming", "from": "starts", "until": "ends" },
                                    "second": { "of": "shift", "skip": 1 }, "rest": { "of": "shift", "skip": 2 } },
          "layouts": { "medium": { "kind": "stack", "children": [
            { "kind": "text", "text": "{shift.job} {shift.starts|days}" },
            { "kind": "text", "text": "{second.job} {second.starts|days}", "when": { "rows": "second" } },
            { "kind": "text", "text": "Tap to add", "when": { "rows": "second", "empty": true } },
            { "kind": "text", "text": "+{rest.count} more" } ] } } }
        """#)))
        XCTAssertEqual(rota.queries, ["upcoming"], "a part is not asked for by itself")
        func texts(_ time: String) -> [String?]? {
            CmsWidgetTimeline.resolve(rota, rows: rows, family: "medium", at: at(time))?.children?.map(\.text)
        }
        XCTAssertEqual(texts("2026-12-22T09:00:00Z"), ["Cafe Today", "Bar In 2 days", "+0 more"])
        XCTAssertEqual(texts("2026-12-23T09:00:00Z"), ["Bar Tomorrow", "Tap to add", "+0 more"], "it moves up when the first ends")
    }

    func testBarsAreSharesOfTheTallest() throws {
        let tree = try json(#"""
        { "kind": "bars", "rows": "week", "value": "hours", "label": "{day}", "color": "{color}", "barWidth": 4 }
        """#)
        func bars(_ hours: [CmsJSON]) -> [CmsPrimitive.Bar]? {
            let week = zip(["M", "T", "W"], hours).map { ["day": .string($0), "hours": $1, "color": .string($0 == "W" ? "error" : "accent")] as [String: CmsJSON] }
            return CmsWidgetTimeline.resolve(tree, rows: ["week": week], at: now)?.bars
        }
        let drawn = bars([.number(8), .string("4"), .null])
        XCTAssertEqual(drawn?.map(\.share), [1, 0.5, 0], "a number may arrive as text, and nothing is no bar")
        XCTAssertEqual(drawn?.map(\.label), ["M", "T", "W"])
        XCTAssertEqual(drawn?.map(\.color), [.role(.accent), .role(.accent), .role(.error)])
        XCTAssertEqual(bars([.number(0), .number(0), .number(0)])?.map(\.share), [0, 0, 0])
        XCTAssertNil(CmsWidgetTimeline.resolve(tree, at: now), "nothing to draw with no rows")
        XCTAssertFalse(CmsPrimitives.capabilities.contains("node.bars"))
    }

    func testAPersonsChoicePicksTheRows() throws {
        let pay = try XCTUnwrap(CmsWidgetDeclaration(json(#"""
        { "slug": "pay", "data": { "pay": { "query": "paydays" }, "tips": { "query": "tips" } },
          "options": [ { "id": "job", "rows": "pay", "value": "job_id", "title": "job" } ],
          "layouts": { "small": { "kind": "stack", "children": [
            { "kind": "text", "text": "{pay.job} {pay.net}" }, { "kind": "bars", "fromColumn": "pay.week", "value": "h" } ] } } }
        """#)))
        func row(_ id: Double, _ job: String, _ net: String) -> [String: CmsJSON] {
            ["job_id": .number(id), "job": .string(job), "net": .string(net), "note": .string("x"),
             "week": .array([.object(["h": .number(4)]), .object(["h": .number(8)])])]
        }
        let rows = ["pay": [row(21, "Cafe", "£80"), row(22, "Bar", "£60"), row(21, "Cafe", "£90")], "tips": [["amount": CmsJSON.number(3)]]]
        XCTAssertEqual(pay.choices(pay.options[0], in: rows).map { "\($0.id) \($0.title)" }, ["21 Cafe", "22 Bar"])
        func drawn(_ picks: [String: String]) -> CmsPrimitive? {
            CmsWidgetTimeline.resolve(pay, rows: pay.chosen(picks, in: rows), family: "small", at: now)
        }
        XCTAssertEqual(drawn(["job": "22"])?.children?.first?.text, "Bar £60")
        XCTAssertEqual(drawn([:])?.children?.first?.text, "Cafe £80", "the first until one is chosen")
        XCTAssertEqual(drawn(["job": "99"])?.children?.first?.text, "Cafe £80", "a job that is gone")
        XCTAssertEqual(drawn([:])?.children?.last?.bars.map(\.share), [0.5, 1], "bars may come from a list in the row")
        XCTAssertEqual(pay.chosen(["job": "22"], in: rows)["tips"]?.count, 1, "a source without the column is left alone")
        XCTAssertEqual(pay.kept(rows["pay"]!, of: pay.data["pay"]!).first.map { Set($0.keys) }, ["job_id", "job", "net", "week"])
    }

    /// What the web's checks and tools allow is what is drawn here
    /// (`chrome-extension/packages/shared-types/src/cmsWidgets.cases.json`).
    private func shared() throws -> [String: CmsJSON] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("chrome-extension/packages/shared-types/src/cmsWidgets.cases.json")
        return try XCTUnwrap(JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: file)).objectValue)
    }

    func testTheWebAndThePhoneKnowTheSameWidgets() throws {
        let cases = try shared()
        let kinds = try XCTUnwrap(cases["nodeKinds"]?.arrayValue).compactMap(\.stringValue)
        XCTAssertEqual(CmsWidgetTimeline.supported, Set([CmsPrimitives.capability] + kinds.map { "node.\($0)" }))

        let widget = try XCTUnwrap(CmsWidgetDeclaration(cases["widget"]))
        XCTAssertEqual(widget.kind, "RotaMedium")
        XCTAssertEqual(widget.queries, ["upcoming_shifts", "week_records"])
        XCTAssertEqual(widget.data["second"]?.of, "shift")
        XCTAssertEqual(widget.data["shift"]?.refetchWith, ["my_shifts"])
        XCTAssertEqual(widget.options.map(\.id), ["job"])
        XCTAssertEqual(widget.open?.objectValue?["page"]?.stringValue, "shifts")
        XCTAssertEqual(widget.colors, ["primary": "#82318F"])
        XCTAssertNotNil(widget.signedOut)

        let rows = widget.sampleRows(now: now)
        let small = try XCTUnwrap(CmsWidgetTimeline.resolve(widget, rows: rows, family: "small", at: now))
        XCTAssertEqual(small.children?.map(\.kind), ["text", "time", "text"])
        XCTAssertEqual(small.children?[2].text, "Today at Example shop")
        let medium = try XCTUnwrap(CmsWidgetTimeline.resolve(widget, rows: rows, family: "medium", at: now))
        XCTAssertEqual(medium.children?.map(\.kind), ["text", "bars", "image"], "one shift, so no second")
        XCTAssertEqual(medium.children?[1].bars.map(\.label), ["M"])
    }

    func testAControlCenterButtonShowsTheFirstStateThatHolds() throws {
        let cases = try XCTUnwrap(shared().object("control")), moment = at(try XCTUnwrap(cases.string("at")))
        let button = try XCTUnwrap(CmsWidgetDeclaration(cases["widget"]))
        XCTAssertEqual(button.control?.isToggle, true)
        XCTAssertNil(CmsWidgetTimeline.control(try nextShift(), rows: rows, at: now), "a widget with layouts")
        // The example's times are the ones a phone in London shows.
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let half = clock.string(from: at("2026-12-23T09:30:00Z"))
        let shows = try XCTUnwrap(cases["shows"]?.arrayValue?.compactMap(\.objectValue))
        XCTAssertEqual(shows.count, 3)
        for one in shows {
            let about = one.string("about") ?? "", want = try XCTUnwrap(one.object("shows"))
            let rows = try XCTUnwrap(one.object("rows")).mapValues { $0.arrayValue?.compactMap(\.objectValue) ?? [] }
            // Only what the button names reaches it.
            let left = rows.reduce(into: rows) { out, source in out[source.key] = button.kept(source.value.map { $0.merging(["rate": .number(12)]) { own, _ in own } }, of: button.data[source.key]!) }
            XCTAssertTrue(left.values.joined().allSatisfy { $0["rate"] == nil }, about)
            let face = try XCTUnwrap(CmsWidgetTimeline.control(button, rows: left, at: moment), about)
            XCTAssertEqual(face.title.isEmpty ? cases.object("widget")?.string("name") : face.title, want.string("title"), about)
            XCTAssertEqual(face.text, want.string("text")?.replacingOccurrences(of: "09:30", with: half), about)
            XCTAssertEqual(face.isOn, want.bool("on"), about)
            XCTAssertEqual(face.symbol, want.string("icon"), about)
            XCTAssertEqual(face.asset, want.string("asset"), about)
            let url = try XCTUnwrap(face.link?.url(base: "shop://ripul-page/"), about)
            XCTAssertEqual(url.absoluteString.removingPercentEncoding, want.string("opens"), about)
            // The app takes it back as this button's own.
            XCTAssertNotNil(button.offer(try XCTUnwrap(CmsWidgetLink(url: url))), about)
        }
    }

    func testTheAppFindsItsWidgetsInTheSiteItLoads() throws {
        for site in [#"{ "cms": { "pages": [{ "id": "p", "slug": "home", "title": "Home", "bodyType": "blocks" }], "widgets": [{ "slug": "rota" }] } }"#,
                     #"{ "id": "cms_1", "pages": [{ "id": "p", "slug": "home", "title": "Home", "bodyType": "blocks" }], "widgets": [{ "slug": "rota" }] }"#] {
            let snapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: Data(site.utf8)))
            XCTAssertEqual(snapshot.widgets, [.object(["slug": .string("rota")])])
        }
    }

    func testTheLookIsTheSitesTheme() throws {
        let theme = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(#"""
        { "palette": { "primary": "#6F2D80" }, "typography": { "fontFamily": "Avenir Next, sans-serif" } }
        """#.utf8))
        let look = CmsWidgetLook(theme: theme)
        XCTAssertEqual(look.light["primary"], "#6F2D80FF")
        XCTAssertEqual(look.light.count, CmsPaletteRole.allCases.count)
        XCTAssertNotEqual(look.dark["paper"], look.light["paper"])
        XCTAssertEqual(look.fonts, ["regular": "AvenirNext-Regular", "medium": "AvenirNext-Medium", "semibold": "AvenirNext-DemiBold", "bold": "AvenirNext-Bold"])
        let always = CmsWidgetLook(theme: theme, style: "Light")
        XCTAssertEqual(always.dark, always.light, "an app that is always light has its widgets light on a dark Home Screen")
        XCTAssertNil(CmsWidgetLook(theme: nil).fonts)
    }

    func testOnlyTheColumnsTheLayoutsNameLeaveTheApp() throws {
        let widget = try nextShift(), source = try XCTUnwrap(widget.data["shift"])
        let row: [String: CmsJSON] = ["job": .string("Cafe"), "starts": .string("2026-12-22 10:00:00"),
                                      "ends": .string("2026-12-22 18:00:00"), "rate": .number(12.5), "note": .string("Ask for Sam")]
        XCTAssertEqual(widget.kept([row], of: source).map { Set($0.keys) }, [["job", "starts", "ends"]],
                       "a time it changes at is kept though no layout names it")
    }

    // MARK: Taps

    /// Its tap opens the order it shows. The medium one opens the shop's list, and its parcel by itself.
    private func order() throws -> CmsWidgetDeclaration {
        try XCTUnwrap(CmsWidgetDeclaration(json(#"""
        { "slug": "order", "data": { "order": { "query": "orders", "until": "due" } },
          "layouts": { "small": { "kind": "text", "text": "{order.title}" },
            "medium": { "kind": "row", "tap": { "open": { "page": "orders", "choose": { "shops": "{order.shop_id}", "period": "thisWeek" } } },
              "children": [ { "kind": "text", "text": "Track", "tap": { "open": { "page": "parcel", "query": "parcels", "params": { "code": "{order.parcel}" } } } } ] } },
          "open": { "page": "order", "query": "orders", "params": { "id": "{order.id}", "view": "short" } } }
        """#)))
    }

    private let orders: [String: [[String: CmsJSON]]] = ["order": [
        ["id": .number(12), "shop_id": .number(3), "title": .string("Tea"), "parcel": .string("a&b c"), "due": .string("2026-12-22 10:00:00")],
        ["id": .number(13), "shop_id": .number(4), "title": .string("Jam"), "due": .string("2026-12-23 10:00:00")],
    ]]

    private func tap(_ family: String, _ time: String, _ rows: [String: [[String: CmsJSON]]]) throws -> CmsWidgetLink? {
        let widget = try order(), root = CmsWidgetTimeline.resolve(widget, rows: rows, family: family, at: at(time))
        return CmsWidgetTimeline.link(widget, root: root, rows: rows, family: family, at: at(time))
    }

    func testATapSaysWhatTheWidgetShows() throws {
        let first = try XCTUnwrap(tap("small", "2026-12-22T09:00:00Z", orders))
        XCTAssertEqual(first.page, "order")
        XCTAssertEqual(first.query, "orders")
        XCTAssertEqual(first.row, ["id": .number(12), "view": .string("short")], "a number stays one")
        XCTAssertEqual(try tap("small", "2026-12-22T11:00:00Z", orders)?.row["id"], .number(13), "the next order took its place")
        XCTAssertNil(try tap("small", "2026-12-24T09:00:00Z", orders), "with none, the page would wait for ever: only open the app")

        let list = try XCTUnwrap(tap("medium", "2026-12-22T09:00:00Z", orders))
        XCTAssertEqual(list.page, "orders", "the size's own")
        XCTAssertNil(list.query)
        XCTAssertEqual(list.choices, ["shops": "3", "period": "thisWeek"])

        let plain = CmsWidgetTimeline.link(try nextShift(), root: nil, rows: [:], family: "medium", at: now)
        XCTAssertEqual(plain?.url(base: "shop://ripul-page/")?.absoluteString, "shop://ripul-page/shifts")
    }

    func testATapComesBackFromItsAddressAsItWas() throws {
        let medium = CmsWidgetTimeline.resolve(try order(), rows: orders, family: "medium", at: now)
        let part = try XCTUnwrap(medium?.children?.first)
        let parcel = CmsWidgetLink(part.tap?.objectValue?["open"], from: part.row ?? [:])
        XCTAssertEqual(parcel?.row, ["code": .string("a&b c")])
        for link in [parcel, try tap("small", "2026-12-22T09:00:00Z", orders), try tap("medium", "2026-12-22T09:00:00Z", orders), CmsWidgetLink(page: "orders")] {
            let link = try XCTUnwrap(link), url = try XCTUnwrap(link.url(base: "shop://ripul-page/"))
            XCTAssertEqual(CmsWidgetLink(url: url), link, url.absoluteString)
        }
        XCTAssertNil(CmsWidgetLink(url: URL(string: "https://example.com/orders")!))
        XCTAssertEqual(CmsWidgetLink(url: URL(string: "shop://ripul-page/orders?with=nonsense")!), CmsWidgetLink(page: "orders"))
    }

    /// Anything can open an app's link, so only what a widget of the site would say is taken from it.
    func testOnlyTheSitesOwnTapsAreBelieved() throws {
        let widget = try order()
        func link(_ page: String, _ with: String) throws -> CmsWidgetLink {
            var parts = URLComponents(string: "shop://ripul-page/\(page)")!
            parts.queryItems = [URLQueryItem(name: "with", value: with)]
            return try XCTUnwrap(CmsWidgetLink(url: parts.url!))
        }
        XCTAssertNotNil(widget.offer(try link("order", #"{"query":"orders","row":{"id":99}}"#)))
        XCTAssertNotNil(widget.offer(try link("parcel", #"{"query":"parcels","row":{"code":"x"}}"#)), "a part's")
        XCTAssertNotNil(widget.offer(try link("orders", #"{"choose":{"shops":"9"}}"#)))
        XCTAssertNil(widget.offer(try link("order", #"{"query":"orders","row":{"id":99,"title":"Call us"}}"#)))
        XCTAssertNil(widget.offer(try link("order", #"{"query":"people","row":{"id":99}}"#)))
        XCTAssertNil(widget.offer(try link("orders", #"{"choose":{"staff":"9"}}"#)))
        XCTAssertNil(widget.offer(try link("basket", #"{"query":"orders","row":{"id":99}}"#)))
    }

    /// A clock: one tap on "Start" starts the shift, at the next one's job or else the first job.
    private func clock() throws -> CmsWidgetDeclaration {
        func start(_ job: String) -> String {
            #"{ "open": { "page": "clock", "run": "clock_in", "inputs": { "job_id": "\#(job)", "role": "usual" }, "when": { "rows": "current", "empty": true } } }"#
        }
        return try XCTUnwrap(CmsWidgetDeclaration(json("""
        { "slug": "clock", "data": { "running": { "query": "current" }, "shift": { "query": "upcoming", "from": "starts", "until": "ends" }, "first": { "query": "jobs" } },
          "layouts": { "small": { "kind": "stack", "children": [
            { "kind": "text", "text": "In", "when": { "rows": "running" } },
            { "kind": "stack", "when": { "rows": "running", "empty": true }, "children": [
              { "kind": "text", "text": "Start", "when": { "rows": "shift" }, "tap": \(start("{shift.job_id}")) },
              { "kind": "text", "text": "Start", "when": { "rows": "shift", "empty": true }, "tap": \(start("{first.id}")) } ] } ] } },
          "open": { "page": "clock" } }
        """)))
    }

    func testOneTapCanRunWhatThePageWould() throws {
        let clock = try clock()
        func tap(_ rows: [String: [[String: CmsJSON]]]) -> CmsWidgetLink? {
            let root = CmsWidgetTimeline.resolve(clock, rows: rows, family: "small", at: now)
            return CmsWidgetTimeline.link(clock, root: root, rows: rows, family: "small", at: now)
        }
        let shift: [String: CmsJSON] = ["job_id": .number(7), "starts": .string("2026-12-22T10:00:00Z"), "ends": .string("2026-12-22T18:00:00Z")]
        // iOS gives a small widget one tap, so the part shown that has one speaks for all of it.
        let next = try XCTUnwrap(tap(["shift": [shift], "first": [["id": .number(3)]]]))
        XCTAssertEqual(next.run, "clock_in")
        XCTAssertEqual(next.inputs, ["job_id": .number(7), "role": .string("usual")])
        XCTAssertEqual(tap(["first": [["id": .number(3)]]])?.inputs["job_id"], .number(3))
        XCTAssertEqual(tap(["running": [["id": .number(1)]], "shift": [shift]]), CmsWidgetLink(page: "clock"), "nothing to start: the widget's own")
        XCTAssertEqual(tap([:]), CmsWidgetLink(page: "clock"), "no job to start at, so it is done on the page")

        // The secret goes only with a link that runs something, and comes back with it.
        let base = try XCTUnwrap(CmsWidgetLink.base("shop://ripul-page/", key: "5EC-RET"))
        let url = try XCTUnwrap(next.url(base: base)), back = try XCTUnwrap(CmsWidgetLink(url: url))
        XCTAssertEqual(back.key, "5EC-RET")
        XCTAssertEqual(back.run, next.run)
        XCTAssertEqual(back.inputs, next.inputs)
        XCTAssertEqual(CmsWidgetLink(page: "clock").url(base: base)?.absoluteString, "shop://ripul-page/clock")
        XCTAssertNil(try XCTUnwrap(CmsWidgetLink(url: XCTUnwrap(next.url(base: "shop://ripul-page/")))).key)
        XCTAssertNil(CmsWidgetLink.base(nil, key: "5EC-RET"), "an app with no scheme of its own")

        // The site says when it applies. An action no widget of it has is nobody's.
        XCTAssertEqual(clock.offer(back)?["when"], .object(["rows": .string("current"), "empty": .bool(true)]))
        var other = back
        other.run = "delete_job"
        XCTAssertNil(clock.offer(other))
        other = back
        other.inputs["note"] = .string("x")
        XCTAssertNil(clock.offer(other))
    }

    func testTheColumnsATapNamesLeaveTheAppToo() throws {
        let widget = try order(), source = try XCTUnwrap(widget.data["order"])
        let row = orders["order"]![0].merging(["price": .number(4)]) { own, _ in own }
        XCTAssertEqual(widget.kept([row], of: source).map { Set($0.keys) }, [["id", "shop_id", "title", "parcel", "due"]])
    }
}
