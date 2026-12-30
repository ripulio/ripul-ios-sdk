import Foundation
import RipulCmsUI

/// When a part of a form is there, by what another of its boxes holds: `{ input, in }`, `{ input, filled }` or `{ input, future }`
/// (`CmsShowWhen`), as a person says it.
struct SiteAnswer: Equatable {
    enum Test: Equatable {
        case filled, empty
        /// One of these, as they are saved. A tick box is `true` or `false`.
        case isOne(of: [String])
        /// Of a day or a time.
        case ahead, past
    }

    /// The name of the box that is asked.
    var box: String
    var test: Test

    init(_ box: String, _ test: Test) { (self.box, self.test) = (box, test) }

    init?(_ json: CmsJSON?) {
        guard let own = json?.objectValue, let box = own.string("input") else { return nil }
        self.box = box
        if let values = own["in"]?.arrayValue { test = .isOne(of: values.map(\.displayString)) }
        else if let isAhead = own.bool("future") { test = isAhead ? .ahead : .past }
        else { test = own.bool("filled") == false ? .empty : .filled }
    }

    var json: CmsJSON {
        var out: [String: CmsJSON] = ["input": .string(box)]
        switch test {
        case .filled: out["filled"] = .bool(true)
        case .empty: out["filled"] = .bool(false)
        case .isOne(let values): out["in"] = .array(values.map(CmsJSON.string))
        case .ahead: out["future"] = .bool(true)
        case .past: out["future"] = .bool(false)
        }
        return .object(out)
    }

    /// Whether it is so of what a box holds now, as the form itself asks it.
    func holds(_ now: CmsJSON?) -> Bool {
        let rule = switch test {
        case .filled: CmsShowWhen(input: box, filled: true)
        case .empty: CmsShowWhen(input: box, filled: false)
        case .isOne(let values): CmsShowWhen(input: box, in: values)
        case .ahead: CmsShowWhen(input: box, future: true)
        case .past: CmsShowWhen(input: box, future: false)
        }
        return CmsFormSteps.holds(rule, now)
    }

    /// "“Payday” is Monthly by date". `asked`: the box, and what people read for each of its choices.
    func words(_ asked: SiteFormBox?) -> String {
        let name = "“\(asked?.label ?? SiteValue.label(box, among: []))”"
        switch test {
        case .filled: return asked?.kind == "toggle" ? "\(name) is on" : "\(name) is filled in"
        case .empty: return asked?.kind == "toggle" ? "\(name) is off" : "\(name) is empty"
        case .ahead: return "\(name) is still to come"
        case .past: return "\(name) has passed"
        case .isOne(let values):
            if asked?.kind == "toggle", values.count == 1 { return "\(name) is \(values[0] == "true" ? "on" : "off")" }
            let said = values.map { value in value.isEmpty ? "nothing" : asked?.says(value) ?? value }
            return "\(name) is " + (said.count > 3 ? "\(said[0]), \(said[1]) or \(said.count - 2) others" : said.joined(separator: " or "))
        }
    }
}

/// A box, as another part of the form asks about it.
struct SiteFormBox: Equatable {
    let name: String
    let label: String
    let kind: String
    /// What can be chosen in it: as it is saved, and what people read.
    let choices: [Choice]
    struct Choice: Equatable { let value: String, label: String }

    func says(_ value: String) -> String? { choices.first { $0.value == value }?.label }

    /// `rows`: those of the list its choices come from, where a phone has them.
    init?(_ box: [String: CmsJSON], rows: (String) -> [[String: CmsJSON]]? = { _ in nil }) {
        guard let name = box.string("name") else { return nil }
        (self.name, label, kind) = (name, SiteForm.name(of: box), SiteForm.kind(of: box))
        var all = SiteForm.choices(of: box).map { Choice(value: $0.value, label: $0.label) }
        if all.isEmpty, let from = box.object("optionsQuery"), let list = from.string("querySlug"), let value = from.string("valueColumn") {
            all = (rows(list) ?? []).prefix(40).compactMap { row in row[value].map { Choice(value: $0.displayString, label: from.string("labelColumn").flatMap { row[$0]?.displayString } ?? $0.displayString) } }
        }
        choices = all
    }
}
