import Foundation

// MARK: - Primitives: the resolver (docs/plans/cms-native-primitives.md)
//
// General-purpose layout and content nodes a site composes into a card's
// interior (`card.layout`) or a `layout` block. A tree is resolved here, once:
// `when` applied, `repeat` expanded into its parent, `{column}` slots and
// expressions filled, tokens turned into points, and a node this renderer
// can't draw replaced by its `fallback` (or left out). CmsPrimitiveView then
// draws the resolved tree onto SwiftUI stacks and grids.
//
// Twin of `packages/shared-types/src/cmsPrimitives.ts`; both test against
// `cmsPrimitives.cases.json`. Change the rules there and here together.

/// One node as drawn: `when` held, slots filled, tokens in points, fallbacks taken.
public struct CmsPrimitive: Equatable, Identifiable {
    public enum Size: Equatable {
        case fill, fit
        case points(Double)
    }

    public struct Insets: Equatable {
        public var top: Double, trailing: Double, bottom: Double, leading: Double
    }

    /// A resolved color spec on a primitive: a theme palette role, `"onFill"`
    /// (white ink on a solid accent/tint tile), a named semantic tint resolved
    /// from a row's `{column}` slot, or a `#RRGGBB` hex resolved from row data.
    public enum ColorSpec: Equatable {
        case role(CmsPaletteRole)
        case onFill
        case tint(String)
        case hex(String)

        public var rawValue: String {
            switch self {
            case .role(let r): return r.rawValue
            case .onFill: return "onFill"
            case .tint(let t): return t
            case .hex(let h): return h
            }
        }
    }

    public struct SparklinePoint: Equatable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    public struct MenuItem: Equatable, Identifiable {
        public var id: String
        public var label: String
        public var icon: String?
        public var sf: String?
        public var material: String?
        /// A dot of this colour where the icon goes.
        public var color: String?
        public var checked = false
        public var destructive = false
        public var dividerBefore = false
        public var disabled = false
        /// Nil on one that opens `items`.
        public var action: CmsJSON?
        /// The menu behind it.
        public var items: [MenuItem]?
        /// Option row (merged over the enclosing row) for dynamic menus; used when executing `action`.
        public var row: [String: CmsJSON]?
    }

    /// A piece of a text that stands out of its sentence, as a figure in bold does. Its size and all else are the whole's.
    public struct TextPiece: Equatable {
        public var text: String
        public var weight: String?
        public var color: ColorSpec?
        public var italic = false
        public var underline = false
        public var strikethrough = false
    }

    public struct SegmentedOption: Equatable, Identifiable {
        public var id: String { value }
        public var value: String
        public var label: String
        /// Drawn in the label's place, which is then what VoiceOver says.
        public var sf: String?
        public var material: String?
        /// The label is drawn beside the symbol all the same.
        public var hasLabel = false
        public var action: CmsJSON?
        public var disabled = false
        /// The row its action reads, when that is not the node's: with its own `value`.
        public var row: [String: CmsJSON]?
    }

    public var kind: String
    /// Unique in the tree: the path of ids or places, a repeated row's key in brackets.
    public var key: String
    public var id: String { key }
    public var width: Size
    public var height: Size
    public var minHeight: Double?
    public var padding: Insets?
    public var background: ColorSpec?
    public var backgroundOpacity: Double?
    public var border: ColorSpec?
    /// It is written with one, whether or not its row gives it a colour now. One that comes and goes is drawn clear
    /// meanwhile, so that what is inside stays the same views: a box somebody is typing in kept no keyboard when the row
    /// round it was lit.
    package var mayHaveBackground = false
    package var mayHaveBorder = false
    /// It is made of iOS's glass, which a background tints.
    public var isGlass = false
    /// It is a card as the site's own are, less whatever fill, line and corners are its own.
    public var isCard = false
    public var borderOpacity: Double?
    public var borderWidth: Double?
    public var borderStyle: String?
    public var radius: Double?
    public var opacity: Double?
    public var place: String?
    /// True while this node's dynamic slot/image/icon waits on a loading query.
    public var waiting = false
    public var tap: CmsJSON?
    public var longPress: CmsJSON?
    public var menu: [MenuItem]?
    public var contextMenu: [MenuItem]?
    public var drag: String?
    public var drop: CmsJSON?
    /// Payloads that don't go here.
    public var dropRefuses: [String]?
    /// What is held over it for a moment taps it.
    public var springLoads = false
    /// What is dropped goes before or after it.
    public var dropsBetween = false
    /// Run as a pointer comes over it and as it leaves.
    public var hover: CmsJSON?
    public var disabled = false
    public var hold: CmsJSON?
    public var choice: CmsJSON?
    public var label: String?
    public var accessibilityValue: String?
    public var hidden = false
    public var testId: String?
    /// What it goes by for whoever draws it alone, to be found again on the drawing (`CmsSpecimens`). Nil on every site.
    package var mark: String?
    /// The row this node reads (a tap's inputs fill from it).
    public var row: [String: CmsJSON]?
    public var children: [CmsPrimitive]?
    // Containers
    public var gap: Double?
    public var rowGap: Double?
    public var fillsRowHeight: Bool?
    public var align: String?
    public var wrap = false
    public var columns: Int?
    public var minWidth: Double?
    public var paging = false
    public var stackAtLargeText = false
    public var expanded: Bool?
    public var min: Double?
    // Content
    public var text: String?
    /// A text in pieces: `text` is all of them together.
    public var pieces: [TextPiece]?
    public var style: String?
    public var color: ColorSpec?
    public var weight: String?
    /// Its size and weight are written here, and not the theme's for the name of its colour.
    public var ownLettering = false
    /// Another of the theme's names, `color.<name>`, that says how large and heavy it is in place of its colour's.
    public var letteredAs: String?
    public var lines: Int?
    public var reserveLines = false
    public var minScale: Double?
    /// Its box is its letters and no more: from the top of its capitals to the line the last of them stand on.
    public var trim = false
    public var src: String?
    public var asset: String?
    public var chain: [CmsJSON]?
    public var fit: String?
    public var loadedBackground: ColorSpec?
    public var transparentPlaceholder = false
    public var aspect: Double?
    public var shape: String?
    public var template = false
    public var name: String?
    public var sf: String?
    public var material: String?
    public var size: Double?
    public var rotate: Double?
    public var effect: String?
    public var fill: ColorSpec?
    public var look: String?
    public var icon: String?
    public var fontFamily: String?
    public var monospacedDigits = false
    public var italic = false
    public var underline = false
    public var strikethrough = false
    public var redacted = false
    public var selectable = false
    public var insetLeading: Double?
    // Sparkline, Meter, Spinner, Toggle, HostSlot, Markdown, Code, Diff & SearchField
    public var points: [SparklinePoint?]?
    // Time: a moment counted down to, or up from (`countsUp`)
    public var moment: Date?
    public var countsUp = false

    /// Bars: one for each row, as a share of the tallest.
    public struct Bar: Equatable {
        public var share: Double
        public var label: String
        public var color: ColorSpec?
    }
    public var bars: [Bar] = []
    public var barWidth: Double?
    public var domainMin: Double?
    public var domainMax: Double?
    public var showDot: Bool?
    public var meterFraction: Double?
    public var trackColor: ColorSpec?

    /// A ring's band: how thick it is, where it starts (in degrees, -90 at the top), how much of a circle it goes round,
    /// and whether its ends are round.
    public struct Ring: Equatable {
        public var thickness: Double
        public var startAngle: Double
        public var sweepAngle: Double
        public var roundEnds: Bool
    }
    public var ring: Ring?

    /// What a QR code holds, how much of it can be lost and still read (`L`, `M`, `Q` or `H`), the clear modules round
    /// it and their colour.
    public struct QRCode: Hashable {
        public var value: String
        public var level: String
        public var quietZone: Int
    }
    public var qrCode: QRCode?
    public var bgColor: ColorSpec?
    public var spinnerSize: String?
    public var checked: Bool?
    public var slotKey: String?
    public var slotParams: [String: CmsJSON]?
    public var fallbackNodes: [CmsPrimitive]?
    public var collapsedHeight: Double?
    public var copyable = false
    public var rawToggle = false
    public var title: String?
    public var language: String?
    public var filePath: String?
    public var numbered = false
    public var firstLine: Int?
    public var readLineNumbers = false
    public var compact = false
    public var preservesSource = false
    public var commandBreakLines: [Int]?
    public var commandPipeLines: [Int]?
    public var patch: String?
    public var oldText: String?
    public var newText: String?
    public var includesPrefix = false
    public var placeholder: String?
    public var placeholderColor: ColorSpec?
    public var onChange: CmsJSON?
    // TextField, Stepper & ColorWell
    public var onFocus: CmsJSON?
    /// It says what was typed once it is left, and not with every letter.
    public var commitsAtEnd = false
    /// It is given the keyboard.
    public var isFocused = false
    public var input: String?
    public var number: Double?
    public var low: Double?
    public var high: Double?
    public var step: Double?
    public var alpha = false
    /// Somebody can type in it, or in something inside it. What comes and goes beside it must not take the keyboard.
    package var holdsTyping = false
    // Disclosure & Segmented
    public var openTitle: String?
    public var defaultOpen = false
    public var titleStyle: String?
    public var titleWeight: String?
    public var titleColor: ColorSpec?
    public var iconColor: ColorSpec?
    public var segmentedValue: String?
    public var segmentedOptions: [SegmentedOption]?
    public var inactiveColor: ColorSpec?

    public var resolvedFallback: CmsPrimitive? {
        guard let nodes = fallbackNodes, !nodes.isEmpty else { return nil }
        if nodes.count == 1 { return nodes[0] }
        var stack = CmsPrimitive(kind: "stack", key: "\(key)~fb+", width: .fill, height: .fit)
        stack.gap = 0
        stack.align = "leading"
        stack.children = nodes
        return stack
    }
    // Timer: what it counts, from the row's own columns
    package var timer: CmsElapsedTimer?

    package init(kind: String, key: String, width: Size, height: Size) {
        self.kind = kind
        self.key = key
        self.width = width
        self.height = height
    }
}

/// A query's rows as the renderer has them.
public enum CmsPrimitiveRows {
    case loading
    case error
    case ready([[String: CmsJSON]])
}

extension CmsPrimitive {
    /// Where a press of a stepper takes it: a step on from where it is, within its ends, with no more decimals than either has.
    package func stepped(by presses: Double) -> Double {
        let step = step ?? 1
        func within(_ value: Double) -> Double { Swift.min(high ?? .infinity, Swift.max(low ?? -.infinity, value)) }
        func decimals(_ value: Double) -> Int { CmsPrimitives.text(.number(value)).split(separator: ".").dropFirst().first?.count ?? 0 }
        let now = number ?? within(0), places = pow(10, Double(Swift.min(10, Swift.max(decimals(now), decimals(step)))))
        return within(((now + presses * step) * places).rounded() / places)
    }

    /// A row child's claim on the width: 1 for one sized by its content or in points, 0 for a spacer or a
    /// `fill` child (the web's `flex: 1`), which has what is left.
    package var rowPriority: Double { kind == "spacer" || width == .fill ? 0 : 1 }
}

