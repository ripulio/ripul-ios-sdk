import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Form steps, `showWhen`, waiting and creatable choices against the table
/// both renderers share: `chrome-extension/packages/shared-types/src/cmsFormSteps.cases.json`
/// (the web runs the same file in cmsFormSteps.test.ts). The `body` cases are
/// the worker's and are left out here.
final class CmsFormStepsTests: XCTestCase {
    typealias S = CmsFormSteps

    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsFormSteps.cases.json", from: #filePath)
    }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return any is NSNull ? .null : nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try! JSONDecoder().decode(CmsJSON.self, from: data)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ any: Any?) -> T? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func cases(_ key: String) throws -> [[String: Any]] {
        let list = try Self.table.get()[key] as? [[String: Any]] ?? []
        XCTAssertFalse(list.isEmpty, "the table has \(key) cases")
        return list
    }

    private func inputs(_ c: [String: Any]) -> [CmsActionInputDef] { decode([CmsActionInputDef].self, c["inputs"]) ?? [] }
    private func values(_ c: [String: Any], _ key: String = "values") -> [String: CmsJSON] { json(c[key])?.objectValue ?? [:] }

    func testWhenOne() throws {
        for c in try cases("whenOne") {
            let name = c["name"] as! String
            let query = decode(CmsActionOptionsQuery.self, (c["options"] as! [String: Any]).merging(["querySlug": "q"]) { a, _ in a })
            let st = c["state"] as! [String: Any]
            let rows: S.ChoiceRows
            switch st["state"] as! String {
            case "ok": rows = .rows(json(st["rows"])?.arrayValue?.compactMap(\.objectValue) ?? [])
            case "error": rows = .error
            default: rows = .loading
            }
            let locked = (c["locked"] as? [Int] ?? []).map(Double.init)
            let got = S.whenOne(query, rows) { row in row["id"]?.doubleValue.map(locked.contains) == true }
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(got.hide, expect["hide"] as! Bool, name)
            if expect.keys.contains("value") {
                let want = expect["value"] as? String
                XCTAssertEqual(got.value, .some(want), name)
            } else {
                XCTAssertNil(got.value, name)
            }
        }
    }

    /// A choice somebody has just added fills what a chosen one does, once the list has its row.
    func testLateFills() throws {
        let inputs = try XCTUnwrap(decode([CmsActionInputDef].self, [["name": "rate", "type": "float", "validation": ["format": "rate"]],
                                                                     ["name": "paid", "type": "boolean"]]))
        for c in try cases("lateFills") {
            let query = try XCTUnwrap(decode(CmsActionOptionsQuery.self, ["querySlug": "roles", "valueColumn": "id", "fills": c["fills"]!]))
            func drafts(_ any: Any?) -> [String: CmsActionForm.Draft] {
                (any as? [String: Any] ?? [:]).mapValues { ($0 as? Bool).map(CmsActionForm.Draft.bool) ?? .text($0 as? String ?? "") }
            }
            XCTAssertEqual(CmsActionForm.lateFills(query, row: try XCTUnwrap(json(c["row"])?.objectValue), inputs: inputs, draft: drafts(c["values"])),
                           drafts(c["expect"]), c["name"] as! String)
        }
    }

    func testSuggested() throws {
        for c in try cases("suggested") {
            let rows: S.ChoiceRows = c["rows"] is NSNull ? .loading : .rows(json(c["rows"])?.arrayValue?.compactMap(\.objectValue) ?? [])
            XCTAssertEqual(S.suggested(now: c["now"] as! String, mine: c["mine"] as? String, rows: rows, column: "id"),
                           c["expect"] as? String, c["name"] as! String)
        }
        XCTAssertNil(S.suggested(now: "", mine: nil, rows: .error, column: "id"), "a list that failed suggests nothing")
        let query = decode(CmsActionOptionsQuery.self, ["querySlug": "industries", "valueColumn": "id",
                                                        "suggest": ["querySlug": "industries", "params": ["name": "{name}"], "note": "Suggested"]])
        XCTAssertEqual(query?.suggest, .init(querySlug: "industries", params: ["name": "{name}"], note: "Suggested"))
    }

    func testChoiceStyle() throws {
        for c in try cases("choiceStyle") {
            let name = c["name"] as! String
            let input = decode(CmsActionInputDef.self, (c["input"] as? [String: Any]).map { $0.merging(["name": "x", "type": "string"]) { a, _ in a } })
            guard let input else { return XCTFail("\(name): input") }
            XCTAssertEqual(CmsActionForm.choiceStyle(input, themeInputs: json(c["themeInputs"])), c["expect"] as? String, name)
        }
    }

    func testEmptyChoice() throws {
        for c in try cases("emptyChoice") {
            let name = c["name"] as! String
            let input = decode(CmsActionInputDef.self, (c["input"] as? [String: Any]).map { $0.merging(["name": "x", "type": "string"]) { a, _ in a } })
            guard let input else { return XCTFail("\(name): input") }
            let want = decode(CmsActionOptionsQuery.EmptyChoice.self, c["expect"])
            XCTAssertEqual(CmsActionForm.emptyChoice(input), want, name)
        }
    }

    func testChoiceTile() throws {
        for c in try cases("choiceTile") {
            let name = c["name"] as! String
            let expect = c["expect"] as! [String: String]
            let key = c["key"] as! String
            XCTAssertEqual(CmsDropdownChoice.initials(label: c["label"] as! String, key: key), expect["initials"], name)
            XCTAssertEqual(CmsCalendarDecorations.paletteColor(key), expect["color"], name)
        }
    }

    func testShowWhen() throws {
        for c in try cases("showWhen") {
            let name = c["name"] as! String
            XCTAssertEqual(S.holds(decode(CmsShowWhen.self, c["rule"]), json(c["value"])), c["holds"] as? Bool, name)
        }
    }

    func testHiddenFollowsTheChain() throws {
        for c in try cases("hidden") {
            let name = c["name"] as! String
            XCTAssertEqual(S.hidden(inputs(c), values: values(c)), Set(c["hidden"] as! [String]), name)
        }
    }

    /// A question that waits until a list has something in it, and goes again with the last of its items.
    func testAQuestionWaitsForAnItemInAList() {
        var payday = CmsActionInputDef(name: "paid", type: "string", required: true)
        payday.showWhen = CmsShowWhen(input: "rules", filled: true)
        let inputs = [CmsActionInputDef(name: "rules", type: "list"), payday]
        func hidden(_ rows: [[String: CmsJSON]]) -> Set<String> {
            S.hidden(inputs, values: CmsActionForm.showValues(inputs, draft: ["rules": .list(rows, removed: [])]))
        }
        XCTAssertEqual(hidden([]), ["paid"])
        XCTAssertEqual(hidden([["id": .string("a")]]), [])
        XCTAssertEqual(S.hidden(inputs, values: CmsActionForm.showValues(inputs, draft: [:])), ["paid"])
    }

    func testVisibleSteps() throws {
        for c in try cases("steps") {
            let name = c["name"] as! String
            let form = decode(CmsFormDef.self, c["form"])
            let got = S.visible(inputs(c), form: form, values: values(c), fixed: Set(c["fixed"] as? [String] ?? []))
            let want = (c["steps"] as! [[String: Any]]).map { ($0["index"] as! Int, $0["inputs"] as! [String]) }
            XCTAssertEqual(got.map(\.index), want.map(\.0), name)
            XCTAssertEqual(got.map(\.inputs), want.map(\.1), name)
        }
    }

    func testValidateSkipsWhatShowWhenKeepsOut() throws {
        for c in try cases("validate") {
            let name = c["name"] as! String
            let check = CmsActionForm.check(inputs(c), supplied: values(c, "supplied"))
            XCTAssertEqual(check.missing, c["missing"] as! [String], name)
            XCTAssertEqual(check.values, values(c), name)
        }
    }

    func testOptionsParams() throws {
        for c in try cases("optionsParams") {
            let name = c["name"] as! String
            let params = c["params"] as? [String: String]
            let result = c["result"] as! [String: Any]
            switch S.optionsParams(params, values: values(c)) {
            case .ready(let got):
                XCTAssertEqual(result["ready"] as? Bool, true, name)
                XCTAssertEqual(got, json(result["params"])?.objectValue ?? [:], name)
            case .waiting(let on):
                XCTAssertEqual(result["ready"] as? Bool, false, name)
                XCTAssertEqual(on, result["waitingOn"] as? [String], name)
            }
        }
    }

    func testDependsOn() throws {
        for c in try cases("dependsOn") {
            XCTAssertEqual(S.dependsOn(c["params"] as? [String: String]), c["names"] as! [String], c["name"] as! String)
        }
    }

    func testCreate() throws {
        for c in try cases("create") {
            let name = c["name"] as! String
            let create = decode(CmsOptionsCreate.self, c["create"])!
            let text = c["text"] as! String
            XCTAssertEqual(S.offersCreate(text, labels: c["labels"] as! [String]), c["offers"] as? Bool, name)
            XCTAssertEqual(S.createLabel(create, text: text), c["label"] as? String, name)
            XCTAssertEqual(S.createParams(create, listParams: values(c, "listParams"), text: text), values(c, "params"), name)
            let chosen = S.createdChoice(create, result: json(c["result"]), text: text)
            if let want = c["choice"] as? [String: String] {
                XCTAssertEqual(chosen?.value, want["value"], name)
                XCTAssertEqual(chosen?.label, want["label"], name)
            } else {
                XCTAssertNil(chosen?.value, name)
            }
        }
    }

    func testProgress() {
        XCTAssertEqual(S.progress(2, of: 4).text, "Step 2 of 4")
        XCTAssertEqual(S.progress(2, of: 4).fraction, 0.5)
        XCTAssertEqual(S.progress(9, of: 4).text, "Step 4 of 4", "held to the count")
    }

    func testTheNewFieldsDecode() {
        let input = decode(CmsActionInputDef.self, [
            "name": "industry_id", "type": "string", "choiceStyle": "list", "searchable": true,
            "showWhen": ["input": "freq", "in": [4, "3"]],
            "optionsQuery": ["querySlug": "industries", "valueColumn": "id", "labelColumn": "name", "descriptionColumn": "blurb",
                             "params": ["q": "{name}"],
                             "create": ["mutationSlug": "create_industry", "input": "name", "valuePath": "industry.id"]],
        ] as [String: Any])
        XCTAssertEqual(input?.choiceStyle, "list")
        XCTAssertEqual(input?.searchable, true)
        XCTAssertEqual(input?.showWhen?.in ?? [], ["4", "3"], "listed numbers compare as text")
        XCTAssertEqual(input?.optionsQuery?.descriptionColumn, "blurb")
        XCTAssertEqual(input?.optionsQuery?.params, ["q": "{name}"])
        XCTAssertEqual(input?.optionsQuery?.create?.mutationSlug, "create_industry")
        let form = decode(CmsFormDef.self, ["progress": "count", "submitLabel": "Add job", "steps": [
            ["title": "Job details", "question": "What's the name?", "nextLabel": "Next",
             "showWhen": ["input": "a", "filled": true], "sections": [["items": ["name"]]]]]] as [String: Any])
        XCTAssertEqual(form?.steps.first?.question, "What's the name?")
        XCTAssertEqual(form?.steps.first?.showWhen?.filled, true)
        XCTAssertEqual(form?.progress, "count")
        XCTAssertEqual(form?.submitLabel, "Add job")
        // Kept when stored.
        let again = try! JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form!))
        XCTAssertEqual(again.steps, form?.steps)
    }

    func testChoiceRoles() throws {
        let t = try Self.table.get()["choiceRoles"] as! [String: Any]
        let rows = (json(t["rows"])?.arrayValue ?? []).compactMap(\.objectValue)
        let fills = (t["fills"] as! [[String: Any]])[0]["fills"] as! [String: String]
        var q = CmsActionOptionsQuery(querySlug: "q", valueColumn: "key")
        q.fills = fills
        for c in t["fills"] as! [[String: Any]] {
            let got = q.fillValues(json(c["row"])?.objectValue)
            let expect = c["expect"] as! [String: Any]
            for (k, v) in expect { XCTAssertEqual(got[k] ?? nil, v as? String, "\(c["name"]!): \(k)") }
        }
        for c in t["filled"] as! [[String: Any]] {
            let inputs = (c["inputs"] as! [[String: Any]]).map { decode(CmsActionInputDef.self, $0)! }
            q.fills = c["fills"] as? [String: String]
            for (k, v) in q.fillValues(json(c["row"])?.objectValue) {
                let expect = (c["expect"] as! [String: Any])[k]!
                XCTAssertEqual(CmsActionForm.filled(v, inputs.first { $0.name == k }),
                               (expect as? String).map { .text($0) } ?? .bool(expect as! Bool), "\(c["name"]!): \(k)")
            }
        }
        q.fills = fills
        for c in t["forFills"] as! [[String: Any]] {
            let values = (c["values"] as! [String: Any]).mapValues { "\($0)" }
            XCTAssertEqual(q.choice(forValues: values, rows: rows), c["expect"] as? String, c["name"] as? String ?? "")
        }
        for c in t["description"] as! [[String: Any]] {
            let query = decode(CmsActionOptionsQuery.self, (c["query"] as! [String: Any]).merging(["querySlug": "q", "valueColumn": "key"]) { a, _ in a })!
            XCTAssertEqual(query.describe(json(c["row"])!.objectValue!), c["expect"] as? String, c["name"] as? String ?? "")
        }
    }

    func testRowFormActions() throws {
        for c in try cases("rowFormActions") {
            let name = c["name"] as! String
            let a = c["action"] as! [String: Any]
            let action = CmsRowFormSpec.Action(label: "x", mutationSlug: "m", values: (a["values"] as? [String: String]) ?? [:])
            let record = json(c["record"])?.objectValue ?? [:]
            let got = CmsRowFormSpec.actionParams(action, inputNames: c["inputs"] as! [String], record: record)
            XCTAssertEqual(got, json(c["expect"])?.objectValue ?? [:], name)
        }
    }

    func testGroupedChoices() throws {
        let g = try Self.table.get()["groupedChoices"] as! [String: Any]
        for c in g["groups"] as! [[String: Any]] {
            let name = c["name"] as! String
            let query = decode(CmsActionOptionsQuery.self, (c["query"] as! [String: Any]).merging(["querySlug": "q", "valueColumn": "id"]) { a, _ in a })!
            let choices = (c["choices"] as! [[String: Any]]).map { item in
                CmsFormChoice(value: item["value"] as! String, label: item["label"] as! String,
                              description: item["description"] as? String,
                              row: json(item["row"])?.objectValue ?? [:])
            }
            let got: [[String: String]] = query.groupChoices(choices, label: \.label, row: \.row).map { entry in
                switch entry {
                case .single(let ch, let k):
                    let detail = query.singleDetail(label: ch.label, row: ch.row, groupKey: k)
                    return ["kind": "single", "value": ch.value].merging(detail.map { ["detail": $0] } ?? [:]) { a, _ in a }
                case .header(let k, let l, let rep): return ["kind": "header", "groupKey": k, "label": l, "representative": rep.value]
                case .child(let k, let l, let ch): return ["kind": "child", "groupKey": k, "label": l, "value": ch.value]
                }
            }
            let want = c["expect"] as! [[String: String]]
            XCTAssertEqual(got, want, name)
        }
        for c in g["trailing"] as! [[String: Any]] {
            let name = c["name"] as! String
            let query = decode(CmsActionOptionsQuery.self, (c["query"] as! [String: Any]).merging(["querySlug": "q", "valueColumn": "id"]) { a, _ in a })!
            let row = json(c["row"])?.objectValue ?? [:]
            XCTAssertEqual(query.trailing(row), c["expect"] as? String, name)
        }
        for c in g["triggerDisplay"] as! [[String: Any]] {
            let name = c["name"] as! String
            let query = decode(CmsActionOptionsQuery.self, (c["query"] as! [String: Any]).merging(["querySlug": "q", "valueColumn": "id"]) { a, _ in a })!
            let ch = c["choice"] as! [String: Any]
            let row = json(ch["row"])?.objectValue ?? [:]
            let got = query.triggerDisplay(label: ch["label"] as! String, description: ch["description"] as? String, row: row)
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(got.title, expect["title"] as? String, name)
            XCTAssertEqual(got.subtitle, expect["subtitle"] as? String, name)
        }
    }
}

