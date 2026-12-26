import Foundation

// MARK: - Home Screen widgets (docs/plans/cms-ios-widgets.md)
//
// A site's widget is data: which queries it reads, a layout per size made of the
// CMS's primitives, and when it changes. The app keeps a snapshot of it (the
// declaration, the rows and the site's colours) in the App Group, and the widget
// extension works out what to draw from that for each moment, with the app closed.

/// A widget as a site declares it. Read leniently, like the rest of a site: an
/// unknown setting is ignored. nil without a slug.
public struct CmsWidgetDeclaration: Equatable {
    /// A query or view the widget reads, under the name its layouts use.
    public struct Source: Equatable {
        /// Empty for a source that is part of another (`of`).
        public var query: String
        /// Another source's rows, less the first `skip` still current: the second shift, and
        /// every shift after the fifth.
        public var of: String? = nil
        public var skip = 0
        /// The most rows kept.
        public var max: Int
        /// Which rows are kept, as a `when` on the row. nil keeps them all.
        public var filter: CmsJSON? = nil
        /// The column a row starts at. The row's `phase` is "before", then "during".
        public var from: String?
        /// The column a row ends at. A row whose time has passed is dropped, so the
        /// next one takes its place with nothing loaded.
        public var until: String?
        /// Other queries this one's rows depend on: a mutation that invalidates one
        /// asks for this one again too, whether or not a page has loaded it.
        public var refetchWith: Set<String> = []

        package func kept(_ rows: [[String: CmsJSON]]) -> [[String: CmsJSON]] {
            Array(rows.lazy.filter { CmsPrimitives.holds(filter, row: $0, rows: { _ in .ready([]) }) }.prefix(max))
        }
    }

    /// A setting on the widget itself (its Edit Widget), such as which job it shows. Its title
    /// and kind of choice are fixed in the app's build; the choices are the site's.
    public struct Option: Equatable {
        public var id: String
        /// The source whose rows are the choices: one for each different `value`.
        public var rows: String
        public var value: String
        /// The column a choice is called by.
        public var title: String
    }

    /// A Control Center button: iOS draws it, from a title, a line and a symbol.
    public struct Control: Equatable {
        /// Lit while its state is `on`. Fixed in the app's build.
        public var isToggle: Bool
        /// The first whose `when` holds is shown, or the last.
        var states: [[String: CmsJSON]]
    }

