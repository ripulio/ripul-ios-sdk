#if os(iOS)
import SwiftUI
import RipulCmsUI

/// When something is shown, asked in the same few lines wherever it is asked: always, or only when a value is so.
extension SiteSettingsRows {
    mutating func addCondition(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, _ kept: CmsJSON?, anyList: Bool) {
        let context = context, path = line.path, condition = SiteCondition(kept)
        // What can be asked about: the list it names itself, or the one that fills in what is there.
        let slug = condition?.source ?? (anyList ? nil : SiteTextSource(of: path, in: context.block).list)
        let filling = anyList ? nil : fillings.at(path), rows = anyList ? slug.flatMap(context.workspace.rows) ?? [] : filling?.drawn.map(\.row) ?? []
        let values = anyList ? SiteValues(rows: rows) : filling?.values ?? SiteValues(rows: [])
        // A yes or no is what most things are decided by.
        let flags: [SiteValue] = values.codes.filter { $0.kind == .flag }, codes: [SiteValue] = values.codes.filter { $0.kind != .flag }
        let every: [String] = (flags + values.list + codes).map(\.name)

        func said(_ column: String) -> [CmsJSON] { rows.compactMap { $0[column] }.filter { $0 != .null } }
        func set(_ next: SiteCondition?) {
            var like: [CmsJSON] = []
            if case .value(let column)? = next?.subject { like = said(column) }
            context.set(path, to: next?.json(like: like, isInWords: anyList), name: "Change when it’s shown")
        }
        /// A yes or no is asked for as one, and anything else for being there at all.
        func test(for column: String) -> SiteCondition.Test { values[column]?.kind == .flag ? .yes : .filled }
        func put(_ id: String, _ title: String, _ options: [(value: String, label: String)], now: String, shown: String? = nil, depth: Int = 1, _ use: @escaping (String) -> Void) {
            var cells = Self.choices(options, none: nil, now: now, isSet: true)
            if let shown { cells["shown"] = .string(shown) }
            self.put("\(line.id)|\(id)", "choice", title, depth: line.depth + depth, ["testId": .string("Sites.when.\(id)")].merging(cells) { $1 }) { _, to in use(to) }
        }
        func box(_ id: String, _ title: String, _ words: String, hint: String, isCode: Bool = false, _ use: @escaping (String) -> Void) {
            self.put("\(line.id)|\(id)", isCode ? "stacked" : "text", title, depth: line.depth + 1, ["testId": .string(""), "boxId": .string("Sites.when.\(id)"), "value": .string(words), "hint": .string(hint), "isCode": Self.yes(isCode)]) { what, to in if what == "set", to != words { use(to) } }
        }

        // MARK: Always, or only when
        let isSet = kept != nil
        self.put(line.id, "choice", field.label, depth: line.depth, ["testId": .string("Sites.field.\(field.key)"), "hasUsual": Self.yes(isSet)].merging(
            Self.choices([("", field.asking.unset ?? "Always"), ("when", "Only when…")], none: nil, now: isSet ? "when" : "", isSet: isSet)) { $1 }) { what, to in
            if what == "reset" || to.isEmpty { return context.set(path, to: nil, name: "Always show it") }
            guard !isSet else { return }
            // Something to start from, which says what is asked for next.
            if anyList, let first = context.names("query").first { set(SiteCondition(.list(first.value), .filled)) }
            else if let first = every.first { set(SiteCondition(.value(first), test(for: first))) }
        }
        guard isSet else { return }
        /// The same with another thing to look at. What else was written with it stays.
        func asks(_ subject: SiteCondition.Subject, _ test: SiteCondition.Test, in source: String? = nil) {
            guard var next = condition else { return }
            (next.subject, next.test, next.source) = (subject, test, source)
            set(next)
        }
        guard let condition, condition.isPlain else {
            return self.put("\(line.id)|by", "nothing", "Several things together decide this. Whoever built the site wrote them.", depth: line.depth + 1)
        }

        // MARK: What it looks at
        switch condition.subject {
        case .formula(let formula): return box("formula", "Formula", formula, hint: "hours > 0", isCode: true) { asks(.formula($0), .yes) }
        case .plan(let plan):
            box("plan", "Their plan", plan, hint: "A feature") { asks(.plan($0), condition.test) }
            return put("is", "Has it", [("yes", "Yes"), ("no", "No")], now: condition.test == .no ? "no" : "yes") { asks(.plan(plan), $0 == "no" ? .no : .yes) }
        case .list(let list) where !anyList:
            put("list", "What decides", context.names("query"), now: list, shown: context.workspace.title(ofQuery: list)) { asks(.list($0), condition.test) }
        case .list(let list):
            put("from", "Looks in", context.names("query"), now: list, shown: context.workspace.title(ofQuery: list)) { asks(.list($0), condition.test) }
        case .value where anyList:
            if let slug { put("from", "Looks in", context.names("query"), now: slug, shown: context.workspace.title(ofQuery: slug)) { asks(.list($0), .filled) } }
        case .value: break
        }
        if anyList || { if case .value = condition.subject { true } else { false } }() {
            // Of a list that is looked in, whether there is anything at all is the first thing to ask.
            var column = ""
            if case .value(let own) = condition.subject { column = own }
            let source = condition.source ?? { if case .list(let own) = condition.subject { own } else { nil } }()
            var options = every.map { (value: $0, label: values.label($0)) }
            if !column.isEmpty, !every.contains(column) { options.insert((column, values.label(column)), at: 0) }
            if anyList { options.insert(("", "Whether there’s anything in it"), at: 0) }
            put("value", "What decides", options, now: column, shown: column.isEmpty ? "Anything in it" : values.label(column)) { to in
                if to.isEmpty, let source { return asks(.list(source), .filled) }
                asks(.value(to), test(for: to), in: anyList ? source : nil)
            }
        }

        // MARK: What that has to be
        func has(_ test: SiteCondition.Test) { var next = condition; next.test = test; set(next) }
        guard case .value(let column) = condition.subject else {
            return put("is", "It has to have", [("filled", "Something in it"), ("empty", "Nothing in it")], now: condition.test == .empty ? "empty" : "filled") { has($0 == "empty" ? .empty : .filled) }
        }
        if condition.test == .yes || condition.test == .no {
            return put("is", "It has to be", [("yes", "Yes"), ("no", "No")], now: condition.test == .no ? "no" : "yes") { has($0 == "no" ? .no : .yes) }
        }
        // The few things it says now are there to pick; one it says of nobody just now can be written.
        let seen = said(column).map(\.displayString).filter { !$0.isEmpty && $0.count < 30 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var options: [(value: String, label: String)] = [("filled", "Anything at all"), ("empty", "Empty")]
        if seen.count <= 8 { options += seen.map { ("=\($0)", $0) } }
        var chosen = condition.test == .empty ? "empty" : "filled", shown: String?
        if case .isOne(let words) = condition.test { (chosen, shown) = (words.count == 1 && seen.contains(words[0]) ? "=\(words[0])" : "other", words.map { $0.isEmpty ? "empty" : $0 }.joined(separator: " or ")) }
        if case .isNone(let words) = condition.test { (chosen, shown) = ("not", "Not \(words.joined(separator: " or "))") ; options.append(("not", "Not \(words.joined(separator: " or "))")) }
        options.append(("other", "One of these…"))
        put("is", "It has to be", options, now: chosen, shown: shown) { to in
            switch to {
            case "filled": has(.filled)
            case "empty": has(.empty)
            case "not": break
            case "other": if case .isOne = condition.test {} else { has(.isOne(of: seen.first.map { [$0] } ?? [])) }
            default: has(.isOne(of: [String(to.dropFirst())]))
            }
        }
        if chosen == "other", case .isOne(let words) = condition.test {
            box("words", "Any of", words.filter { !$0.isEmpty }.joined(separator: ", "), hint: "apple, google") { typed in
                let next = typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                has(.isOne(of: next + (words.contains("") ? [""] : [])))
            }
        }
    }
}
#endif