public enum CmsPrimitives {
    /// What a node drawn alone goes by (`CmsPrimitive.mark`). No site writes it.
    package static let markKey = "#mark"

    // MARK: Tokens

    public static let space: [String: Double] = ["none": 0, "xxs": 2, "xs": 4, "sm": 8, "md": 12, "lg": 16, "xl": 24, "xxl": 32]
    /// `full` is a capsule.
    public static let radii: [String: Double] = ["none": 0, "xs": 4, "sm": 6, "md": 10, "lg": 16, "xl": 24, "full": 9999]
    /// The radius a layer that clips is given: at most half its shorter side. A SwiftUI shape holds
    /// itself to that, a `CALayer` doesn't, and past it (`full` is 9999) all it holds is clipped away.
    public static func layerRadius(_ radius: Double, width: Double, height: Double) -> Double {
        max(0, min(radius, min(width, height) / 2))
    }
    /// Dynamic Type's names, with the size each has at the default text size
    /// (the web's table). iPhone scales each relative to its own style.
    public static let textStyles: [String: Double] = [
        "display": 56, "largeTitle": 34, "title": 28, "title2": 22, "title3": 20, "headline": 17, "body": 17,
        "callout": 16, "subheadline": 15, "footnote": 13, "caption": 12, "caption2": 11,
    ]
    public static let weights = ["regular", "medium", "semibold", "bold"]
    /// What a `textField` is typed in with, words apart.
    package static let inputs = ["number", "url", "email", "phone", "code"]
    public static let places = ["topLeading", "top", "topTrailing", "leading", "center", "trailing", "bottomLeading", "bottom", "bottomTrailing"]

    public static let kinds = ["stack", "row", "grid", "overlay", "scroll", "fits", "spacer",
                               "text", "image", "icon", "shape", "badge", "divider",
                               "sparkline", "meter", "ring", "qrCode", "timer", "spinner", "toggle", "hostSlot",
                               "markdown", "code", "diff", "searchField",
                               "textField", "stepper", "colorWell",
                               "disclosure", "segmented", "repeat"]
    /// Kinds only a Home Screen widget draws so far (CmsWidgetTimeline.supported). Not
    /// among `kinds`, so a page doesn't claim them: there they are their `fallback`.
    package static let widgetKinds: Set<String> = ["time", "bars"]
    package static let containers: Set<String> = ["stack", "row", "grid", "overlay", "scroll", "fits", "disclosure"]

    /// Whether anything in a layout as written can be pressed, typed in or followed by itself.
    package static func hasControls(_ tree: CmsJSON) -> Bool {
        switch tree {
        case .object(let node):
            let acts = ["tap", "longPress", "menu", "contextMenu", "hold", "choice", "drag", "drop"].contains { node[$0] != nil }
            let control = node.string("kind").map { ["toggle", "hostSlot", "markdown", "code", "diff", "searchField", "textField", "stepper", "colorWell", "disclosure", "segmented"].contains($0) }
            return acts || control == true || node.values.contains(where: hasControls)
        case .array(let nodes): return nodes.contains(where: hasControls)
        default: return false
        }
    }
    public static let namedTints: Set<String> = [
        "blue", "indigo", "purple", "orange", "green", "teal", "cyan", "mint", "pink", "red", "yellow", "gray", "brown"
    ]

    // MARK: Capabilities

    /// The container (the `layout` block and `card.layout`), version 1.
    public static let capability = "layout@1"
    /// Every capability this renderer has: the container and each kind it draws.
    public static let capabilities: [String] = [capability] + kinds.map { "node.\($0)" }
    /// Additional primitive interaction capabilities advertised via `CmsBlockRegistry.capabilities`.
    public static let featureCapabilities: [String] = [
        "primitive.contextMenu@1",
        "primitive.contextMenu@2",
        "primitive.drag@1",
        "primitive.drop@1",
        "primitive.drop@2",
        "primitive.drop@3",
        "primitive.submenu@1",
        "primitive.menuColor@1",
        "primitive.segmentedColumn@1",
        "primitive.widthColumn@1",
        "primitive.surface@1",
        "primitive.surface@2",
        "primitive.textPieces@1",
        "primitive.sizeBelow@1",
        "primitive.hover@1",
        "primitive.menuRows@1",
        "primitive.menu@1",
        "primitive.rowWrap@1",
        "primitive.dataImage@1",
        "primitive.imageAlign@1",
        "primitive.toggle@1",
        "primitive.textUnderline@1",
        "primitive.textStrikethrough@1",
        "primitive.textRedacted@1",
        "primitive.iconRotate@1",
        "primitive.iconEffect@1",
        "primitive.disclosure@1",
        "node.hold@1",
        "node.choice@1",
        "node.image.transparent@1",
        "node.timer.amount@1",
    ]
    /// The header a native renderer sends its capabilities in, comma-separated.
    public static let capabilitiesHeader = "X-Ripul-Cms-Capabilities"

    // MARK: Limits

    public static let maxDepth = 8
    public static let maxNodes = 200
    public static let repeatDefault = 20
    public static let repeatMax = 50

    // MARK: Values

    /// A value as text, as JavaScript's `String(v)` writes it; objects and null are empty.
    package static func text(_ v: CmsJSON?) -> String {
        switch v {
        case .string(let s)?: return s
        case .number(let n)?: return CmsSlots.numberString(n)
        case .bool(let b)?: return b ? "true" : "false"
        default: return ""
        }
    }

    /// A dotted column (a view's `alias.column`) as the row has it: the whole key first, then the path.
    package static func rowValue(_ row: [String: CmsJSON]?, _ column: String) -> CmsJSON? {
        guard let row else { return nil }
        if let v = row[column] { return v }
        var at: CmsJSON? = .object(row)
        for part in column.split(separator: ".", omittingEmptySubsequences: false) {
            guard let o = at?.objectValue else { return nil }
            at = o[String(part)]
        }
        return at
    }

    /// True when `src` is a safe base64-encoded raster `data:image/...` URI (png/jpeg/webp/gif; never svg).
    public static func isSafeRasterDataImageURI(_ src: String) -> Bool {
        let lower = src.prefix(32).lowercased()
        let allowed = [
            "data:image/png;base64,",
            "data:image/jpeg;base64,",
            "data:image/jpg;base64,",
            "data:image/webp;base64,",
            "data:image/gif;base64,",
        ]
        return allowed.contains { lower.hasPrefix($0) }
    }

    private static let slotPattern = try! NSRegularExpression(pattern: #"\{([A-Za-z_][\w.]*)(?:\|([^}]*))?\}"#)

    /// A template's text, by the list rows' rule (fillLine): joining words drop
    /// beside an empty value, and a template whose slots are all empty is nil.
    package static func fill(_ text: String, valueOf: (String, String?) -> String) -> String? {
        let ns = text as NSString
        let matches = slotPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return text.isEmpty ? nil : text }
        var pieces: [String] = []
        var at = 0
        var values: [String] = []
        for m in matches {
            pieces.append(ns.substring(with: NSRange(location: at, length: m.range.location - at)))
            at = m.range.location + m.range.length
            let column = ns.substring(with: m.range(at: 1))
            let formatRange = m.range(at: 2)
            let format = formatRange.location == NSNotFound ? nil : ns.substring(with: formatRange)
            values.append(valueOf(column, format?.isEmpty == false ? format : nil))
        }
        pieces.append(ns.substring(from: at))
        let shown = values.indices.filter { !values[$0].isEmpty }
        if shown.isEmpty { return nil }
        var out = values[0].isEmpty ? "" : pieces[0]
        for (k, i) in shown.enumerated() {
            out += values[i]
            if k < shown.count - 1 { out += pieces[i + 1] }
        }
        if !values[values.count - 1].isEmpty { out += pieces[values.count] }
        return out.isEmpty ? nil : out
    }

    /// An expression's scope over a row's columns.
    package static func scope(_ row: [String: CmsJSON]) -> CmsFormScope {
        CmsFormScope(
            number: { CmsFormScope.number(rowValue(row, $0)) },
            moment: { name in
                rowValue(row, name)?.stringValue.flatMap { CmsFormatValue.toDate($0, naiveUTC: true, localZone: .current) }
            },
            items: { name in rowValue(row, name)?.arrayValue?.compactMap(\.objectValue) ?? [] },
            value: { name in
                let v = rowValue(row, name)
                if let n = CmsFormScope.number(v) { return .number(n) }
                if let s = v?.stringValue, !s.isEmpty { return .text(s) }
                return .blank
            }
        )
    }

    /// An expression's value over a row; nil when it doesn't parse or is blank.
    package static func evaluate(_ expr: String, row: [String: CmsJSON]?) -> CmsFormValue? {
        guard let parsed = CmsFormExpr.parse(expr) else { return nil }
        return scope(row ?? [:]).value(parsed)
    }

    /// Private-use sentinel substituted for pending slots while a query is loading.
    public static let waitingMark = "\u{E000}"

    /// Whether a condition holds for a row. Values compare as text, as cards' do.
    package static func holds(_ cond: CmsJSON?, row: [String: CmsJSON]?, rows: (String) -> CmsPrimitiveRows, queryWaiting: Bool = false) -> Bool {
        guard let c = cond?.objectValue else { return true }
        if let expr = c.string("expr") {
            if queryWaiting && (row ?? [:]).isEmpty { return false }
            switch evaluate(expr, row: row) {
            case .number(let n)?: return n != 0
            case .text(let t)?: return !t.isEmpty
            default: return false
            }
        }
        if let held = CmsSubscriptions.holds(c, row: row, entitlements: {
            if case .ready(let list) = rows(CmsSubscriptions.entitlementsQuery) { return list }
            return nil
        }) { return held }
        if let query = c.string("rows") {
            guard case .ready(let list) = rows(query) else { return false }
            let empty = list.isEmpty
            if let want = c.bool("empty") { return want == empty }
            return !empty
        }
        if let column = c.string("column") {
            if queryWaiting && rowValue(row, column) == nil {
                if c.bool("empty") == true { return false }
                if let equals = c["equals"] {
                    let eq = text(equals).lowercased()
                    if eq.isEmpty || eq == "false" || eq == "0" { return false }
                }
                return true
            }
            let value = text(rowValue(row, column))
            if let empty = c.bool("empty") { return empty == value.isEmpty }
            if let list = c["in"]?.arrayValue { return list.map { text($0) }.contains(value) }
            if let equals = c["equals"] { return text(equals) == value }
            return !value.isEmpty
        }
        return true
    }

    package static func insets(_ p: CmsJSON?) -> CmsPrimitive.Insets? {
        guard let p else { return nil }
        if let token = p.stringValue {
            guard let n = space[token] else { return nil }
            return .init(top: n, trailing: n, bottom: n, leading: n)
        }
        guard let o = p.objectValue else { return nil }
        let pt: (String) -> Double? = { o.string($0).flatMap { space[$0] } }
        let x = pt("x") ?? 0, y = pt("y") ?? 0
        return .init(top: pt("top") ?? y, trailing: pt("trailing") ?? x, bottom: pt("bottom") ?? y, leading: pt("leading") ?? x)
    }