    public var slug: String
    /// WidgetKit's name for the widget, fixed in the app's build.
    public var kind: String
    public var data: [String: Source]
    public var options: [Option]
    /// `small`, `medium`, `large`: a tree of primitives each.
    public var layouts: [String: CmsJSON]
    /// In place of layouts, a Control Center button.
    public var control: Control?
    public var empty: CmsJSON?
    public var signedOut: CmsJSON?
    /// Where a tap goes (`CmsWidgetLink`), unless the size's outermost node has a `tap` of its own.
    public var open: CmsJSON?
    /// Every `open` in it, the whole widget's and its parts'.
    let opens: [[String: CmsJSON]]
    /// Palette roles this widget draws in a colour of its own, as hex, over the site's.
    public var colors: [String: String]
    public var sample: [String: [[String: CmsJSON]]]
    /// Every word its layouts and taps hold, to tell which columns they name.
    private var words: String

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let slug = o.string("slug"), !slug.isEmpty else { return nil }
        self.slug = slug
        kind = o.string("kind").flatMap { $0.isEmpty ? nil : $0 } ?? slug
        data = (o.object("data") ?? [:]).compactMapValues { raw in
            guard let s = raw.objectValue else { return nil }
            let skip = Swift.max(0, Int(s.double("skip") ?? 0))
            if let of = s.string("of"), !of.isEmpty { return Source(query: "", of: of, skip: skip, max: 50) }
            guard let query = s.string("query"), !query.isEmpty else { return nil }
            return Source(query: query, skip: skip, max: Swift.min(50, Swift.max(1, Int(s.double("max") ?? 10))), filter: s["filter"],
                          from: s.string("from"), until: s.string("until"),
                          refetchWith: Set((s["refetchWith"]?.arrayValue ?? []).compactMap(\.stringValue)))
        }
        options = (o["options"]?.arrayValue ?? []).compactMap { raw in
            guard let s = raw.objectValue, let id = s.string("id"), let rows = s.string("rows"), let value = s.string("value") else { return nil }
            return Option(id: id, rows: rows, value: value, title: s.string("title") ?? value)
        }
        layouts = (o.object("layouts") ?? [:]).filter { $0.value.objectValue != nil }
        control = o.object("control").map {
            Control(isToggle: $0.string("type") == "toggle", states: ($0["states"]?.arrayValue ?? []).compactMap(\.objectValue))
        }
        empty = o.object("states")?["empty"]
        signedOut = o.object("states")?["signedOut"]
        let trees = [.object(layouts), o["control"] ?? .null, empty ?? .null, signedOut ?? .null]
        open = o["open"]
        opens = ([o] + (control?.states ?? [])).compactMap { $0.object("open") } + Self.taps(trees)
        colors = (o.object("colors") ?? [:]).compactMapValues(\.stringValue)
        sample = (o.object("sample") ?? [:]).compactMapValues { $0.arrayValue?.compactMap(\.objectValue) }
        words = Self.words(trees + [open ?? .null])
    }

    /// The `open` of every `tap` in these trees.
    private static func taps(_ values: [CmsJSON]) -> [[String: CmsJSON]] {
        values.flatMap { value -> [[String: CmsJSON]] in
            if let items = value.arrayValue { return taps(items) }
            guard let fields = value.objectValue else { return [] }
            return [fields.object("tap")?.object("open")].compactMap { $0 } + taps(Array(fields.values))
        }
    }

    private static func words(_ values: [CmsJSON]) -> String {
        values.map { value in
            switch value {
            case .string(let text): return text
            case .array(let items): return words(items)
            case .object(let fields): return words(Array(fields.values))
            default: return ""
            }
        }.joined(separator: "\n")
    }

    /// What the app leaves of a source's rows: the ones its `filter` allows, with only the
    /// columns the layouts name. The others (a rate, a note) stay in the app.
    package func kept(_ rows: [[String: CmsJSON]], of source: Source) -> [[String: CmsJSON]] {
        let used = Set([source.from, source.until].compactMap { $0 } + options.flatMap { [$0.value, $0.title] })
        return source.kept(rows).map { row in row.filter { used.contains($0.key) || words.contains($0.key) } }
    }

    /// What an option offers, in the rows' order.
    public func choices(_ option: Option, in rows: [String: [[String: CmsJSON]]]) -> [(id: String, title: String)] {
        var seen = Set<String>()
        return (rows[option.rows] ?? []).compactMap { row in
            let id = CmsPrimitives.text(CmsPrimitives.rowValue(row, option.value))
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return (id, CmsPrimitives.text(CmsPrimitives.rowValue(row, option.title)))
        }
    }

    /// The rows once a person's choices, by option, are made: in every source with that column,
    /// only the chosen ones. With none made, or one that is gone, the first choice.
    public func chosen(_ picks: [String: String], in rows: [String: [[String: CmsJSON]]]) -> [String: [[String: CmsJSON]]] {
        options.reduce(rows) { rows, option in
            let ids = choices(option, in: rows).map(\.id)
            guard let pick = picks[option.id].flatMap({ ids.contains($0) ? $0 : nil }) ?? ids.first else { return rows }
            return rows.mapValues { list in
                list.filter { row in row[option.value].map { CmsPrimitives.text($0) == pick } ?? true }
            }
        }
    }

    /// The queries the widget reads, each once.
    public var queries: [String] { Array(Set(data.values.map(\.query))).filter { !$0.isEmpty }.sorted() }

    /// The sample's rows, with times written from now ("+3h", "-20m", "+2d") made real.
    public func sampleRows(now: Date) -> [String: [[String: CmsJSON]]] {
        sample.mapValues { rows in
            rows.map { row in
                row.mapValues { value in
                    guard let text = value.stringValue, let offset = Self.offset(text) else { return value }
                    return .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(offset)))
                }
            }
        }
    }

    static func offset(_ text: String) -> TimeInterval? {
        guard let sign = text.first, sign == "+" || sign == "-", let unit = text.last,
              let seconds = ["m": 60.0, "h": 3600.0, "d": 86_400.0][unit],
              let n = Double(text.dropFirst().dropLast()) else { return nil }
        return (sign == "-" ? -n : n) * seconds
    }
}

