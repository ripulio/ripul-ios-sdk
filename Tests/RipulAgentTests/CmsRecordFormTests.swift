import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulRepoNavigator
@testable import RipulUI
#if os(iOS)
import UIKit
#endif

/// The record form (docs/plans/cms-record-form.md): its layout and computed
/// values decoded, the expression language, formats and templates, list
/// inputs, a draft filled from a row, and what is sent.
final class CmsRecordFormTests: XCTestCase {
    private func json<T: Decodable>(_ type: T.Type, _ s: String) -> T {
        try! JSONDecoder().decode(type, from: Data(s.utf8))
    }

    func testDecimalPadCanPreserveExactTextWithoutChangingNumericInputs() {
        var units = CmsActionInputDef(name: "units", type: "string", required: true)
        XCTAssertFalse(units.usesDecimalPad)
        units.look = "decimal"
        let quantity = CmsActionInputDef(name: "quantity", type: "float")
        XCTAssertTrue(units.usesDecimalPad)
        XCTAssertTrue(quantity.usesDecimalPad)
        for text in ["1.500", "1,75", "1e2"] {
            let checked = CmsActionForm.validate([units, quantity], draft: ["units": .text(text), "quantity": .text("1,75")])
            XCTAssertTrue(checked.ready)
            XCTAssertEqual(checked.values["units"], .string(text))
            XCTAssertEqual(checked.values["quantity"], .number(1.75))
        }
    }

    func testLocalEditorValidatesTimestampBoundsBeforeShowingAnEstimate() throws {
        let start = try XCTUnwrap(CmsActionForm.parseTimestamp("2026-05-02T23:30:00+01:00"))
        let end = start.addingTimeInterval(3600)
        let editor = CmsActionForm.LocalEditor(timestampBounds: ["arrival": start...end],
                                               canSave: { $0["arrival"] != nil }) { values in
            if values["booked"] == .bool(true) {
                return .init(canSave: false, message: "Already booked")
            }
            return .init(canSave: true, message: "Available")
        }
        XCTAssertEqual(editor.check([:]), .init(canSave: false))
        for value in ["2026-05-02T22:30:00Z", "2026-05-03T00:30:00+01:00"] {
            XCTAssertEqual(editor.check(["arrival": .string(value)]), .init(canSave: true, message: "Available"))
            XCTAssertEqual(editor.check(["arrival": .string(value), "booked": .bool(true)]),
                           .init(canSave: false, message: "Already booked"))
        }
        for value in ["2026-05-02T22:29:00Z", "2026-05-02T23:31:00Z", "bad"] {
            XCTAssertFalse(editor.check(["arrival": .string(value)]).canSave)
        }
    }

    func testConditionalChoicesKeepValidSelectionAndReplaceOnlyAnUnavailableStrictValue() throws {
        let region = CmsActionInputDef(name: "region", type: "string")
        var method = CmsActionInputDef(name: "method", type: "string", required: true, defaultValue: .string("mail"),
                                       options: .init(choices: [.init(value: "mail"), .init(value: "pickup")], strict: true))
        method.conditional = .init(on: "region", cases: [
            .init(in: ["remote"], options: .init(choices: [.init(value: "mail")], strict: true))
        ])
        var draft: [String: CmsActionForm.Draft] = ["region": .text("local"), "method": .text("pickup")]
        CmsActionForm.reconcileChoices(after: "region", inputs: [region, method], draft: &draft)
        XCTAssertEqual(draft["method"], .text("pickup"))
        draft["region"] = .text("remote")
        XCTAssertFalse(CmsActionForm.validate([region, method], draft: draft).ready)
        let row = CmsActionForm.showValues([region, method], draft: draft)
        XCTAssertEqual(CmsActionForm.resolvedRules(method, row).options?.choices.map(\.value), ["mail"])
        CmsActionForm.reconcileChoices(after: "region", inputs: [region, method], draft: &draft)
        XCTAssertEqual(draft["method"], .text("mail"))
        XCTAssertTrue(CmsActionForm.validate([region, method], draft: draft).ready)
        method.defaultValue = nil
        draft["method"] = .text("pickup")
        CmsActionForm.reconcileChoices(after: "region", inputs: [region, method], draft: &draft)
        XCTAssertEqual(draft["method"], .text(""))
        XCTAssertFalse(CmsActionForm.validate([region, method], draft: draft).ready)
        method.conditional?.cases[0].options?.strict = false
        draft["method"] = .text("pickup")
        CmsActionForm.reconcileChoices(after: "region", inputs: [region, method], draft: &draft)
        XCTAssertEqual(draft["method"], .text("pickup"))
    }

