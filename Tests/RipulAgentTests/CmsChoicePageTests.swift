import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulUI

final class CmsChoicePageTests: XCTestCase {
    private let record: [String: CmsJSON] = [
        "id": .number(1), "name": .string("Original"), "frequency": .string("w"), "day": .string("fri")
    ]

    private func fixture() throws -> (CmsFormDef.Section, [CmsActionInputDef], CmsMutationDef) {
        let json = #"""
        {"form":{"sections":[{"items":["frequency","day","kind","number"],
          "choicePage":{"title":"Schedule","subtitle":"Frequency","keys":["id"],"mutationSlug":"save_schedule",
            "summaries":{"w":"every {day}","m":"the {number}"},
            "explanations":{"w":"Paid on {day}."}}}]},
         "inputs":[{"name":"id","type":"integer","required":true},{"name":"name","type":"string","required":true},
           {"name":"frequency","type":"string","required":true,"choiceStyle":"list",
            "options":{"strict":true,"choices":[{"value":"w","label":"Weekly"},{"value":"m","label":"Monthly"}]}},
           {"name":"day","type":"string","required":true,"showWhen":{"input":"frequency","in":["w"]},
            "options":{"strict":true,"choices":[{"value":"fri","label":"Friday"},{"value":"thu","label":"Thursday"}]}},
           {"name":"kind","type":"string","required":true,"showWhen":{"input":"frequency","in":["m"]},
            "options":{"strict":true,"choices":[{"value":"fixed"},{"value":"last","label":"The last day"}]}},
           {"name":"number","type":"integer","required":true,"showWhen":{"input":"kind","in":["fixed"]},
            "options":{"strict":true,"choices":[{"value":"7","label":"7th"}]}}]}
        """#
        let config = try JSONDecoder().decode(CmsActionConfigDef.self, from: Data(json.utf8))
        let form = try XCTUnwrap(config.form)
        XCTAssertEqual(form, try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)))
        let inputs = try XCTUnwrap(config.inputs)
        let save = CmsActionConfigDef(enabled: true, operation: "custom", inputs: inputs.filter { $0.name != "name" })
        return (try XCTUnwrap(form.sections.first), inputs, CmsMutationDef(slug: "save_schedule", action: save))
    }

    func testIndependentSaveKeepsOtherChangesDirtyAndBackLeavesParentAlone() throws {
        let (section, inputs, mutation) = try fixture()
        var loaded = record
        var baseline = CmsActionForm.draft(inputs, values: loaded)
        var draft = baseline
        draft["name"] = .text("Unsaved")
        let page = try XCTUnwrap(CmsChoicePage(section, inputs: inputs, record: loaded, mutations: [mutation.slug: mutation]))
        let weekly = try XCTUnwrap(page.selector.options?.choices.first)
        var editing = page.editing(weekly, from: draft)
        editing["day"] = .text("thu")
        XCTAssertEqual(page.text(draft), "every Friday")
        XCTAssertEqual(page.text(editing, explanation: true), "Paid on Thursday.")
        let checked = page.validated(editing)
        XCTAssertTrue(checked.ready)
        XCTAssertEqual(Set(checked.values.keys), ["id", "frequency", "day"])
        XCTAssertEqual(checked.values["id"], .number(1))
        page.apply(editing, draft: &draft, baseline: &baseline, record: &loaded)
        XCTAssertEqual(page.text(draft), "every Thursday")
        XCTAssertEqual(loaded["day"], .string("thu"))
        XCTAssertEqual(loaded["name"], .string("Original"))
        XCTAssertEqual(draft["name"], .text("Unsaved"))
        XCTAssertNotEqual(draft, baseline)
        draft["name"] = .text("Original")
        XCTAssertEqual(draft, baseline)
    }

    func testSwitchingFrequencyRequiresOnlyTheNewBranch() throws {
        let (section, inputs, mutation) = try fixture()
        let page = try XCTUnwrap(CmsChoicePage(section, inputs: inputs, record: record, mutations: [mutation.slug: mutation]))
        let monthly = try XCTUnwrap(page.selector.options?.choices.last)
        var editing = page.editing(monthly, from: CmsActionForm.draft(inputs, values: record))
        XCTAssertEqual(page.validated(editing).missing, ["kind"])
        editing["kind"] = .text("fixed")
        XCTAssertEqual(page.validated(editing).missing, ["number"])
        editing["number"] = .text("7")
        XCTAssertEqual(page.text(editing), "the 7th")
        XCTAssertTrue(page.validated(editing).ready)
        XCTAssertNil(page.validated(editing).values["day"])
        editing["kind"] = .text("last")
        XCTAssertEqual(page.text(editing), "The last day", "the summary names a day that isn't asked for now")
        editing["kind"] = .text("")
        XCTAssertEqual(page.text(editing), "Monthly", "until what is asked for is answered")
        editing["kind"] = .text("last")
        XCTAssertNil(page.validated(editing).values["number"])
    }

    func testMissingOrMismatchedSaveKeepsStandardFields() throws {
        let (section, inputs, mutation) = try fixture()
        XCTAssertNil(CmsChoicePage(section, inputs: inputs, record: record, mutations: [:]))
        XCTAssertNil(CmsChoicePage(section, inputs: inputs, record: [:], mutations: [mutation.slug: mutation]))
        var wrong = mutation
        wrong.action?.inputs = inputs
        XCTAssertNil(CmsChoicePage(section, inputs: inputs, record: record, mutations: [mutation.slug: wrong]))
        var legacy = section
        legacy.choicePage = nil
        XCTAssertNil(CmsChoicePage(legacy, inputs: inputs, record: record, mutations: [mutation.slug: mutation]))
    }

    func testHeaderTakesAListSummaryOnlyForTheSameRecord() {
        let selection: [String: CmsJSON] = ["id": .number(2), "name": .string("Old"), "summary": .string("2 roles")]
        let row = CmsMasthead.headerRow(detail: ["id": .string("2"), "name": .string("New")], selection: selection)
        XCTAssertEqual(row["summary"], .string("2 roles"))
        XCTAssertEqual(row["name"], .string("New"))
        XCTAssertNil(CmsMasthead.headerRow(detail: ["id": .number(3)], selection: selection)["summary"])
        XCTAssertNil(CmsMasthead.headerRow(detail: [:], selection: selection)["summary"])
    }

    func testMastheadPassesThroughARecordBindingAndKeepsFallback() {
        let binding: CmsJSON = .object(["querySlug": .string("job"), "titleColumn": .string("name"),
                                        "subtitleColumn": .string("role")])
        let props = CmsMasthead.pageProps(.object(["record": binding]), title: "Job settings")
        XCTAssertEqual(props?["record"], binding)
        XCTAssertEqual(props?["title"], .string("Job settings"))
    }
}