/// What the app leaves for one widget: everything it needs to draw with the app closed.
public struct CmsWidgetSnapshot: Codable, Equatable {
    public static let currentVersion = 1

    public var version = CmsWidgetSnapshot.currentVersion
    public var declaration: CmsJSON
    /// Rows by the declaration's own names (`shift`, not the query's slug).
    public var rows: [String: [[String: CmsJSON]]]
    /// The site's palette as hex, by role.
    public var light: [String: String]
    public var dark: [String: String]
    /// `<the app's scheme>://ripul-page/`, with the widgets' secret in it: a tap opens this and the page's slug.
    public var linkBase: String?
    /// The site's font, as `CmsWidgetLook` has it.
    public var fonts: [String: String]?

    public var look: CmsWidgetLook { CmsWidgetLook(light: light, dark: dark, fonts: fonts) }

    public init(declaration: CmsJSON, rows: [String: [[String: CmsJSON]]], light: [String: String],
                dark: [String: String], linkBase: String?, fonts: [String: String]? = nil) {
        self.declaration = declaration
        self.rows = rows
        self.light = light
        self.dark = dark
        self.linkBase = linkBase
        self.fonts = fonts
    }
}

/// A site's colours and font, as its widgets are drawn.
public struct CmsWidgetLook: Equatable, Sendable {
    /// The colours as hex, by role, and the site's own by the name a widget gives them (`color.recordPending`).
    public var light: [String: String]
    public var dark: [String: String]
    /// The font's face for each weight: `regular`, `medium`, `semibold` and `bold`. nil for
    /// the system's. A font that isn't iOS's own must be in the extension too.
    public var fonts: [String: String]?

    public init(light: [String: String] = [:], dark: [String: String] = [:], fonts: [String: String]? = nil) {
        self.light = light
        self.dark = dark
        self.fonts = fonts
    }

    /// A bundled declaration's `look`: the site's as it was when the app was built, for the
    /// gallery and until the app has been opened. With no `dark`, light serves both.
    public init(_ json: CmsJSON?) {
        let look = json?.objectValue?.object("look")
        func strings(_ key: String) -> [String: String]? { look?.object(key)?.compactMapValues(\.stringValue) }
        let light = strings("light") ?? [:]
        self.init(light: light, dark: strings("dark") ?? light, fonts: strings("fonts"))
        self = with(CmsWidgetDeclaration(json)?.colors ?? [:])
    }

    /// With a widget's own colours over the site's.
    package func with(_ colors: [String: String]) -> CmsWidgetLook {
        CmsWidgetLook(light: light.merging(colors) { _, own in own }, dark: dark.merging(colors) { _, own in own }, fonts: fonts)
    }
}

/// The snapshots' place in the App Group. File work: call it off the main thread.
public struct CmsWidgetStore: Sendable {
    private let folder: URL

