import Foundation
import RipulCmsCore

/// Something a text can have filled in: a column of the list it is drawn from, or what is always there. A person picks one
/// by what it says, and never needs to know what the site calls it.
struct SiteValue: Equatable, Identifiable {
    enum Kind: Equatable {
        case words, number(hasParts: Bool), money, day(hasTime: Bool)
        /// For the site and not for people: an id, a colour, where a picture is kept.
        case code
        /// Yes or no. It decides what is shown, and says nothing itself.
        case flag
        /// "morning", "afternoon" or "evening".
        case timeOfDay
    }

    /// What the site calls it: "role_label".
    let name: String
    /// "Role".
    let label: String
    let kind: Kind
    var id: String { name }

    /// One way it can be written, and what to call that. Nil is as it comes.
    struct Way: Equatable {
        let format: String?
        let words: String
    }

    /// The ways it can be written. The first is how it is put in.
    func ways(_ style: SiteValueStyle) -> [Way] {
        let sum = "\(style.money)#,##0.00", own = name == "today" ? [] : style.formats[name].map { [Way(format: $0, words: "as elsewhere on this site")] } ?? []
        let ways: [Way] = switch kind {
        case .words, .code, .flag, .timeOfDay: []
        case .money: [Way(format: sum, words: style.moneyWords.parts), Way(format: "\(style.money)#,##0", words: style.moneyWords.whole), Way(format: "#,##0.##", words: "just the number")]
        case .number(let hasParts): [Way(format: nil, words: "as it comes"), Way(format: "#,##0", words: hasParts ? "rounded" : "with commas")]
            + (hasParts ? [Way(format: "#,##0.00", words: "to two places")] : []) + [Way(format: sum, words: "as money")]
        case .day(false): Self.days
        case .day(true): [Way(format: "EEE d MMM, HH:mm", words: "the day and time")] + Self.days + [Way(format: "HH:mm", words: "the time"), Way(format: "relative", words: "how long ago")]
        }
        // Its usual one goes first, under the name it has here where it has one.
        guard let first = own.first else { return ways }
        return [ways.first { $0.format == first.format } ?? first] + ways.filter { $0.format != first.format }
    }

    private static var days: [Way] {
        [Way(format: "EEE d MMM", words: "short"), Way(format: "d MMMM yyyy", words: "in full"),
         Way(format: DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: .current) ?? "dd/MM/yyyy", words: "in numbers"), Way(format: "EEEE", words: "the weekday")]
    }

    /// As it is put in a text.
    func usual(_ style: SiteValueStyle) -> SiteTemplate.Value { SiteTemplate.Value(name, as: ways(style).first?.format) }
}

// MARK: - What it is

extension SiteValue {
    init(_ name: String, among names: [String], saying values: [CmsJSON]) {
        self.init(name: name, label: Self.label(name, among: names), kind: Self.kind(of: name, values))
    }

    /// "Role" for `role_label`, where nothing beside it goes by that already.
    static func label(_ name: String, among names: [String]) -> String {
        let words = words(name), short = short(words)
        guard short != words, !names.contains(where: { $0 != name && Self.short(Self.words($0)) == short }) else { return words }
        return short
    }

    private static func words(_ name: String) -> String { SiteFieldShape.words(name.replacing(".", with: "_")) }

    /// Without what only says that it is there to be read.
    private static func short(_ words: String) -> String {
        for end in [" label", " text", " display", " formatted"] where words.count > end.count && words.hasSuffix(end) { return String(words.dropLast(end.count)) }
        return words
    }

    static func kind(of name: String, _ values: [CmsJSON]) -> Kind {
        let words = Set(words(name).lowercased().split(separator: " ").map(String.init)), last = Self.words(name).lowercased().split(separator: " ").last.map(String.init) ?? ""
        let said = values.filter { $0 != .null && $0 != .string("") }
        if !said.isEmpty, said.allSatisfy({ if case .bool = $0 { true } else { false } }) { return .flag }
        if codes.contains(last) || said.contains(where: isCode) { return .code }
        let numbers = said.compactMap(number)
        if !numbers.isEmpty, numbers.count == said.count, numbers.allSatisfy({ $0 == 0 || $0 == 1 }), let first = name.lowercased().split(separator: "_").first, ["is", "has", "can"].contains(first) { return .flag }
        if !said.isEmpty, numbers.count == said.count {
            // Seconds since 1970, or thousandths of them.
            if numbers.allSatisfy({ $0 >= 1_000_000_000 }), !words.isDisjoint(with: ["at", "on", "date", "time", "when", "since", "until"]) { return .day(hasTime: true) }
            // "paid" may be a yes or a no.
            let isFlag = numbers.allSatisfy { $0 == 0 || $0 == 1 } && (["paid", "due", "owed"].contains(last) || !words.isDisjoint(with: ["is", "has"]))
            if !words.isDisjoint(with: sums), words.isDisjoint(with: counts), !isFlag { return .money }
            return .number(hasParts: numbers.contains { $0 != $0.rounded() })
        }
        let texts = said.compactMap(\.stringValue)
        if !texts.isEmpty, texts.count == said.count, texts.allSatisfy(isDay) { return .day(hasTime: texts.contains { $0.count > 10 }) }
        return .words
    }

