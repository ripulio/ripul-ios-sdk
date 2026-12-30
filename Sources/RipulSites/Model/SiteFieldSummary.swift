import Foundation
import RipulCmsCore

/// What a setting that holds others is set to, in a few words, for the box that opens it: "Opens Job settings", and not that
/// something is set. Nil for one that isn't set.
struct SiteFieldSummary {
    /// What the site calls one of its parts: a page by its title, an action by its name.
    let name: (_ kind: String, _ slug: String) -> String?

    func of(_ value: CmsJSON?) -> String? {
        switch value {
        case .string(let text): text.isEmpty ? nil : Self.plain(text)
        case .number, .bool: value?.displayString
        case .array(let list): list.isEmpty ? "None" : things(list)
        case .object(let object): object.isEmpty ? "On" : whole(object)
        default: nil
        }
    }

    /// The same, known for what it is edited as: names and values are said by their names.
    func of(_ value: CmsJSON?, as kind: SiteBlockCatalogue.Field.Kind) -> String? {
        guard let object = value?.objectValue, !object.isEmpty else { return of(value) }
        if kind == .pairs { return listed(object.keys.sorted().map { SiteValue.label($0, among: []) }) }
        if case .group(let fields) = kind { return whole(object, fields) }
        return of(value)
    }

    private func whole(_ object: [String: CmsJSON], _ fields: [SiteBlockCatalogue.Field] = []) -> String {
        what(it: object) ?? said(by: fields, object) ?? form(object) ?? doing(object) ?? sides(object) ?? condition(object) ?? type(object) ?? held(object, fields) ?? "Custom"
    }

    /// What each row says in it, with the values by name: "Job – Role".
    private func said(by fields: [SiteBlockCatalogue.Field], _ object: [String: CmsJSON]) -> String? {
        fields.lazy.filter(\.isRowText).compactMap { SiteRowText.path(ofColumn: [.key($0.key)]) }
            .compactMap { SiteRowText.text(at: $0, in: .object(object)) }.first.map { SiteTemplate($0).plain { SiteValue.label($0, among: []) } }
    }

    /// A form, by what it saves.
    private func form(_ object: [String: CmsJSON]) -> String? { object.string("mutationSlug").map { name("mutation", $0) ?? SiteFieldShape.words($0) } }

    /// What there is in it, by name, where nothing says what that comes to: "Menu, Tap".
    private func held(_ object: [String: CmsJSON], _ fields: [SiteBlockCatalogue.Field]) -> String? {
        guard object["kind"] == nil else { return nil }
        let known = fields.filter { object[$0.key] != nil }, keys = Set(known.map(\.key))
        return listed(known.map(\.label) + object.keys.filter { !keys.contains($0) }.sorted().map(SiteFieldShape.words))
    }

    /// By name, as many as a box has room for.
    private func things(_ list: [CmsJSON]) -> String {
        let names = list.compactMap { one in one.stringValue.map(Self.plain) ?? one.objectValue.flatMap { what(it: $0) ?? $0.object("style").flatMap(what(it:)) ?? $0.string("field") ?? $0.string("name") ?? ($0.string("column") ?? $0.string("key")).map { SiteValue.label($0, among: []) } } }
        return names.count == list.count ? listed(names) : "\(list.count)"
    }

    private func listed(_ names: [String]) -> String {
        names.count > 3 ? names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more" : names.joined(separator: ", ")
    }

    /// The words it says.
    private func what(it object: [String: CmsJSON]) -> String? {
        for key in ["text", "label", "title", "heading", "name", "message"] {
            if let words = object.string(key) ?? object.object(key)?.string("text"), !words.isEmpty { return Self.plain(words) }
        }
        return nil
    }

    /// With its values by name: "Good Time of day".
    private static func plain(_ words: String) -> String { words.contains("{") ? SiteTemplate(words).plain { SiteValue.label($0, among: []) } : words }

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
        if let op = when.string("op") { return Self.compared(op, when) }
        guard let condition = SiteCondition(.object(when)) else { return nil }
        let said = condition.words(isQuoted: false) { SiteFieldShape.words($0) } list: { name("query", $0) ?? SiteFieldShape.words($0) }
        // A list goes by the name the site gave it, as it was written.
        if case .list = condition.subject { return said }
        return said.prefix(1).uppercased() + said.dropFirst()
    }

    /// What a value is measured against, for a rule of how it looks: "Pending", "Less than 5".
    private static func compared(_ op: String, _ when: [String: CmsJSON]) -> String {
        func said(_ value: CmsJSON?) -> String { value.map { $0.stringValue.map { SitePhrase.isCode($0) ? SiteFieldShape.words($0) : $0 } ?? $0.displayString } ?? "" }
        let own = when.string("valueFrom").map { "“\(SiteValue.label($0, among: []))”" } ?? said(when["value"]), many = (when["values"]?.arrayValue ?? []).map(said).joined(separator: " or "), range = "\(said(when["min"])) and \(said(when["max"]))"
        return switch op {
        case "==": own
        case "!=": "Not \(own)"
        case "<": "Less than \(own)"
        case "<=": "At most \(own)"
        case ">": "More than \(own)"
        case ">=": "At least \(own)"
        case "between": "Between \(range)"
        case "notBetween": "Not between \(range)"
        case "in": many
        case "notIn": "Not \(many)"
        case "isNull": "Nothing there"
        case "isNotNull": "Something there"
        default: "Custom"
        }
    }

    // MARK: - How it looks

    /// Typography: "18px, semibold".
    private func type(_ look: [String: CmsJSON]) -> String? {
        let weights = ["100": "thin", "200": "extra light", "300": "light", "400": "regular", "500": "medium", "600": "semibold", "700": "bold", "800": "extra bold", "900": "black"]
        let said = [look.string("size"), look["weight"].map { weights[$0.displayString] ?? $0.displayString }].compactMap(\.self)
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }
}