    /// nil when this process has no such App Group (its entitlement is missing).
    public init?(appGroup: String, siteId: String) {
        guard !appGroup.isEmpty, let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil } // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        self.init(root: root, siteId: siteId)
    }

    package init(root: URL, siteId: String) {
        folder = root.appendingPathComponent("RipulWidgets", isDirectory: true).appendingPathComponent(siteId, isDirectory: true)
    }

    private func file(_ slug: String) -> URL { folder.appendingPathComponent("\(slug).json") }

    /// The widget's snapshot; nil before the app has written one, after sign-out, or
    /// when a newer build wrote it in a shape this one doesn't know.
    public func read(_ slug: String) -> CmsWidgetSnapshot? {
        load(CmsWidgetSnapshot.self, slug).flatMap { $0.version == CmsWidgetSnapshot.currentVersion ? $0 : nil }
    }

    package func load<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        guard let data = try? Data(contentsOf: file(name)) else { return nil } // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        return try? JSONDecoder().decode(type, from: data) // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
    }

    /// Writes the snapshot if it differs from the one there. True when it wrote.
    @discardableResult
    public func write(_ snapshot: CmsWidgetSnapshot, slug: String) throws -> Bool {
        if read(slug) == snapshot { return false }
        try save(snapshot, slug)
        return true
    }

    package func save(_ value: some Encodable, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        // Readable while the phone is locked, once it has been unlocked after a restart:
        // a widget redraws on the Lock Screen's side of a locked phone too.
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try JSONEncoder().encode(value).write(to: file(name), options: options) // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
    }

    /// A secret only the app and its widgets know. It tells a tap on one, which may run something, from a
    /// link anybody could write. The app makes it, and it goes with the rest at sign-out.
    package func key(make: Bool = false) -> String? {
        Self.keys.lock()
        defer { Self.keys.unlock() }
        if let key = load(String.self, Self.keyFile) { return key }
        let key = UUID().uuidString
        return make && (try? save(key, Self.keyFile)) != nil ? key : nil
    }

    private static let keys = NSLock()
    /// No widget's slug has a dot.
    private static let keyFile = "app.key"

    // MARK: What the app and its extension tell each other

    /// `placed`: iOS has asked for the widget, so it is on the Home Screen. iOS's own list can
    /// miss one for a few minutes after it is added. `asked`: its rows were last asked for, by the
    /// app or by the widget itself. `failed`: the widget's own last asking failed.
    package enum Note: String { case placed, asked, failed }

    private func note(_ note: Note) -> URL { folder.appendingPathComponent(note.rawValue, isDirectory: true) }

    package func leave(_ kind: Note, _ slug: String, at date: Date = Date()) {
        let place = note(kind), file = place.appendingPathComponent(slug)
        // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        if (try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)) != nil { return }
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) // main-thread-ok: as above
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.modificationDate: date]) // main-thread-ok: as above
    }

    package func drop(_ kind: Note, _ slug: String) {
        try? FileManager.default.removeItem(at: note(kind).appendingPathComponent(slug)) // main-thread-ok: callers are off it (the extension)
    }

    /// When each widget's note was last left.
    package func notes(_ kind: Note) -> [String: Date] {
        let place = note(kind), names = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [] // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        return names.reduce(into: [:]) { out, name in
            out[name] = (try? FileManager.default.attributesOfItem(atPath: place.appendingPathComponent(name).path))?[.modificationDate] as? Date // main-thread-ok: as above
        }
    }

    /// Forgets every widget's rows: the person signed out.
    public func clear() {
        try? FileManager.default.removeItem(at: folder) // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
    }
}

/// A Control Center button at a moment. An empty title is the widget's own name.
public struct CmsControlFace: Equatable {
    public var title: String
    public var text: String
    public var isOn: Bool
    /// An SF Symbol, or `asset`, a symbol in the extension.
    public var symbol: String?
    public var asset: String?
    package var link: CmsWidgetLink?

    package static let blank = CmsControlFace(title: "", text: "", isOn: false)
}

/// What a widget shows at a moment, and which moments it changes at.
public enum CmsWidgetTimeline {
    /// WidgetKit is given at most this many moments at a time.
    public static let maxEntries = 24
    /// The least time between two changes a row's own times ask for.
    static let minGap: TimeInterval = 60