    private static let codes: Set<String> = ["id", "ids", "uuid", "guid", "key", "slug", "hash", "token", "color", "colour", "colors", "colours", "url", "uri", "href", "link", "logo", "image", "img",
                                             "photo", "picture", "avatar", "icon", "symbol", "thumbnail", "lat", "lng", "latitude", "longitude", "json"]
    private static let sums: Set<String> = ["pay", "paid", "price", "cost", "costs", "amount", "wage", "wages", "salary", "fee", "fees", "earned", "earnings", "income", "revenue", "balance", "due", "owed",
                                            "tax", "gross", "net", "takings", "spend", "spent", "budget", "tip", "tips", "deposit", "refund", "discount"]
    private static let counts: Set<String> = ["count", "days", "hours", "minutes", "percent", "pct", "weeks", "months", "number", "periods", "day", "week", "month", "year", "period", "code", "band", "level"]

    private static func isCode(_ value: CmsJSON) -> Bool {
        switch value {
        case .string(let text): return text.wholeMatch(of: #/#(?:[0-9A-Fa-f]{3,4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})/#) != nil || ["http://", "https://", "data:", "{", "["].contains { text.hasPrefix($0) }
        default: return false
        }
    }

    /// A number, or one kept as words because it has parts (`"12.50"`). A run of digits alone may be a telephone's.
    private static func number(_ value: CmsJSON) -> Double? {
        switch value {
        case .number(let number): number
        case .string(let text): text.wholeMatch(of: #/-?(?:0|[1-9]\d*)\.\d+/#) == nil ? nil : Double(text)
        default: nil
        }
    }

    private static func isDay(_ text: String) -> Bool { text.wholeMatch(of: #/\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}.*)?/#) != nil && CmsFormatValue.toDate(text) != nil }
}

/// How a site writes its sums and its other values, read from what it already does.
struct SiteValueStyle: Equatable {
    /// "£".
    var money: String
    /// How it writes a value elsewhere, by the value's name.
    var formats: [String: String] = [:]

    init(money: String, formats: [String: String] = [:]) { (self.money, self.formats) = (money, formats) }

    /// The one most used of each: in its texts (`{pay|£#,##0.00}`) and in how its columns are written.
    init(of site: CmsJSON, locale: Locale = .current) {
        var seen: [String: [String: Int]] = [:], sums: [String: Int] = [:]
        func take(_ name: String, _ format: String) {
            seen[name, default: [:]][format, default: 0] += 1
            if let sign = format.firstMatch(of: #/([$£€¥₹₩₽₺₪₫฿₴]|[A-Z]{2,3}\s?|kr\s?)[#0]/#) { sums[String(sign.1), default: 0] += 1 }
        }
        func visit(_ value: CmsJSON) {
            switch value {
            case .string(let text):
                guard text.contains("|"), text.contains("{") else { return }
                for value in SiteTemplate(text).values { if let format = value.format { take(value.name, format) } }
            case .array(let list): list.forEach(visit)
            case .object(let object):
                if let format = object.string("format"), let name = object.string("valueFrom") ?? object.string("key") ?? object.string("column") { take(name, format) }
                object.values.forEach(visit)
            default: break
            }
        }
        visit(site)
        func most(_ counts: [String: Int]) -> String? { counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        money = most(sums) ?? locale.currencySymbol ?? "£"
        formats = seen.compactMapValues(most)
    }

    fileprivate var moneyWords: (parts: String, whole: String) {
        switch money.trimmingCharacters(in: .whitespaces) {
        case "£": ("pounds and pence", "whole pounds")
        case "$": ("dollars and cents", "whole dollars")
        case "€": ("euros and cents", "whole euros")
        default: ("to two places", "in whole numbers")
        }
    }
}

// MARK: - What a text can have in it

/// The values of a list, by its rows, and the ones that are always there.
struct SiteValues: Equatable {
    /// What people read: names first, then the other words, numbers, sums and days.
    let list: [SiteValue]
    /// Ids, colours and pictures, which few texts want.
    let codes: [SiteValue]
    let always: [SiteValue]
    /// Parts of the rows that come from another list, and may still be on their way: `job` in `job.name`.
    private let isLoaded: Bool
    /// What the first row that has one says for each.
    private let samples: [String: String]

    func sample(of name: String) -> String? { samples[name] }

    /// The few a block gives a text of its own, by the names it has for them. There is nothing else to put in it.
    init(given: [SiteBlockCatalogue.Field.Values.Given]) {
        list = given.map { SiteValue(name: $0.name, label: $0.label, kind: SiteValue.kind(of: $0.name, [$0.like])) }
        (codes, always, isLoaded, samples) = ([], [], true, [:])
    }

    /// What a form's own texts can say: the answers in its boxes, by the names they have on it, and what it works out from those.
    /// `unseen`: those it has and never shows, for whoever built it.
    init(boxes: [SiteFormBox], unseen: [SiteFormBox] = [], computed: [String], saying now: (String) -> String?) {
        list = boxes.compactMap { box in
            let kind: SiteValue.Kind? = switch box.kind {
            case "text", "long", "choice", "length": .words
            case "number": .number(hasParts: true)
            case "date": .day(hasTime: false)
            case "time": .day(hasTime: true)
            default: nil
            }
            return kind.map { SiteValue(name: box.name, label: box.label, kind: $0) }
        }
        codes = (boxes.filter { !["text", "long", "choice", "length", "number", "date", "time"].contains($0.kind) } + unseen).map { SiteValue(name: $0.name, label: $0.label, kind: $0.kind == "toggle" ? .flag : .code) }
        always = computed.map { SiteValue(name: $0, label: SiteValue.label($0, among: []), kind: .words) }
        isLoaded = true
        samples = (list + codes + always).reduce(into: [:]) { out, value in if let said = now("{\(value.name)}"), !said.isEmpty { out[value.name] = said } }
    }

    init(rows: [[String: CmsJSON]]) {
        var said: [String: [CmsJSON]] = [:]
        func say(_ name: String, _ value: CmsJSON) {
            // A list or a thing of its own can't be said in words.
            switch value { case .array, .object: break; default: said[name, default: []].append(value) }
        }
        for row in rows.prefix(60) {
            for (name, value) in row {
                // A view keeps each of its other lists' rows in its own: `job.name`.
                if case .object(let inside) = value { for (key, value) in inside { say("\(name).\(key)", value) } } else { say(name, value) }
            }
        }
        // Only what a text can say.
        let names = said.keys.filter { $0.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_.]*/#) != nil }.sorted()
        let all = names.map { SiteValue($0, among: names, saying: said[$0] ?? []) }.sorted { ($0.rank, $0.label.lowercased()) < ($1.rank, $1.label.lowercased()) }
        (list, codes) = (all.filter { !$0.isForTheSite }, all.filter(\.isForTheSite))
        // A column of the same name is read before these.
        always = Self.builtIn.filter { !names.contains($0.name) }
        isLoaded = !rows.isEmpty
        samples = said.compactMapValues { $0.lazy.map(\.displayString).first { !$0.isEmpty } }
    }

    static let builtIn = [SiteValue(name: "today", label: "Today’s date", kind: .day(hasTime: false)), SiteValue(name: "timeOfDay", label: "Time of day", kind: .timeOfDay)]

    subscript(name: String) -> SiteValue? { (list + codes + always).first { $0.name == name } }

    /// What a value in a text is called, in the list or not.
    func label(_ name: String) -> String { self[name]?.label ?? SiteValue.label(name, among: []) }

    /// Whether nothing by this name can ever be filled in. Not known, and so not said, before the list is there; nor of a
    /// part of the rows that has yet to come.
    func isMissing(_ name: String) -> Bool {
        guard isLoaded, self[name] == nil else { return false }
        guard let dot = name.firstIndex(of: ".") else { return true }
        return (list + codes).contains { $0.name.hasPrefix(name[...dot]) }
    }

    /// The ones a person means by what they type.
    func finding(_ words: String) -> (list: [SiteValue], codes: [SiteValue], always: [SiteValue]) {
        let words = words.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return (list, codes, always) }
        func found(_ values: [SiteValue]) -> [SiteValue] { values.filter { $0.label.localizedStandardContains(words) || $0.name.localizedStandardContains(words) } }
        return (found(list), found(codes), found(always))
    }
}

private extension SiteValue {
    /// Few texts want it: an id, a colour, a yes or no.
    var isForTheSite: Bool { kind == .code || kind == .flag }

    var rank: Int {
        let words = label.lowercased()
        if kind == .words, ["name", "title"].contains(where: { words == $0 || words.hasSuffix(" \($0)") }) { return 0 }
        switch kind { case .words, .timeOfDay: return 1; case .number: return 2; case .money: return 3; case .day: return 4; case .flag: return 5; case .code: return 6 }
    }
}

// MARK: - Where they come from

/// Which rows fill a text in: those of the list its card is drawn from, or of one inside that.
struct SiteTextSource: Hashable {
    /// A query or a view, by its slug. Nil: there is only what is always there.
    var list: String?
    /// The columns to follow from its rows to the ones the text is repeated for.
    var inside: [String] = []
    /// It is in a layout, which leaves out other words than a card's own parts do.
    var isInLayout = false
    /// The list is one that a layout goes through by itself, and not what the card is drawn from.
    var isOfRepeat = false
    /// A setting names it for itself, and what the block draws on the page is of another.
    var isOther = false
}

extension SiteTextSource {
    init(of path: [SiteKey], in block: [String: CmsJSON]) {
        self.init()
        var here: CmsJSON? = .object(block), isOfRows = false
        // All that a header says comes from the one list, wherever in it the words are.
        let isHeader = block.string("type") == "masthead"
        if isHeader { list = block.object("props")?.object("record")?.string("querySlug").flatMap { $0.isEmpty ? nil : $0 } }
        for step in path {
            if let own = here?.objectValue, case .key(let key) = step {
                if isInLayout {
                    // Its child is drawn over and over, each time from a row of its own.
                    if own.string("kind") == "repeat", key == "child" {
                        if let column = own.string("fromColumn"), !column.isEmpty { inside.append(column) } else if let slug = own.string("rows"), !slug.isEmpty { (list, inside, isOfRepeat) = (slug, [], true) }
                    }
                } else if !isOfRows, let slug = ["query", "querySlug", "sourceQuerySlug", "headerQuery", "watchQuerySlug"].lazy.compactMap({ own.string($0) }).first(where: { !$0.isEmpty }) {
                    // A list named inside the rows of another fills in nothing: they have their own row.
                    list = slug
                }
                if own["rows"]?.objectValue != nil, key == "rows" { list = own.object("rows")?.string("query") ?? list; isOfRows = true }
                if key == "layout" || key == "root" || isHeader && ["leading", "trailing", "body"].contains(key) { isInLayout = true }
            }
            here = here?[[step]]
        }
    }
}

extension SiteBlockCatalogue.BlockType {
    /// Which values a text of a block like this may have in it, by what the block's own description says of it.
    func values(at path: [SiteKey], in block: [String: CmsJSON]) -> SiteBlockCatalogue.Field.Values? {
        // `[2]` of a list of lines is one of what the list is said to be, and `text` of a line is the line.
        var path = path
        if case .index? = path.last { path.removeLast() }
        guard case .key(let key)? = path.last else { return nil }
        let kind = CmsJSON.object(block)[Array(path.dropLast()) + ["kind"]]?.stringValue
        // A piece of a design, whichever setting holds the design.
        if path.contains("layout") || path.contains("root") || key == "text" && kind != nil {
            // Code is shown as it is written.
            return ["text", "title", "openTitle"].contains(key) && kind != "code" ? .all : nil
        }
        return rowText(at: path, in: block)?.asking.values ?? fields(at: Array(path.dropLast()), in: block).first { $0.key == key }?.asking.values ?? (key == "text" ? values(at: Array(path.dropLast()), in: block) : nil)
    }

    /// The setting that a text each row says is kept under: its column.
    func rowText(at path: [SiteKey], in block: [String: CmsJSON]) -> SiteBlockCatalogue.Field? {
        guard let column = SiteRowText.column(of: path)?.last else { return nil }
        return fields(at: Array(path.dropLast()), in: block).first { .key($0.key) == column && $0.isRowText }
    }
}
