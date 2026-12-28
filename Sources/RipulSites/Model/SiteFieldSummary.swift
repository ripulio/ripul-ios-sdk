import Foundation
import RipulCmsCore

/// What a setting that holds others is set to, in a few words, for the box that opens it: "Opens Job settings", and not that
/// something is set. Nil for one that isn't set.
struct SiteFieldSummary {
    /// What the site calls one of its parts: a page by its title, an action by its name.
    let name: (_ kind: String, _ slug: String) -> String?

    func of(_ value: CmsJSON?) -> String? {
        switch value {
        case .string(let text): text.isEmpty ? nil : text
        case .number, .bool: value?.displayString
        case .array(let list): list.isEmpty ? "None" : things(list)
        case .object(let object): object.isEmpty ? "On" : whole(object)
        default: nil
        }
    }

    /// The same, known for what it is edited as: names and values are said by their names.
    func of(_ value: CmsJSON?, as kind: SiteBlockCatalogue.Field.Kind) -> String? {
        guard kind == .pairs, let pairs = value?.objectValue, !pairs.isEmpty else { return of(value) }
        return listed(pairs.keys.sorted())
    }

    private func whole(_ object: [String: CmsJSON]) -> String {
        what(it: object) ?? doing(object) ?? sides(object) ?? condition(object) ?? type(object) ?? "Custom"
    }

    /// By name, as many as a box has room for.
    private func things(_ list: [CmsJSON]) -> String {
        let names = list.compactMap { one in one.stringValue ?? one.objectValue.flatMap { what(it: $0) ?? $0.string("field") ?? $0.string("name") } }
        return names.count == list.count ? listed(names) : "\(list.count)"
    }

    private func listed(_ names: [String]) -> String {
        names.count > 3 ? names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more" : names.joined(separator: ", ")
    }

    /// The words it says.
    private func what(it object: [String: CmsJSON]) -> String? {
        for key in ["text", "label", "title", "heading", "name", "message"] {
            if let words = object.string(key) ?? object.object(key)?.string("text"), !words.isEmpty { return words }
        }
        return nil
    }

    // MARK: - What happens

    /// Something a tap, a button or a swipe does.
    private func doing(_ action: [String: CmsJSON]) -> String? {
        if let open = action.object("open") { return place(open).map { "Opens \($0)" } ?? leads(open) }
        if let run = action.string("run") { return name("mutation", run) ?? SiteFieldShape.words(run) }
        if let look = action.string("show") { return "Shows \(SiteFieldShape.words(look).lowercased())" }
        if action["close"] == .bool(true) { return "Puts the card away" }
        if let store = action.string("store") { return SiteFieldShape.words(store) + " a plan" }
        if let file = action.object("download")?.string("file") { return "Downloads \(file)" }
        return place(action)
    }

    /// Where it leads, where that has a name.
    private func place(_ open: [String: CmsJSON]) -> String? {
        if let page = open.string("page") { return name("pageSlug", page) ?? page }
        if let form = open.object("form")?.string("mutationSlug") { return name("mutation", form) ?? SiteFieldShape.words(form) }
        if let modal = open.string("modal") { return name("block", modal) ?? SiteFieldShape.words(modal) }
        if let url = open.string("url") { return URL(string: url)?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "a web address" }
        if let tab = open.string("tab") { return "the \(SiteFieldShape.words(tab)) tab" }
        if open["sidebar"] != nil { return "the side menu" }
        if open["file"] != nil { return "a photo or PDF" }
        return nil
    }

    private func leads(_ open: [String: CmsJSON]) -> String {
        if open["copy"] != nil { return "Copies words" }
        if open["share"] != nil { return "Shares" }
        if open["email"] != nil { return "Writes an email" }
        return open["print"] != nil ? "Prints" : "Something of the app’s own"
    }

    /// A swipe's, whichever way it goes.
    private func sides(_ swipe: [String: CmsJSON]) -> String? {
        let all = ["leading", "trailing"].flatMap { swipe[$0]?.arrayValue ?? [] }
        return all.isEmpty ? nil : things(all)
    }

    // MARK: - When

    private func condition(_ when: [String: CmsJSON]) -> String? {
        if let column = when.string("column") {
            let column = SiteFieldShape.words(column)
            if let value = when["equals"] { return "\(column) is \(value.displayString)" }
            if let list = when["in"]?.arrayValue { return "\(column) is \(list.map(\.displayString).joined(separator: " or "))" }
            if let isEmpty = when.bool("empty") { return isEmpty ? "\(column) is empty" : "\(column) isn’t empty" }
            return "\(column) is set"
        }
        if let rows = when.string("rows") {
            let list = name("query", rows) ?? SiteFieldShape.words(rows)
            return when.bool("empty") == true ? "\(list) has nothing in it" : "\(list) has something in it"
        }
        return when.string("entitled").map { "Their plan has \($0)" }
    }

    // MARK: - How it looks

    /// Typography: "18px, semibold".
    private func type(_ look: [String: CmsJSON]) -> String? {
        let weights = ["100": "thin", "200": "extra light", "300": "light", "400": "regular", "500": "medium", "600": "semibold", "700": "bold", "800": "extra bold", "900": "black"]
        let said = [look.string("size"), look["weight"].map { weights[$0.displayString] ?? $0.displayString }].compactMap(\.self)
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }
}