    static func moment(_ row: [String: CmsJSON], _ column: String?) -> Date? {
        guard let column, let raw = CmsPrimitives.rowValue(row, column)?.stringValue else { return nil }
        return CmsFormatValue.toDate(raw, naiveUTC: true)
    }

    /// The moments to draw at: now, each row's start and end, where a countdown goes
    /// from days to a clock (and loses a day), and the next midnights.
    public static func dates(_ widget: CmsWidgetDeclaration, rows: [String: [[String: CmsJSON]]], now: Date,
                             calendar: Calendar = CmsCalendar.current) -> [Date] {
        var at = Set<Date>()
        for (name, source) in widget.data {
            for row in rows[name] ?? [] {
                let starts = moment(row, source.from), ends = moment(row, source.until)
                for m in [starts, ends].compactMap({ $0 }) { at.insert(m) }
                // From here a countdown is a clock, not days.
                if let starts { at.insert(starts.addingTimeInterval(-86_400)) }
            }
        }
        // The date and the days left change at midnight: two of them, and up to a week for later rows.
        let last = at.max() ?? now
        var midnight = calendar.startOfDay(for: now)
        for day in 0..<7 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: midnight), day < 2 || next < last else { break }
            at.insert(next)
            midnight = next
        }
        var out = [now]
        for m in at.sorted() where m > now && out.count < maxEntries {
            // Two moments close together become two entries a minute apart: dropping
            // the second would leave the widget on the first's answer.
            let next = Swift.max(m, out[out.count - 1].addingTimeInterval(minGap))
            if next.timeIntervalSince(m) < minGap { out.append(next) }
        }
        return out
    }

    /// How many days away a moment is, as people count them: on Tuesday, Thursday is 2 days
    /// away at any time of either day.
    package static func days(from now: Date, to moment: Date, calendar: Calendar = CmsCalendar.current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: moment)).day ?? 0
    }

    /// `{shift.starts|days}`.
    static func dayWords(from now: Date, to moment: Date, calendar: Calendar = CmsCalendar.current) -> String {
        switch days(from: now, to: moment, calendar: calendar) {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case let n where n > 0: return "In \(n) days"
        case let n: return "\(-n) days ago"
        }
    }

    /// The rows still current at a moment, each with its `phase`.
    static func current(_ source: CmsWidgetDeclaration.Source, _ rows: [[String: CmsJSON]], at date: Date) -> [[String: CmsJSON]] {
        rows.compactMap { row in
            if let ends = moment(row, source.until), ends <= date { return nil }
            var row = row
            if let starts = moment(row, source.from) { row["phase"] = .string(starts <= date ? "during" : "before") }
            return row
        }
    }

    /// The layout for a size at a moment, resolved. nil when there is nothing to draw.
    /// `{shift.job}` reads the first current row of `shift` and `{shift.count}` how many there
    /// are; `repeat`, `bars` and `{ rows }` conditions read them all.
    public static func resolve(_ widget: CmsWidgetDeclaration, rows: [String: [[String: CmsJSON]]], family: String,
                               at date: Date) -> CmsPrimitive? {
        let now = current(widget, rows, at: date)
        let nothing = !widget.data.isEmpty && now.values.allSatisfy(\.isEmpty)
        let tree = nothing ? (widget.empty ?? widget.layouts[family]) : widget.layouts[family]
        return resolve(tree, row: first(now), rows: now, at: date)
    }

    /// Where a tap on the whole widget goes at a moment: `root`'s own `tap`, or the widget's `open`. iOS gives a
    /// small one a single tap, so there the first part shown that has a `tap` speaks for all of it. nil only opens the app.
    package static func link(_ widget: CmsWidgetDeclaration, root: CmsPrimitive?, rows: [String: [[String: CmsJSON]]],
                             family: String, at date: Date) -> CmsWidgetLink? {
        let part = family == "small" ? root.flatMap(tapped) : root
        if let open = part?.tap?.objectValue?["open"] { return CmsWidgetLink(open, from: part?.row ?? [:]) }
        return CmsWidgetLink(widget.open, from: first(current(widget, rows, at: date)))
    }

    private static func tapped(_ node: CmsPrimitive) -> CmsPrimitive? {
        if node.tap?.objectValue?["open"] != nil { return node }
        for child in node.children ?? [] { if let part = tapped(child) { return part } }
        return nil
    }

    /// What a Control Center button shows at a moment, and where a press goes. nil for a widget that isn't one.
    public static func control(_ widget: CmsWidgetDeclaration, rows: [String: [[String: CmsJSON]]], at date: Date) -> CmsControlFace? {
        guard let control = widget.control else { return nil }
        let now = current(widget, rows, at: date), row = first(now)
        let state = control.states.first { CmsPrimitives.holds($0["when"], row: row, rows: { .ready(now[$0] ?? []) }) } ?? control.states.last ?? [:]
        func words(_ key: String) -> String {
            state[key].flatMap { resolve(.object(["kind": .string("text"), "text": $0]), row: row, at: date)?.text } ?? ""
        }
        return CmsControlFace(title: words("title"), text: words("text"), isOn: control.isToggle && state.bool("on") == true,
                              symbol: state.string("icon").map { CmsIconSymbols.table[$0] ?? $0 }, asset: state.string("asset"),
                              link: CmsWidgetLink(state["open"] ?? widget.open, from: row))
    }

    /// Each source's rows at a moment.
    private static func current(_ widget: CmsWidgetDeclaration, _ rows: [String: [[String: CmsJSON]]], at date: Date) -> [String: [[String: CmsJSON]]] {
        var now: [String: [[String: CmsJSON]]] = [:]
        for (name, source) in widget.data {
            let whole = source.of ?? name
            guard let own = widget.data[whole] else { continue }
            now[name] = Array(current(own, rows[whole] ?? [], at: date).dropFirst(source.skip))
        }
        return now
    }

    /// What `{shift.job}` and `{shift.count}` read.
    private static func first(_ now: [String: [[String: CmsJSON]]]) -> [String: CmsJSON] {
        now.mapValues { rows in
            CmsJSON.object((rows.first ?? [:]).merging(["count": .number(Double(rows.count))]) { own, _ in own })
        }
    }

    /// A tree on its own (a state's), at a moment.
    public static func resolve(_ tree: CmsJSON?, row: [String: CmsJSON] = [:],
                               rows: [String: [[String: CmsJSON]]] = [:], at date: Date) -> CmsPrimitive? {
        CmsPrimitives.resolve(
            tree, row: row,
            rows: { .ready(rows[$0] ?? []) },
            supports: { supported.contains($0) },
            slot: { column, format, row in
                if let builtIn = CmsSlots.builtIn(column, format: format, now: date) { return builtIn }
                let text = CmsPrimitives.text(CmsPrimitives.rowValue(row, column))
                guard let format, !text.isEmpty else { return text }
                if format == "days" { return CmsFormatValue.toDate(text, naiveUTC: true).map { dayWords(from: date, to: $0) } ?? text }
                // A time with no zone is UTC, as the countdown beside it reads it.
                if CmsFormatValue.isDatePattern(format), let moment = CmsFormatValue.toDate(text, naiveUTC: true), text.count > 10 {
                    return CmsFormatValue.apply(ISO8601DateFormatter().string(from: moment), pattern: format)
                }
                return CmsFormatValue.apply(text, pattern: format)
            },
            format: { value, pattern in CmsFormatValue.apply(value.text ?? "", pattern: pattern) }
        ).root
    }

    /// The nodes a widget draws. Anything else is its `fallback`, or left out.
    public static let supported: Set<String> = Set([CmsPrimitives.capability] + [
        "stack", "row", "grid", "overlay", "spacer", "text", "time", "image", "icon", "shape", "badge", "divider", "meter", "bars", "repeat",
    ].map { "node.\($0)" })
}
