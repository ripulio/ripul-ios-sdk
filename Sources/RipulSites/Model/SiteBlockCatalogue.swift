import Foundation
import RipulCmsCore

/// Every kind of block a site can hold: what it is called, what can be set on it and what
/// a new one starts with.
///
/// It is the web designer's own registry, written to `Resources/cms-block-catalogue.json`
/// by `chrome-extension/src/cms/schema/nativeBlockCatalogue.ts` and held to it by that
/// file's test, so both designers offer the same blocks and settings. Nothing is listed here.
public struct SiteBlockCatalogue: Sendable {
    public let types: [BlockType]
    /// Each kind of node a layout is made of, in the order they are offered.
    let pieces: [Piece]
    private let byType: [String: BlockType]
    private let byKind: [String: Piece]

    /// `form`: what a form is shown as (`SiteForm`). It is no block, and is in no list of them.
    init(types: [BlockType], pieces: [Piece] = [], form: BlockType? = nil) {
        (self.types, self.pieces) = (types, pieces)
        byType = Dictionary((types + [form].compactMap(\.self)).map { ($0.type, $0) }, uniquingKeysWith: { first, _ in first })
        byKind = Dictionary(pieces.map { ($0.type, $0) }, uniquingKeysWith: { first, _ in first })
    }

    init(json: CmsJSON) {
        let pieces = json.objectValue?.object("pieces"), every = (pieces?["every"]?.arrayValue ?? []).compactMap(Field.init(piece:))
        self.init(types: (json.objectValue?["blocks"]?.arrayValue ?? []).compactMap { BlockType(json: $0) },
                  pieces: (pieces?["kinds"]?.arrayValue ?? []).compactMap { Piece(json: $0, every: every) }, form: json.objectValue?["form"].flatMap(BlockType.init(json:)))
    }

    func piece(_ kind: String) -> Piece? { byKind[kind] }

    public subscript(type: String) -> BlockType? { byType[type] }

    /// The bundled catalogue, read once and off the main thread.
    public static func bundled() async -> SiteBlockCatalogue { await loading.value }

    private static let loading = Task.detached(priority: .userInitiated) { () -> SiteBlockCatalogue in
        guard let url = Bundle.module.url(forResource: "cms-block-catalogue", withExtension: "json"),
              let data = try? Data(contentsOf: url), let json = try? SiteJSON.decode(data) else { return SiteBlockCatalogue(types: []) }
        return SiteBlockCatalogue(json: json)
    }

    public struct BlockType: Identifiable, Sendable {
        public let type: String
        public let label: String
        public let summary: String?
        /// What someone would ask for when this is the answer: "a booking calendar".
        public let useFor: [String]
        public let isContainer: Bool
        /// Draws nothing, always: it only feeds other blocks.
        public let isHeadless: Bool
        /// An old block kept for sites that have it, and what to use now.
        public let replacedBy: String?
        public let defaults: [String: CmsJSON]
        public let defaultChildren: CmsJSON?
        public let groups: [Group]
        public let fields: [Field]
        public var id: String { type }

        init?(json: CmsJSON) {
            guard let object = json.objectValue, let type = object.string("type") else { return nil }
            self.type = type
            label = object.string("label") ?? type
            summary = object.string("description")
            useFor = object["useFor"]?.arrayValue?.compactMap(\.stringValue) ?? []
            isContainer = object.bool("container") ?? false
            isHeadless = object.bool("headless") ?? false
            replacedBy = object.string("tier") == "legacy" ? (object.string("replacedBy") ?? "") : nil
            defaults = object.object("defaultProps") ?? [:]
            defaultChildren = object["defaultChildren"]
            groups = (object["groups"]?.arrayValue ?? []).compactMap(Group.init)
            fields = (object["fields"]?.arrayValue ?? []).compactMap(Field.init(json:)).withRowTextsAsOne
        }

        /// The settings that apply to a block set this way, group by group: ones outside any
        /// group first, as the web's inspector shows them.
        public func sections(for props: [String: CmsJSON]) -> [(group: Group?, fields: [Field])] {
            let props = defaults.merging(props) { _, own in own }
            let shown = fields.filter { $0.applies(to: props) }
            var out: [(Group?, [Field])] = []
            let loose = shown.filter { field in field.group == nil || !groups.contains { $0.id == field.group } }
            if !loose.isEmpty { out.append((nil, loose)) }
            for group in groups {
                let inside = shown.filter { $0.group == group.id }
                if !inside.isEmpty { out.append((group, inside)) }
            }
            return out
        }