    func testUnconfirmedClockSuggestionAndRecurringWallTimesOnClockChangeDay() throws {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let transition = try XCTUnwrap(london.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        var time = CmsActionInputDef(name: "opening", type: "time", required: true, defaultValue: .string("09:00"))
        let initial = CmsActionForm.initialDraft([time], now: transition, calendar: london)
        XCTAssertEqual(CmsActionForm.validate([time], draft: initial, timeZone: london.timeZone).values["opening"], .string("09:00"))
        time.startEmpty = true
        let empty = CmsActionForm.initialDraft([time], now: transition, calendar: london)
        XCTAssertEqual(empty["opening"], .date(nil))
        XCTAssertFalse(CmsActionForm.validate([time], draft: empty).ready)
        let saved = CmsActionForm.draft([time], values: ["opening": .string("01:30")], now: transition, calendar: london)
        XCTAssertEqual(CmsActionForm.validate([time], draft: saved, timeZone: london.timeZone).values["opening"], .string("01:30"))
    }

    func testDateReviewRequiresTheSavedDateAndAnOfferedRestoreTarget() throws {
        var date = CmsActionInputDef(name: "visit", type: "date", required: true)
        date.dateChoicesFrom = "choices"
        var key = CmsActionInputDef(name: "key", type: "integer")
        key.hidden = true
        let choices = json(CmsJSON.self, """
        {"min":"2026-12-01","max":"2026-12-15","otherLabel":"Another day",
         "options":[{"label":"Monday","date":"2026-12-07"}],
         "review":{"title":"Your appointment","editLabel":"Reschedule","restoreLabel":"Use Monday",
         "current":{"date":"2026-12-09","label":"Wednesday"},"original":{"date":"2026-12-07","label":"Monday"}}}
        """)
        var values: [String: CmsJSON] = ["choices": choices, "visit": .string("2026-12-09")]
        let review = try XCTUnwrap(CmsDateReview(inputs: [date, key], values: values))
        XCTAssertEqual(review.timeline.map(\.label), ["Monday", "Wednesday"])
        XCTAssertEqual(review.field, "visit")
        key.hidden = false
        XCTAssertNil(CmsDateReview(inputs: [date, key], values: values))
        values["visit"] = .string("2026-12-10")
        XCTAssertNil(CmsDateReview(inputs: [date], values: values))
        values["visit"] = .string("2026-12-09")
        var unlisted = try XCTUnwrap(choices.objectValue)
        unlisted["options"] = .array([.object(["date": .string("2026-12-08"), "label": .string("Tuesday")])])
        values["choices"] = .object(unlisted)
        XCTAssertNil(CmsDateReview(inputs: [date], values: values))
        XCTAssertNotNil(CmsDateChoices(values["choices"]))
    }

    func testFutureVisibilityUsesTheTimestampAndOmitsHiddenCheckboxes() throws {
        let rule = CmsShowWhen(input: "when", future: true)
        XCTAssertEqual(try JSONDecoder().decode(CmsShowWhen.self, from: JSONEncoder().encode(rule)), rule)
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(CmsFormSteps.holds(rule, .string("1970-01-01T01:00:01+01:00"), now: now))
        XCTAssertFalse(CmsFormSteps.holds(rule, .string("1970-01-01T00:00:00Z"), now: now))
        XCTAssertFalse(CmsFormSteps.holds(rule, .string("1969-12-31T23:59:59Z"), now: now))
        let past = CmsShowWhen(input: "when", future: false)
        XCTAssertTrue(CmsFormSteps.holds(past, .string("1970-01-01T00:00:00Z"), now: now))
        for condition in [rule, past] {
            XCTAssertFalse(CmsFormSteps.holds(condition, nil, now: now))
            XCTAssertFalse(CmsFormSteps.holds(condition, .string("unknown"), now: now))
        }

        var flag = CmsActionInputDef(name: "reminder", type: "boolean")
        flag.look = "checkbox"
        flag.showWhen = rule
        let inputs = [CmsActionInputDef(name: "when", type: "timestamp"), flag]
        var draft = CmsActionForm.initialDraft(inputs)
        draft["reminder"] = .bool(true)
        draft["when"] = .date(Date().addingTimeInterval(3600))
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: draft).values["reminder"], .bool(true))
        draft["when"] = .date(Date().addingTimeInterval(-3600))
        XCTAssertNil(CmsActionForm.validate(inputs, draft: draft).values["reminder"])
        draft["when"] = .date(nil)
        XCTAssertNil(CmsActionForm.validate(inputs, draft: draft).values["reminder"])
    }

    private var durationInput: CmsActionInputDef {
        json(CmsActionInputDef.self, #"""
        {"name":"pauses","type":"list","fields":[
           {"name":"elapsed","type":"integer","unit":"seconds","defaultValue":1800},
           {"name":"billable","type":"boolean","defaultValue":false},
           {"name":"kind","type":"string","hidden":true,"defaultValue":"duration"}],
         "removedItems":{"flag":"deleted"},
         "durationList":{"seconds":"elapsed","flag":"billable","offLabel":"Free","onLabel":"Billable",
             "presets":[5,10,20],"windowStart":"arrival","windowEnd":"departure",
             "startField":"from","endField":"to","startLabel":"From","endLabel":"To",
             "timedDefaults":{"kind":"timed"}}}
        """#)
    }

    /// A shift moved to another day takes its timed breaks with it, at the same hours, over a change of the clocks too.
    func testTimedItemsGoToTheDayTheirPeriodMovesTo() throws {
        let spec = try XCTUnwrap(durationInput.durationList)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        func at(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }
        let timed: [String: CmsJSON] = ["id": .number(7), "elapsed": .number(1800), "billable": .bool(false),
                                        "from": .string("2026-10-24T12:00:00Z"), "to": .string("2026-10-24T12:30:00Z")]
        let plain: [String: CmsJSON] = ["elapsed": .number(900), "billable": .bool(true)]
        let start = try at("2026-10-24T08:00:00Z"), monday = try at("2026-10-26T09:30:00Z"), later = try at("2026-10-24T10:00:00Z")
        let moved = try XCTUnwrap(spec.moved([timed, plain], from: start, to: monday, calendar: calendar))
        XCTAssertEqual(moved[0]["from"], .string("2026-10-26T13:00:00Z"), "one o'clock on both days")
        XCTAssertEqual(moved[0]["to"], .string("2026-10-26T13:30:00Z"))
        XCTAssertEqual(moved[0]["id"], .number(7))
        XCTAssertEqual(moved[1], plain)
        XCTAssertNil(spec.moved([timed], from: start, to: later, calendar: calendar), "the same day, so it stays at its hours")
        XCTAssertNil(spec.moved([plain], from: start, to: monday, calendar: calendar))
    }

    func testSummaryAmountPromptAcceptsZeroWithoutPermittingZeroExtras() {
        XCTAssertEqual(CmsAmountList.promptValue(" £12.5 ", prefix: "£"), "12.50")
        XCTAssertEqual(CmsAmountList.promptValue("0", prefix: "£"), "0.00")
        XCTAssertEqual(CmsAmountList.promptValue("1,25", prefix: nil), "1.25")
        XCTAssertEqual(CmsAmountList.promptValue("1,200", prefix: "£"), "1200.00")
        XCTAssertNil(CmsAmountList.minorUnits("0.00"))
        for bad in ["", "£", "-", "-0.01", "££1", "£ 2.001", "1.0.1", "1.200", "2e3", "21474836.48"] {
            XCTAssertNil(CmsAmountList.promptValue(bad, prefix: "£"), bad)
        }
    }

    /// A great many icons stand under headings of their own, and a search finds one by its name or all of a heading's by the heading's.
    func testAGridsChoicesStandUnderTheirHeadings() throws {
        let written = try JSONDecoder().decode(CmsColumnOptions.self, from: Data(#"""
        { "strict": true, "choices": [
          { "value": "fork.knife", "label": "Fork and knife", "group": "Food & hospitality" }, { "value": "auto", "label": "Automatic" },
          { "value": "bag.fill", "label": "Bag", "group": "Retail" }, { "value": "mug.fill", "label": "Mug", "group": "Food & hospitality" }, { "value": "none", "group": "" } ] }
        """#.utf8))
        let options = written.choices.map(CmsFormChoice.init(column:))
        func said(_ sought: String) -> [String] { CmsChoiceGrid.headed(options, sought: sought).map { ($0.heading ?? "-") + ": " + $0.options.map(\.value).joined(separator: " ") } }
        XCTAssertEqual(said(""), ["-: auto none", "Food & hospitality: fork.knife mug.fill", "Retail: bag.fill"])
        XCTAssertEqual(said(" mug "), ["Food & hospitality: mug.fill"])
        XCTAssertEqual(said("food"), ["Food & hospitality: fork.knife mug.fill"])
        XCTAssertEqual(said("spaceship"), [])
    }

    func testAmountMenuReordersRegisteredChoicesWithoutChangingReceiptKinds() throws {
        let field = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"""
        {"name":"charges","type":"list","listEditor":"charges","amountMenu":[
          {"label":"Delivery","symbol":"box.truck","items":[
            {"option":"post","label":"Postage"},{"option":"rush","symbol":"bolt"}]},
          {"option":"other"}
        ]}
        """#.utf8))
        let spec = CmsAmountList(options: [.init("other", title: "Other", symbol: "pencil", presentation: .named),
                                            .init("post", title: "Mail", symbol: "envelope")],
                                 editTitle: "Charge", symbol: "£",
                                 menuOptions: [.init("rush", title: "Express", symbol: "timer", presentation: .sheet)])
        XCTAssertEqual(spec.flatOptions.map(\.id), ["other", "post"])
        XCTAssertEqual(spec.menu(field.amountMenu, calculation: nil), [
            .group("Delivery", symbol: "box.truck", items: [
                .init("post", title: "Postage", symbol: "", defaultName: "Mail"),
                .init("rush", title: "Express", symbol: "bolt", presentation: .sheet)
            ]), .option(spec.flatOptions[0])
        ])
        let line = try XCTUnwrap(spec.item(kind: "rush", name: "Urgent", amount: "4.50"))
        let changed = CmsJSON.array([.object(["option": .string("post")])])
        XCTAssertEqual(spec.menu(changed, calculation: nil), [.option(spec.flatOptions[1])])
        XCTAssertEqual(spec.decode([line.row]), [line])
        XCTAssertNil(spec.item(kind: "post", name: "", amount: "1", replacing: line))
        XCTAssertEqual(try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(field)), field)
    }

    func testAmountMenuSkipsEmptyGroupsDuplicatesAndUnavailableCalculations() throws {
        let option = CmsAmountList.Option("delivery", title: "Delivery", symbol: "car")
        let spec = CmsAmountList(options: [option], editTitle: "Charge", symbol: "£")
        let disabled = CmsAmountList.Calculation(option: .init("rental", title: "Rental", symbol: "bicycle"),
                                                 context: [:], price: { $0 }, detail: { _ in "" }, editor: nil)
        let entry: CmsJSON = .object(["option": .string("delivery")])
        let unknown: CmsJSON = .object(["option": .string("invented")])
        let unavailable: CmsJSON = .object(["option": .string("rental")])
        let group: CmsJSON = .object(["label": .string("Extras"), "items": .array([unknown, unavailable, entry])])
        XCTAssertEqual(spec.menu(.array([entry, group, unknown]), calculation: disabled), [.option(option)])
        XCTAssertNil(spec.item(kind: "invented", name: "Outside", amount: "5"))
        XCTAssertNil(spec.menu(.array([unknown, unavailable]), calculation: disabled))
        XCTAssertNil(spec.menu(nil, calculation: disabled))
        let action = try JSONDecoder().decode(CmsActionConfigDef.self, from: Data(#"""
        {"inputs":[{"name":"charges","type":"list","listEditor":"charges","amountMenu":"bad"}]}
        """#.utf8))
        let field = try XCTUnwrap(action.inputs?.first)
        XCTAssertEqual(field.listEditor, "charges")
        XCTAssertNil(spec.menu(field.amountMenu, calculation: disabled))
    }

    func testCalculatedRentalLinesLeaveFixedChargesAndTheirOrderAlone() throws {
        let spec = CmsAmountList(options: [.init("delivery", title: "Delivery", symbol: "car")],
                                 editTitle: "Charge", symbol: "£")
        let delivery = try XCTUnwrap(spec.item(kind: "delivery", name: "", amount: "4.80")).row
        func rental(_ id: String, days: Double) -> CmsAmountList.Row {
            ["kind": .string("rental"), "name": .string("Bike"), "id": .string(id), "days": .number(days)]
        }
        let rows = [rental("A", days: 2), delivery, rental("B", days: 3)]
        let rate = CmsAmountList.Calculation(option: .init("rental", title: "Rental", symbol: "bicycle"),
                                              context: [:], price: { rentals in
            XCTAssertEqual(rentals.compactMap { $0.string("id") }, ["A", "B"])
            return try rentals.map { item in
                var priced = item
                priced["minorUnits"] = .number(try XCTUnwrap(item.double("days")) * 1250)
                return priced
            }
        }, detail: { ($0["days"]?.displayString ?? "") + " days" }, editor: nil)
        let receipt = try spec.receipt(rows, calculation: rate)
        XCTAssertEqual(receipt.rows[1], delivery)
        XCTAssertEqual(receipt.rows[0].double("days"), 2)
        XCTAssertEqual(receipt.lines.map(\.minorUnits), [2500, 480, 3750])
        XCTAssertEqual(receipt.lines.map(\.detail), ["2 days", nil, "3 days"])
        XCTAssertNil(CmsAmountList.Edit(rate, rows: rows))
        XCTAssertNil(spec.decode(receipt.rows))
        XCTAssertEqual(try spec.receipt([delivery], calculation: nil).rows, [delivery])
    }

    func testQuantityPricingRoundsOnceAndRejectsIncompleteOrAlteredReceipts() throws {
        let spec = CmsAmountList(options: [.init("copies", title: "Copies", symbol: "printer")],
                                 editTitle: "Item", symbol: "£")
        let line = try XCTUnwrap(spec.item(kind: "copies", name: "", amount: "1.01"))
        var row = line.row
        row["quantity"] = .number(2.01)
        XCTAssertNil(spec.decode([row]))
        row["unitRateMinor"] = .number(50)
        // Decimal 100.5p. Rounding the binary product would lose a penny.
        XCTAssertEqual(spec.decode([row])?.first?.row, row)
        XCTAssertNil(spec.decode([row, row]))
        row["minorUnits"] = .number(100)
        XCTAssertNil(spec.decode([row]))
        for (quantity, rate) in [(12.5, 55.0), (10.25, 25.5)] {
            let price = CmsAmountList.UnitPrice(["quantity": .number(quantity), "unitRateMinor": .number(rate)])
            XCTAssertEqual(price?.minorUnits, quantity == 12.5 ? 688 : 261)
        }
        for invalid in [0.0, -1.0, .infinity, .nan, 0.001, 1e99] {
            XCTAssertNil(CmsAmountList.UnitPrice(["quantity": .number(invalid), "unitRateMinor": .number(1)]))
            XCTAssertNil(CmsAmountList.UnitPrice(["quantity": .number(1), "unitRateMinor": .number(invalid)]))
        }
    }

    func testDirectChargeAndQuantityFormsOnlyEditLocalRegisteredOptions() throws {
        let fee = CmsAmountList.Option("fee", title: "Fee", symbol: "ticket")
        let spec = CmsAmountList(options: [fee], editTitle: "Cost", symbol: "£")
        let menu: CmsJSON = .array([.object(["option": .string("fee"), "itemForm": .string("cost")])])
        let option = try XCTUnwrap(spec.editOption("fee", menu: menu, calculation: nil))
        XCTAssertNil(spec.editOption("unknown", menu: menu, calculation: nil))
        XCTAssertNil(spec.localForm(option, definitions: [:], editing: nil))
        let charge = json(CmsMutationDef.self, """
        {"slug":"cost","action":{"enabled":true,"operation":"custom","form":{"title":"Delivery","sections":[{"items":["amount"]}]},
          "inputs":[{"name":"amount","type":"float","required":true}]}}
        """)
        let form = try XCTUnwrap(spec.localForm(option, definitions: ["cost": charge], editing: nil))
        XCTAssertEqual(form.form.title, "Delivery")
        XCTAssertThrowsError(try form.save(["amount": .number(1.001)]))
        let first = try form.save(["amount": .number(4.12)])
        XCTAssertEqual(first.double("minorUnits"), 412)
        XCTAssertEqual(first.string("kind"), "fee")
        var unsafe = charge
        unsafe.action?.inputs?.append(.init(name: "kind", type: "string"))
        XCTAssertNil(spec.localForm(option, definitions: ["cost": unsafe], editing: nil))

        var copy = first
        copy["quantity"] = .number(4)
        copy["unitRateMinor"] = .number(103)
        let measured = try XCTUnwrap(spec.decode([copy])?.first)
        let fallback = try XCTUnwrap(spec.localForm(fee, definitions: [:], editing: measured))
        XCTAssertEqual(try fallback.save(fallback.values), copy)
        let removed = try XCTUnwrap(spec.localForm(option, definitions: ["cost": charge], editing: measured))
        XCTAssertEqual(try removed.save(removed.values), copy)
    }

    func testCalculatedReceiptRejectsMissingReorderedAndDuplicateRows() throws {
        let spec = CmsAmountList(options: [.init("fee", title: "Fee", symbol: "tag")],
                                 editTitle: "Charge", symbol: "£")
        let fee = try XCTUnwrap(spec.item(kind: "fee", name: "", amount: "1"))
        func charge(_ id: String) -> CmsAmountList.Row {
            ["kind": .string("rental"), "name": .string("Bike"), "id": .string(id), "minorUnits": .number(0)]
        }
        let a = charge("a"), b = charge("b")
        func check(_ priced: CmsListItems, input: CmsListItems) throws {
            let rule = CmsAmountList.Calculation(option: .init("rental", title: "Rental", symbol: "bicycle"),
                context: [:], price: { _ in priced }, detail: { _ in "Free" }, editor: nil)
            _ = try spec.receipt(input, calculation: rule)
        }
        for bad in [[a], [a, b, b], [b, a], [a, a], [a, fee.row]] {
            XCTAssertThrowsError(try check(bad, input: [a, b]))
        }
        XCTAssertThrowsError(try check([charge(fee.id)], input: [fee.row, charge(fee.id)]))
        XCTAssertNoThrow(try check([a, b], input: [a, fee.row, b]))
    }

    func testDurationTileRequiresMatchingFieldsAndPreservesDefaults() throws {
        var input = durationInput
        let spec = try XCTUnwrap(input.durationTile)
        let row = spec.item(fields: input.fields ?? [], minutes: 5, enabled: true)
        XCTAssertEqual(row, ["elapsed": .number(300), "billable": .bool(true), "kind": .string("duration")])
        XCTAssertEqual(try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(input)), input)
        input.fields?[0].unit = "minutes"
        XCTAssertNil(input.durationTile)
        XCTAssertNil(CmsActionInputDef(name: "ordinary", type: "list").durationTile)
    }

    func testPopoverOptionsDoNotChangeTheDurationDraft() throws {
        var input = durationInput
        let original = try XCTUnwrap(input.durationTile)
        XCTAssertNil(original.popover)
        input.durationList?.popover = .init(style: .glass, animation: .grow)
        let decoded = try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(input))
        let spec = try XCTUnwrap(decoded.durationTile)
        XCTAssertEqual(spec.popover?.style, .glass)
        XCTAssertEqual(spec.popover?.animation, .grow)
        let fields = try XCTUnwrap(decoded.fields)
        XCTAssertEqual(spec.item(fields: fields, minutes: 15, enabled: true),
                       original.item(fields: fields, minutes: 15, enabled: true))
    }

    func testPopoverDefaultsAndReducedMotionAreIndependentOfStyle() {
        let style = json(CmsPopoverOptions.self, #"{"style":"material","animation":"future"}"#)
        XCTAssertEqual(style.style, .material)
        XCTAssertEqual(style.motion(default: .none, reduceMotion: false), .none)
        XCTAssertEqual(style.motion(default: .grow, reduceMotion: false), .grow)
        XCTAssertEqual(style.motion(default: .grow, reduceMotion: true), .fade)
        let immediate = json(CmsPopoverOptions.self, #"{"style":"future","animation":"none"}"#)
        XCTAssertNil(immediate.style)
        XCTAssertEqual(immediate.motion(default: .grow, reduceMotion: true), .none)
        let fade = json(CmsPopoverOptions.self, #"{"animation":"fade"}"#)
        XCTAssertEqual(fade.motion(default: .none, reduceMotion: false), .fade)
        XCTAssertEqual(json(CmsPopoverOptions.self, #""invalid""#), CmsPopoverOptions())
    }

    func testCalendarTilePopoverReadsTheSharedStyleAndAnimation() throws {
        let details = json(CmsJSON.self, #"""
        {"row":{"title":"{name}"},"tiles":{"iconColumn":"icon","titleColumn":"name"},
         "popover":{"style":"material","animation":"fade"}}
        """#)
        let config = try XCTUnwrap(CmsCalendarDayDetails.Config(details))
        XCTAssertNotNil(config.tiles)
        XCTAssertEqual(config.popover, .init(style: .material, animation: .fade))
    }

    @MainActor
    func testDurationPanelStaysInTheAvailableSpaceWhenItGrows() {
        let tile = CGRect(x: 135, y: 120, width: 100, height: 70)
        let normal = CmsDurationListPanel.panelFrame(anchor: tile, available: CGSize(width: 390, height: 600), contentHeight: 280)
        XCTAssertEqual(normal, CGRect(x: 15, y: 196, width: 360, height: 280))
        let short = CmsDurationListPanel.panelFrame(anchor: tile, available: CGSize(width: 320, height: 340), contentHeight: 510)
        XCTAssertEqual(short, CGRect(x: 12, y: 10, width: 296, height: 320))
    }

    func testTimedDurationsRejectOverlapAndStaleWindowsButAllowTouching() throws {
        let spec = try XCTUnwrap(durationInput.durationTile)
        let start = Date(timeIntervalSince1970: 0)
        let middle = start.addingTimeInterval(600)
        let end = start.addingTimeInterval(1200)
        let first = spec.item(fields: [], minutes: 10, enabled: true, time: start..<middle)
        let second = spec.item(fields: [], minutes: 10, enabled: false, time: middle..<end)
        XCTAssertEqual(first["kind"], .string("timed"))
        XCTAssertNil(spec.problem(in: [first, second], from: start, to: end))
        XCTAssertNotNil(spec.problem(in: [first, first], from: start, to: end))
        XCTAssertNotNil(spec.problem(in: [second], from: start, to: middle))
        XCTAssertNotNil(spec.problem(in: [first], from: middle, to: end))
        XCTAssertNotNil(spec.problem(in: [first, spec.item(fields: [], minutes: 11, enabled: true)], from: start, to: end))
        var broken = first
        broken["elapsed"] = .number(601)
        XCTAssertNotNil(spec.problem(in: [broken], from: start, to: end))
        broken["elapsed"] = .number(60)
        XCTAssertNotNil(spec.problem(in: [broken], from: start, to: end))
        broken["to"] = nil
        XCTAssertNotNil(spec.problem(in: [broken], from: start, to: end))
    }

    /// A clock's own breaks: whole seconds, sometimes none, with a fraction in their times.
    func testDurationsAClockTimedKeepTheirSecondsAndTheirTimes() throws {
        let spec = try XCTUnwrap(durationInput.durationTile)
        let from = Date(timeIntervalSince1970: 0), to = from.addingTimeInterval(3600)
        func clocked(_ id: Double, _ start: String, _ end: String, _ seconds: Double) -> CmsDurationList.Row {
            ["id": .number(id), "from": .string(start), "to": .string(end), "elapsed": .number(seconds), "billable": .bool(false)]
        }
        let short = clocked(1, "1970-01-01T00:10:00.000Z", "1970-01-01T00:10:21.000Z", 21)
        XCTAssertEqual(spec.range(short), from.addingTimeInterval(600)..<from.addingTimeInterval(621))
        XCTAssertEqual(spec.length(short), 21)
        XCTAssertEqual(spec.minutes(short), 0)
        let twin = clocked(2, "1970-01-01T00:20:00Z", "1970-01-01T00:20:00Z", 0)
        let longer = clocked(3, "1970-01-01T00:30:00.000Z", "1970-01-01T00:31:30.000Z", 90)
        XCTAssertNil(spec.problem(in: [short, twin, longer], from: from, to: to))
        // The odd seconds add up before the total is cut to minutes.
        XCTAssertEqual(spec.minutes([short, longer]), 1)
        XCTAssertEqual(spec.minutes([short, longer, clocked(4, "1970-01-01T00:40:00Z", "1970-01-01T00:40:09Z", 9)]), 2)
        // Times that don't make the length are still wrong, and so is a new item with none.
        XCTAssertNotNil(spec.problem(in: [clocked(5, "1970-01-01T00:10:00.000Z", "1970-01-01T00:10:21.000Z", 22)], from: from, to: to))
        var added = twin
        added["id"] = nil
        XCTAssertNotNil(spec.problem(in: [added], from: from, to: to))
        // A new end on a timed item makes its own length.
        let start = from.addingTimeInterval(1811)
        let edited = spec.item(fields: [], minutes: 3, enabled: false, time: start..<from.addingTimeInterval(2040), existing: longer)
        XCTAssertEqual(edited["elapsed"], .number(229))
        XCTAssertEqual(edited["id"], .number(3))
        XCTAssertNil(spec.problem(in: [short, edited], from: from, to: to))
    }

    func testDurationQuestionIsAskedOnlyAboutNewLengthsWithTheSwitchOff() throws {
        var input = durationInput
        XCTAssertNil(try XCTUnwrap(input.durationTile).question)
        input.durationList?.question = .init(field: "late", text: "During the late hours?", onLabel: "Late", offLabel: "Usual",
                                             when: .init(input: "late_room", filled: true), limit: "late_room", limitMessage: "Too long.")
        let decoded = try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(input))
        XCTAssertEqual(decoded, input)
        let spec = try XCTUnwrap(decoded.durationTile), question = try XCTUnwrap(spec.question)
        let start = Date(timeIntervalSince1970: 0)
        let new = spec.item(fields: decoded.fields ?? [], minutes: 10, enabled: false)
        XCTAssertEqual(spec.unanswered([new], question), 0)
        var saved = new
        saved["id"] = .number(7)
        let billable = spec.item(fields: decoded.fields ?? [], minutes: 10, enabled: true)
        let timed = spec.item(fields: decoded.fields ?? [], minutes: 10, enabled: false, time: start..<start.addingTimeInterval(600))
        XCTAssertNil(spec.unanswered([saved, billable, timed], question))
        XCTAssertEqual([saved, billable, timed].map(spec.asks), [true, false, false])
        var yes = new, no = new
        yes["late"] = .bool(true)
        no["late"] = .bool(false)
        XCTAssertNil(spec.unanswered([yes, no], question))
        XCTAssertEqual(spec.unanswered([yes, no, billable, new], question), 3)
        // Only the items answered yes share the room, those already saved included.
        XCTAssertTrue(spec.fits([yes, no, new], question, limit: 10))
        XCTAssertFalse(spec.fits([yes, no, yes], question, limit: 19))
        saved["late"] = .bool(true)
        XCTAssertFalse(spec.fits([yes, saved], question, limit: 19.9))
        XCTAssertTrue(spec.fits([yes, saved], question, limit: 20))
        XCTAssertTrue(spec.fits([yes, saved], question, limit: nil))
    }

    func testAConditionHoldsForInputsAndComputedValues() throws {
        let inputs = [json(CmsActionInputDef.self, #"{"name":"hours","type":"number"}"#)]
        func holds(_ hours: String, _ rule: String?) -> Bool {
            CmsFormValues(inputs: inputs, computed: [.init(name: "room", expr: "if(hours > 8, (hours - 8) * 60, '')")],
                          draft: ["hours": .text(hours)])
                .holds(rule.map { json(CmsShowWhen.self, $0) })
        }
        XCTAssertTrue(holds("8", nil))
        XCTAssertFalse(holds("8", #"{"input":"room","filled":true}"#))
        XCTAssertTrue(holds("9", #"{"input":"room","filled":true}"#))
        XCTAssertTrue(holds("9", #"{"input":"room","in":["60"]}"#))
        XCTAssertTrue(holds("9", #"{"input":"hours","in":["9"]}"#))
    }

    func testDurationEditsPreserveIdentifiersAndOnlyRemoveSavedRows() throws {
        let input = durationInput
        let spec = try XCTUnwrap(input.durationTile)
        let start = Date(timeIntervalSince1970: 0)
        let row = spec.item(fields: [], minutes: 5, enabled: false, time: start..<start.addingTimeInterval(300),
                            existing: ["id": .number(9), "other": .string("keep")])
        XCTAssertEqual(row["id"], .number(9))
        XCTAssertEqual(row["other"], .string("keep"))
        let gone = CmsDurationList.removal(row, previous: [])
        let transient = spec.item(fields: [], minutes: 5, enabled: true)
        let removed = CmsDurationList.removal(transient, previous: gone)
        XCTAssertEqual(removed, [row])
        XCTAssertEqual(CmsActionForm.listWire(input, items: [], removed: removed),
                       .array([.object(["id": .number(9), "deleted": .bool(true)])]))
    }

    func testDiscardAlertMessageIsOptionalAndRoundTrips() throws {
        let plain = CmsFormDef(sections: [])
        XCTAssertNil(plain.discardMessage)
        let alert = json(CmsFormDef.self, #"{"discardMessage":"Leave this draft?","sections":[]}"#)
        XCTAssertEqual(alert.discardMessage, "Leave this draft?")
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(alert)), alert)
    }

    func testTypedMinutesUseTheSameLimitsAsTheWheel() {
        XCTAssertEqual(CmsDurationList.acceptedMinuteText(""), "")
        XCTAssertEqual(CmsDurationList.acceptedMinuteText("1"), "1")
        XCTAssertEqual(CmsDurationList.acceptedMinuteText("017"), "17")
        XCTAssertEqual(CmsDurationList.acceptedMinuteText("120"), "120")
        for bad in ["0", "121", "-1", "10m", "1.2", "5 6", "12:30", String(repeating: "8", count: 50)] {
            XCTAssertNil(CmsDurationList.acceptedMinuteText(bad))
        }
    }

    func testSingleCardCanReserveRoomForConditionalFields() throws {
        let form = json(CmsFormDef.self, #"{"style":"singleCard","minCardHeight":390,"sections":[{"items":["a","b"]}]}"#)
        XCTAssertEqual(form.style, "singleCard")
        XCTAssertEqual(form.minCardHeight, 390)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        XCTAssertNil(json(CmsFormDef.self, #"{"style":"cards","sections":[]}"#).minCardHeight)
        XCTAssertNil(json(CmsFormDef.self, #"{"style":"singleCard","minCardHeight":-1,"sections":[]}"#).minCardHeight)
    }

    private var confirmedTimes: [CmsActionInputDef] {
        json([CmsActionInputDef].self, #"""
        [{"name":"start","type":"timestamp","required":true,"startEmpty":true},
         {"name":"end","type":"timestamp","required":true,"startEmpty":true,
          "after":{"input":"start","message":"Too early","checkOnPick":true,
                   "missingStartMessage":"Start first","missingEndMessage":"End needed"}}]
        """#)
    }

    func testSaveCanExplainAMissingEndWithoutAcceptingTheDraft() throws {
        let fields = confirmedTimes
        let start = Date(timeIntervalSince1970: 0)
        var draft = CmsActionForm.initialDraft(fields)
        XCTAssertNil(CmsActionForm.validate(fields, draft: draft).missingEndAlert(fields))
        draft["start"] = .date(start)
        let missing = CmsActionForm.validate(fields, draft: draft)
        XCTAssertFalse(missing.ready)
        XCTAssertEqual(missing.missing, ["end"])
        XCTAssertEqual(missing.missingEndAlert(fields), "End needed")
        let more = fields + [CmsActionInputDef(name: "person", type: "string", required: true)]
        XCTAssertNil(CmsActionForm.validate(more, draft: draft).missingEndAlert(more))
        var ordinary = fields
        ordinary[1].after = CmsActionAfter(input: "start")
        XCTAssertNil(missing.missingEndAlert(ordinary))
        draft["end"] = .date(start.addingTimeInterval(3600))
        let valid = CmsActionForm.validate(fields, draft: draft)
        XCTAssertTrue(valid.ready)
        XCTAssertNil(valid.missingEndAlert(fields))
    }

    func testConfirmedEndStartsOnTheEarlierTimeAndRejectsInvalidChoices() throws {
        let fields = confirmedTimes
        let end = fields[1]
        XCTAssertEqual(try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(end)), end)
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(CmsActionForm.pickerSuggestion(day: nil, after: start, useStart: true), start)
        XCTAssertEqual(CmsActionForm.timePickerIssue(end, proposed: start, draft: [:]), "Start first")
        let later = start.addingTimeInterval(60)
        let draft: [String: CmsActionForm.Draft] = ["start": .date(start), "end": .date(later)]
        for invalid in [-60.0, 0, 35] {
            XCTAssertEqual(CmsActionForm.timePickerIssue(end, proposed: start.addingTimeInterval(invalid), draft: draft),
                           "Too early")
        }
        XCTAssertNil(CmsActionForm.timePickerIssue(end, proposed: later, draft: draft))
        XCTAssertEqual(draft["end"], .date(later))
        var ordinary = end
        ordinary.after = CmsActionAfter(input: "start")
        XCTAssertNil(CmsActionForm.timePickerIssue(ordinary, proposed: start, draft: draft))
        let invalid = CmsActionForm.validate(fields, draft: ["start": .date(start), "end": .date(start)])
        XCTAssertFalse(invalid.ready)
        XCTAssertEqual(invalid.errors.first?.message, "Too early")
    }

    func testRequiredTimesCanWaitForAnExplicitChoice() throws {
        let fields = json([CmsActionInputDef].self, #"""
        [{"name":"start","type":"timestamp","required":true,"startEmpty":true,"pickerDayFrom":"selected_day"},
         {"name":"end","type":"timestamp","required":true,"startEmpty":true,"after":"start"}]
        """#)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T22:13:00Z"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let draft = CmsActionForm.initialDraft(fields, now: now, calendar: cal)
        XCTAssertEqual(draft["start"], .date(nil))
        XCTAssertEqual(draft["end"], .date(nil))
        XCTAssertEqual(CmsActionForm.validate(fields, draft: draft).missing, ["start", "end"])
        let start = CmsActionForm.pickerSuggestion(day: "2026-12-10", after: nil, now: now, calendar: cal)
        XCTAssertEqual(start, ISO8601DateFormatter().date(from: "2026-12-10T22:00:00Z"))
        XCTAssertEqual(CmsActionForm.pickerSuggestion(day: nil, after: start, calendar: cal), start.addingTimeInterval(3600))
        var regular = fields
        regular[0].startEmpty = nil
        let seeded = CmsActionForm.initialDraft(regular, now: now, calendar: cal)
        XCTAssertEqual(seeded["start"], .date(ISO8601DateFormatter().date(from: "2026-12-12T23:00:00Z")))
        XCTAssertEqual(seeded["end"], .date(nil))
        regular[1].startEmpty = nil
        XCTAssertEqual(CmsActionForm.initialDraft(regular, now: now, calendar: cal)["end"],
                       .date(ISO8601DateFormatter().date(from: "2026-12-13T00:00:00Z")))
    }

    func testVisibleSingleOptionDefaultsOnlyForASoleChoice() {
        var query = CmsActionOptionsQuery(querySlug: "departments", valueColumn: "id")
        query.whenOne = "select"
        let row: [String: CmsJSON] = ["id": .number(7)]
        let one = CmsFormSteps.whenOne(query, .rows([row]))
        XCTAssertFalse(one.hide)
        XCTAssertEqual(one.value ?? nil, "7")
        XCTAssertTrue(CmsFormSteps.whenOne(query, .rows([])).value == nil)
        XCTAssertTrue(CmsFormSteps.whenOne(query, .rows([row, row])).value == nil)
        XCTAssertTrue(CmsFormSteps.whenOne(query, .loading).value == nil)
        query.whenOne = "pick"
        XCTAssertTrue(CmsFormSteps.whenOne(query, .rows([row])).hide)
    }

    func testConditionalSummarySurvivesRoundTrip() throws {
        let form = json(CmsFormDef.self, #"""
        {"sections":[{"summaryWhen":{"input":"end","filled":true},
          "summary":{"lines":[{"label":"Distance","amount":"{km}"}]}}]}
        """#)
        XCTAssertEqual(form.sections.first?.summaryWhen, CmsShowWhen(input: "end", filled: true))
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
    }

    func testStayOpenOnSaveIsOptInAndSurvivesRoundTrip() throws {
        XCTAssertFalse(json(CmsFormDef.self, "{}").stayOpenOnSave)
        let profile = json(CmsFormDef.self, #"{"stayOpenOnSave":true,"sections":[{"items":["name"]}]}"#)
        XCTAssertTrue(profile.stayOpenOnSave)
        let encoded = try JSONEncoder().encode(profile)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: encoded), profile)
    }

    private func listFixture() -> ([CmsActionInputDef], CmsMutationDef, [String: CmsJSON]) {
        let fields = json([CmsActionInputDef].self, #"""
        [{"name":"uuid","type":"string","hidden":true,"required":true},
         {"name":"revision","type":"integer","hidden":true,"required":true},
         {"name":"notes","type":"list","listEditor":"notes",
          "listSave":{"mutationSlug":"update_notes","keys":["uuid"],"revisionKey":"revision"}},
         {"name":"name","type":"string","required":true}]
        """#)
        let action = CmsActionConfigDef(enabled: true, operation: "custom", inputs: Array(fields.prefix(3)))
        let row: [String: CmsJSON] = ["uuid": .string("A"), "revision": .number(2),
                                      "notes": .array([]), "name": .string("Original")]
        return (fields, CmsMutationDef(slug: "update_notes", action: action), row)
    }

    func testSessionSaveKeepsJSONAndOmitsIndependentlySavedChildren() {
        let (fields, _, row) = listFixture()
        let inputs = fields + [CmsActionInputDef(name: "items", type: "list")]
        let values = row.merging(["items": .array([.object(["id": .number(42)])])]) { _, value in value }
        let receipt = CmsRecordSource.Receipt()
        let bound = CmsRecordSource.Updates(watching: [], initial: receipt, change: { _ in receipt },
                                            restore: { receipt }, save: { _ in receipt })
        let params = CmsListSave.parentParams(inputs, values: values, updates: bound)
        XCTAssertEqual(params, values.filter { $0.key != "notes" })
        let legacy = CmsRecordSource.Updates(watching: [], initial: receipt, change: { _ in receipt },
                                             restore: { receipt })
        let wire = CmsListSave.parentParams(inputs, values: values, updates: legacy)
        XCTAssertEqual(wire, CmsListSave.parentParams(inputs, values: values))
        XCTAssertEqual(wire["revision"]?.objectValue?["value"], .string("2"))
        XCTAssertEqual(wire["items"]?.objectValue?["value"], .string(#"[{"id":42}]"#))
        XCTAssertNil(wire["notes"])
    }

    func testIndependentListSaveAdvancesRevisionAndPreservesUnrelatedDraft() throws {
        let (fields, action, row) = listFixture()
        let save = try XCTUnwrap(CmsListSave(fields[2], inputs: fields, record: row, mutations: [action.slug: action]))
        let items: CmsListItems = [["name": .string("Test")]]
        let params = try XCTUnwrap(save.params(items))
        XCTAssertEqual(Set(params.keys), ["uuid", "revision", "notes"])
        XCTAssertEqual(params["revision"]?.objectValue?["value"], .string("2"))
        XCTAssertEqual(save.params([])?["notes"]?.objectValue?["value"], .string("[]"))
        var record = row
        var baseline = CmsActionForm.draft(fields, values: row)
        var draft = baseline
        draft["name"] = .text("Unfinished")
        let reply = CmsJSON.object(["revision": .number(3)])
        XCTAssertTrue(save.apply(items, result: reply, draft: &draft, baseline: &baseline, record: &record))
        XCTAssertEqual(record["name"], .string("Original"))
        XCTAssertEqual(record["revision"], .number(3))
        XCTAssertEqual(CmsActionForm.listItems(baseline["notes"]), items)
        let form = CmsListSave.parentParams(fields, values: CmsActionForm.validate(fields, draft: draft).values)
        XCTAssertEqual(form["revision"]?.objectValue?["value"], .string("3"))
        XCTAssertEqual(form["name"]?.objectValue?["value"], .string("Unfinished"))
        XCTAssertNil(form["notes"])
        draft["name"] = baseline["name"]
        XCTAssertEqual(draft, baseline)
        XCTAssertFalse(save.apply([], result: reply, draft: &draft, baseline: &baseline, record: &record))
        XCTAssertEqual(record["notes"], .array(items.map(CmsJSON.object)))
    }

    func testIndependentListSaveRequiresKnownKeysAndMatchingAction() {
        let (fields, action, row) = listFixture()
        func editor(_ mutation: CmsMutationDef) -> CmsListSave? {
            CmsListSave(fields[2], inputs: fields, record: row, mutations: [mutation.slug: mutation])
        }
        XCTAssertNil(CmsListSave(fields[2], inputs: fields, record: [:], mutations: [action.slug: action]))
        XCTAssertNil(CmsListSave(fields[2], inputs: fields, record: row, mutations: [:]))
        var unsafe = action
        unsafe.confirmMessage = "Confirm"
        XCTAssertNil(editor(unsafe))
        unsafe = action
        unsafe.action?.inputs = fields
        XCTAssertNil(editor(unsafe))
        var visible = fields
        visible[0].hidden = false
        XCTAssertNil(CmsListSave(fields[2], inputs: visible, record: row, mutations: [action.slug: action]))
    }

    func testBadListRevisionLeavesCommittedStateUntouched() throws {
        let (fields, action, row) = listFixture()
        let save = try XCTUnwrap(CmsListSave(fields[2], inputs: fields, record: row, mutations: [action.slug: action]))
        let start = CmsActionForm.draft(fields, values: row)
        var baseline = start
        var draft = start
        var record = row
        for revision in [CmsJSON.null, .number(2), .string("broken")] {
            XCTAssertFalse(save.apply([["a": .bool(true)]], result: .object(["revision": revision]),
                                      draft: &draft, baseline: &baseline, record: &record))
            XCTAssertEqual(record, row)
            XCTAssertEqual(draft, start)
            XCTAssertEqual(baseline, start)
        }
    }

    func testIndependentSavesAndSaveVisibilityAreOptIn() throws {
        let (fields, _, row) = listFixture()
        XCTAssertEqual(try JSONDecoder().decode([CmsActionInputDef].self, from: JSONEncoder().encode(fields)), fields)
        let plain = CmsActionInputDef(name: "notes", type: "list")
        XCTAssertNil(plain.listSave)
        XCTAssertNotNil(CmsListSave.parentParams([plain], values: ["notes": row["notes"]!])["notes"])
        XCTAssertFalse(json(CmsFormDef.self, "{}").submitWhenChanged)
        let form = json(CmsFormDef.self, #"{"submitWhenChanged":true}"#)
        XCTAssertTrue(form.submitWhenChanged)
        XCTAssertFalse(form.submitRests)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        // "off": there all along, and off until something has changed.
        let resting = json(CmsFormDef.self, #"{"submitWhenChanged":"off"}"#)
        XCTAssertTrue(resting.submitRests)
        XCTAssertFalse(resting.submitWhenChanged)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(resting)), resting)
    }

    func testFullScreenChoicePresentationIsOptIn() throws {
        let input = json(CmsActionInputDef.self, #"{"name":"region","type":"integer","choiceStyle":"list","choicePresentation":"fullScreen","searchable":true}"#)
        XCTAssertNil(CmsActionInputDef(name: "area", type: "string").choicePresentation)
        XCTAssertEqual(input.choicePresentation, "fullScreen")
        XCTAssertEqual(try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(input)), input)
    }

    func testNavigationBarTitleIsOptInForPushedPagesAndForms() throws {
        let raw = #"{"id":"p","slug":"jobs","title":"Jobs","bodyType":"blocks","masthead":{"titlePlacement":"navigationBar","subtitle":"Choose"},"blocks":{"layout":"list","items":[]}}"#
        let page = json(CmsPage.self, raw)
        let root = CmsMasthead.applied(page, theme: nil)
        let pushed = CmsMasthead.applied(page, theme: nil, pushed: true)
        guard case .list(let rootBlocks, _)? = root.blocks,
              case .list(let pushedBlocks, _)? = pushed.blocks else { return XCTFail("Expected list pages") }
        XCTAssertEqual(rootBlocks.first?.props.string("title"), "Jobs")
        XCTAssertNil(rootBlocks.first?.props.string("titlePlacement"))
        XCTAssertEqual(pushedBlocks.first?.props.string("titlePlacement"), "navigationBar")
        XCTAssertEqual(pushedBlocks.first?.props.string("subtitle"), "Choose")
        XCTAssertNil(json(CmsFormDef.self, "{}").titlePlacement)
        let form = json(CmsFormDef.self, #"{"presentation":"page","titlePlacement":"navigationBar"}"#)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        let style = CmsMasthead.style(nil, named: nil)
        XCTAssertTrue(style.placingTitle(form.titlePlacement).titleInBar)
        XCTAssertFalse(style.placingTitle("unknown").titleInBar)
        XCTAssertFalse(style.titleInBar)
    }

    func testStepReviewAndNamedListEditorAreOptional() throws {
        let form = json(CmsFormDef.self, #"{"steps":[{"sections":[{"items":["name"]}],"disableUntilValid":true},{"sections":[{"items":["items"]}],"previousLabel":"Change name","previousSummary":"{name}"}]}"#)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        XCTAssertTrue(form.steps[0].disableUntilValid)
        XCTAssertFalse(form.steps[1].disableUntilValid)
        XCTAssertEqual(form.steps[1].previousLabel, "Change name")
        XCTAssertEqual(form.steps[1].previousSummary, "{name}")
        let list = json(CmsActionInputDef.self, #"{"name":"items","type":"list","listEditor":"catalog"}"#)
        XCTAssertEqual(list.listEditor, "catalog")
        XCTAssertNil(CmsActionInputDef(name: "entries", type: "list").listEditor)
        let array = CmsJSON.array([.object(["name": .string("A")])])
        let row = CmsRecordFormRequest.values(templates: ["items": "{items}"], row: ["items": array])
        let draft = CmsActionForm.draft([list], values: row)
        XCTAssertEqual(CmsActionForm.validate([list], draft: draft).values["items"], array)
    }

    func testPinnedSheetActionsAreOptInAndKeepTheExistingInlineAlternative() throws {
        var form = json(CmsFormDef.self, #"{"presentation":"sheet","style":"cards","stepButtonPlacement":"pinned"}"#)
        XCTAssertTrue(form.usesSheetFooter)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        form.stepButtonPlacement = "inline"
        XCTAssertTrue(form.usesSheetFooter)
        form.stepButtonPlacement = nil
        XCTAssertFalse(form.usesSheetFooter)
        form.stepButtonPlacement = "pinned"
        form.submitWhenChanged = true
        XCTAssertFalse(form.usesSheetFooter)
        form.submitWhenChanged = false
        form.presentation = "page"
        XCTAssertFalse(form.usesSheetFooter)
        form.presentation = "sheet"
        form.style = "singleCard"
        XCTAssertFalse(form.usesSheetFooter)
        let steps = json(CmsFormDef.self, #"{"presentation":"sheet","style":"cards","stepButtonPlacement":"pinned","steps":[{"sections":[{"items":["name"]}]}]}"#)
        XCTAssertFalse(steps.usesSheetFooter)
    }

    func testInlineStepButtonIsOptIn() throws {
        let form = json(CmsFormDef.self, #"{"stepButtonPlacement":"inline","steps":[{"sections":[{"items":["name"]}]}]}"#)
        XCTAssertNil(json(CmsFormDef.self, "{}").stepButtonPlacement)
        XCTAssertEqual(form.stepButtonPlacement, "inline")
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
    }

    func testChoiceCanAdvanceButNeverSubmitOrSkipOtherFields() throws {
        let form = json(CmsFormDef.self, #"{"steps":[{"advanceOnChoice":true,"sections":[{"items":["kind"]}]}]}"#)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        let field = CmsActionInputDef(name: "kind", type: "string", required: true,
                                      options: .init(choices: [.init(value: "a"), .init(value: "b")], strict: true))
        var step = try XCTUnwrap(CmsFormSteps.visible([field], form: form, values: [:]).first)
        XCTAssertNotNil(step.advancingChoice(in: [field], hasNext: true))
        XCTAssertNil(step.advancingChoice(in: [field], hasNext: false))
        var optional = field
        optional.required = false
        XCTAssertNil(step.advancingChoice(in: [optional], hasNext: true))
        step.inputs.append("other")
        XCTAssertNil(step.advancingChoice(in: [field], hasNext: true))
        step.inputs = ["kind"]
        step.step.advanceOnChoice = false
        XCTAssertNil(step.advancingChoice(in: [field], hasNext: true))
    }

    func testReviewReturnsToNearestStepInCurrentStackWithoutCrossingOpenForms() {
        let start = CmsAppRoute(pageSlug: "start")
        let step = CmsAppRoute(pageSlug: "address")
        let review = CmsAppRoute(pageSlug: "review")
        let form = CmsAppRoute(pageSlug: "", formID: UUID())
        let path = [start, step, review, step, review]
        XCTAssertEqual(CmsAppRoute.returning(to: "address", in: path), [start, step, review, step])
        XCTAssertEqual(CmsAppRoute.returning(to: "start", in: path), [start])
        XCTAssertNil(CmsAppRoute.returning(to: "elsewhere", in: path))
        XCTAssertNil(CmsAppRoute.returning(to: "start", in: [start, form, review]))
        XCTAssertNil(CmsAppRoute.returning(to: "", in: [form, step, review]))
        XCTAssertEqual(CmsAppRoute.leaving("address", in: [start, step]), [start], "the page on top, and only that one")
        XCTAssertNil(CmsAppRoute.leaving("start", in: [start, step]))
        XCTAssertNil(CmsAppRoute.leaving("address", in: [start, step, form]))
    }

    func testSaveCanDismissAnExplicitParentPageOnly() throws {
        let form = json(CmsFormDef.self, #"{"dismissParentOnSave":"chooser","sections":[]}"#)
        XCTAssertNil(json(CmsFormDef.self, "{}").dismissParentOnSave)
        XCTAssertNil(json(CmsFormDef.self, #"{"dismissParentOnSave":""}"#).dismissParentOnSave)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form)
        let id = UUID()
        let list = CmsAppRoute(pageSlug: "list")
        let chooser = CmsAppRoute(pageSlug: "chooser")
        let editor = CmsAppRoute(pageSlug: "", formID: id)
        let path = [list, chooser, editor]
        let slug = form.dismissParentOnSave
        XCTAssertEqual(CmsAppRoute.closingForm(id, in: path, dismissingParent: slug), [list])
        XCTAssertEqual(CmsAppRoute.closingForm(id, in: path, dismissingParent: nil), [list, chooser])
        XCTAssertEqual(CmsAppRoute.closingForm(id, in: path, dismissingParent: "list"), [list, chooser])
        XCTAssertEqual(CmsAppRoute.closingForm(id, in: [editor], dismissingParent: slug), [])
        XCTAssertNil(CmsAppRoute.closingForm(UUID(), in: path, dismissingParent: slug))
    }

    /// A shift: job (with a rate), start, end, breaks (seconds, paid), notes.
    private var shift: CmsActionConfigDef {
        json(CmsActionConfigDef.self, #"""
        { "inputs": [
            { "name": "id", "type": "integer", "hidden": true },
            { "name": "job", "type": "string", "required": true,
              "optionsQuery": { "querySlug": "my_jobs", "valueColumn": "id", "labelColumn": "name", "imageColumn": "logo",
                                "image": { "chain": [ { "source": "logo", "from": "name" } ] } } },
            { "name": "start", "type": "timestamp", "required": true, "look": "tile" },
            { "name": "end", "type": "timestamp", "required": true, "look": "tile", "after": "start" },
            { "name": "breaks", "type": "list", "addLabel": "Add break", "removedItems": { "flag": "_destroy" },
              "fields": [
                { "name": "total_break_time", "type": "integer", "unit": "seconds" },
                { "name": "is_paid_break", "type": "boolean" },
                { "name": "break_type", "type": "string", "hidden": true, "defaultValue": "quick_break" } ] },
            { "name": "notes", "type": "string", "multiline": true } ],
          "form": { "title": "{worked|duration}",
            "computed": {
              "worked": "minutes(start, end) - sum(breaks, total_break_time * (1 - is_paid_break)) / 60",
              "pay": "round(worked / 60 * job.rate, 2)" },
            "sections": [
              { "items": [ "job", { "row": ["start", "breaks", "end"] } ] },
              { "heading": "Notes", "collapsible": true, "items": ["notes"] },
              { "heading": "Earnings", "items": [],
                "summary": { "lines": [ { "label": "Base pay", "detail": "{worked|duration} × {job.rate|0.00}", "amount": "{pay|0.00}", "input": "job" } ],
                             "total": { "label": "Total", "amount": "{pay|0.00}" } } } ] } }
        """#)
    }

    // MARK: Decoding

    func testFormKeepsNamedFormulasWhenReencoded() throws {
        let form = try XCTUnwrap(shift.form)
        let encoded = try JSONEncoder().encode(form)
        let decoded = try JSONDecoder().decode(CmsFormDef.self, from: encoded)
        XCTAssertEqual(decoded.computed, form.computed)
        XCTAssertNil(decoded.sectionStyle)
        XCTAssertEqual(decoded.sections, form.sections)
    }

    /// The keys an item's own sheet uses: where its message goes, a way to another page, the words for deleting,
    /// lines within a card and a heading on it. A kind of item this build doesn't know is left out.
    func testAnItemSheetsMessagesLinkAndDeleteWordsDecodeAndEncode() throws {
        let form = json(CmsFormDef.self, #"""
        { "style": "cards", "sectionStyle": "raised", "headingPlacement": "inside",
          "delete": { "label": "Remove parcel", "title": "Remove Fragile?", "message": "The van keeps the rest.", "confirmLabel": "Remove" },
          "sections": [
            { "heading": "When?", "dividers": true, "items": ["from", "to"] },
            { "items": ["size", { "message": "error" }, { "message": "loud" }, { "hologram": true }] },
            { "items": [{ "message": "note" }, { "message": true }] },
            { "items": [{ "link": { "icon": "wand.and.stars", "title": "Set up regular parcels", "detail": "No adding by hand",
                                    "open": { "page": "parcels", "query": "routes", "params": { "id": 7 } } } }] },
            { "items": [{ "link": { "title": "Goes nowhere" } }] }
          ] }
        """#)
        XCTAssertEqual(form.headingPlacement, "inside")
        XCTAssertEqual(form.delete?.confirmLabel, "Remove")
        XCTAssertEqual(form.sections.map(\.dividers), [true, false, false, false, false])
        XCTAssertEqual(form.sections[1].items, [.input("size"), .message(.error)])
        XCTAssertEqual(form.sections[2].items, [.message(.note), .message(.any)])
        guard case .link(let link)? = form.sections[3].items.first else { return XCTFail("a link") }
        XCTAssertEqual(link.open, .init(page: "parcels", query: "routes", params: ["id": .number(7)]))
        XCTAssertTrue(form.sections[4].items.isEmpty, "a link names the page it opens")
        XCTAssertEqual(form.namesUsed, ["from", "to", "size"])
        let again = try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form))
        XCTAssertEqual(again, form)
        let plain = json(CmsFormDef.self, #"{ "sections": [{ "items": ["size"] }] }"#)
        XCTAssertNil(plain.delete)
        XCTAssertNil(plain.headingPlacement)
    }

    /// A number with two ways to say it: a boolean input decides which words stand around the field.
    func testANumbersSecondModeChangesItsPlaceholderAndAffixes() throws {
        let price = json(CmsActionInputDef.self, #"""
        { "name": "price", "type": "float", "suggestions": ["2", "3"], "suggestionStyle": "buttons",
          "toggle": { "input": "flat", "label": "$ flat" },
          "conditional": { "on": "flat", "cases": [
            { "in": ["true"], "placeholder": "e.g. 15.00", "prefix": "$" }, { "in": ["", "false"], "suffix": "×" }] } }
        """#)
        XCTAssertEqual(price.toggle, .init(input: "flat", label: "$ flat"))
        let flat = CmsActionInputDef(name: "flat", type: "boolean")
        func shown(_ on: Bool?) -> CmsColumnConditional.Case? {
            let draft: [String: CmsActionForm.Draft] = on.map { ["flat": .bool($0)] } ?? [:]
            return CmsActionForm.matchingCase(price, CmsActionForm.showValues([flat, price], draft: draft))
        }
        XCTAssertEqual(shown(true)?.prefix, "$")
        XCTAssertEqual(shown(true)?.placeholder, "e.g. 15.00")
        XCTAssertNil(shown(true)?.suffix)
        for off in [false, nil] {
            XCTAssertEqual(shown(off)?.suffix, "×")
            XCTAssertNil(shown(off)?.prefix)
        }
        XCTAssertEqual(try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(price)), price)
    }

    func testListEditorOnlyReadsNamedFieldsAndCurrentRows() {
        let context = CmsListFieldBuilder(reading: ["start", "pauses"]) { _, _, _ in fatalError("No view needed") }
        let rows: CmsListItems = [["paid": .bool(true)]]
        let fields = context.context(["start": .string("09:00"), "private": .string("draft")],
                                     draft: ["pauses": .list(rows, removed: [["id": .number(1)]]),
                                             "other": .list(rows, removed: [])])
        XCTAssertEqual(fields, ["start": .string("09:00"), "pauses": .array(rows.map(CmsJSON.object))])
        XCTAssertTrue(context.context([:], draft: [:]).isEmpty)
        // What the form works out is read by name too, as the text it comes to.
        let worked = ["start": "10:00", "sum": "12"]
        XCTAssertEqual(context.context([:], draft: [:]) { worked[$0] }, ["start": .string("10:00")])
    }

    func testTheFormAndComputedDecode() {
        let config = shift
        XCTAssertEqual(config.form?.title, "{worked|duration}")
        XCTAssertEqual(config.form?.sections.count, 3)
        XCTAssertEqual(config.form?.sections[0].items, [.input("job"), .row(["start", "breaks", "end"])])
        XCTAssertEqual(config.form?.sections[1].collapsible, true)
        XCTAssertEqual(config.form?.sections[1].collapsed, true, "collapsible starts closed")
        XCTAssertEqual(config.inputs?.first { $0.name == "job" }?.optionsQuery?.imageColumn, "logo", "a choice's picture on its optionsQuery")
        if case .summary(let lines, let total)? = config.form?.sections[2].items.first {
            XCTAssertEqual(lines.first?.input, "job", "a line can be an input in disguise")
            XCTAssertEqual(total?.label, "Total")
        } else { XCTFail("a summary") }
        XCTAssertEqual(config.form?.computed.map(\.name), ["pay", "worked"], "form.computed: { name: expression }")
        let breaks = config.inputs?.first { $0.name == "breaks" }
        XCTAssertEqual(breaks?.fields?.map(\.name), ["total_break_time", "is_paid_break", "break_type"])
        XCTAssertEqual(breaks?.removedItems?.flag, "_destroy")
        XCTAssertEqual(breaks?.fields?.first?.unit, "seconds")
        XCTAssertEqual(config.form?.namesUsed, ["job", "start", "breaks", "end", "notes", "job"])
        XCTAssertEqual(CmsActionForm.control(for: breaks!), .list)
        XCTAssertEqual(CmsActionForm.control(for: breaks!.fields![0]), .duration)
        XCTAssertEqual(CmsActionForm.control(for: config.inputs!.first { $0.name == "notes" }!), .multiline)
    }

    // MARK: Expressions

    func testTheExpressionLanguage() {
        let scope = CmsFormScope(
            number: { ["a": 6, "b": 4, "rate": 11][$0] },
            moment: { ["s": Date(timeIntervalSince1970: 0), "e": Date(timeIntervalSince1970: 8 * 3600)][$0] },
            items: { $0 == "breaks" ? [["m": .number(30), "paid": .bool(false)], ["m": .number(15), "paid": .bool(true)]] : [] })
        func eval(_ s: String) -> Double? { scope.evaluate(CmsFormExpr.parse(s)!) }
        XCTAssertEqual(eval("a + b * 2"), 14, "× before +")
        XCTAssertEqual(eval("(a + b) * 2"), 20)
        XCTAssertNil(eval("a / 0"), "division by 0 is blank")
        XCTAssertNil(eval("-a + missing"), "a blank name makes the arithmetic blank, as on the web")
        XCTAssertEqual(eval("a + coalesce(missing, 0)"), 6, "coalesce: the first that isn't blank")
        XCTAssertEqual(eval("coalesce(missing, b, a)"), 4)
        XCTAssertNil(eval("coalesce(missing, nothing)"), "blank only if all are")
        XCTAssertEqual(eval("a + true"), 7, "a truth counts as 1")
        XCTAssertEqual(eval("sum(breaks, m * (1 - paid))"), 30, "sum(list, expr): per item, the item's field first")
        XCTAssertEqual(eval("sum(breaks, m * rate / 15)"), 33, "then the form's own names")
        XCTAssertEqual(eval("minutes(s, e)"), 480)
        XCTAssertNil(eval("minutes(s, nowhere)"))
        XCTAssertEqual(eval("sum(breaks.m)"), 45)
        XCTAssertEqual(eval("count(breaks)"), 2)
        XCTAssertEqual(eval("round(10 / 3, 2)"), 3.33)
        XCTAssertEqual(eval("max(a, b) - min(a, b)"), 2)
        XCTAssertEqual(eval("a × b ÷ 2"), 12, "the plan's signs read too")
        XCTAssertNil(CmsFormExpr.parse("a +"), "an expression that doesn't read")
        XCTAssertEqual(CmsFormExpr.parse("round(job.rate * hours)")?.names, ["job.rate", "hours"])
    }

    func testFormatsAndTemplates() {
        XCTAssertEqual(CmsFormText.duration(480), "8h")
        XCTAssertEqual(CmsFormText.duration(450), "7h 30m")
        XCTAssertEqual(CmsFormText.duration(0), "0m")
        XCTAssertEqual(CmsFormText.show(number: 88, format: "0.00"), "88.00")
        XCTAssertEqual(CmsFormText.show(number: nil, truth: false, format: "Paid;Unpaid"), "Unpaid")
        XCTAssertEqual(CmsFormText.fill("{a} and {b|x}") { name, format in name + (format ?? "") }, "a and bx")
    }

    func testReviewFormatDoesNotConvertTheNumericDraftOrTreatMinutesAsHours() throws {
        var field = CmsActionInputDef(name: "quantity", type: "float")
        XCTAssertNil(field.reviewFormat)
        field.reviewFormat = "decimalHours"
        let decoded = try JSONDecoder().decode(CmsActionInputDef.self, from: JSONEncoder().encode(field))
        let draft = CmsActionForm.draft([decoded], values: ["quantity": .number(7.5)])
        let values = CmsFormValues(inputs: [decoded], computed: [], draft: draft)
        XCTAssertEqual(values.text("quantity", format: decoded.reviewFormat), "7h 30m")
        XCTAssertEqual(values.text("quantity", format: nil), "7.5")
        XCTAssertEqual(draft["quantity"], .text("7.5"))
        XCTAssertEqual(CmsFormText.show(number: 0.25, format: "decimalHours"), "0h 15m")
        XCTAssertEqual(CmsFormText.show(number: 2, format: "decimalHours"), "2h")
        XCTAssertEqual(CmsFormText.show(number: 90, format: "durationHours"), "1h 30m")
    }

    // MARK: The live values

    func testComputedValuesReadInputsTheChosenRowAndLists() {
        let config = shift
        let inputs = config.inputs!
        var draft = CmsActionForm.initialDraft(inputs)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        draft["start"] = .date(start)
        draft["end"] = .date(start.addingTimeInterval(8 * 3600 + 30 * 60))
        draft["job"] = .text("7")
        draft["breaks"] = .list([["total_break_time": .number(1800), "is_paid_break": .bool(false)],
                                 ["total_break_time": .number(900), "is_paid_break": .bool(true)]], removed: [])
        let values = CmsFormValues(inputs: inputs, computed: config.form!.computed, draft: draft,
                                   chosenRow: { $0 == "job" ? ["id": .number(7), "rate": .number(11)] : nil })
        XCTAssertEqual(values.number("worked"), 480, "8h 30m less the 30m unpaid break")
        XCTAssertEqual(values.fill(config.form!.title!), "8h", "the title")
        XCTAssertEqual(values.number("pay"), 88)
        XCTAssertEqual(values.fill("{worked|duration} × {job.rate|0.00}"), "8h × 11.00", "a chosen option's column")
        XCTAssertEqual(values.fill("{pay|0.00}"), "88.00", "a format in the slot")
        XCTAssertEqual(values.fillComplete("{worked|duration} × {job.rate|0.00}"), "8h × 11.00")
        let noJob = CmsFormValues(inputs: inputs, computed: config.form!.computed, draft: draft, chosenRow: { _ in nil })
        XCTAssertNil(noJob.fillComplete("{worked|duration} × {job.rate|0.00}"),
                     "a summary detail with a blank slot is hidden (no job chosen yet)")
        XCTAssertEqual(values.fill("{pay}"), "88", "unformatted: at most 2 decimal places")
        let breaks = inputs.first { $0.name == "breaks" }!
        XCTAssertEqual(CmsFormValues.itemText(nil, item: ["total_break_time": .number(1800), "is_paid_break": .bool(false),
                                                          "break_type": .string("quick_break")], fields: breaks.fields!), "30 min",
                       "the web's reading: visible fields joined, a duration in words, a false truth left out")
        XCTAssertEqual(CmsFormValues.itemText(nil, item: ["total_break_time": .number(4500), "is_paid_break": .bool(true)],
                                              fields: breaks.fields!), "1 h 15 min · is_paid_break", "a true truth reads as its label")
    }

    // MARK: What a computed value shows and sends

    /// A date reaches a site function as the web's field holds it: the day and time on this phone's clock.
    func testADateReachesAFunctionAsLocalClockText() async throws {
        let echo = CmsFunctionDef(id: "fn_echo", slug: "echo", name: "Echo",
                                  inputs: [CmsFunctionInputDef(name: "at", type: "string")], resultType: "string",
                                  code: "function compute(input) { return String(input.at); }")
        var start = CmsActionInputDef(name: "start", type: "timestamp"), day = CmsActionInputDef(name: "day", type: "date")
        start.required = true; day.required = true
        let moment = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 14, minute: 5)))
        let values = CmsFormValues(inputs: [start, day], computed: [
            CmsComputedDef(name: "a", expr: "fn.echo(start)", format: nil), CmsComputedDef(name: "b", expr: "fn.echo(day)", format: nil),
        ], draft: ["start": .date(moment), "day": .date(moment)], functions: ["echo": echo], siteRevision: "s", functionCache: CmsFunctionResultCache())
        let states = await values.resolveAllFunctions()
        XCTAssertEqual(states["a"], .value(.text("2026-12-18T14:05")))
        XCTAssertEqual(states["b"], .value(.text("2026-12-18")))
    }

    /// While a function works out the next answer, what is on screen stays, and Save still waits.
    func testAComputedValueStaysOnScreenWhileItsFunctionWorks() async {
        let double = CmsFunctionDef(id: "fn_double", slug: "double", name: "Double",
                                    inputs: [CmsFunctionInputDef(name: "n", type: "number")], resultType: "number",
                                    code: "function compute(input) { return input.n * 2; }")
        let inputs = [CmsActionInputDef(name: "hours", type: "float")]
        let computed = [CmsComputedDef(name: "pay", expr: "fn.double(hours)", format: nil), CmsComputedDef(name: "total", expr: "pay + 1", format: nil)]
        let cache = CmsFunctionResultCache()
        func values(_ hours: String, settled: [String: CmsFormEvalState] = [:]) -> CmsFormValues {
            CmsFormValues(inputs: inputs, computed: computed, draft: ["hours": .text(hours)], functions: ["double": double],
                          siteRevision: "s", functionCache: cache, settled: settled)
        }
        XCTAssertEqual(values("4").fill("£{total}"), "£", "nothing worked out yet")
        let settled = await values("4").resolveAllFunctions()
        let next = values("5", settled: settled)
        XCTAssertEqual(next.fill("£{total}"), "£9", "the last answer, until the next one")
        XCTAssertEqual(next.computedStates["total"], .pending)
        _ = await next.resolveAllFunctions()
        XCTAssertEqual(next.fill("£{total}"), "£11")
    }

    // MARK: Filled from a row, and sent

    func testADraftFilledFromARowAndWhatIsSent() {
        let config = shift
        let inputs = config.inputs!
        let row: [String: CmsJSON] = [
            "id": .string("42"),
            "job": .string("7"),
            "start": .string("2026-10-29T09:00:00Z"),
            "end": .string("2026-10-29 17:00:00"),
            // An endpoint read's nested array arrives as JSON text.
            "breaks": .string(#"[{"id":5,"break_type":"quick_break","total_break_time":1800,"is_paid_break":false}]"#),
            "notes": .null,
        ]
        let draft = CmsActionForm.draft(inputs, values: row)
        XCTAssertEqual(CmsActionForm.listItems(draft["breaks"]).first?["id"], .number(5), "an item keeps its own key")
        if case .date(let d)? = draft["end"] { XCTAssertNotNil(d, "a zoneless timestamp reads on the viewer's clock") }
        XCTAssertEqual(draft["job"], .text("7"))

        // A break removed: sent as { id, _destroy: true }.
        var edited = draft
        edited["breaks"] = .list([], removed: CmsActionForm.listItems(draft["breaks"]))
        let check = CmsActionForm.validate(inputs, draft: edited)
        XCTAssertEqual(check.values["breaks"], .array([.object(["id": .number(5), "_destroy": .bool(true)])]))
        XCTAssertEqual(check.values["notes"], .null)
        let params = CmsActionForm.typedParams(inputs, values: check.values)
        XCTAssertEqual(params["breaks"]?.objectValue?["value"], .string(#"[{"_destroy":true,"id":5}]"#),
                       "a list goes as its JSON text, as a json input does")
        // Without removedItems a removed item is left out.
        var plain = inputs.first { $0.name == "breaks" }!
        plain.removedItems = nil
        XCTAssertEqual(CmsActionForm.listWire(plain, items: [], removed: [["id": .number(5)]]), .array([]))
    }

    @MainActor
    func testARunsWarningShowsBesideTheSuccessMessage() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.showWarning("Step 1 (PUT /api/v1/track_hours/42.json) wasn't saved: 422")
        runtime.showNotice("Entry added")
        let shown = expectation(description: "both")
        DispatchQueue.main.async {
            XCTAssertEqual(runtime.notice?.message, "Entry added")
            XCTAssertEqual(runtime.notice?.warning, "Step 1 (PUT /api/v1/track_hours/42.json) wasn't saved: 422",
                           "the warning stays beside the success message")
            shown.fulfill()
        }
        wait(for: [shown], timeout: 1)
    }

    func testARowFormSpec() {
        let spec = CmsRowFormSpec(.object([
            "mutationSlug": .string("edit_shift"), "deleteMutationSlug": .string("delete_shift"),
            "values": .object(["id": .string("{id}"), "start": .string("{starts_at}")]),
            "load": .object(["querySlug": .string("shift_detail"), "params": .object(["id": .string("{id}")])]),
        ]))
        XCTAssertEqual(spec?.mutationSlug, "edit_shift")
        XCTAssertEqual(spec?.deleteMutationSlug, "delete_shift")
        XCTAssertEqual(spec?.values["start"], "{starts_at}")
        XCTAssertEqual(spec?.load?.querySlug, "shift_detail")
        XCTAssertNil(CmsRowFormSpec(.object(["values": .object([:])])), "no mutation, no form")
    }

    #if os(iOS)
    @MainActor
    func testTapAwayLeavesSystemAlertActionsAndTextEditingToTheirOwners() {
        let alert = UIAlertController(title: "Edit amount", message: nil, preferredStyle: .alert)
        alert.addTextField()
        alert.addAction(UIAlertAction(title: "Save", style: .default))
        XCTAssertFalse(TapAwayInstaller.shouldDismiss(from: alert.view))
        let field = UITextField()
        let accessory = UIView()
        field.addSubview(accessory)
        XCTAssertFalse(TapAwayInstaller.shouldDismiss(from: accessory))
        XCTAssertFalse(TapAwayInstaller.shouldDismiss(from: UITextView()))
        XCTAssertTrue(TapAwayInstaller.shouldDismiss(from: UIButton()))
    }

    func testDateSetFitsSafeWidthAndAvoidsTheDuoSystemStrip() {
        // The cover is 466 points wide with 84 points reserved on one side.
        let field = CGRect(x: 32, y: 206, width: 318, height: 52)
        for offset: CGFloat in [0, 84] {
            let safe = CGRect(x: offset, y: 0, width: 382, height: 678)
            let width = CmsPickerPlacement.width(preferred: 352, safe: safe)
            XCTAssertEqual(width, 352)
            XCTAssertLessThanOrEqual(width + 24, safe.width)
            XCTAssertEqual(CmsPickerPlacement.choose(anchor: field.offsetBy(dx: offset, dy: 0),
                                                      safe: safe, contentHeight: 432,
                                                      preferredHeight: CmsDayCalendar.popoverHeight), .sheet)
        }
        XCTAssertEqual(CmsPickerPlacement.width(preferred: 352, safe: CGRect(x: 0, y: 0, width: 320, height: 640)), 296)
    }

    func testDateSetChoosesOnlyASideThatFitsIncludingTheArrow() {
        let safe = CGRect(x: 0, y: 47, width: 390, height: 763)
        let high = CGRect(x: 32, y: 271, width: 326, height: 52)
        let low = high.offsetBy(dx: 0, dy: 311)
        func placement(_ field: CGRect, height: CGFloat) -> CmsPickerPlacement {
            CmsPickerPlacement.choose(anchor: field, safe: safe, contentHeight: height,
                                      preferredHeight: CmsDayCalendar.popoverHeight)
        }
        // The normal Holiday field on the 12 has 487 pt below it, just short
        // of the six-week popover plus arrow, so a sheet opens here.
        XCTAssertEqual(placement(high, height: 449), .sheet)
        XCTAssertEqual(placement(high.offsetBy(dx: 0, dy: -9), height: 449), .below)
        XCTAssertEqual(placement(high.offsetBy(dx: 0, dy: -9), height: 481), .sheet)
        XCTAssertEqual(placement(low, height: 440), .above)
        XCTAssertEqual(placement(low, height: 540), .sheet)
    }

    @MainActor
    func testPinnedSheetFeedbackKeepsItsHeightWhileTypingAndNeverCutsOffLongMessages() {
        for size in [DynamicTypeSize.large, .xLarge, .accessibility1] {
            func height(_ message: String?, reserved: Bool = true) -> CGFloat {
                let feedback = CmsRecordFormSheet.feedbackText(message, reserveSpace: reserved)
                let host = UIHostingController(rootView: feedback.dynamicTypeSize(size))
                return host.sizeThatFits(in: CGSize(width: 350, height: 763)).height
            }
            let initial = height(nil)
            XCTAssertGreaterThan(initial, height("Total", reserved: false))
            XCTAssertEqual(height("2 × 1.75 = 3.50"), initial, accuracy: 1)
            XCTAssertEqual(height("Enter a positive value with up to two decimal places."), initial, accuracy: 1)
            let long = "One\nTwo\nThree\nFour\nFive"
            XCTAssertGreaterThan(height(long), initial)
            XCTAssertEqual(height(long), height(long, reserved: false), accuracy: 1)
        }
    }

    @MainActor
    func testSegmentedChoicesStayTappableAndStackAtAccessibilitySizes() {
        let options = ["Post", "Collect", "Courier"].map { CmsFormChoice(column: .init(value: $0)) }
        let picker = CmsSegmentedChoicePicker(theme: CmsPortalTheme(config: nil), label: "Delivery",
                                               options: options, selection: .constant("Courier"))
        func measured(_ size: DynamicTypeSize) -> CGSize {
            let host = UIHostingController(rootView: picker.dynamicTypeSize(size))
            return host.sizeThatFits(in: CGSize(width: 326, height: 763))
        }
        let regular = measured(.large)
        XCTAssertGreaterThanOrEqual(regular.height, 44)
        XCTAssertLessThan(regular.height, 2 * 44)
        let accessible = measured(.accessibility1)
        XCTAssertLessThanOrEqual(accessible.width, 326)
        XCTAssertGreaterThanOrEqual(accessible.height, 3 * 44)
    }

    @MainActor
    func testConfirmedDateKeepsSixWeeksAboveActionsWhenPopoverBecomesASheet() throws {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 11, day: 30)))
        let picker = CmsInlineDatePicker(label: "To", selection: .constant(date), lower: date,
                                         dateOnly: true, upper: .distantFuture)
        let host = UIHostingController(rootView: picker.confirmationGrid)
        for category: UIContentSizeCategory in [.large, .extraLarge, .accessibilityMedium] {
            host.traitOverrides.preferredContentSizeCategory = category
            let floating = host.sizeThatFits(in: CGSize(width: CmsCalendarGrid.panelWidth, height: 763))
            let sheet = host.sizeThatFits(in: CGSize(width: 374, height: 763))
            XCTAssertEqual(sheet, floating, "A wider sheet must not stretch the day cells at \(category)")
            XCTAssertLessThanOrEqual(sheet.width, 320)
            XCTAssertGreaterThanOrEqual(sheet.height, 88 + 6 * 46 + 4)
        }
        let safe = CGRect(x: 0, y: 47, width: 390, height: 763)
        let from = CGRect(x: 44, y: 322, width: 302, height: 44)
        let height = CmsCalendarGrid.minimumHeight(at: CmsCalendarGrid.width) + 4 + 1 + 50
        XCTAssertEqual(CmsPickerPlacement.choose(anchor: from, safe: safe,
                                                contentHeight: height, preferredHeight: 0), .below)
        XCTAssertEqual(CmsPickerPlacement.choose(anchor: from.offsetBy(dx: 0, dy: 60), safe: safe,
                                                contentHeight: height, preferredHeight: 0), .sheet)
    }

    func testDateSetReservesSixWeeksWithoutStretchingOnAnUnfoldedScreen() {
        for proposal: CGFloat? in [nil, 320, 653, .infinity] {
            let cover = CmsDayCalendar.gridSize(proposedWidth: proposal) { width in
                XCTAssertEqual(width, 320)
                return 448.5
            }
            XCTAssertEqual(cover, CGSize(width: 320, height: 449))
        }
        let narrow = CmsDayCalendar.gridSize(proposedWidth: 264) { _ in 280 }
        XCTAssertEqual(narrow.width, 264)
        XCTAssertGreaterThanOrEqual(narrow.height - 88, 6 * 44)
        let zero = CmsDayCalendar.gridSize(proposedWidth: 0) { _ in
            XCTFail("Do not measure UIKit at zero width")
            return 0
        }
        XCTAssertEqual(zero, .zero)
    }

    func testDateSetMeasuresAllSixRowsBeforeChoosingAPopoverAtLargerSizes() {
        let safe = CGRect(x: 0, y: 47, width: 390, height: 763)
        let field = CGRect(x: 32, y: 204, width: 326, height: 52)
        let compact = CmsDayCalendar.gridSize(proposedWidth: 320) { _ in 449 }
        let large = CmsDayCalendar.gridSize(proposedWidth: 320) { _ in 505 }
        // At Accessibility Medium the 30 November button ended 453 pt
        // below the grid's origin. A 405 pt calendar put it behind Done.
        XCTAssertGreaterThanOrEqual(large.height, 453)
        let footerAndInsets: CGFloat = 48 + 4 + 1 + 12
        XCTAssertEqual(CmsPickerPlacement.choose(anchor: field, safe: safe,
                                                 contentHeight: compact.height + footerAndInsets,
                                                 preferredHeight: CmsDayCalendar.popoverHeight), .below)
        XCTAssertEqual(CmsPickerPlacement.choose(anchor: field, safe: safe,
                                                 contentHeight: large.height + footerAndInsets,
                                                 preferredHeight: CmsDayCalendar.popoverHeight), .sheet)
    }

    @MainActor
    func testDateSetRespectsNativeCalendarHeightWithBlockedDaysAndLargerText() {
        for category: UIContentSizeCategory in [.large, .extraLarge, .accessibilityMedium] {
            let calendar = CmsDayCalendar(days: .constant(["2026-11-30"]), blocked: .constant(false),
                                          allowed: nil, excluded: ["2026-11-10"], tint: .blue, fitToWidth: true)
            let host = UIHostingController(rootView: calendar)
            host.traitOverrides.preferredContentSizeCategory = category
            let actual = host.sizeThatFits(in: CGSize(width: 320, height: 678))
            let native = UICalendarView()
            native.traitOverrides.preferredContentSizeCategory = category
            native.fontDesign = .rounded
            native.visibleDateComponents = DateComponents(year: 2026, month: 11)
            native.wantsDateDecorations = true
            let required = native.systemLayoutSizeFitting(
                CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel)
            XCTAssertEqual(actual.width, 320)
            XCTAssertGreaterThanOrEqual(actual.height, required.height, "Last week at \(category.rawValue)")
        }
    }
    #endif

    func testDayEditsClampTheSuggestionAndAcceptEitherInclusiveBoundary() throws {
        let first = try XCTUnwrap(CmsDatePredicate.date(fromIso: "2026-12-10"))
        let last = try XCTUnwrap(CmsDatePredicate.date(fromIso: "2026-12-11"))
        var edit = try XCTUnwrap(CmsDayEdit(startingAt: last.addingTimeInterval(172800), lower: first, upper: last))
        XCTAssertEqual(edit.confirmed, last)
        edit.day = first.addingTimeInterval(3600)
        XCTAssertEqual(edit.confirmed, first)
        edit.day = first.addingTimeInterval(-1)
        XCTAssertNil(edit.confirmed)
        XCTAssertNil(CmsDayEdit(startingAt: last, lower: last, upper: first))
        XCTAssertEqual(CmsDayEdit(startingAt: first, lower: last, upper: last)?.confirmed, last)
    }

    func testStaticChoicesKeepTheirIdsAndColourHintsInTheSharedList() {
        let choice = CmsColumnChoice(value: "42", label: "Work", description: "Office", color: "#336699", dot: true)
        let option = CmsFormChoice(column: choice)
        XCTAssertEqual(option.id, choice.value)
        XCTAssertEqual(option.label, choice.label)
        XCTAssertEqual(option.description, choice.description)
        XCTAssertEqual(option.dot, true)
        XCTAssertEqual(option.color, choice.color)
    }

    /// The field's picker style overrides the form default. Unknown styles count as unset.
    func testADatePickersStyle() {
        let config = json(CmsActionConfigDef.self, #"""
        { "inputs": [
            { "name": "start", "type": "timestamp" },
            { "name": "end", "type": "timestamp", "picker": "inline" },
            { "name": "day", "type": "date", "picker": "wobbly" } ],
          "form": { "picker": "floating", "sections": [ { "items": [ { "row": ["start", "end"] } ] } ] } }
        """#)
        let form = config.form
        XCTAssertEqual(form?.picker, "floating")
        let inputs = Dictionary(uniqueKeysWithValues: (config.inputs ?? []).map { ($0.name, $0) })
        XCTAssertEqual(CmsDatePickerStyle.resolve(inputs["start"]!, form: form), .floating)
        XCTAssertEqual(CmsDatePickerStyle.resolve(inputs["end"]!, form: form), .inline)
        XCTAssertEqual(CmsDatePickerStyle.resolve(inputs["day"]!, form: form), .floating)
        XCTAssertEqual(CmsDatePickerStyle.resolve(inputs["start"]!, form: nil), .sheet)
        XCTAssertEqual(CmsDatePickerStyle.resolve(inputs["end"]!, form: nil), .inline)
        // Kept when stored.
        let again = try! JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form!))
        XCTAssertEqual(again.picker, "floating")
        XCTAssertEqual(inputs["end"]!.picker, "inline")
    }

    /// A choice may lead elsewhere: only a row that says so, on the record its page asks for.
    func testAChoiceLeadsToAnotherPageOnItsOwnRecord() throws {
        let query = try JSONDecoder().decode(CmsActionOptionsQuery.self, from: Data("""
        {"querySlug":"studios","valueColumn":"id","opens":{"column":"by_request","page":"ask","query":"asked","params":{"id":"{id}","words":"At {name}"}}}
        """.utf8))
        let opens = try XCTUnwrap(query.opens)
        XCTAssertEqual([opens.page, opens.query], ["ask", "asked"])
        let row: [String: CmsJSON] = ["id": .number(7), "name": .string("Kiln")]
        XCTAssertEqual(opens.record(row.merging(["by_request": .bool(true)]) { $1 }), ["id": .number(7), "words": .string("At Kiln")])
        for said in [CmsJSON.bool(false), .null, .string("")] { XCTAssertNil(opens.record(row.merging(["by_request": said]) { $1 })) }
        XCTAssertNil(opens.record(row))
        XCTAssertNil(opens.record(nil))
    }

    /// A record that opens to read may say why, in the row's own words; a row with nothing to say has only "Read only".
    func testARecordShownToReadSaysWhyItCannotBeChanged() throws {
        func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }
        func spec(_ note: String) throws -> CmsRowFormSpec? {
            CmsRowFormSpec(try json("""
            {"mutationSlug":"edit_visit","values":{"id":"{id}","title":"{title}"},
             "readOnly":{"when":{"column":"locked","equals":true},"values":{"title":"{title}"}\(note)}}
            """))
        }
        let mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {"slug":"edit_visit","name":"Edit","action":{"operation":"custom","enabled":true,"inputs":[{"name":"title","type":"string"}],
         "form":{"style":"singleCard","sections":[{"items":["title"]}]}}}
        """.utf8))
        let row: [String: CmsJSON] = ["id": .number(1), "title": .string("Pots"), "locked": .bool(true), "why": .string("Ask the studio to move it.")]
        func note(_ setting: String, _ row: [String: CmsJSON]) throws -> String? {
            let request = CmsRecordFormRequest(spec: try XCTUnwrap(spec(setting)), row: row)
            return try XCTUnwrap(request.readOnlyRecord(mutation)).note
        }
        XCTAssertEqual(try note(#","note":"{why}""#, row), "Ask the studio to move it.")
        XCTAssertNil(try note(#","note":"{why}""#, row.merging(["why": .null]) { _, new in new }))
        XCTAssertNil(try note("", row))
        XCTAssertNil(try spec(#","note":5"#), "a note is words")
    }

    /// A link in a form opens a page, or runs an action on its record while a value says so. One that does neither is left out.
    func testALinkInAFormOpensAPageOrRunsAnAction() throws {
        let form = try XCTUnwrap(json(CmsActionConfigDef.self, #"""
        { "form": { "sections": [ { "items": [
          { "link": { "title": "Opening hours", "icon": "clock", "open": { "page": "hours" } } },
          { "link": { "title": "Bill this visit", "run": "bill_visit", "inputs": { "from": "{starts_at|yyyy-MM-dd}" },
                      "needs": { "entitlement": "billing" }, "when": { "input": "status", "in": ["done"] } } },
          { "link": { "title": "Nowhere" } },
          { "link": { "title": "Nothing to open", "open": { "form": { "values": { "id": "{id}" } } } } },
          { "link": { "title": "Book another", "open": { "form": { "mutationSlug": "book", "values": { "room": "{room}" } } } } },
          { "link": { "title": "Member number", "detail": "No. {id}", "look": "field", "open": { "copy": "{id}", "message": "Copied" } } } ] } ] } }
        """#).form)
        let links = form.sections[0].items.compactMap { if case .link(let link) = $0 { return link } else { return nil } }
        XCTAssertEqual(links.map(\.title), ["Opening hours", "Bill this visit", "Book another", "Member number"])
        XCTAssertEqual(form.links, links)
        XCTAssertEqual([links[3].look, links[3].detail, links[3].open?.copy, links[3].open?.message], ["field", "No. {id}", "{id}", "Copied"])
        XCTAssertEqual(CmsRowFormSpec(links[2].open?.form)?.values, ["room": "{room}"])
        XCTAssertEqual([links[0].open?.page, links[0].run], ["hours", nil])
        XCTAssertEqual([links[1].open?.page, links[1].run], [nil, "bill_visit"])
        XCTAssertEqual(links[1].inputs, ["from": "{starts_at|yyyy-MM-dd}"])
        XCTAssertEqual(links[1].when, CmsShowWhen(input: "status", in: ["done"]))
        XCTAssertEqual(CmsNeed(links[1].needs)?.entitlement, "billing")
        XCTAssertEqual(json(CmsActionConfigDef.self, String(decoding: try JSONEncoder().encode(["form": form]), as: UTF8.self)).form, form, "and is written as it was read")
    }

    #if os(macOS)
    /// A picture beside what was chosen takes nothing from the words, which were drawn at four fifths of their size.
    @MainActor
    func testAPictureLeavesAChosenAnswerItsSize() throws {
        let runtime = CmsRuntime(cmsId: "halls", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        func words(_ picture: NSImage?) throws -> Int {
            let field = CmsUnderlinedValue(theme: runtime.theme, label: "Room", value: "Hall", tint: Color(red: 1, green: 0, blue: 0), image: picture) // theme-exempt: counted below
            let drawn = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: field.frame(width: 300, height: 64)).cgImage))
            return (0..<drawn.pixelsHigh).reduce(0) { sum, y in
                sum + (0..<drawn.pixelsWide).count { x in
                    guard let colour = drawn.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return colour.alphaComponent > 0.5 && colour.redComponent > 0.7 && colour.greenComponent < 0.3
                }
            }
        }
        let alone = try words(nil)
        XCTAssertGreaterThan(alone, 20)
        XCTAssertEqual(Double(try words(NSImage(size: NSSize(width: 24, height: 24)))), Double(alone), accuracy: Double(alone) * 0.06)
    }
    #endif

    /// The form a link opens has what this one holds: a day as a day, a number as a number, what was worked out, and words with their format.
    @MainActor
    func testAFormALinkOpensIsFilledFromThisOne() throws {
        let inputs = [json(CmsActionInputDef.self, #"{"name":"room","type":"integer"}"#), json(CmsActionInputDef.self, #"{"name":"by","type":"string"}"#),
                      json(CmsActionInputDef.self, #"{"name":"from","type":"date"}"#), json(CmsActionInputDef.self, #"{"name":"term","type":"string"}"#),
                      json(CmsActionInputDef.self, #"{"name":"to","type":"date"}"#)]
        let computed = [json(CmsComputedDef.self, #"{"name":"first","expr":"if(by == 'term', term, from)"}"#), json(CmsComputedDef.self, #"{"name":"twice","expr":"room * 2"}"#)]
        let day = try XCTUnwrap(CmsCalendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21)))
        let values = { (by: String) in CmsFormValues(inputs: inputs, computed: computed, draft: [
            "room": .text("7"), "by": .text(by), "from": .date(day), "term": .text("2026-09-01"), "to": .date(nil)]) }
        let spec = try XCTUnwrap(CmsRowFormSpec(json(CmsJSON.self, #"""
        { "mutationSlug": "book", "values": { "room_id": "{room}", "starts": "{first}", "ends": "{to}", "twice": "{twice}", "record": "{id}",
                                              "title": "Room {room}, {from|yyyy}", "by": "{by}" } }
        """#)))
        let runtime = CmsRuntime(cmsId: "halls", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let request = try XCTUnwrap(CmsRecordFormRequest.linked(spec, from: values("day"), record: ["id": .number(3)], runtime: runtime))
        XCTAssertEqual(request.spec.mutationSlug, "book")
        XCTAssertEqual(CmsRecordFormRequest.values(request.spec, row: request.row), [
            "room_id": .string("7"), "starts": .string("2026-12-21"), "ends": .string(""), "twice": .number(14), "record": .number(3), "title": .string("Room 7, 2026"), "by": .string("day")])
        let term = try XCTUnwrap(CmsRecordFormRequest.linked(spec, from: values("{term}"), record: [:], runtime: runtime))
        XCTAssertEqual(CmsRecordFormRequest.values(term.spec, row: term.row)["by"], .string("{term}"), "what somebody typed is not a slot")
    }

    /// A link to a form that reads its own record: this form says whose it is, and the other's values stay templates over what it reads. Its
    /// line is over that record too, nothing until it has come, and blank where there is nothing in it.
    @MainActor
    func testALinkToAFormWithARecordOfItsOwn() throws {
        let values = CmsFormValues(inputs: [json(CmsActionInputDef.self, #"{"name":"name","type":"string"}"#)], computed: [], draft: ["name": .text("Cafe")])
        let spec = try XCTUnwrap(CmsRowFormSpec(json(CmsJSON.self, #"""
        { "mutationSlug": "place", "load": { "querySlug": "places", "params": { "job": "{id}", "called": "{name}" } }, "values": { "address": "{address}", "name": "{title}" } }
        """#)))
        let runtime = CmsRuntime(cmsId: "halls", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let request = try XCTUnwrap(CmsRecordFormRequest.linked(spec, from: values, record: ["id": .number(3), "name": .string("Old")], runtime: runtime))
        XCTAssertEqual(request.spec.values, ["address": "{address}", "name": "{title}"])
        XCTAssertEqual(CmsRecordFormRequest.params(try XCTUnwrap(request.spec.load), row: request.row), ["job": "3", "called": "Cafe"])

        let read = { (rows: [[String: CmsJSON]]) -> CmsRuntime.QueryState in .ok(CmsQueryResult(rows: rows, schema: [])) }
        XCTAssertNil(CmsRecordFormSheet.words("{symbol}{rate}", from: .loading))
        XCTAssertEqual(CmsRecordFormSheet.words("{symbol}{rate}", from: read([["symbol": .string("£"), "rate": .string("12.50")], ["rate": .string("9")]])), "£12.50")
        XCTAssertEqual(CmsRecordFormSheet.words("At {address}", from: read([["address": .null]])), "")
        XCTAssertEqual(CmsRecordFormSheet.words("At {address}", from: read([])), "")
    }

    /// One of the phone's own settings among the fields, such as a photo kept on this phone: none of the form's answers, and written as it was read.
    func testASettingStandsAmongAFormsFields() throws {
        let form = try XCTUnwrap(json(CmsActionConfigDef.self, #"""
        { "form": { "sections": [ { "items": [ "icon", { "setting": { "setting": "localImage", "itemId": "{id}", "label": "Your own photo" } },
                                               { "setting": { "label": "Which one isn't said" } }, { "setting": "localImage" } ] } ] } }
        """#).form)
        XCTAssertEqual(form.sections[0].items, [.input("icon"), .setting(["setting": .string("localImage"), "itemId": .string("{id}"), "label": .string("Your own photo")])])
        XCTAssertEqual(form.namesUsed, ["icon"])
        XCTAssertEqual(CmsFormSteps.inputNames(CmsFormStep(sections: form.sections)), ["icon"])
        XCTAssertEqual(json(CmsActionConfigDef.self, String(decoding: try JSONEncoder().encode(["form": form]), as: UTF8.self)).form, form)
    }

    /// `image.fit` of a choice's pictures: whole with a margin round it, or filling its tile.
    func testAChoicesPictureSaysHowItStandsInItsTile() {
        let read = { (image: String) in
            CmsDropdownChoice.picture(input: self.json(CmsActionInputDef.self, #"{"name":"pick","type":"string"}"#),
                                      query: self.json(CmsActionOptionsQuery.self, #"{"querySlug":"jobs","valueColumn":"id","image":"# + image + "}"))?.image
        }
        XCTAssertEqual(read(#"{"chain":[{"source":"logos","column":"brand"}],"fit":"contain"}"#)?.fit, "contain")
        XCTAssertEqual(read(#"{"chain":[{"source":"logos","column":"brand"}],"fit":"contain"}"#)?.chain.count, 1)
        XCTAssertNil(read(#"{"chain":[{"source":"logos","column":"brand"}]}"#)?.fit)
    }

    /// A layout on a form is drawn from what the form holds now, as a card's is from its row: what is chosen, its label and its own columns,
    /// and what was worked out. One whose `when` doesn't hold is nothing.
    func testALayoutOnAFormShowsWhatIsChosen() throws {
        let form = try XCTUnwrap(json(CmsActionConfigDef.self, #"""
        { "form": { "sections": [ { "items": [
          { "layout": { "kind": "stack", "children": [ { "kind": "icon", "sf": "{symbol}", "background": "{colour}" },
                                                       { "kind": "text", "text": "{symbol.label} for {room.name}, {beds} beds" } ] } },
          { "layout": "words" }, "symbol",
          { "layout": { "kind": "text", "text": "Full", "when": { "column": "beds", "equals": 9 } } } ] } ] } }
        """#).form)
        let layouts = form.sections[0].items.compactMap { if case .layout(let node) = $0 { return node } else { return nil } }
        XCTAssertEqual(layouts.count, 2, "one that isn't a node is left out")
        XCTAssertEqual(form.namesUsed, ["symbol"])
        XCTAssertEqual(json(CmsActionConfigDef.self, String(decoding: try JSONEncoder().encode(["form": form]), as: UTF8.self)).form, form, "and is written as it was read")

        let inputs = [json(CmsActionInputDef.self, #"{"name":"symbol","type":"string","options":{"choices":[{"value":"leaf","label":"A leaf"}]}}"#),
                      json(CmsActionInputDef.self, #"{"name":"colour","type":"string"}"#), json(CmsActionInputDef.self, #"{"name":"room","type":"string"}"#),
                      json(CmsActionInputDef.self, #"{"name":"note","type":"string"}"#)]
        let values = CmsFormValues(inputs: inputs, computed: [json(CmsComputedDef.self, #"{"name":"beds","expr":"room * 2"}"#)],
                                   draft: ["symbol": .text("leaf"), "colour": .text("#22A45D"), "room": .text("2"), "note": .text("")],
                                   chosenRow: { $0 == "room" ? ["name": .string("Garden room")] : nil })
        XCTAssertEqual(values.row["symbol.label"], .string("A leaf"))
        XCTAssertNil(values.row["note"])
        let root = try XCTUnwrap(CmsPrimitives.resolve(layouts[0], row: values.row, slot: CmsPrimitiveTree.slot).root)
        XCTAssertEqual(root.children?.first?.sf, "leaf")
        XCTAssertNotNil(root.children?.first?.background)
        XCTAssertEqual(root.children?.last?.text, "A leaf for Garden room, 4 beds")
        XCTAssertFalse(CmsPrimitiveTree.hasSomething(in: layouts[1], row: values.row))
    }

    /// Somebody else's lines in a note are over the field and stay as they are, whatever is typed under them.
    func testLinesOfSomebodyElsesInANoteStay() {
        let came = "Studio: bring an apron\nRunning late\nStudio: kiln is off"
        let kept = CmsKeptLines.found(in: came, beginning: "Studio: ")
        XCTAssertEqual(kept, ["Studio: bring an apron", "Studio: kiln is off"])
        XCTAssertEqual(CmsKeptLines.own(came, without: kept), "Running late")
        // As it is typed: the end of a line, an empty one and a space are the person's to have.
        for own in ["", "Running late ", "Running late\n", "Running late\n\nsorry", "Studio: is that you?"] {
            let text = CmsKeptLines.text(kept, own: own)
            XCTAssertEqual(CmsKeptLines.own(text, without: kept), own)
            XCTAssertTrue(text.hasPrefix(kept.joined(separator: "\n")))
        }
        XCTAssertEqual(CmsKeptLines.found(in: came, beginning: nil), [])
        XCTAssertEqual(CmsKeptLines.found(in: "Running late", beginning: "Studio: "), [])
        XCTAssertEqual(CmsKeptLines.own(came, without: []), came)
        XCTAssertEqual(json(CmsActionInputDef.self, #"{"name":"note","type":"string","keptLines":"Studio: "}"#).keptLines, "Studio: ")
    }

    /// One that somebody else keeps can leave a note open: the form is drawn whole, with the rest of it shut.
    func testAFormCanBeShutButForSomeOfItsInputs() throws {
        func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }
        func spec(_ open: String) throws -> CmsRowFormSpec? {
            CmsRowFormSpec(try json("""
            {"mutationSlug":"edit_visit","values":{"id":"{id}","title":"{title}","note":"{note}"},"source":"visit","deleteMutationSlug":"drop_visit",
             "deleteLabel":"Delete","editLabel":"Edit","actions":[{"label":"Copy","mutationSlug":"copy_visit"}],
             "readOnly":{"when":{"column":"theirs","equals":true},"values":{"title":"{title}"},"note":"{why}"\(open)}}
            """))
        }
        let theirs: [String: CmsJSON] = ["id": .number(1), "title": .string("Pots"), "theirs": .bool(true), "why": .string("Ask the studio to move it.")]
        let request = CmsRecordFormRequest(spec: try XCTUnwrap(spec(#","open":["note"]"#)), row: theirs)
        XCTAssertFalse(request.spec.isReadOnly)
        XCTAssertEqual(request.locked, .init(open: ["note"], note: "Ask the studio to move it."))
        XCTAssertEqual([request.locked?.shuts("title"), request.locked?.shuts("note")], [true, false])
        XCTAssertEqual(request.spec.values, ["id": "{id}", "title": "{title}", "note": "{note}"], "as for editing, not as for reading")
        XCTAssertEqual(request.spec.source, "visit")
        XCTAssertNil(request.spec.deleteMutationSlug)
        XCTAssertNil(request.spec.editLabel)
        XCTAssertEqual(request.spec.actions, [])
        // A row of the person's own is edited as ever, and without `open` one of theirs is only read.
        let own = CmsRecordFormRequest(spec: try XCTUnwrap(spec(#","open":["note"]"#)), row: theirs.merging(["theirs": .bool(false)]) { _, new in new })
        XCTAssertNil(own.locked)
        XCTAssertEqual(own.spec.deleteMutationSlug, "drop_visit")
        let read = CmsRecordFormRequest(spec: try XCTUnwrap(spec("")), row: theirs)
        XCTAssertTrue(read.spec.isReadOnly)
        XCTAssertNil(read.locked)
        XCTAssertEqual(CmsRecordFormRequest(spec: try XCTUnwrap(spec(#","open":[]"#)), row: theirs).locked?.open, [])
        XCTAssertNil(try spec(#","open":["note",5]"#), "inputs by name")
    }

    func testGroupedDropdownChoicesAndReadOnlyWhen() throws {
        let config = json(CmsActionConfigDef.self, #"""
        { "inputs": [
            { "name": "pick", "type": "string", "required": true, "choiceStyle": "dropdown", "look": "compactCapsule",
              "optionsQuery": {
                "querySlug": "grouped_items",
                "valueColumn": "id",
                "labelColumn": "choice_label",
                "groupBy": "group_id",
                "groupLabelColumn": "name",
                "itemLabelColumn": "item_name",
                "trailingColumn": "price_text",
                "triggerTitleColumn": "name",
                "triggerSubtitleColumn": "item_subtitle",
                "imageColumn": "brand",
                "image": { "shape": "square", "chain": [{ "source": "brand_logos", "column": "brand" }] },
                "iconColumn": "icon",
                "colorColumn": "color",
                "whenOne": "select",
                "defaultChoice": "singleGroup"
              } },
            { "name": "rate_mode", "type": "string", "hidden": true },
            { "name": "entry_rate", "type": "string", "look": "amountPrompt",
              "showWhen": { "input": "rate_mode", "in": ["editable", "locked"] },
              "readOnlyWhen": { "input": "rate_mode", "in": ["locked"] } }
        ] }
        """#)
        let inputs = Dictionary(uniqueKeysWithValues: (config.inputs ?? []).map { ($0.name, $0) })
        let pick = try XCTUnwrap(inputs["pick"])
        let query = try XCTUnwrap(pick.optionsQuery)
        let rate = try XCTUnwrap(inputs["entry_rate"])

        XCTAssertEqual(query.groupBy, "group_id")
        XCTAssertEqual(query.defaultChoice, "singleGroup")
        XCTAssertNotNil(CmsDropdownChoice.picture(input: pick, query: query))
        XCTAssertTrue(CmsFormSteps.holds(rate.readOnlyWhen, .string("locked")))
        XCTAssertFalse(CmsFormSteps.holds(rate.readOnlyWhen, .string("editable")))

        let rows: [[String: CmsJSON]] = [
            ["id": .string("g1:a"), "group_id": .number(1), "name": .string("Store A"),
             "choice_label": .string("Store A · Tier 1"), "item_name": .string("Tier 1"),
             "item_subtitle": .string("Tier 1"), "price_text": .string("£14.00"), "brand": .string("store_a")],
            ["id": .string("g1:b"), "group_id": .number(1), "name": .string("Store A"),
             "choice_label": .string("Store A · Tier 2"), "item_name": .string("Tier 2"),
             "item_subtitle": .string("Tier 2"), "price_text": .string("£16.50"), "brand": .string("store_a")],
            ["id": .string("g2"), "group_id": .number(2), "name": .string("Store B"),
             "choice_label": .string("Store B"), "item_name": .string("Standard"),
             "item_subtitle": .string(""), "price_text": .string("£12.50")]
        ]
        let options = CmsDropdownChoice.options(rows: rows, query: query)
        XCTAssertEqual(options.map(\.trailing), ["£14.00", "£16.50", "£12.50"])

        let grouped = query.groupChoices(options, label: \.label, row: \.row)
        XCTAssertEqual(grouped.count, 4)
        if case .header(let key, let title, let rep) = grouped[0] {
            XCTAssertEqual(key, "1")
            XCTAssertEqual(title, "Store A")
            XCTAssertEqual(rep.value, "g1:a")
        } else { XCTFail("Expected header for multi-row group") }
        if case .child(_, let title, let ch) = grouped[2] {
            XCTAssertEqual(title, "Tier 2")
            XCTAssertEqual(ch.trailing, "£16.50")
        } else { XCTFail("Expected child row") }
        if case .single(let ch, _) = grouped[3] {
            XCTAssertEqual(ch.value, "g2")
            let disp = query.triggerDisplay(label: ch.label, description: ch.description, row: ch.row)
            XCTAssertEqual(disp.title, "Store B")
            XCTAssertNil(disp.subtitle)
        } else { XCTFail("Expected single row for 1-item group") }

        let oneGroup = Array(rows.prefix(2))
        XCTAssertEqual(CmsFormSteps.whenOne(query, .rows(oneGroup)), .init(hide: false, value: .some("g1:a")))
        XCTAssertEqual(CmsFormSteps.whenOne(query, .rows(rows)), .init(hide: false, value: nil))
    }

    /// A press of a Save that isn't ready goes to the first field that keeps it off, in the order of the form.
    func testWhatKeepsSaveOffIsFoundInTheFormsOwnOrder() throws {
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"""
        [{"name":"name","type":"string","required":true},{"name":"line1","type":"string","required":true},{"name":"amount","type":"float","validation":{"min":1}}]
        """#.utf8))
        let check = CmsActionForm.validate(inputs, draft: ["name": .text("Sam"), "line1": .text(""), "amount": .text("0")])
        XCTAssertFalse(check.ready)
        XCTAssertEqual(check.firstWanting(in: ["name", "line1", "amount"]), "line1")
        XCTAssertEqual(check.firstWanting(in: ["name", "amount", "line1"]), "amount", "one that can't be read counts too")
        XCTAssertNil(CmsActionForm.validate(inputs, draft: ["name": .text("Sam"), "line1": .text("1 High Street"), "amount": .text("2")])
            .firstWanting(in: ["name", "line1", "amount"]))
    }

    func testADayYearsAwayIsTurnedToOnWheels() throws {
        func input(_ rest: String) throws -> CmsActionInputDef {
            try JSONDecoder().decode(CmsActionInputDef.self, from: Data("{\"name\":\"day\",\"type\":\"date\"\(rest)}".utf8))
        }
        XCTAssertTrue(try input(#","defaultOffset":{"unit":"year","value":-20},"maximumDateOffset":{"unit":"year","value":-13}"#).isYearsAway, "a date of birth")
        XCTAssertFalse(try input(#","defaultOffset":{"unit":"day","value":30}"#).isYearsAway)
        XCTAssertFalse(try input(#","maximumDateOffset":{"unit":"year","value":1}"#).isYearsAway)
        XCTAssertFalse(try input("").isYearsAway)
    }

    func testALongListStandsUnderTheSitesHeadings() throws {
        func query(_ rest: String) throws -> CmsActionOptionsQuery {
            try JSONDecoder().decode(CmsActionOptionsQuery.self, from: Data("{\"querySlug\":\"titles\",\"valueColumn\":\"id\"\(rest)}".utf8))
        }
        let rows: [[String: CmsJSON]] = [("1", "likely"), ("2", "likely"), ("3", "all"), ("4", "")].map { ["id": .string($0.0), "part": .string($0.1), "said": .string($0.1.capitalized)] }
        func parts(_ query: CmsActionOptionsQuery) -> [String] {
            query.headed(rows, row: { $0 }).map { "\($0.heading ?? "-"): \($0.choices.compactMap { $0["id"]?.stringValue }.joined())" }
        }
        XCTAssertEqual(parts(try query(#","groupBy":"part","groupLabelColumn":"said""#)), ["Likely: 12", "All: 3", "-: 4"])
        XCTAssertEqual(parts(try query(#","groupBy":"part""#)), ["likely: 12", "all: 3", "-: 4"])
        XCTAssertEqual(parts(try query("")), ["-: 1234"], "one list, as before")
    }

    /// Correcting when somebody started leaves when they finished alone, unless the start goes to another day or on past it.
    func testAnEndCanStayAsItsStartIsMoved() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        // As a site says it: a rule made here by hand would pass with a setting no site's is ever read into.
        func end(_ carry: String?, _ next: Date) throws -> Date {
            let site = "{\"input\":\"start\"\(carry.map { ",\"carry\":\"\($0)\"" } ?? "")}"
            let rule = try JSONDecoder().decode(CmsActionAfter.self, from: Data(site.utf8))
            return rule.moved(at(26, 17), from: at(26, 9), to: next, calendar: calendar)
        }
        for carry in [nil, "always", "a word from later"] { XCTAssertEqual(try end(carry, at(26, 10)), at(26, 18), "as long as it was") }
        XCTAssertEqual(try end("needed", at(26, 10)), at(26, 17))
        XCTAssertEqual(try end("needed", at(26, 7, 30)), at(26, 17))
        XCTAssertEqual(try end("needed", at(26, 16, 59)), at(26, 17))
        XCTAssertEqual(try end("needed", at(26, 17)), at(27, 1), "to its very end: it goes on as long as it was")
        XCTAssertEqual(try end("needed", at(26, 20)), at(27, 4))
        XCTAssertEqual(try end("needed", at(24, 9)), at(24, 17), "to another day: the whole of it moves")
        let needed = try JSONDecoder().decode(CmsActionAfter.self, from: Data(#"{"input":"start","carry":"needed"}"#.utf8))
        XCTAssertEqual(needed.moved(at(26, 9), from: at(26, 9), to: at(26, 10), calendar: calendar), at(26, 9), "with no length to keep, it is left to be put right")
        // A night: its start put right across midnight is the same night. Six hours or more, it is another one.
        func night(_ start: Date) -> Date { needed.moved(at(27, 6), from: at(26, 22), to: start, calendar: calendar) }
        XCTAssertEqual([at(27, 0, 30), at(27, 3, 59), at(27, 4), at(25, 22)].map(night), [at(27, 6), at(27, 6), at(27, 12), at(26, 6)])
        XCTAssertEqual(needed.moved(at(27, 6), from: at(27, 0, 30), to: at(26, 22), calendar: calendar), at(27, 6))
        // Of a day at most, it gets no longer than one.
        func long(_ start: Date, _ own: Date) -> Date { needed.moved(own, from: at(26, 20), to: start, calendar: calendar) }
        XCTAssertEqual([long(at(26, 19, 30), at(27, 19, 30)), long(at(26, 19), at(27, 19, 30)), long(at(26, 19), at(27, 21))], [at(27, 19, 30), at(27, 18, 30), at(27, 21)])

        // A wheel stops at hours on its way. What it leaves is worked out from where both stood as it opened.
        for along in [[18], [14, 18], [10, 11, 12, 13, 14, 15, 16, 17, 18], [23, 18], [17, 18]] {
            for (rule, last) in [(needed, at(27, 2)), (CmsActionAfter(input: "start"), at(27, 2))] {
                var carried = CmsCarriedMoments(), start = at(26, 9), own = at(26, 17)
                for hour in along {
                    own = carried.move("end", own, by: rule, from: start, to: at(26, hour), calendar: calendar)
                    start = at(26, hour)
                }
                XCTAssertEqual(own, last, "by way of \(along)")
            }
        }
        var carried = CmsCarriedMoments()
        XCTAssertEqual(carried.move("end", at(26, 17), by: needed, from: at(26, 9), to: at(26, 18), calendar: calendar), at(27, 2))
        XCTAssertEqual(carried.move("end", at(27, 2), by: needed, from: at(26, 18), to: at(26, 10), calendar: calendar), at(26, 17), "back within it, before the picker closes")
        XCTAssertEqual(carried.move("end", at(26, 16), by: needed, from: at(26, 10), to: at(26, 16), calendar: calendar), at(26, 22), "the end was picked since: from there")
        carried.settle()
        XCTAssertEqual(carried.move("end", at(26, 22), by: needed, from: at(26, 16), to: at(26, 19), calendar: calendar), at(26, 22), "opened again: it begins from what was left")
    }
}