    package static func size(_ v: CmsJSON?, _ fallback: CmsPrimitive.Size) -> CmsPrimitive.Size {
        if let s = v?.stringValue { return s == "fill" ? .fill : s == "fit" ? .fit : fallback }
        if let n = v?.doubleValue, n.isFinite, n >= 0 { return .points(n) }
        return fallback
    }

    package static func role(_ v: CmsJSON?) -> CmsPaletteRole? { v?.stringValue.flatMap(CmsPaletteRole.init(rawValue:)) }

    private static let hexColorPattern = try! NSRegularExpression(pattern: #"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#)

    /// Resolves a color property: literal values must be a `CmsPaletteRole` or `"onFill"`;
    /// `{column}` templates may additionally resolve to a named semantic tint or `#RRGGBB` hex.
    package static func colorSpec(_ v: CmsJSON?, valueOf: (String, String?) -> String) -> CmsPrimitive.ColorSpec? {
        guard let s = v?.stringValue, !s.isEmpty else { return nil }
        let isDynamic = s.contains("{")
        guard let raw = isDynamic ? fill(s, valueOf: valueOf) : s else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "onFill" { return .onFill }
        if let r = CmsPaletteRole(rawValue: trimmed) { return .role(r) }
        if isDynamic {
            if namedTints.contains(trimmed) { return .tint(trimmed) }
            let ns = trimmed as NSString
            if hexColorPattern.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil {
                return .hex(trimmed)
            }
        }
        return nil
    }

    package static func unitOpacity(_ v: CmsJSON?) -> Double? {
        guard let n = v?.doubleValue, n.isFinite, n >= 0, n <= 1 else { return nil }
        return n
    }

    package static func parseSparklinePoints(_ raw: CmsJSON?) -> [CmsPrimitive.SparklinePoint?] {
        let items: [CmsJSON]
        if let arr = raw?.arrayValue {
            items = arr
        } else if let str = raw?.stringValue, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let data = str.data(using: .utf8),
                  // main-thread-ok: fallback for tiny JSON-encoded sparkline point arrays (<1 KB) stored in SQL text columns
                  let decoded = try? JSONDecoder().decode(CmsJSON.self, from: data),
                  let arr = decoded.arrayValue {
            items = arr
        } else {
            return []
        }
        guard !items.isEmpty else { return [] }
        let denom = Double(Swift.max(1, items.count - 1))
        var out: [CmsPrimitive.SparklinePoint?] = []
        out.reserveCapacity(items.count)
        for (idx, item) in items.enumerated() {
            switch item {
            case .null:
                out.append(nil)
            case .number(let y) where y.isFinite:
                out.append(.init(x: Double(idx) / denom, y: y))
            case .object(let o):
                if let y = o.double("y"), y.isFinite {
                    let x = o.double("x").flatMap { $0.isFinite ? $0 : nil } ?? (Double(idx) / denom)
                    out.append(.init(x: x, y: y))
                }
            default:
                break
            }
        }
        return out
    }

    package static func oneOf(_ v: CmsJSON?, _ list: [String]) -> String? { v?.stringValue.flatMap { list.contains($0) ? $0 : nil } }

    // MARK: Resolving

    public struct Result {
        public var root: CmsPrimitive?
        /// Nodes left out at the depth or node limit.
        public var cut: Int
    }

    /// Resolves a tree for drawing. A node is left out when its `when` fails,
    /// its text has no value, or it can't be drawn and has no fallback;
    /// `repeat` puts one child per row in its parent's place. Past `maxDepth`
    /// or `maxNodes` the rest is left out and counted in `cut`.
    ///
    /// - `rows`: a query's or view's rows, for `repeat` and `{ rows }` conditions.
    /// - `supports`: whether this renderer has a capability (default: `capabilities`).
    /// - `slot`: a slot's text, the column's value in the format (default: the value as text).
    /// - `format`: an expression's value in a format (default: as text).
    /// - `width`: how wide the screen is, for what is smaller on a narrower one (`sizeBelow`; default: every size as written).
    public static func resolve(_ tree: CmsJSON?, row: [String: CmsJSON]? = nil,
                               rows: @escaping (String) -> CmsPrimitiveRows = { _ in .loading },
                               supports: ((String) -> Bool)? = nil,
                               slot: ((String, String?, [String: CmsJSON]) -> String)? = nil,
                               format: ((CmsFormValue, String) -> String)? = nil,
                               width: Double? = nil,
                               queryWaiting: Bool = false,
                               slotPending: ((String) -> Bool)? = nil) -> Result {
        let resolver = Resolver(
            rows: rows,
            supports: supports ?? { capabilities.contains($0) || featureCapabilities.contains($0) },
            slot: slot,
            format: format,
            width: width,
            queryWaiting: queryWaiting,
            slotPending: slotPending
        )
        let out = resolver.resolve(tree, key: "root", row: row, depth: 1)
        let root: CmsPrimitive?
        if out.isEmpty {
            root = nil
        } else if out.count == 1 {
            root = out[0]
        } else {
            // A repeat at the root resolves to several: they stand in a stack.
            var stack = CmsPrimitive(kind: "stack", key: "root+", width: .fill, height: .fit)
            stack.gap = 0
            stack.align = "leading"
            stack.children = out
            root = stack
        }
        return Result(root: root, cut: resolver.cut)
    }

    /// What of a node may be another size on a narrower screen, each as the node itself has it.
    package static let narrowKeys: Set<String> = ["width", "height", "minHeight", "padding", "radius", "gap", "rowGap", "columns", "minWidth", "size", "thickness", "style"]

    /// The node as a screen this wide has it: what each of its `sizeBelow` says that the screen is under, the narrowest last.
    package static func sized(_ node: [String: CmsJSON], for width: Double?) -> [String: CmsJSON] {
        guard let width, let sizeBelow = node["sizeBelow"] else { return node }
        var own = node
        for (below, sizes) in CmsThemeTokens.below(sizeBelow).reversed() where width < below {
            for (key, size) in sizes.objectValue ?? [:] where narrowKeys.contains(key) { own[key] = size }
        }
        return own
    }

    /// Every query or view a tree reads: repeats, dynamic menus, and `{ rows }` conditions, fallbacks included.
    public static func querySlugs(_ tree: CmsJSON?) -> [String] { reads(tree).queries }

    /// What a tree is drawn again for: the queries and views it reads, and the widths at which something in it changes size (`sizeBelow`),
    /// narrowest first.
    package static func reads(_ tree: CmsJSON?) -> (queries: [String], widths: [Double]) {
        var out: [String] = []
        var widths: Set<Double> = []
        func add(_ q: String?) {
            if let q, !q.isEmpty, !out.contains(q) { out.append(q) }
        }
        /// A condition's query. One on what the person may use reads the entitlements, so a lock opens as soon as they have it.
        func cond(_ c: [String: CmsJSON]?) {
            add(c?.string("rows"))
            if c?["entitled"] != nil { add(CmsSubscriptions.entitlementsQuery) }
        }
        /// A menu's own entries, or the rows it is made from; and those of the menus behind them.
        func walkMenu(_ menu: CmsJSON?) {
            if let options = menu?.objectValue {
                add(options.string("rows"))
                cond(options.object("filter"))
            }
            for entry in menu?.arrayValue?.compactMap(\.objectValue) ?? [] {
                cond(entry.object("when"))
                cond(entry.object("checked"))
                walkMenu(entry["menu"])
            }
        }
        func walk(_ n: CmsJSON?) {
            guard let o = n?.objectValue else { return }
            if let sizeBelow = o["sizeBelow"] { widths.formUnion(CmsThemeTokens.below(sizeBelow).map(\.below)) }
            if o.string("kind") == "repeat" { add(o.string("rows")) }
            cond(o.object("when"))
            cond(o.object("disabled"))
            cond(o.object("expanded"))
            cond(o.object("underline"))
            cond(o.object("strikethrough"))
            cond(o.object("redacted"))
            cond(o.object("checked"))
            cond(o.object("rotate")?.object("when"))
            if let optsArr = o["options"]?.arrayValue {
                for opt in optsArr {
                    cond(opt.objectValue?.object("disabled"))
                }
            }
            walkMenu(o["menu"])
            walkMenu(o["contextMenu"])
            o["children"]?.arrayValue?.forEach(walk)
            walk(o["child"]); walk(o["empty"]); walk(o["fallback"])
        }
        walk(tree)
        return (out, widths.sorted())
    }

    private final class Resolver {
        let rows: (String) -> CmsPrimitiveRows
        let supports: (String) -> Bool
        let slot: ((String, String?, [String: CmsJSON]) -> String)?
        let format: ((CmsFormValue, String) -> String)?
        let width: Double?
        let queryWaiting: Bool
        let slotPending: ((String) -> Bool)?
        var count = 0
        var cut = 0

        init(rows: @escaping (String) -> CmsPrimitiveRows, supports: @escaping (String) -> Bool,
             slot: ((String, String?, [String: CmsJSON]) -> String)?, format: ((CmsFormValue, String) -> String)?,
             width: Double?, queryWaiting: Bool, slotPending: ((String) -> Bool)?) {
            self.rows = rows
            self.supports = supports
            self.slot = slot
            self.format = format
            self.width = width
            self.queryWaiting = queryWaiting
            self.slotPending = slotPending
        }

        func isSlotPending(_ column: String, row: [String: CmsJSON]?) -> Bool {
            if let slotPending { return slotPending(column) }
            guard queryWaiting else { return false }
            if !CmsSlots.waitsOnQuery(column) { return false }
            return CmsPrimitives.rowValue(row, column) == nil
        }

        package func valueOf(_ row: [String: CmsJSON]?) -> (String, String?) -> String {
            { column, fmt in
                if self.isSlotPending(column, row: row) { return CmsPrimitives.waitingMark }
                let r = row ?? [:]
                if let slot = self.slot { return slot(column, fmt, r) }
                return CmsPrimitives.text(CmsPrimitives.rowValue(r, column))
            }
        }

        func drawable(_ n: [String: CmsJSON]) -> Bool {
            guard let kind = n.string("kind"), CmsPrimitives.kinds.contains(kind) || CmsPrimitives.widgetKinds.contains(kind),
                  supports("node.\(kind)") else { return false }
            let req = n["requires"]?.arrayValue ?? []
            return req.allSatisfy { $0.stringValue.map(supports) ?? false }
        }

        /// One node (or, for a repeat, several) in its parent's place.
        package func resolve(_ raw: CmsJSON?, key: String, row: [String: CmsJSON]?, depth: Int) -> [CmsPrimitive] {
            guard let written = raw?.objectValue else { return [] }
            if depth > CmsPrimitives.maxDepth { cut += 1; return [] }
            if !drawable(written) { return written["fallback"] != nil ? resolve(written["fallback"], key: "\(key)~", row: row, depth: depth) : [] }
            if !CmsPrimitives.holds(written["when"], row: row, rows: rows, queryWaiting: queryWaiting) { return [] }
            let n = CmsPrimitives.sized(written, for: width)
            let kind = n.string("kind")!

            if kind == "repeat" {
                let source: CmsPrimitiveRows
                if let col = n.string("fromColumn"), !col.isEmpty {
                    let list = CmsPrimitives.rowValue(row, col)?.arrayValue?.compactMap(\.objectValue) ?? []
                    source = .ready(list)
                } else if let slug = n.string("rows"), !slug.isEmpty {
                    source = rows(slug)
                } else {
                    source = .ready([])
                }
                switch source {
                case .loading:
                    if count >= CmsPrimitives.maxNodes { cut += 1; return [] }
                    count += 1
                    return [CmsPrimitive(kind: "loading", key: key, width: .fill, height: .fit)]
                case .error:
                    return []
                case .ready(let list):
                    let filtered: [[String: CmsJSON]]
                    if let filter = n["filter"] {
                        filtered = list.filter { CmsPrimitives.holds(filter, row: $0, rows: rows) }
                    } else {
                        filtered = list
                    }
                    if filtered.isEmpty { return n["empty"] != nil ? resolve(n["empty"], key: "\(key).empty", row: row, depth: depth) : [] }
                    let max = Swift.min(CmsPrimitives.repeatMax, Swift.max(1, Int(n.double("max") ?? Double(CmsPrimitives.repeatDefault))))
                    var out: [CmsPrimitive] = []
                    let wantDividers = n.bool("divider") == true
                    let dividerInset = n.double("dividerInset").flatMap { $0 > 0 ? $0 : nil }
                    for (i, each) in filtered.prefix(max).enumerated() {
                        let id = n.string("key").map { CmsPrimitives.text(CmsPrimitives.rowValue(each, $0)) } ?? ""
                        let itemKey = "\(key)[\(id.isEmpty ? String(i) : id)]"
                        let resolved = resolve(n["child"], key: itemKey, row: each, depth: depth)
                        if !resolved.isEmpty, wantDividers, !out.isEmpty, count < CmsPrimitives.maxNodes {
                            count += 1
                            var div = CmsPrimitive(kind: "divider", key: "\(itemKey).__div", width: .fill, height: .fit)
                            div.color = .role(.divider)
                            div.insetLeading = dividerInset
                            out.append(div)
                        }
                        out += resolved
                    }
                    return out
                }
            }

            if count >= CmsPrimitives.maxNodes { cut += 1; return [] }
            count += 1

            let val = valueOf(row)
            func positiveNumber(_ raw: CmsJSON?) -> Double? {
                guard let raw else { return nil }
                if let d = raw.doubleValue, d.isFinite, d > 0 { return d }
                if let s = raw.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s.isEmpty, let d = Double(s), d.isFinite, d > 0 { return d }
                return nil
            }
            let containerKind = CmsPrimitives.containers.contains(kind)
                || kind == "divider" || kind == "sparkline" || kind == "meter" || kind == "bars" || kind == "hostSlot"
                || kind == "markdown" || kind == "code" || kind == "diff" || kind == "searchField" || kind == "textField"
            let resolvedHeightFallback: CmsJSON? = (n["height"] == nil)
                ? n.string("heightColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }.map(CmsJSON.number)
                : nil
            let resolvedWidth: CmsJSON? = n["width"]
                ?? n.string("widthColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }.map(CmsJSON.number)
            var node = CmsPrimitive(kind: kind, key: key,
                                    width: CmsPrimitives.size(resolvedWidth, containerKind ? .fill : .fit),
                                    height: CmsPrimitives.size(n["height"] ?? resolvedHeightFallback, kind == "spacer" ? .fill : .fit))
            node.minHeight = n.double("minHeight").flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            node.aspect = positiveNumber(n["aspect"])
                ?? n.string("aspectColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }
            node.padding = CmsPrimitives.insets(n["padding"])
            node.background = CmsPrimitives.colorSpec(n["background"], valueOf: val)
            (node.mayHaveBackground, node.mayHaveBorder) = (n["background"] != nil, n["border"] != nil)
            node.backgroundOpacity = CmsPrimitives.unitOpacity(n["backgroundOpacity"])
            node.border = CmsPrimitives.colorSpec(n["border"], valueOf: val)
            node.borderOpacity = CmsPrimitives.unitOpacity(n["borderOpacity"])
            node.borderWidth = n.double("borderWidth").flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            node.borderStyle = n.string("borderStyle") == "dashed" ? "dashed" : nil
            node.radius = n.string("radius").flatMap { CmsPrimitives.radii[$0] }
            (node.isGlass, node.isCard) = (n.string("surface") == "glass", n.string("surface") == "card")
            node.hover = queryWaiting ? nil : n["hover"].flatMap { $0.objectValue == nil ? nil : $0 }
            if let op = CmsPrimitives.unitOpacity(n["opacity"]) {
                node.opacity = op
            } else if let expr = n.string("opacityExpr"),
                      case .number(let v)? = CmsPrimitives.evaluate(expr, row: row), v.isFinite {
                node.opacity = Swift.max(0, Swift.min(1, v))
            }
            node.place = CmsPrimitives.oneOf(n["place"], CmsPrimitives.places)
            node.hold = queryWaiting ? nil : n["hold"]
            node.choice = queryWaiting ? nil : n["choice"]
            // A press to hold, or a choice to open, is the whole of what its node does when touched.
            let taps = !queryWaiting && node.hold == nil && node.choice == nil
            node.tap = taps && n["tap"]?.objectValue != nil ? n["tap"] : nil
            node.longPress = taps && n["longPress"]?.objectValue != nil ? n["longPress"] : nil
            func isTruthyCell(_ v: CmsJSON?) -> Bool {
                guard let v else { return false }
                switch v {
                case .bool(let b): return b
                case .number(let num): return num.isFinite && num != 0
                default:
                    let s = CmsPrimitives.text(v).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !s.isEmpty && s != "0" && s != "false" && s != "no"
                }
            }

            func resolveMenuItems(_ rawMenu: CmsJSON?, allowDynamic: Bool, isBehind: Bool = false) -> [CmsPrimitive.MenuItem]? {
                guard let rawMenu else { return nil }
                if let list = rawMenu.arrayValue {
                    var items: [CmsPrimitive.MenuItem] = []
                    for (idx, entry) in list.enumerated() {
                        guard let mo = entry.objectValue else { continue }
                        let behind = isBehind ? nil : resolveMenuItems(mo["menu"], allowDynamic: true, isBehind: true)
                        guard behind != nil || mo["action"]?.objectValue != nil else { continue }
                        if let cond = mo["when"], !CmsPrimitives.holds(cond, row: row, rows: rows) { continue }
                        if let col = mo.string("whenColumn"), !col.isEmpty {
                            let cell = CmsPrimitives.text(CmsPrimitives.rowValue(row, col))
                            if let expected = mo.string("whenEquals") {
                                if cell != expected { continue }
                            } else {
                                let truthy = !cell.isEmpty && cell != "0" && cell.lowercased() != "false"
                                if mo.bool("whenFalsy") == true ? truthy : !truthy { continue }
                            }
                        }
                        guard let rawLabel = mo.string("label"), !rawLabel.isEmpty,
                              let label = rawLabel.contains("{") ? CmsPrimitives.fill(rawLabel, valueOf: val) : rawLabel else { continue }
                        let checked: Bool = {
                            if let checkedRaw = mo["checked"] {
                                if case .bool(let b) = checkedRaw { return b }
                                if checkedRaw.objectValue != nil { return CmsPrimitives.holds(checkedRaw, row: row, rows: rows) }
                            }
                            return false
                        }()
                        items.append(CmsPrimitive.MenuItem(
                            id: mo.string("id").flatMap { $0.isEmpty ? nil : $0 } ?? "menu-\(idx)-\(label)",
                            label: label,
                            icon: mo.string("icon")?.nilIfEmpty,
                            sf: mo.string("sf")?.nilIfEmpty,
                            material: mo.string("material")?.nilIfEmpty,
                            checked: checked,
                            destructive: mo.bool("destructive") == true,
                            dividerBefore: mo.bool("dividerBefore") == true,
                            action: behind == nil ? mo["action"] : nil,
                            items: behind,
                            row: nil
                        ))
                    }
                    return items.isEmpty ? nil : items
                }
                if allowDynamic, let mo = rawMenu.objectValue, let act = mo["action"], act.objectValue != nil {
                    var list: [[String: CmsJSON]] = []
                    if let col = mo.string("fromColumn"), !col.isEmpty {
                        list = CmsPrimitives.rowValue(row, col)?.arrayValue?.compactMap(\.objectValue) ?? []
                    } else if let slug = mo.string("rows"), !slug.isEmpty, case .ready(let loaded) = rows(slug) {
                        list = loaded
                    }
                    if let filter = mo["filter"] {
                        list = list.filter { CmsPrimitives.holds(filter, row: $0, rows: rows) }
                    }
                    let maxCount = Swift.min(100, Swift.max(1, Int(mo.double("max") ?? Double(CmsPrimitives.repeatMax))))
                    let labelCol = mo.string("labelColumn")?.nilIfEmpty ?? "label"
                    let keyCol = mo.string("key")?.nilIfEmpty ?? "id"
                    let iconCol = mo.string("iconColumn")?.nilIfEmpty
                    let sfCol = mo.string("sfColumn")?.nilIfEmpty
                    let matCol = mo.string("materialColumn")?.nilIfEmpty
                    let checkedCol = mo.string("checkedColumn")?.nilIfEmpty
                    let destCol = mo.string("destructiveColumn")?.nilIfEmpty
                    let colorCol = mo.string("colorColumn")?.nilIfEmpty
                    let divCol = mo.string("dividerBeforeColumn")?.nilIfEmpty
                    let itemsCol = mo.string("itemsColumn")?.nilIfEmpty, offCol = mo.string("disabledColumn")?.nilIfEmpty
                    func options(_ list: [[String: CmsJSON]], isBehindOne: Bool) -> [CmsPrimitive.MenuItem] { list.prefix(maxCount).enumerated().compactMap { idx, opt in
                        let label = CmsPrimitives.text(CmsPrimitives.rowValue(opt, labelCol))
                        guard !label.isEmpty else { return nil }
                        let optId = CmsPrimitives.text(CmsPrimitives.rowValue(opt, keyCol))
                        let inside = isBehind || isBehindOne ? nil : itemsCol.flatMap { CmsPrimitives.rowValue(opt, $0)?.arrayValue?.compactMap(\.objectValue) }
                        let behind = inside.map { options($0, isBehindOne: true) } ?? []
                        return CmsPrimitive.MenuItem(
                            id: optId.isEmpty ? "menu-\(idx)-\(label)" : optId,
                            label: label,
                            icon: iconCol.flatMap { CmsPrimitives.text(CmsPrimitives.rowValue(opt, $0)).nilIfEmpty },
                            sf: sfCol.flatMap { CmsPrimitives.text(CmsPrimitives.rowValue(opt, $0)).nilIfEmpty },
                            material: matCol.flatMap { CmsPrimitives.text(CmsPrimitives.rowValue(opt, $0)).nilIfEmpty },
                            color: colorCol.flatMap { CmsPrimitives.text(CmsPrimitives.rowValue(opt, $0)).nilIfEmpty },
                            checked: checkedCol.map { isTruthyCell(CmsPrimitives.rowValue(opt, $0)) } ?? false,
                            destructive: destCol.map { isTruthyCell(CmsPrimitives.rowValue(opt, $0)) } ?? false,
                            dividerBefore: divCol.map { isTruthyCell(CmsPrimitives.rowValue(opt, $0)) } ?? false,
                            disabled: offCol.map { isTruthyCell(CmsPrimitives.rowValue(opt, $0)) } ?? false,
                            action: behind.isEmpty ? act : nil,
                            items: behind.isEmpty ? nil : behind,
                            row: (row ?? [:]).merging(opt) { $1 }
                        )
                    } }
                    let items = options(list, isBehindOne: false)
                    return items.isEmpty ? nil : items
                }
                return nil
            }

            node.menu = queryWaiting ? nil : resolveMenuItems(n["menu"], allowDynamic: true)
            node.contextMenu = queryWaiting ? nil : resolveMenuItems(n["contextMenu"], allowDynamic: true)
            if !queryWaiting, let rawDrag = n.string("drag"), !rawDrag.isEmpty {
                node.drag = rawDrag.contains("{") ? CmsPrimitives.fill(rawDrag, valueOf: val) : rawDrag
            }
            if !queryWaiting, let dropObj = n["drop"]?.objectValue, let dropAct = dropObj["action"], dropAct.objectValue != nil {
                if dropObj["when"] == nil || CmsPrimitives.holds(dropObj["when"], row: row, rows: rows) {
                    node.drop = dropAct
                    node.springLoads = dropObj.bool("springLoad") == true
                    node.dropsBetween = dropObj.bool("between") == true
                    if let column = dropObj.string("refuseColumn"), !column.isEmpty, let refused = CmsPrimitives.rowValue(row, column)?.arrayValue {
                        let texts = refused.map { CmsPrimitives.text($0) }.filter { !$0.isEmpty }
                        node.dropRefuses = texts.isEmpty ? nil : texts
                    }
                }
            }
            if let disabledRaw = n["disabled"] {
                if case .bool(let b) = disabledRaw {
                    node.disabled = b
                } else if disabledRaw.objectValue != nil {
                    node.disabled = CmsPrimitives.holds(disabledRaw, row: row, rows: rows)
                }
            }
            node.label = n.string("label").flatMap { CmsPrimitives.fill($0, valueOf: val) }
            node.accessibilityValue = n.string("accessibilityValue").flatMap { CmsPrimitives.fill($0, valueOf: val) }
            node.hidden = n.bool("hidden") == true
            node.mark = n.string(CmsPrimitives.markKey)
            if let rawTid = n.string("testId") {
                node.testId = rawTid.contains("{") ? CmsPrimitives.fill(rawTid, valueOf: val) : rawTid
            }
            if node.tap != nil || node.longPress != nil || node.hold != nil || node.choice != nil || node.menu != nil || node.contextMenu != nil || node.drop != nil || node.hover != nil || n["chain"] != nil {
                node.row = row
            }

            func kids() -> [CmsPrimitive] {
                var out: [CmsPrimitive] = []
                for (i, c) in (n["children"]?.arrayValue ?? []).enumerated() {
                    let id = c.objectValue?.string("id").flatMap { $0.isEmpty ? nil : $0 } ?? String(i)
                    out += resolve(c, key: "\(key).\(id)", row: row, depth: depth + 1)
                }
                return out
            }
            let gap = n.string("gap").flatMap { CmsPrimitives.space[$0] } ?? 0
            /// How far along a meter or a ring is: `expr`, `valueColumn` or `value`.
            func progress() -> Double? {
                if let expr = n.string("expr"), case .number(let v)? = CmsPrimitives.evaluate(expr, row: row), v.isFinite { return v }
                if let col = n.string("valueColumn"), !col.isEmpty {
                    let rv = CmsPrimitives.rowValue(row, col)
                    if let d = rv?.doubleValue, d.isFinite { return d }
                    if let s = rv?.stringValue, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite { return d }
                    return nil
                }
                return n.double("value").flatMap { $0.isFinite ? $0 : nil }
            }

            /// What a control says now: a column as it is, or a template filled.
            func valueNow() -> String {
                if let column = n.string("valueColumn"), !column.isEmpty { return CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) }
                guard let value = n.string("value") else { return "" }
                return value.contains("{") ? (CmsPrimitives.fill(value, valueOf: val) ?? "") : value
            }
            func placeholderNow() -> String? {
                guard let words = n.string("placeholder"), !words.isEmpty else { return nil }
                return words.contains("{") ? CmsPrimitives.fill(words, valueOf: val) : words
            }
            func numberOr(_ fixed: String, _ column: String) -> Double? {
                if let number = n.double(fixed), number.isFinite { return number }
                guard let column = n.string(column), !column.isEmpty else { return nil }
                return Double(CmsPrimitives.text(CmsPrimitives.rowValue(row, column)).trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isFinite ? $0 : nil }
            }

            func resolveBoolFlag(_ raw: CmsJSON?) -> Bool {
                guard let raw else { return false }
                if case .bool(let b) = raw { return b }
                if raw.objectValue != nil { return CmsPrimitives.holds(raw, row: row, rows: rows) }
                if case .string(let s) = raw, !s.isEmpty {
                    if s.contains("{") {
                        let filled = CmsPrimitives.fill(s, valueOf: val)
                        return isTruthyCell(filled.map { .string($0) })
                    }
                    return isTruthyCell(CmsPrimitives.rowValue(row, s))
                }
                return false
            }

            switch kind {
            case "stack":
                node.gap = gap
                node.align = CmsPrimitives.oneOf(n["align"], ["leading", "center", "trailing"]) ?? "leading"
                if let rawExpanded = n["expanded"] {
                    let isExpanded = resolveBoolFlag(rawExpanded)
                    node.expanded = isExpanded
                    node.children = isExpanded ? kids() : []
                } else {
                    node.children = kids()
                }
            case "row":
                node.gap = gap
                node.rowGap = n.string("rowGap").flatMap { CmsPrimitives.space[$0] }
                node.align = CmsPrimitives.oneOf(n["align"], ["top", "center", "bottom", "baseline"]) ?? "center"
                node.wrap = n.bool("wrap") == true
                node.stackAtLargeText = n.bool("stackAtLargeText") == true
                node.children = kids()
            case "grid":
                node.gap = gap
                node.rowGap = n.string("rowGap").flatMap { CmsPrimitives.space[$0] }
                node.fillsRowHeight = n.bool("fillsRowHeight")
                let resolvedMinWidth = positiveNumber(n["minWidth"])
                    ?? n.string("minWidthColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }
                if let w = resolvedMinWidth, w > 0 {
                    node.minWidth = w
                } else {
                    node.columns = Swift.min(6, Swift.max(1, Int(n.double("columns") ?? 2)))
                }
                node.children = kids()
            case "overlay":
                node.align = CmsPrimitives.oneOf(n["align"], CmsPrimitives.places) ?? "center"
                node.children = kids()
            case "scroll":
                node.gap = gap
                node.paging = n.bool("paging") == true
                node.children = kids()
            case "fits":
                if let child = n["child"], child.objectValue != nil {
                    // One child, drawn several ways: it reads which as a column.
                    let steps = Swift.min(8, Swift.max(2, n.double("steps").flatMap { $0.isFinite ? Int($0) : nil } ?? 2))
                    node.children = (0..<steps).flatMap { step in
                        resolve(child, key: "\(key).\(step)", row: (row ?? [:]).merging(["step": .number(Double(step))]) { $1 }, depth: depth + 1)
                    }
                } else {
                    node.children = kids()
                }
            case "spacer":
                node.min = n.double("min").flatMap { $0 >= 0 ? $0 : nil } ?? 0
            case "text":
                /// What a text, or a piece of one, says: an expression's answer, or its words with their slots filled.
                func words(_ o: [String: CmsJSON]) -> String? {
                    guard let expr = o.string("expr") else {
                        return o.string("text").flatMap { CmsPrimitives.fill($0, valueOf: valueOf(row)) }
                    }
                    switch CmsPrimitives.evaluate(expr, row: row) {
                    case .number(let v)?:
                        return o.string("format").flatMap { f in format.map { $0(.number(v), f) } } ?? CmsSlots.numberString(v)
                    case .text(let t)? where !t.isEmpty:
                        return o.string("format").flatMap { f in format.map { $0(.text(t), f) } } ?? t
                    default:
                        return queryWaiting ? CmsPrimitives.waitingMark : nil
                    }
                }
                if let given = n["children"]?.arrayValue, !given.isEmpty {
                    node.pieces = given.compactMap { each in
                        guard let o = each.objectValue, o.string("kind") == "text",
                              CmsPrimitives.holds(o["when"], row: row, rows: rows, queryWaiting: queryWaiting),
                              let said = words(o) else { return nil }
                        return CmsPrimitive.TextPiece(text: said, weight: CmsPrimitives.oneOf(o["weight"], CmsPrimitives.weights),
                                                      color: CmsPrimitives.colorSpec(o["color"], valueOf: val), italic: o.bool("italic") == true,
                                                      underline: resolveBoolFlag(o["underline"]), strikethrough: resolveBoolFlag(o["strikethrough"]))
                    }
                }
                guard let text = node.pieces.map({ $0.map(\.text).joined().nilIfEmpty }) ?? words(n) else { count -= 1; return [] }
                node.text = text
                node.waiting = text.contains(CmsPrimitives.waitingMark)
                node.style = n.string("style").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "body"
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.ownLettering = n.string("lettering") == "own"
                node.letteredAs = n.string("lettering").flatMap { CmsColourName($0).flatMap { $0.isRole || $0.variant != nil ? nil : "color." + $0.name } }
                node.lines = n.double("lines").flatMap { $0 >= 1 ? Int($0) : nil }
                node.reserveLines = n.bool("reserveLines") == true
                node.minScale = n.double("minScale").flatMap { $0 >= 0.5 && $0 < 1 ? $0 : nil }
                node.trim = n.bool("trim") == true
                node.gap = n.string("gap").flatMap { CmsPrimitives.space[$0] }.flatMap { $0 > 0 ? $0 : nil }
                node.align = CmsPrimitives.oneOf(n["align"], ["leading", "center", "trailing"]) ?? "leading"
                node.fontFamily = n.string("fontFamily") == "code" ? "code" : nil
                node.monospacedDigits = n.bool("monospacedDigits") == true
                node.italic = n.bool("italic") == true
                node.underline = n["underline"].map(resolveBoolFlag) ?? false
                node.strikethrough = n["strikethrough"].map(resolveBoolFlag) ?? false
                node.redacted = n["redacted"].map(resolveBoolFlag) ?? false
                node.selectable = n.bool("selectable") == true
            case "timer":
                func column(_ name: String) -> CmsJSON? { n.string(name).flatMap { $0.isEmpty ? nil : .string($0) } }
                let down = n.string("direction") == "down"
                let counted = down ? column("endColumn") ?? column("startColumn") : column("startColumn")
                guard counted != nil, let row else { count -= 1; return [] }
                var props: [String: CmsJSON] = ["direction": .string(down ? "down" : "up"),
                                                "format": .string(n.string("format") ?? "hms")]
                props["pausedTime"] = n["pausedTime"]
                for (key, name) in [("start", "startColumn"), ("end", "endColumn"), ("minusSeconds", "minusSecondsColumn"),
                                    ("pausedAt", "pausedAtColumn"), ("rate", "rateColumn"), ("baseAmount", "baseAmountColumn"),
                                    ("currencySymbol", "currencySymbol"), ("currencySymbolColumn", "currencySymbolColumn")] {
                    props[key] = column(name)
                }
                for (key, name) in [("label", "labelText"), ("pausedLabel", "pausedLabel"), ("completeLabel", "completeLabel")] {
                    if let t = n.string(name).flatMap({ CmsPrimitives.fill($0, valueOf: val) }) { props[key] = .string(t) }
                }
                node.timer = CmsElapsedTimer(props)
                node.row = row
                node.style = n.string("style").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "headline"
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.align = CmsPrimitives.oneOf(n["align"], ["leading", "center", "trailing"]) ?? "leading"
                node.lines = 1
                node.minScale = n.double("minScale").flatMap { $0 >= 0.5 && $0 < 1 ? $0 : nil }
                node.monospacedDigits = true
            case "time":
                // A widget's own: `until` or `since`, ticked by the system.
                let up = n.string("until") == nil
                guard let raw = (n.string("until") ?? n.string("since")).flatMap({ CmsPrimitives.fill($0, valueOf: val) }),
                      let moment = CmsFormatValue.toDate(raw, naiveUTC: true) else { count -= 1; return [] }
                node.moment = moment
                node.countsUp = up
                node.style = n.string("style").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "body"
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.lines = 1
                node.minScale = n.double("minScale").flatMap { $0 >= 0.5 && $0 < 1 ? $0 : nil }
                node.align = CmsPrimitives.oneOf(n["align"], ["leading", "center", "trailing"]) ?? "leading"
            case "bars":
                // `rows` or `fromColumn` (a list in the row), as a repeat has. Each has a `value`
                // column; `label` and `color` are filled from it.
                let list: [[String: CmsJSON]]
                if let column = n.string("fromColumn"), !column.isEmpty {
                    list = CmsPrimitives.rowValue(row, column)?.arrayValue?.compactMap(\.objectValue) ?? []
                } else if let slug = n.string("rows"), case .ready(let all) = rows(slug) {
                    list = all
                } else {
                    list = []
                }
                if list.isEmpty { count -= 1; return [] }
                let values = list.map { row -> Double in
                    let cell = CmsPrimitives.rowValue(row, n.string("value") ?? "value")
                    let value = cell?.doubleValue ?? cell?.stringValue.flatMap(Double.init) ?? 0
                    return value.isFinite ? Swift.max(0, value) : 0
                }
                let top = positiveNumber(n["max"]) ?? values.max() ?? 0
                node.bars = zip(list, values).map { row, value in
                    .init(share: top > 0 ? Swift.min(1, value / top) : 0,
                          label: n.string("label").flatMap { CmsPrimitives.fill($0, valueOf: valueOf(row)) } ?? "",
                          color: CmsPrimitives.colorSpec(n["color"], valueOf: valueOf(row)))
                }
                node.barWidth = positiveNumber(n["barWidth"])
                node.style = n.string("style").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "caption2"
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.titleColor = CmsPrimitives.colorSpec(n["labelColor"], valueOf: val)
            case "image":
                var src: String?
                var imageWaiting = false
                if let s = n.string("src"), !s.isEmpty {
                    // A column holding a form's picture: the picture itself, or which of the site's files it is.
                    let alone = s.hasPrefix("{") && s.hasSuffix("}") ? String(s.dropFirst().dropLast()) : s
                    let held = CmsPrimitives.rowValue(row, alone)
                    if CmsPictureAddress.isAnswer(held) {
                        src = CmsPictureAddress.address(held).nilIfEmpty
                    } else if s.contains("{") {
                        let filled = CmsPrimitives.fill(s, valueOf: val)
                        if filled?.contains(CmsPrimitives.waitingMark) == true { imageWaiting = true }
                        else { src = filled }
                    } else if s.hasPrefix("https://") || s.hasPrefix("http://") || s.hasPrefix("cms-local-image://") || CmsPrimitives.isSafeRasterDataImageURI(s) {
                        src = s
                    } else if isSlotPending(s, row: row) {
                        imageWaiting = true
                    } else {
                        src = CmsPrimitives.text(CmsPrimitives.rowValue(row, s)).nilIfEmpty
                    }
                }
                var asset: String?
                if let a = n.string("asset"), !a.isEmpty {
                    let filled = a.contains("{") ? CmsPrimitives.fill(a, valueOf: val) : a
                    if filled?.contains(CmsPrimitives.waitingMark) == true { imageWaiting = true }
                    else { asset = filled }
                }
                let chain = n["chain"]?.arrayValue.flatMap { $0.isEmpty ? nil : $0 }
                if chain != nil && src == nil && asset == nil && queryWaiting { imageWaiting = true }
                if src == nil && chain == nil && asset == nil && !imageWaiting { count -= 1; return [] }
                node.src = src
                node.asset = asset
                node.chain = imageWaiting ? nil : chain
                node.waiting = imageWaiting
                node.fit = n.string("fit") == "fit" ? "fit" : "fill"
                node.loadedBackground = CmsPrimitives.colorSpec(n["loadedBackground"], valueOf: val)
                node.transparentPlaceholder = n.string("placeholder") == "transparent"
                node.align = CmsPrimitives.oneOf(n["align"], ["top", "center", "bottom"])
                if let explicitAspect = n.double("aspect"), explicitAspect > 0 {
                    node.aspect = explicitAspect
                }
                node.shape = n.string("shape") == "circle" ? "circle" : "rect"
                node.template = n.bool("template") == true
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val)
            case "icon":
                var iconWaiting = false
                func resolveSym(_ raw: String?) -> String? {
                    guard let s = raw, !s.isEmpty else { return nil }
                    guard s.contains("{") else { return s }
                    let filled = CmsPrimitives.fill(s, valueOf: val)
                    if filled?.contains(CmsPrimitives.waitingMark) == true { iconWaiting = true; return nil }
                    return filled
                }
                let name = resolveSym(n.string("name")), sf = resolveSym(n.string("sf")), material = resolveSym(n.string("material"))
                if (name ?? "").isEmpty && (sf ?? "").isEmpty && (material ?? "").isEmpty && !iconWaiting { count -= 1; return [] }
                node.name = name
                node.sf = sf
                node.material = material
                node.waiting = iconWaiting && (name ?? "").isEmpty && (sf ?? "").isEmpty && (material ?? "").isEmpty
                node.size = n.double("size").flatMap { $0 > 0 ? $0 : nil } ?? 20
                // Its drawing whole in a square of that size, and not as a letter that large, whose width is its own.
                node.fit = CmsPrimitives.oneOf(n["fit"], ["fit"])
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                if let rawRotate = n["rotate"] {
                    if let d = rawRotate.doubleValue, d.isFinite {
                        node.rotate = d
                    } else if let s = rawRotate.stringValue, !s.isEmpty {
                        let filled = s.contains("{")
                            ? CmsPrimitives.fill(s, valueOf: val)
                            : CmsPrimitives.text(CmsPrimitives.rowValue(row, s)).nilIfEmpty
                        if let filled, let d = Double(filled.trimmingCharacters(in: .whitespaces)), d.isFinite {
                            node.rotate = d
                        }
                    } else if let ro = rawRotate.objectValue, let deg = ro.double("degrees"), deg.isFinite {
                        let otherwise = ro.double("otherwise").flatMap { $0.isFinite ? $0 : nil } ?? 0
                        let matched = ro["when"].map { CmsPrimitives.holds($0, row: row, rows: rows) } ?? false
                        node.rotate = matched ? deg : otherwise
                    }
                }
                if let rawEffect = n.string("effect"), !rawEffect.isEmpty {
                    let filled = rawEffect.contains("{") ? CmsPrimitives.fill(rawEffect, valueOf: val) : rawEffect
                    if let filled, !filled.contains(CmsPrimitives.waitingMark) {
                        let clean = filled.trimmingCharacters(in: .whitespacesAndNewlines)
                        if ["pulse", "breathe", "rotate", "variableColor"].contains(clean) {
                            node.effect = clean
                        }
                    }
                }
            case "shape":
                node.shape = CmsPrimitives.oneOf(n["shape"], ["rect", "capsule", "circle"]) ?? "rect"
                node.fill = CmsPrimitives.colorSpec(n["fill"], valueOf: val) ?? .role(.surfaceMuted)
            case "badge":
                guard let text = n.string("text").flatMap({ CmsPrimitives.fill($0, valueOf: val) }) else { count -= 1; return [] }
                let look: String
                switch n.string("look") {
                case "filled": look = "filled"
                case "neutral": look = "neutral"
                default: look = "tinted"
                }
                func resolveBadgeSym(_ raw: String?) -> String? {
                    guard let s = raw, !s.isEmpty else { return nil }
                    guard s.contains("{") else { return s }
                    let filled = CmsPrimitives.fill(s, valueOf: val)
                    return filled?.contains(CmsPrimitives.waitingMark) == true ? nil : filled
                }
                node.text = text
                node.waiting = text.contains(CmsPrimitives.waitingMark)
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? (look == "neutral" ? .role(.mutedText) : .role(.primary))
                node.look = look
                node.icon = resolveBadgeSym(n.string("icon"))
                node.sf = resolveBadgeSym(n.string("sf"))
                node.material = resolveBadgeSym(n.string("material"))
                node.fontFamily = n.string("fontFamily") == "code" ? "code" : nil
            case "divider":
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.divider)
                node.insetLeading = n.double("insetLeading").flatMap { $0 > 0 ? $0 : nil }
            case "sparkline":
                let raw = n.string("values").flatMap { CmsPrimitives.rowValue(row, $0) }
                let pts = CmsPrimitives.parseSparklinePoints(raw)
                if pts.isEmpty { count -= 1; return [] }
                node.height = CmsPrimitives.size(n["height"], .points(36))
                node.points = pts
                node.domainMin = n.double("min").flatMap { $0.isFinite ? $0 : nil }
                node.domainMax = n.double("max").flatMap { $0.isFinite ? $0 : nil }
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.primary)
                node.showDot = n.bool("showDot") ?? true
            case "meter":
                guard let num = progress() else { count -= 1; return [] }
                let maxVal = n.double("max").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 100
                node.height = CmsPrimitives.size(n["height"], .points(6))
                node.meterFraction = Swift.max(0, Swift.min(1, num / maxVal))
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.primary)
                node.trackColor = CmsPrimitives.colorSpec(n["trackColor"], valueOf: val) ?? .role(.surfaceMuted)
            case "ring":
                guard let num = progress() else { count -= 1; return [] }
                let most = n.string("maxColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }
                    ?? n.double("max").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 100
                func number(_ key: String) -> Double? { n.double(key).flatMap { $0.isFinite ? $0 : nil } }
                let side = number("size").flatMap { $0 >= 24 ? Swift.min(480, $0) : nil } ?? 120
                node.size = side
                node.width = CmsPrimitives.size(n["width"], .points(side))
                node.height = CmsPrimitives.size(n["height"], .points(side))
                node.ring = .init(thickness: number("thickness").flatMap { $0 >= 2 ? Swift.min(side / 2, $0) : nil } ?? 10,
                                  startAngle: number("startAngle") ?? -90,
                                  sweepAngle: number("sweepAngle").map { Swift.max(30, Swift.min(360, $0)) } ?? 360,
                                  roundEnds: n.string("lineCap") != "butt")
                node.meterFraction = Swift.max(0, Swift.min(1, num / most))
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.primary)
                node.trackColor = CmsPrimitives.colorSpec(n["trackColor"], valueOf: val) ?? .role(.surfaceMuted)
                if n["children"]?.arrayValue?.isEmpty == false { node.children = kids() }
            case "qrCode":
                let value: String
                if let column = n.string("column"), !column.isEmpty {
                    value = CmsPrimitives.text(CmsPrimitives.rowValue(row, column))
                } else {
                    let raw = n.string("value") ?? ""
                    value = raw.contains("{") ? CmsPrimitives.fill(raw, valueOf: val) ?? "" : raw
                }
                if value.isEmpty { count -= 1; return [] }
                let side = Swift.max(48, Swift.min(512, (n.double("size").flatMap { $0.isFinite ? $0 : nil } ?? 160).rounded()))
                node.size = side
                node.width = CmsPrimitives.size(n["width"], .points(side))
                node.height = CmsPrimitives.size(n["height"], .points(side))
                node.qrCode = .init(value: value,
                                    level: n.string("level").flatMap { ["L", "M", "Q", "H"].contains($0) ? $0 : nil } ?? "M",
                                    quietZone: Int(Swift.max(0, Swift.min(8, n.double("quietZone").flatMap { $0.isFinite ? $0 : nil } ?? 2))))
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                node.bgColor = CmsPrimitives.colorSpec(n["bgColor"], valueOf: val) ?? .role(.paper)
            case "spinner":
                node.spinnerSize = n.string("size") == "regular" ? "regular" : "small"
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val)
            case "toggle":
                let isChecked: Bool = {
                    guard let rawChecked = n["checked"] else { return false }
                    if case .bool(let b) = rawChecked { return b }
                    if rawChecked.objectValue != nil { return CmsPrimitives.holds(rawChecked, row: row, rows: rows) }
                    if case .string(let s) = rawChecked, !s.isEmpty {
                        if s.contains("{") {
                            let filled = CmsPrimitives.fill(s, valueOf: val)
                            return isTruthyCell(filled.map { .string($0) })
                        }
                        return isTruthyCell(CmsPrimitives.rowValue(row, s))
                    }
                    return false
                }()
                node.checked = isChecked
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val)
                if node.tap != nil {
                    var merged = row ?? [:]
                    merged["nextChecked"] = .string(isChecked ? "false" : "true")
                    node.row = merged
                }
            case "hostSlot":
                let rawKey = n.string("slotKey") ?? ""
                let slotKey = rawKey.contains("{") ? (CmsPrimitives.fill(rawKey, valueOf: val) ?? "") : rawKey
                guard !slotKey.isEmpty else { count -= 1; return [] }
                node.slotKey = slotKey
                if let rawParams = n["params"]?.objectValue {
                    var filled: [String: CmsJSON] = [:]
                    for (pk, pv) in rawParams {
                        switch pv {
                        case .string(let s):
                            if s.contains("{") {
                                if let res = CmsPrimitives.fill(s, valueOf: val), !res.isEmpty {
                                    filled[pk] = .string(res)
                                }
                            } else if !s.isEmpty {
                                filled[pk] = .string(s)
                            }
                        case .number(let num):
                            filled[pk] = .string(CmsSlots.numberString(num))
                        case .bool(let b):
                            filled[pk] = .string(b ? "true" : "false")
                        default:
                            break
                        }
                    }
                    if !filled.isEmpty { node.slotParams = filled }
                }
                if let fb = n["fallback"] {
                    let resolvedFb = resolve(fb, key: "\(key)~fb", row: row, depth: depth + 1)
                    if !resolvedFb.isEmpty { node.fallbackNodes = resolvedFb }
                    // Where a box to type in stands in for what the app puts here, that can be typed in too.
                    node.holdsTyping = resolvedFb.contains(where: \.holdsTyping)
                }
            case "markdown":
                var text: String?
                if let col = n.string("column"), !col.isEmpty {
                    text = CmsPrimitives.text(CmsPrimitives.rowValue(row, col)).nilIfEmpty
                } else if let template = n.string("text") {
                    text = CmsPrimitives.fill(template, valueOf: val)
                }
                guard let text, !text.isEmpty else { count -= 1; return [] }
                node.text = text
                node.collapsedHeight = n.double("collapsedHeight").flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                node.copyable = n.bool("copyable") == true
                node.rawToggle = n.bool("rawToggle") == true
            case "code":
                var text: String?
                if let col = n.string("column"), !col.isEmpty {
                    text = CmsPrimitives.text(CmsPrimitives.rowValue(row, col)).nilIfEmpty
                } else if let literal = n.string("text"), !literal.isEmpty {
                    text = literal
                }
                guard let text else { count -= 1; return [] }
                node.text = text
                if let t = n.string("title"), !t.isEmpty {
                    node.title = t.contains("{") ? CmsPrimitives.fill(t, valueOf: val) : t
                }
                if let lang = n.string("language"), !lang.isEmpty {
                    node.language = lang.contains("{") ? CmsPrimitives.fill(lang, valueOf: val) : lang
                }
                if let pathCol = n.string("filePathColumn"), !pathCol.isEmpty {
                    node.filePath = CmsPrimitives.text(CmsPrimitives.rowValue(row, pathCol)).nilIfEmpty
                }
                node.numbered = n["numbered"].map(resolveBoolFlag) ?? false
                let fl = positiveNumber(n["firstLine"])
                    ?? n.string("firstLineColumn").flatMap { $0.isEmpty ? nil : positiveNumber(CmsPrimitives.rowValue(row, $0)) }
                node.firstLine = fl.map { Int($0) }
                node.readLineNumbers = n["readLineNumbers"].map(resolveBoolFlag) ?? false
                node.compact = n["compact"].map(resolveBoolFlag) ?? false
                node.preservesSource = n["preservesSource"].map(resolveBoolFlag) ?? false
                func parseIntArray(_ col: String?) -> [Int]? {
                    guard let col, !col.isEmpty, let arr = CmsPrimitives.rowValue(row, col)?.arrayValue else { return nil }
                    let nums = arr.compactMap { $0.doubleValue }.filter(\.isFinite).map { Int($0) }
                    return nums.isEmpty ? nil : nums
                }
                node.commandBreakLines = parseIntArray(n.string("commandBreakLinesColumn"))
                node.commandPipeLines = parseIntArray(n.string("commandPipeLinesColumn"))
            case "diff":
                let patch = n.string("patchColumn").flatMap { $0.isEmpty ? nil : CmsPrimitives.text(CmsPrimitives.rowValue(row, $0)).nilIfEmpty }
                let oldText = n.string("oldColumn").flatMap { $0.isEmpty ? nil : CmsPrimitives.text(CmsPrimitives.rowValue(row, $0)) }
                let newText = n.string("newColumn").flatMap { $0.isEmpty ? nil : CmsPrimitives.text(CmsPrimitives.rowValue(row, $0)) }
                let hasCompare = !(oldText ?? "").isEmpty || !(newText ?? "").isEmpty
                guard patch != nil || hasCompare else { count -= 1; return [] }
                node.patch = patch
                if hasCompare {
                    node.oldText = oldText ?? ""
                    node.newText = newText ?? ""
                }
                if let pathCol = n.string("pathColumn"), !pathCol.isEmpty {
                    node.filePath = CmsPrimitives.text(CmsPrimitives.rowValue(row, pathCol)).nilIfEmpty
                }
                node.includesPrefix = n["includesPrefix"].map(resolveBoolFlag) ?? false
            case "searchField":
                node.placeholder = placeholderNow()
                node.text = valueNow()
                if let onChange = n["onChange"], onChange.objectValue != nil {
                    node.onChange = onChange
                    node.row = row
                }
                node.holdsTyping = true
            case "textField":
                node.placeholder = placeholderNow()
                node.placeholderColor = CmsPrimitives.colorSpec(n["placeholderColor"], valueOf: val)
                node.text = valueNow()
                node.onChange = n["onChange"].flatMap { $0.objectValue == nil ? nil : $0 }
                node.onFocus = n["onFocus"].flatMap { $0.objectValue == nil ? nil : $0 }
                node.commitsAtEnd = n.string("commit") == "end"
                node.isFocused = n.string("focusColumn").map { !$0.isEmpty && isTruthyCell(CmsPrimitives.rowValue(row, $0)) } ?? false
                node.input = CmsPrimitives.oneOf(n["input"], CmsPrimitives.inputs)
                node.lines = n.double("lines").flatMap { $0.isFinite && $0 >= 2 ? Int(Swift.min(20, $0)) : nil }
                node.style = n.string("style").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "body"
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(.text)
                node.weight = CmsPrimitives.oneOf(n["weight"], CmsPrimitives.weights)
                node.align = CmsPrimitives.oneOf(n["align"], ["leading", "center", "trailing"]) ?? "leading"
                node.fontFamily = n.string("fontFamily") == "code" ? "code" : nil
                node.row = row
                node.holdsTyping = true
            case "stepper":
                node.number = Double(valueNow().trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isFinite ? $0 : nil }
                node.low = numberOr("min", "minColumn")
                node.high = numberOr("max", "maxColumn")
                node.step = numberOr("step", "stepColumn").flatMap { $0 > 0 ? $0 : nil } ?? 1
                node.onChange = n["onChange"].flatMap { $0.objectValue == nil ? nil : $0 }
                node.row = row
            case "colorWell":
                node.text = valueNow().nilIfEmpty
                node.alpha = n.bool("alpha") == true
                node.onChange = n["onChange"].flatMap { $0.objectValue == nil ? nil : $0 }
                node.row = row
            case "disclosure":
                let rawTitle = n.string("title") ?? ""
                let resolvedTitle = rawTitle.contains("{") ? (CmsPrimitives.fill(rawTitle, valueOf: val) ?? "") : rawTitle
                guard !resolvedTitle.isEmpty else { count -= 1; return [] }
                node.title = resolvedTitle
                if let rawOpen = n.string("openTitle"), !rawOpen.isEmpty {
                    node.openTitle = rawOpen.contains("{") ? (CmsPrimitives.fill(rawOpen, valueOf: val) ?? resolvedTitle) : rawOpen
                }
                node.defaultOpen = n.bool("defaultOpen") == true
                node.titleStyle = n.string("titleStyle").flatMap { CmsPrimitives.textStyles[$0] != nil ? $0 : nil } ?? "subheadline"
                node.titleWeight = CmsPrimitives.oneOf(n["titleWeight"], CmsPrimitives.weights)
                node.titleColor = CmsPrimitives.colorSpec(n["titleColor"], valueOf: val) ?? .role(.text)
                node.iconColor = CmsPrimitives.colorSpec(n["iconColor"], valueOf: val) ?? .role(.accent)
                node.gap = n.string("gap").flatMap { CmsPrimitives.space[$0] } ?? CmsPrimitives.space["sm"]
                node.children = kids()
            case "segmented":
                let fromRow = n.string("optionsColumn").flatMap { $0.isEmpty ? nil : CmsPrimitives.rowValue(row, $0)?.arrayValue }
                let onChange = n["onChange"].flatMap { $0.objectValue == nil ? nil : $0 }, labels = n.string("labels")
                let rawVal = n.string("value") ?? "", chosen = rawVal.contains("{") ? (CmsPrimitives.fill(rawVal, valueOf: val) ?? "") : rawVal
                var opts: [CmsPrimitive.SegmentedOption] = []
                for item in (fromRow ?? n["options"]?.arrayValue ?? []).prefix(5) {
                    guard let obj = item.objectValue else { continue }
                    let v = fromRow == nil ? obj.string("value") ?? "" : CmsPrimitives.text(obj["value"])
                    let rawLbl = fromRow == nil ? obj.string("label") ?? "" : CmsPrimitives.text(obj["label"])
                    let lbl = fromRow == nil && rawLbl.contains("{") ? (CmsPrimitives.fill(rawLbl, valueOf: val) ?? "") : rawLbl
                    // In the row's own words, "none of them" may be one to choose.
                    guard !lbl.isEmpty, !v.isEmpty || fromRow != nil else { continue }
                    let own = fromRow == nil && obj["action"]?.objectValue != nil ? obj["action"] : nil
                    let act = queryWaiting ? nil : own ?? onChange
                    opts.append(CmsPrimitive.SegmentedOption(
                        value: v, label: lbl, sf: obj.string("sf")?.nilIfEmpty, material: obj.string("material")?.nilIfEmpty, hasLabel: labels == "all" || (labels == "chosen" && v == chosen), action: act,
                        disabled: obj["disabled"].map(resolveBoolFlag) ?? false,
                        row: act != nil && own == nil ? (row ?? [:]).merging(["value": .string(v)]) { $1 } : nil
                    ))
                }
                guard opts.count >= 2 else { count -= 1; return [] }
                node.segmentedValue = chosen
                node.segmentedOptions = opts
                let look = CmsPrimitives.oneOf(n["look"], ["track", "glass"]), track = look != nil
                node.look = look
                node.color = CmsPrimitives.colorSpec(n["color"], valueOf: val) ?? .role(track ? .text : .accent)
                node.inactiveColor = CmsPrimitives.colorSpec(n["inactiveColor"], valueOf: val) ?? .role(track ? .mutedText : .text)
                node.row = row
            default:
                return []
            }
            if node.children?.contains(where: \.holdsTyping) == true { node.holdsTyping = true }
            return [node]
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - The shared cases' shape

extension CmsPrimitive {
    /// The node as the shared cases write it (each node's `row` left out).
    package var caseJSON: [String: Any] {
        func size(_ s: Size) -> Any {
            switch s {
            case .fill: return "fill"
            case .fit: return "fit"
            case .points(let n): return n
            }
        }
        func plain(_ j: CmsJSON) -> Any {
            switch j {
            case .string(let s): return s
            case .number(let n): return n
            case .bool(let b): return b
            case .null: return NSNull()
            case .array(let a): return a.map(plain)
            case .object(let o): return o.mapValues(plain)
            }
        }
        var o: [String: Any] = ["kind": kind, "key": key, "width": size(width), "height": size(height)]
        if let v = minHeight { o["minHeight"] = v }
        if let p = padding { o["padding"] = ["top": p.top, "trailing": p.trailing, "bottom": p.bottom, "leading": p.leading] }
        if let v = background { o["background"] = v.rawValue }
        if let v = backgroundOpacity { o["backgroundOpacity"] = v }
        if let v = border { o["border"] = v.rawValue }
        if let v = borderOpacity { o["borderOpacity"] = v }
        if let v = borderWidth { o["borderWidth"] = v }
        if let v = borderStyle { o["borderStyle"] = v }
        if let v = radius { o["radius"] = v }
        if isGlass || isCard { o["surface"] = isGlass ? "glass" : "card" }
        if let v = opacity { o["opacity"] = v }
        if let v = place { o["place"] = v }
        if let v = tap { o["tap"] = plain(v) }
        if let v = longPress { o["longPress"] = plain(v) }
        if disabled { o["disabled"] = true }
        if let v = hold { o["hold"] = plain(v) }
        if let v = choice { o["choice"] = plain(v) }
        if let v = label { o["label"] = v }
        if let v = accessibilityValue { o["accessibilityValue"] = v }
        if hidden { o["hidden"] = true }
        if let v = testId { o["testId"] = v }
        if let v = children { o["children"] = v.map(\.caseJSON) }
        if let v = gap { o["gap"] = v }
        if let v = rowGap { o["rowGap"] = v }
        if let v = fillsRowHeight { o["fillsRowHeight"] = v }
        if let v = align { o["align"] = v }
        if let v = columns { o["columns"] = v }
        if let v = minWidth { o["minWidth"] = v }
        if paging { o["paging"] = true }
        if stackAtLargeText { o["stackAtLargeText"] = true }
        if let v = expanded { o["expanded"] = v }
        if let v = min { o["min"] = v }
        if let v = text { o["text"] = v }
        if let v = pieces {
            o["pieces"] = v.map { piece in
                var said: [String: Any] = ["text": piece.text]
                if let v = piece.weight { said["weight"] = v }
                if let v = piece.color { said["color"] = v.rawValue }
                for (name, on) in [("italic", piece.italic), ("underline", piece.underline), ("strikethrough", piece.strikethrough)] where on { said[name] = true }
                return said
            }
        }
        if let v = style { o["style"] = v }
        if let v = color { o["color"] = v.rawValue }
        if let v = weight { o["weight"] = v }
        if let v = lines { o["lines"] = v }
        if reserveLines { o["reserveLines"] = true }
        if let v = minScale { o["minScale"] = v }
        if trim { o["trim"] = true }
        if let v = src { o["src"] = v }
        if let v = asset { o["asset"] = v }
        if let v = chain { o["chain"] = v.map(plain) }
        if let v = fit { o["fit"] = v }
        if let v = loadedBackground { o["loadedBackground"] = v.rawValue }
        if transparentPlaceholder { o["placeholder"] = "transparent" }
        if let v = aspect { o["aspect"] = v }
        if let v = shape { o["shape"] = v }
        if template { o["template"] = true }
        if let v = name { o["name"] = v }
        if let v = sf { o["sf"] = v }
        if let v = material { o["material"] = v }
        if let v = self.size { o["size"] = v }
        if let v = rotate { o["rotate"] = v }
        if let v = effect { o["effect"] = v }
        if let v = fill { o["fill"] = v.rawValue }
        if let v = look { o["look"] = v }
        if let v = icon { o["icon"] = v }
        if let v = fontFamily { o["fontFamily"] = v }
        if monospacedDigits { o["monospacedDigits"] = true }
        if italic { o["italic"] = true }
        if underline { o["underline"] = true }
        if strikethrough { o["strikethrough"] = true }
        if redacted { o["redacted"] = true }
        if selectable { o["selectable"] = true }
        if let v = insetLeading { o["insetLeading"] = v }
        if let pts = points {
            o["points"] = pts.map { pt -> Any in
                guard let pt else { return NSNull() }
                return ["x": pt.x, "y": pt.y]
            }
        }
        if let v = domainMin { o["domainMin"] = v }
        if let v = domainMax { o["domainMax"] = v }
        if let v = showDot { o["showDot"] = v }
        if let v = meterFraction { o["meterFraction"] = v }
        if let v = trackColor { o["trackColor"] = v.rawValue }
        if let v = ring {
            o["thickness"] = v.thickness
            o["startAngle"] = v.startAngle
            o["sweepAngle"] = v.sweepAngle
            o["lineCap"] = v.roundEnds ? "round" : "butt"
        }
        if let v = qrCode {
            o["qrValue"] = v.value
            o["qrLevel"] = v.level
            o["quietZone"] = v.quietZone
        }
        if let v = bgColor { o["bgColor"] = v.rawValue }
        if let v = spinnerSize { o["spinnerSize"] = v }
        if let v = checked { o["checked"] = v }
        if let v = collapsedHeight { o["collapsedHeight"] = v }
        if copyable { o["copyable"] = true }
        if rawToggle { o["rawToggle"] = true }
        if let v = title { o["title"] = v }
        if let v = language { o["language"] = v }
        if let v = filePath { o["filePath"] = v }
        if numbered { o["numbered"] = true }
        if let v = firstLine { o["firstLine"] = v }
        if readLineNumbers { o["readLineNumbers"] = true }
        if compact { o["compact"] = true }
        if preservesSource { o["preservesSource"] = true }
        if let v = commandBreakLines { o["commandBreakLines"] = v }
        if let v = commandPipeLines { o["commandPipeLines"] = v }
        if let v = patch { o["patch"] = v }
        if let v = oldText { o["oldText"] = v }
        if let v = newText { o["newText"] = v }
        if includesPrefix { o["includesPrefix"] = true }
        if let v = placeholder { o["placeholder"] = v }
        if let v = placeholderColor { o["placeholderColor"] = v.rawValue }
        if let v = onChange { o["onChange"] = plain(v) }
        if let v = onFocus { o["onFocus"] = plain(v) }
        if commitsAtEnd { o["commit"] = "end" }
        if isFocused { o["focused"] = true }
        if let v = input { o["input"] = v }
        if let v = number { o["number"] = v }
        if let v = low { o["low"] = v }
        if let v = high { o["high"] = v }
        if let v = step { o["step"] = v }
        if alpha { o["alpha"] = true }
        if let v = openTitle { o["openTitle"] = v }
        if defaultOpen { o["defaultOpen"] = true }
        if let v = titleStyle { o["titleStyle"] = v }
        if let v = titleWeight { o["titleWeight"] = v }
        if let v = titleColor { o["titleColor"] = v.rawValue }
        if let v = iconColor { o["iconColor"] = v.rawValue }
        if let v = segmentedValue { o["segmentedValue"] = v }
        if let v = segmentedOptions {
            o["segmentedOptions"] = v.map { option in
                var each: [String: Any] = ["value": option.value, "label": option.label]
                if let v = option.sf { each["sf"] = v }
                if let v = option.material { each["material"] = v }
                if let action = option.action { each["action"] = plain(action) }
                if option.disabled { each["disabled"] = true }
                return each
            }
        }
        if let v = inactiveColor { o["inactiveColor"] = v.rawValue }
        return o
    }
}