        /// A new block of this kind.
        func make(taken: Set<String>) -> [String: CmsJSON] {
            var block: [String: CmsJSON] = [
                "id": .string(SiteNames.newID("block")),
                "slug": .string(SiteNames.free(SiteNames.blockSlug(type), taken: taken, separator: "_")),
                "type": .string(type),
                "props": .object(defaults),
            ]
            if isContainer {
                let children = defaultChildren ?? .object(["layout": .string("list"), "items": .array([])])
                block["children"] = SiteDocument.withFreshIDs(children)
            }
            return block
        }
    }

    /// A kind of node of a layout: what people call it, and what can be set on it.
    struct Piece: Sendable {
        let type: String
        let label: String
        let symbol: String
        /// Others can be put in it.
        let holds: Bool
        /// What one that is added starts as. Nil: it isn't offered.
        let starts: [String: CmsJSON]?
        let fields: [Field]

        init?(json: CmsJSON, every: [Field]) {
            guard let object = json.objectValue, let type = object.string("type") else { return nil }
            (self.type, label, symbol, holds, starts) = (type, object.string("label") ?? type, object.string("symbol") ?? "square", object.bool("holds") ?? false, object.object("starts"))
            // What every one of them has goes after its own, and a name of its own for the same thing instead.
            let own = (object["fields"]?.arrayValue ?? []).compactMap(Field.init(piece:)), named = Set(own.map(\.key))
            fields = own + every.filter { !named.contains($0.key) }
        }
    }

    public struct Group: Identifiable, Sendable, Equatable {
        public let id: String
        public let label: String
        public let help: String?
        public let startsClosed: Bool

        init?(json: CmsJSON) {
            guard let object = json.objectValue, let id = object.string("id") else { return nil }
            self.id = id
            label = object.string("label") ?? id
            help = object.string("help")
            startsClosed = object.bool("collapsed") ?? false
        }
    }

