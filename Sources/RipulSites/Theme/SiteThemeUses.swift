import Foundation
import RipulCmsCore

/// Where a site names each of its colours: on which pages and in which forms, and how often.
///
/// It reads what is written, so a colour a site function works out as it runs is found in the
/// function's code, not on the page that shows it. Reading a large site takes a moment: do it off the
/// main thread, and again when the pages change, not when the theme does.
public struct SiteThemeUses: Equatable, Sendable {
    public enum Place: Hashable, Sendable {
        case page(id: String, title: String)
        case form(String)
        /// The site's list, card and header styles, which every page shares.
        case styles
        /// A site function, or anything else the site draws from.
        case other(String)

        public var title: String {
            switch self {
            case .page(_, let title), .form(let title), .other(let title): return title
            case .styles: return "Shared styles"
            }
        }
    }

    /// How often, as the colour of words and lines or as the colour behind them.
    public struct Count: Equatable, Sendable {
        public var words = 0
        public var fills = 0
        public var all: Int { words + fills }
    }

    public private(set) var places: [String: [Place: Count]] = [:]

    public init(_ site: SiteDocument) { self.init(json: site.json) }

    init(json: [String: CmsJSON]) {
        for page in json["pages"]?.arrayValue ?? [] {
            guard let page = page.objectValue else { continue }
            let title = page["title"]?.stringValue ?? page["slug"]?.stringValue ?? "Page"
            let place = Place.page(id: page["id"]?.stringValue ?? title, title: title)
            for (key, value) in page where key != "theme" { read(value, key: key, behind: false, place) }
        }
        for form in json["mutations"]?.arrayValue ?? [] {
            guard let form = form.objectValue, let action = form["action"] else { continue }
            read(action, key: "action", behind: false, .form(form["name"]?.stringValue ?? form["slug"]?.stringValue ?? "Form"))
        }
        for key in ["listStyles", "cardStyles", "mastheads", "typography"] {
            if let styles = json["theme"]?.objectValue?[key] { read(styles, key: key, behind: false, .styles) }
        }
        for key in ["components", "queries", "views", "columnViews", "cardViews", "tables", "widgets", "functions"] {
            for part in json[key]?.arrayValue ?? [] {
                guard let object = part.objectValue else { continue }
                read(part, key: key, behind: false, .other(object["name"]?.stringValue ?? object["slug"]?.stringValue ?? key))
            }
        }
    }

    /// How often some of the theme's items are named, all together.
    public func count<S: Sequence>(_ items: S) -> Int where S.Element == String {
        items.reduce(0) { $0 + (places[$1]?.values.reduce(0) { $0 + $1.all } ?? 0) }
    }

    /// Where they are named, the most first.
    public func places<S: Sequence>(of items: S) -> [(place: Place, count: Int)] where S.Element == String {
        var out: [Place: Int] = [:]
        for item in items { for (place, count) in places[item] ?? [:] { out[place, default: 0] += count.all } }
        return out.map { (place: $0.key, count: $0.value) }.sorted { ($1.count, $0.place.title) < ($0.count, $1.place.title) }
    }

    /// How an item is used across the site.
    public func use(of item: String) -> Count {
        (places[item] ?? [:]).values.reduce(into: Count()) { $0.words += $1.words; $0.fills += $1.fills }
    }

    // MARK: - Reading

    private mutating func read(_ json: CmsJSON, key: String, behind: Bool, _ place: Place) {
        // A colour inside a fill's settings is a fill, whatever its own key says.
        let behind = behind || Self.isBehind(key)
        switch json {
        case .object(let object): for (key, value) in object { read(value, key: key, behind: behind, place) }
        case .array(let list): for value in list { read(value, key: key, behind: behind, place) }
        case .string(let text): for name in Self.names(in: text, key: key) { add(name, behind: behind, place) }
        default: break
        }
    }

    private mutating func add(_ name: String, behind: Bool, _ place: Place) {
        var count = places[name]?[place] ?? Count()
        if behind { count.fills += 1 } else { count.words += 1 }
        places[name, default: [:]][place] = count
    }

    /// The colours a value names. `primary` alone is a colour only where a colour goes: elsewhere it is a word.
    static func names(in text: String, key: String) -> [String] {
        if let colour = CmsColourName(text) { return [colour.name] }
        if text.contains("color.") {
            return text.split(omittingEmptySubsequences: true) { !($0.isLetter || $0.isNumber || $0 == ".") }
                .compactMap { CmsColourName(String($0))?.name }
        }
        guard holdsColour(key), CmsPaletteRole.allCases.contains(where: { $0.rawValue == text }) else { return [] }
        return [text]
    }

    /// Keys that hold a colour: the web's `COLOUR_KEY` (chrome-extension/src/cms/schema/lint/colours.ts).
    static func holdsColour(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["color", "colour", "background", "fill", "tint", "stroke"].contains(where: key.hasSuffix)
            || ["bg", "fg", "ink", "ring", "track", "dot", "dotactive", "text", "muted", "accent", "whenseveral", "border", "title", "body", "value"].contains(key)
    }

    private static func isBehind(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["background", "fill", "shadow", "surface"].contains(where: key.contains) || ["bg", "track", "dot", "dotactive", "ring", "markers"].contains(key)
    }
}
