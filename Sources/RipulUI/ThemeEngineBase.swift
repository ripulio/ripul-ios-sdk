#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// A style-knob value. Style kinds are OPEN — the host declares knob keys per kind at
/// registration; a style is a sparse [key: value] dictionary; the cascade merges
/// dictionaries. This replaces closed per-kind structs (which would cost an SDK release
/// per new knob). JSON shape is raw (`12`, `"glass"`, `true`) for hand-editable documents.
public enum RipulKnob: Codable, Equatable {
    /// JSON-friendly unwrap for tool responses.
    public var jsonValue: Any {
        switch self {
        case .number(let n): return n
        case .string(let s): return s
        case .bool(let b): return b
        }
    }

    case number(Double)
    case string(String)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        self = .string(try c.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .bool(let b):   try c.encode(b)
        }
    }

    public var number: Double? { if case .number(let n) = self { return n }; return nil }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var bool: Bool?     { if case .bool(let b) = self { return b }; return nil }
    public var cgFloat: CGFloat? { number.map { CGFloat($0) } }
}
#endif

#if os(iOS)
/// The engine's slice of the host's theme document. Keys are declared in `RipulThemeSpec`
/// (the host's persisted names), so a host with an existing document — e.g. `"colors"` for
/// the palette, `"fieldButtonStyles"` for a kind's named styles — keeps its format
/// byte-compatible. Unknown top-level keys in the blob are ignored (host extras).
public struct RipulThemeDocument: Equatable {
    /// Palette name -> hex ("warmPurple" -> "6F2D80").
    public var primitives: [String: String] = [:]
    /// Palette name -> the dark-appearance value, for the primitives the document writes
    /// as `{ "light": …, "dark": … }`. `primitives` holds the light value. Empty for a
    /// document of plain strings, which then reads and writes exactly as before.
    public var primitivesDark: [String: String] = [:]
    /// Semantic label -> reference (a primitive name, ANOTHER label, or a literal hex).
    public var semantic: [String: String] = [:]
    /// Component token -> reference (another component, a semantic label, a primitive, or hex).
    public var components: [String: String] = [:]
    /// Stable element id -> property -> token reference or literal colour; absent means author default.
    public var elementColors: [String: [String: String]] = [:]
    /// kind -> style name -> sparse knobs (USER styles; built-ins come from the kind).
    public var namedStyles: [String: [String: [String: RipulKnob]]] = [:]
    /// kind -> element id -> assigned style name (missing = the kind's default tier).
    public var styleAssignments: [String: [String: String]] = [:]
    /// kind -> element id -> sparse per-element overrides (beat the named style).
    public var styleOverrides: [String: [String: [String: RipulKnob]]] = [:]

    public init() {}
}
#endif

#if os(iOS)
/// A themeable scope (one element that can carry a style assignment), for editors and the
/// View Explorer providers. `id` = the element's View-Explorer identifier. `path` = the
/// AUTHOR-declared namespace that places the component logically in the theme hierarchy
/// (["Add Shift", "Earnings panel"]) — hubs nest by it, editors breadcrumb it. Theme
/// metadata like the vocabulary paths, not a derived label.
public struct RipulThemeScope: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let path: [String]
    public init(id: String, label: String, path: [String] = []) {
        self.id = id; self.label = label; self.path = path
    }
}
#endif

#if os(iOS)
/// One knob's editor descriptor: what it is and how to edit it. Registration data — a kind
/// declares its knobs once and every surface (style editor, future surfaces) renders them.
public struct RipulStyleKnob: Identifiable {
    public enum Kind {
        /// A numeric knob: slider in `range` when set; setting starts at `fallback`.
        case number(range: ClosedRange<Double>, fallback: Double, format: String = "%.0f")
        /// A string knob with a closed option set: Inherit (unset) or one of the options.
        case options([(raw: String, label: String)])
        /// A boolean knob: Inherit (unset), On, or Off.
        case bool
        /// A colour knob, stored as a `#RRGGBB` string. For structural colours a component
        /// TOKEN is the better home (it keeps the tier system); this is for the cases where
        /// a scope genuinely pins its own colour — a per-screen gradient, say.
        case color(fallback: String)
        /// A free-text knob, stored as a plain string. For COPY a scope owns — a tip's
        /// title and body, an empty-state line — where no closed option set exists.
        /// `multiline` picks the editor control (a field vs a small text view); it does
        /// not change the stored shape, which is always a single string.
        case text(fallback: String, multiline: Bool = false)
    }
    public let key: String
    public let label: String
    public let kind: Kind
    public var id: String { key }
    public init(_ key: String, _ label: String, _ kind: Kind) {
        self.key = key; self.label = label; self.kind = kind
    }
}
#endif

