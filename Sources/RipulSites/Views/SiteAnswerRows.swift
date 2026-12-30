#if os(iOS)
import SwiftUI
import RipulCmsUI

/// When a part of a form shows, asked in the few lines a block's condition is asked in: always, or only when another of its boxes
/// says so.
extension SiteSettingsRows {
    mutating func addAnswer(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, _ kept: CmsJSON?) {
        let context = context, path = line.path, answer = SiteAnswer(kept), own = context.value(Array(path.dropLast()) + ["name"])?.stringValue
        let others = context.boxes(beside: path).filter { $0.name != own }, asked = answer.flatMap { answer in others.first { $0.name == answer.box } }

        func set(_ next: SiteAnswer?) { context.set(path, to: next?.json, name: "Change when it’s shown") }
        /// Something to start from, which says what is asked for next.
        func start(_ box: SiteFormBox) -> SiteAnswer { SiteAnswer(box.name, box.kind == "toggle" ? .isOne(of: ["true"]) : box.choices.first.map { .isOne(of: [$0.value]) } ?? .filled) }
        func put(_ id: String, _ title: String, _ options: [(value: String, label: String)], now: String, shown: String? = nil, _ use: @escaping (String) -> Void) {
            var cells = Self.choices(options, none: nil, now: now, isSet: true)
            if let shown { cells["shown"] = .string(shown) }
            self.put("\(line.id)|\(id)", "choice", title, depth: line.depth + 1, ["testId": .string("Sites.when.\(id)")].merging(cells) { $1 }) { _, to in use(to) }
        }

        self.put(line.id, "choice", field.label, depth: line.depth, ["testId": .string("Sites.field.\(field.key)"), "help": .string(field.help ?? ""), "hasUsual": Self.yes(kept != nil)].merging(
            Self.choices([("", field.asking.unset ?? "Always"), ("when", "Only when…")], none: nil, now: kept == nil ? "" : "when", isSet: kept != nil)) { $1 }) { what, to in
            if what == "reset" || to.isEmpty { return set(nil) }
            // One with a few answers is what most things go by.
            guard kept == nil, let first = others.first(where: { !$0.choices.isEmpty || $0.kind == "toggle" }) ?? others.first else { return }
            set(start(first))
        }
        guard kept != nil else { return }
        guard let answer else { return self.put("\(line.id)|by", "nothing", "Whoever built the form wrote when.", depth: line.depth + 1) }

        put("value", "What decides", others.map { ($0.name, $0.label) }, now: answer.box, shown: asked?.label ?? SiteValue.label(answer.box, among: [])) { to in
            if let box = others.first(where: { $0.name == to }) { set(start(box)) }
        }
        func has(_ test: SiteAnswer.Test) { set(SiteAnswer(answer.box, test)) }
        if asked?.kind == "toggle" {
            let isOn = switch answer.test { case .isOne(let values): values.contains("true"); case .empty: false; default: true }
            return put("is", "It has to be", [("on", "On"), ("off", "Off")], now: isOn ? "on" : "off") { has(.isOne(of: [$0 == "on" ? "true" : "false"])) }
        }
        let choices = asked?.choices ?? []
        var options: [(value: String, label: String)] = [("filled", choices.isEmpty ? "Filled in" : "Anything"), ("empty", choices.isEmpty ? "Left empty" : "Nothing")]
        if ["date", "time"].contains(asked?.kind) { options += [("ahead", "Still to come"), ("past", "Over")] }
        let isOneOf = if case .isOne = answer.test { true } else { false }
        if !choices.isEmpty || isOneOf { options.insert(("one", "One of these"), at: 0) }
        let now = switch answer.test { case .filled: "filled"; case .empty: "empty"; case .ahead: "ahead"; case .past: "past"; case .isOne: "one" }
        put("is", "It has to be", options, now: now) { to in
            switch to {
            case "filled": has(.filled)
            case "empty": has(.empty)
            case "ahead": has(.ahead)
            case "past": has(.past)
            default: if !isOneOf { has(.isOne(of: choices.first.map { [$0.value] } ?? [])) }
            }
        }
        guard case .isOne(let values) = answer.test else { return }
        guard !choices.isEmpty else {
            return self.put("\(line.id)|words", "text", "Any of", depth: line.depth + 1, ["testId": .string(""), "boxId": .string("Sites.when.words"), "value": .string(values.joined(separator: ", ")), "hint": .string("One, two"), "isCode": Self.yes(false)]) { what, to in
                let next = to.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if what == "set", next != values, !next.isEmpty { has(.isOne(of: next)) }
            }
        }
        // One that it goes by and that can't be chosen any more is there to be taken off.
        for choice in choices + values.filter({ value in !choices.contains { $0.value == value } }).map({ .init(value: $0, label: "\($0.isEmpty ? "Nothing" : $0) (missing)") }) {
            let isOn = values.contains(choice.value)
            self.put("\(line.id)|=\(choice.value)", "option", choice.label, depth: line.depth + 1, ["isOn": Self.yes(isOn), "says": .string(isOn ? "Chosen" : "")]) { _, _ in
                let next = choices.map(\.value).filter { $0 == choice.value ? !isOn : values.contains($0) }
                // With none it would never show, and nobody could tell why.
                if !next.isEmpty { has(.isOne(of: next)) }
            }
        }
    }

    /// "only when “Payday” is Monthly by date", of a part of a form. Nil for one that always shows.
    func rule(ofPart path: [SiteKey]) -> String? {
        [["showWhen"], ["summaryWhen"], ["link", "when"]].lazy.compactMap { (key: [SiteKey]) in SiteAnswer(context.value(path + key)) }.first.map { answer in
            "when " + answer.words(context.boxes(beside: path + ["showWhen"]).first { $0.name == answer.box })
        }
    }
}

extension SiteFieldContext {
    /// The boxes that something of a form can go by: those it is among.
    func boxes(beside path: [SiteKey]) -> [SiteFormBox] {
        let list = path.lastIndex(of: "fields").map { Array(path[...$0]) } ?? SiteForm.inputs
        return (value(list)?.arrayValue ?? []).compactMap(\.objectValue).filter { $0.bool("hidden") != true }.compactMap { SiteFormBox($0, rows: workspace.rows) }
    }
}
#endif