    /// One setting, and what kind of value it takes.
    public struct Field: Identifiable, Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case text(multiline: Bool, code: Bool, names: String?)
            case number(min: Double?, max: Double?, step: Double?)
            case toggle
            case choice([Option], sideBySide: Bool)
            case choices([Option])
            case size, colour, image, format, link, day
            /// A length in points, or one of these words.
            case points([Option])
            /// When something is so. `anyList`: of whichever list it names, and kept as text.
            case condition(anyList: Bool)
            /// When another box of the form says so (`SiteAnswer`).
            case answer
            case typography(without: Set<String>)
            case styledText(multiline: Bool, without: Set<String>)
            case query, mutation, table, grid, columnDefs, columnView, cardView, slot
            case column(queryKey: String)
            case columns(queryKey: String)
            /// A list of items that each have these settings, and what a new one starts with.
            case list([Field], new: [String: CmsJSON])
            /// Settings kept together as one value.
            case group([Field])
            /// A list of plain words.
            case words
            /// Names the person chooses, each with a value.
            case pairs
            /// A value with a shape of its own, described where the block describes it. What it is
            /// to edit depends on the value it has: `settled(for:)`.
            case value(shape: CmsJSON?)
        }

        public struct Option: Sendable, Hashable, Identifiable {
            public let value: String
            public let label: String
            public var id: String { value }
        }

        /// How a setting that only its value's shape describes is asked for (`forPeople` in the web's `jsonSchema.ts`).
        struct Asking: Sendable, Equatable {
            /// What stands while it isn't set ("Always"). One with these words is always listed.
            var unset: String?
            /// The heading it goes under.
            var section: String?
            /// Its value can do without it: until it is set or asked for, it waits under Add.
            var isExtra = false
            /// Listed when it is set and never offered: it is for whoever writes a site.
            var isOffered = true
            /// The setting beside it that it means nothing without.
            var beside: String?
            /// Alike in this, they can't be together: with one of them set, the others aren't offered.
            var either: String?
            /// What one of its things is called, where its own name doesn't say.
            var itemName: String?
            /// On is all it can say. Off, it isn't there.
            var isMark = false
            /// Its words may have values among them. Nil: they are shown as they are written, whatever is in them.
            var values: Values?
            /// For whoever builds the site, and kept apart from what people change.
            var isAdvanced = false
            /// Not listed even when it is set, until somebody asks for all there is.
            var isQuiet = false
            /// Its parts are settings of their own, each under the heading its form has for it.
            var isApart = false
            /// Without it the thing it is a part of is nothing, and goes with it.
            var isVital = false
            /// A list with nothing to add to it or take from it: what is in it is there for what it is saved as.
            var isFixed = false
        }

        /// What a text's words may have among them, filled in from the row it is drawn for.
        enum Values: Hashable, Sendable {
            /// A list's own, as they come: `{pay}`.
            case plain
            /// Those written any way (`{pay|£#,##0.00}`), and what is always there (`{today}`).
            case all
            /// Only the few its block gives it: `{count}`, how many are chosen.
            case given([Given])

            /// `"count": ["How many", 3]`: what a person calls it, and what one is like, to show how the text reads.
            struct Given: Hashable, Sendable {
                let name: String, label: String, like: CmsJSON
                func hash(into hasher: inout Hasher) { hasher.combine(name) }
            }

            init?(_ json: CmsJSON?) {
                switch json {
                case .string("plain"): self = .plain
                case .string("all"): self = .all
                case .object(let given):
                    self = .given(given.compactMap { name, about in about.arrayValue.flatMap { about in about.first?.stringValue.map { Given(name: name, label: $0, like: about.last ?? .null) } } }.sorted { $0.label < $1.label })
                default: return nil
                }
            }
        }

        public let key: String
        public let label: String
        public let help: String?
        public let group: String?
        public let placeholder: String?
        /// The words for having none.
        public let emptyLabel: String?
        public let isOptional: Bool
        public let kind: Kind
        /// Settings cleared when this one changes, because they no longer mean anything.
        public let resets: [String]
        /// What one item of a list is called ("KPI").
        public let itemName: String?
        public let minItems: Int?
        public let maxItems: Int?
        private let condition: Condition?
        private(set) var asking: Asking
        public var id: String { key }

        init(key: String, label: String, help: String? = nil, kind: Kind, asking: Asking = Asking()) {
            (self.key, self.label, self.help, self.kind, self.asking) = (key, label, help, kind, asking)
            (group, placeholder, emptyLabel, itemName, minItems, maxItems, condition) = (nil, nil, nil, asking.itemName, nil, nil, nil)
            isOptional = true
            resets = []
        }

        init?(json: CmsJSON) {
            guard let object = json.objectValue, let key = object.string("key"), let kind = object.string("kind") else { return nil }
            self.key = key
            label = object.string("label") ?? key
            help = object.string("help")
            group = object.string("group")
            placeholder = object.string("placeholder")
            emptyLabel = object.string("emptyLabel")
            isOptional = object.bool("optional") ?? false
            resets = object["resets"]?.arrayValue?.compactMap(\.stringValue) ?? []
            itemName = object.string("itemName")
            minItems = object.double("minItems").map(Int.init)
            maxItems = object.double("maxItems").map(Int.init)
            condition = object["visibleWhen"].flatMap(Condition.init)
            asking = Asking(unset: object.string("unset"), section: object.string("heading").flatMap(SiteHeading.init(rawValue:))?.title, isOffered: object.bool("offered") ?? true, beside: object.string("with"), values: Values(object["takesValues"]),
                            isAdvanced: object.bool("advanced") ?? false, isApart: object.bool("apart") ?? false)
            self.kind = Self.kind(kind, key: key, object)
        }

        /// A setting of a node: what isn't among its first few waits until somebody wants it.
        init?(piece json: CmsJSON) {
            guard let field = Field(json: json) else { return nil }
            self = field
            asking.isExtra = !(json.objectValue?.bool("main") ?? false)
            (asking.beside, asking.isQuiet) = (json.objectValue?.string("with"), json.objectValue?.bool("quiet") ?? false)
        }

        private static func kind(_ name: String, key: String, _ object: [String: CmsJSON]) -> Kind {
            let options = (object["options"]?.arrayValue ?? []).compactMap { pair -> Option? in
                guard let list = pair.arrayValue, let value = list.first?.stringValue else { return nil }
                return Option(value: value, label: list.last?.stringValue ?? value)
            }
            let multiline = object.bool("multiline") ?? false
            let without = Set(object["excludes"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            // Many blocks draw a picker of their own for a page's slug: the name says what it is.
            let names = object.string("refersTo") ?? SiteFieldShape.names(key)
            switch name {
            case "string":
                let names = object.string("refersTo") ?? SiteFieldShape.namesOfWords(key)
                if names == "column" { return .column(queryKey: "querySlug") }
                if names == nil, object["takesValues"] == nil, !multiline {
                    if SiteFieldShape.isColumn(key) { return .column(queryKey: "querySlug") }
                    if SiteFieldShape.isColour(key) { return .colour }
                }
                return .text(multiline: multiline, code: object.bool("monospace") ?? false, names: names)
            case "number": return .number(min: object.double("min"), max: object.double("max"), step: object.double("step"))
            case "boolean": return .toggle
            case "select": return .choice(options, sideBySide: object.bool("segmented") ?? false)
            case "multiselect": return .choices(options)
            case "dimension": return .size
            case "color": return .colour
            case "image": return .image
            case "format-pattern": return .format
            case "link": return .link
            case "typography": return .typography(without: without)
            case "text-element": return .styledText(multiline: multiline, without: without)
            case "query-ref": return .query
            case "mutation-ref": return .mutation
            case "table-ref": return .table
            case "grid-ref": return .grid
            case "column-defs-ref": return .columnDefs
            case "column-view-ref": return .columnView
            case "card-view-ref": return .cardView
            case "slot-ref": return .slot
            case "points": return .points(options)
            case "condition": return .condition(anyList: false)
            case "column-ref": return .column(queryKey: object.string("queryKey") ?? "querySlug")
            case "multi-column-ref": return .columns(queryKey: object.string("queryKey") ?? "querySlug")
            case "repeater": return .list((object["fields"]?.arrayValue ?? []).compactMap(Field.init(json:)).withRowTextsAsOne, new: object.object("itemDefaults") ?? [:])
            default: return names.map { .text(multiline: false, code: false, names: $0) } ?? .value(shape: object["valueSchema"])
            }
        }

        /// The same, waiting until somebody wants it.
        func waiting() -> Field { var field = self; field.asking.isExtra = true; return field }
        /// The parts of a value it has, each with what it is asked for by itself.
        func parts(of value: CmsJSON) -> [Field] {
            guard case .group(let parts) = settled(for: value).kind else { return [] }
            return parts.map { part in
                var part = part
                part.asking.isVital = !part.asking.isExtra
                return part
            }
        }
        /// The same, among what is for whoever builds the site.
        func plain() -> Field { var field = self; field.asking.isAdvanced = false; return field }

        /// Whether a block asks for it while it isn't set: what a new one of its kind starts with, and what it is drawn from.
        /// A block may take forty settings and have three, and forty empty boxes say nothing about it.
        func isUsual(in type: BlockType) -> Bool {
            if asking.unset != nil { return true }
            // One that starts as nothing says nothing.
            if let start = type.defaults[key], start != .string("") { return true }
            switch kind { case .query, .mutation, .table, .grid, .column, .columns, .list: return !isOptional && !asking.isAdvanced; default: return false }
        }

        /// Whether the setting means anything beside these ones (a pie's settings, on a pie).
        public func applies(to props: [String: CmsJSON]) -> Bool { condition?.holds(props) ?? true }
    }

    /// When a setting applies, by the web's rules (`evaluateVisibility`). A setting that isn't
    /// there is equal to nothing.
    indirect enum Condition: Sendable, Equatable {
        case equals(String, CmsJSON), differs(String, CmsJSON), oneOf(String, [CmsJSON]), all([Condition]), any([Condition])

        init?(json: CmsJSON) {
            guard let object = json.objectValue else { return nil }
            if let all = object["all"]?.arrayValue { self = .all(all.compactMap(Condition.init)); return }
            if let any = object["any"]?.arrayValue { self = .any(any.compactMap(Condition.init)); return }
            guard let key = object.string("key") else { return nil }
            if let value = object["equals"] { self = .equals(key, value) }
            else if let value = object["notEquals"] { self = .differs(key, value) }
            else if let list = object["in"]?.arrayValue { self = .oneOf(key, list) }
            else { return nil }
        }

        func holds(_ props: [String: CmsJSON]) -> Bool {
            switch self {
            case .equals(let key, let value): return props[key] == value
            case .differs(let key, let value): return props[key] != value
            case .oneOf(let key, let list): return props[key].map(list.contains) ?? false
            case .all(let list): return list.allSatisfy { $0.holds(props) }
            case .any(let list): return list.contains { $0.holds(props) }
            }
        }
    }
}

extension SiteNames {
    /// "agGrid" as "aggrid", the web's name for a new block (`slugifyName`).
    static func blockSlug(_ type: String) -> String { slug(type, fallback: "block", separator: "_") }
}