#if os(iOS)
/// A named sub-part of a COMPOSITE style kind, typed by another registered kind — the
/// styles-layer analogue of a component-token alias. A disclosure panel declares
/// `card: surface` and `lozenge: lozenge`; a style of the composite kind then POINTS each
/// slot at a named style in the slot's kind (the slot's value in a style/override dict is
/// a plain string knob keyed by the slot's name — no new document shape).
///
/// Each composite scope `X` implies a child scope `X.<slot name>` in the slot's kind
/// (synthesized at `configure()`), so one panel's lozenge can be re-pointed (a child
/// assignment) or forked (child overrides) without touching the library style.
public struct RipulStyleSlot: Identifiable {
    /// Knob key in the composite's style dicts AND the child-scope id suffix.
    public let name: String
    public let label: String
    /// The target kind — the slot's type. The kind graph must be a DAG.
    public let kind: String
    /// Named style in the target kind used when nothing points anywhere; nil = the target
    /// kind's default tier alone.
    public let defaultStyle: String?
    public var id: String { name }
    public init(name: String, label: String, kind: String, defaultStyle: String? = nil) {
        self.name = name; self.label = label; self.kind = kind; self.defaultStyle = defaultStyle
    }
}
#endif

#if os(iOS)
public struct RipulStyleKind {
    /// The host's persisted key names for this kind's three maps in the theme blob —
    /// legacy formats stay byte-compatible (e.g. "fieldButtonStyles" / "...Names" /
    /// "...Overrides"). nil = this kind isn't persisted (transient).
    public struct PersistedKeys {
        public let styles: String
        public let assignments: String
        public let overrides: String
        public init(styles: String, assignments: String, overrides: String) {
            self.styles = styles; self.assignments = assignments; self.overrides = overrides
        }
    }

    public let name: String
    /// Scopes fixed at registration; empty when the kind vends them dynamically.
    let staticScopes: [RipulThemeScope]
    /// A kind whose ELEMENT SET is data rather than code (tips authored in the theme, say)
    /// vends its scopes through this, so elements added after `configure()` still get an
    /// editor screen. `nil` = the fixed list above.
    let scopesProvider: (() -> [RipulThemeScope])?
    /// Child scopes synthesized at `configure()` for composite slots. Held apart from the
    /// two above so folding them in cannot freeze a dynamic kind into a snapshot.
    let synthesizedScopes: [RipulThemeScope]
    public var scopes: [RipulThemeScope] {
        (scopesProvider?() ?? staticScopes) + synthesizedScopes
    }
    /// This kind's knob schema — descriptors driving the generic style editor
    /// (`RipulStyleKindEditorView`) and any future surface. Resolution itself is open.
    public let knobs: [RipulStyleKnob]
    /// Typed sub-parts. Non-empty makes this a composite kind: `resolved(kind:element:)`
    /// nests a resolved style per slot. Slot names must not collide with knob keys.
    public let slots: [RipulStyleSlot]
    /// Built-in style LIBRARY — shipped in code, present on every theme; a user style with
    /// the same name shadows the built-in.
    public let builtIns: [String: [String: RipulKnob]]
    /// The DEFAULT TIER content — host-owned. Called per resolution with the element id;
    /// keep it fast. It may read host state (e.g. a metrics tier the engine doesn't model)
    /// — the host must have that state current BEFORE calling `RipulThemeEngine.adopt(_:)`.
    public let defaultTier: (RipulThemeDocument, _ element: String) -> [String: RipulKnob]
    public let persistedKeys: PersistedKeys?

    // MARK: presentation metadata (so generic screens need no per-kind switch)

    /// Display name for this kind's library ("Panel styles"). Generic hubs title sections
    /// with it — the same role `RipulThemeVocabulary.Entry.label` plays for tokens.
    /// Defaults to the capitalised `name`.
    public let label: String
    /// The AUTHOR-declared placement of this kind in a theme hub (["Panels"]) — hubs nest
    /// by it, exactly as they do for token paths. Empty = top level.
    public let path: [String]
    /// Label for the "no named style assigned" row in pickers ("Default (card)"). The
    /// wording is host vocabulary — what the unassigned tier actually looks like.
    public let defaultStyleLabel: String
    /// Whether a shared style LIBRARY makes sense for this kind. False for kinds that exist
    /// only to carry per-element divergence from an app-wide default (per-screen record
    /// tokens, say) — offering "named styles" there is a dead end, so screens hide it.
    public let supportsNamedStyles: Bool
    /// The element a style LIBRARY previews against when no specific element is in play
    /// (editing a named style rather than assigning one). First scope by default — for
    /// part kinds that is the first synthesized child scope, which is what a host would
    /// have hand-picked anyway.
    public var previewElement: String? { scopes.first?.id }

    public init(name: String, label: String? = nil, path: [String] = [],
                defaultStyleLabel: String = "Default",
                supportsNamedStyles: Bool = true,
                scopes: [RipulThemeScope], knobs: [RipulStyleKnob],
                slots: [RipulStyleSlot] = [],
                builtIns: [String: [String: RipulKnob]] = [:],
                defaultTier: @escaping (RipulThemeDocument, _ element: String) -> [String: RipulKnob],
                persistedKeys: PersistedKeys? = nil) {
        self.name = name
        self.label = label ?? (name.prefix(1).uppercased() + name.dropFirst())
        self.path = path
        self.defaultStyleLabel = defaultStyleLabel
        self.supportsNamedStyles = supportsNamedStyles
        self.staticScopes = scopes; self.scopesProvider = nil; self.synthesizedScopes = []
        self.knobs = knobs; self.slots = slots
        self.builtIns = builtIns; self.defaultTier = defaultTier; self.persistedKeys = persistedKeys
    }

    /// A kind whose ELEMENTS are data: `scopes` is re-read on every access, so elements the
    /// user adds after launch get an editor screen without re-registering the spec.
    public init(name: String, label: String? = nil, path: [String] = [],
                defaultStyleLabel: String = "Default",
                supportsNamedStyles: Bool = true,
                scopes: @escaping () -> [RipulThemeScope], knobs: [RipulStyleKnob],
                slots: [RipulStyleSlot] = [],
                builtIns: [String: [String: RipulKnob]] = [:],
                defaultTier: @escaping (RipulThemeDocument, _ element: String) -> [String: RipulKnob],
                persistedKeys: PersistedKeys? = nil) {
        self.name = name
        self.label = label ?? (name.prefix(1).uppercased() + name.dropFirst())
        self.path = path
        self.defaultStyleLabel = defaultStyleLabel
        self.supportsNamedStyles = supportsNamedStyles
        self.staticScopes = []; self.scopesProvider = scopes; self.synthesizedScopes = []
        self.knobs = knobs; self.slots = slots
        self.builtIns = builtIns; self.defaultTier = defaultTier; self.persistedKeys = persistedKeys
    }

    /// The cascade for one element, with the named styles supplied rather than read from
    /// the engine's live document: the kind's default tier, then the named style (`namedStyles`
    /// shadow the built-ins), then `overrides`. The engine resolves through this; a renderer
    /// whose styles come from elsewhere (a CMS site's theme) calls it directly.
    public func resolve(element: String, style: String?,
                        namedStyles: [String: [String: RipulKnob]] = [:],
                        overrides: [String: RipulKnob]? = nil,
                        document: RipulThemeDocument = RipulThemeDocument()) -> [String: RipulKnob] {
        var merged = defaultTier(document, element)
        if let style, let named = namedStyles[style] ?? builtIns[style] {
            for (key, value) in named { merged[key] = value }
        }
        if let overrides { for (key, value) in overrides { merged[key] = value } }
        return merged
    }

    /// Internal copy-with, used by `configure()` to prune cyclic slots and fold in
    /// synthesized child scopes without collapsing a dynamic kind to a fixed list.
    package init(_ base: RipulStyleKind,
         slots: [RipulStyleSlot]? = nil,
         addingSynthesized: [RipulThemeScope] = []) {
        self.name = base.name
        self.label = base.label
        self.path = base.path
        self.defaultStyleLabel = base.defaultStyleLabel
        self.supportsNamedStyles = base.supportsNamedStyles
        self.staticScopes = base.staticScopes
        self.scopesProvider = base.scopesProvider
        self.synthesizedScopes = base.synthesizedScopes + addingSynthesized
        self.knobs = base.knobs
        self.slots = slots ?? base.slots
        self.builtIns = base.builtIns
        self.defaultTier = base.defaultTier
        self.persistedKeys = base.persistedKeys
    }
}
#endif
