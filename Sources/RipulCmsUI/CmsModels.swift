import Foundation

/// Swift mirrors of the CMS page-definition wire format defined in
/// `chrome-extension/src/api/services/cmsDefinitionsService.ts` (which itself
/// mirrors `packages/api/src/cmsDefinitions/types.ts`). Keep in sync — the
/// native renderer interprets the SAME JSON the web renderer does; there is
/// no native-specific page format.

public struct CmsBlockFrame: Codable, Equatable {
    public var size: String?          // 'hug' | 'fill' | 'fixed'
    public var fixedValue: String?
    public var width: String?
    public var minHeight: String?
    public var maxHeight: String?
    public var padding: String?
    public var margin: String?
    public var align: String?         // 'start' | 'center' | 'end'
    public var background: String?
    public var borderColor: String?
    public var borderStyle: String?
    public var borderWidth: String?
    public var borderRadius: String?
    public var shadow: String?
    /// Edge to edge: the page's side margins go; as the first block of a
    /// title-hidden page it also runs under the status bar.
    public var bleed: Bool?
    /// Points: the block's surface grows by this much at its bottom, and what
    /// follows starts that much higher, drawn over it.
    public var overlap: Double?
    /// `behind`, on a page's first block: fixed while the page scrolls up over it.
    /// `bottom` in a sidebar region or on a page's final host slot keeps the
    /// block at the foot of the viewport while its siblings scroll.
    public var pin: String?
    /// The pinned block: `sheet` makes what scrolls over it one sheet of the
    /// page's background, and a colour token (`color.paper`) one of that
    /// colour; unset (`clear`) leaves it clear.
    public var pinCover: String?
    /// The pinned block: points at the top of its content never covered.
    public var pinKeep: Double?
    /// The pinned block: what follows goes under it at the cover line (its
    /// surface's bottom less `overlap`), cut `rounded` or `straight`; nil rides over it.
    public var pinUnder: String?
    /// A page's masthead that goes with the page, all but its row with Back (`scroll: 'away'`).
    public var pinAway: Bool?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case size, fixedValue, width, minHeight, maxHeight, padding, margin, align
        case background, borderColor, borderStyle, borderWidth, borderRadius, shadow, bleed, overlap, pin, pinCover, pinKeep, pinUnder, pinAway
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = c.cssValue(.size)
        fixedValue = c.cssValue(.fixedValue, number: .size)
        width = c.cssValue(.width, number: .size)
        minHeight = c.cssValue(.minHeight, number: .size)
        maxHeight = c.cssValue(.maxHeight, number: .size)
        padding = c.cssValue(.padding, number: .spacing)
        margin = c.cssValue(.margin, number: .spacing)
        align = c.cssValue(.align)
        background = c.cssValue(.background)
        borderColor = c.cssValue(.borderColor)
        borderStyle = c.cssValue(.borderStyle)
        borderWidth = c.cssValue(.borderWidth, number: .pixels)
        borderRadius = c.cssValue(.borderRadius, number: .pixels)
        shadow = c.cssValue(.shadow)
        bleed = try? c.decodeIfPresent(Bool.self, forKey: .bleed)
        overlap = (try? c.decodeIfPresent(Double.self, forKey: .overlap)).flatMap { $0.flatMap { $0 > 0 ? $0 : nil } }
        pin = (try? c.decodeIfPresent(String.self, forKey: .pin)).flatMap { ["behind", "bottom"].contains($0) ? $0 : nil }
        pinCover = (try? c.decodeIfPresent(String.self, forKey: .pinCover)).flatMap { $0 == "sheet" || $0.hasPrefix("color.") ? $0 : nil }
        // 0 is kept: it cuts what scrolls at the content's top (below the status bar).
        pinKeep = (try? c.decodeIfPresent(Double.self, forKey: .pinKeep)).flatMap { $0.flatMap { $0 >= 0 ? $0 : nil } }
        pinUnder = (try? c.decodeIfPresent(String.self, forKey: .pinUnder)).flatMap { $0.flatMap { $0 == "rounded" || $0 == "straight" ? $0 : nil } }
        pinAway = (try? c.decodeIfPresent(Bool.self, forKey: .pinAway)).flatMap { $0 }
    }
}

/// How a bare JSON number in a frame field reads on the web, where frames
/// reach MUI's `sx`: spacing keys multiply the theme spacing (8), sizing keys
/// are pixels above 1 and fractions at or below it, the rest are pixels.
enum CmsCssNumber { case spacing, size, pixels, none }

extension KeyedDecodingContainer {
    /// A frame field as a CSS string. Accepts the string the designer
    /// writes, or a number written by an agent or older tool, read the way
    /// MUI reads it. Anything else is unset rather than a failed page.
    func cssValue(_ key: Key, number: CmsCssNumber = .none) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        guard let n = try? decodeIfPresent(Double.self, forKey: key) else { return nil }
        func px(_ v: Double) -> String {
            v.rounded() == v ? "\(Int(v))px" : "\(v)px"
        }
        switch number {
        case .spacing: return px(n * 8)
        case .size: return n > 0 && n <= 1 ? "\(n * 100)%" : px(n)
        case .pixels: return px(n)
        case .none: return nil
        }
    }

    func lenientBool(_ key: Key) -> Bool? {
        try? decodeIfPresent(Bool.self, forKey: key)
    }
}

public struct CmsContainerFrame: Codable, Equatable {
    public var width: String?
    public var minWidth: String?
    public var maxWidth: String?
    public var minHeight: String?
    public var maxHeight: String?
    public var padding: String?
    public var gap: String?
    public var background: String?
    public var direction: String?     // 'column' | 'row'
    public var alignItems: String?
    public var justifyContent: String?
    public var wrap: String?
    public var overflow: String?
    public var borderColor: String?
    public var borderStyle: String?
    public var borderWidth: String?
    public var borderRadius: String?
    public var shadow: String?
    public var fullBleed: Bool?
    /// A sidebar layout's side widths in points (`sidebarWidth`, and
    /// `leftSidebarWidth`/`rightSidebarWidth` beside it), read from the
    /// layout itself, not its frame. The phone's drawer takes them, capped
    /// to the screen.
    public var sidebarWidth: Double?  // not-in-the-site: of the layout, not of its frame
    public var leftSidebarWidth: Double?  // not-in-the-site: of the layout, not of its frame
    public var rightSidebarWidth: Double?  // not-in-the-site: of the layout, not of its frame
    /// The layout's `drawerWidth`: how wide a side region is as a phone's drawer, points or a share of the screen (`80%`), where
    /// that isn't the width it has beside the page.
    public var drawerWidth: String?  // not-in-the-site: of the layout, not of its frame

    private enum CodingKeys: String, CodingKey {
        case width, minWidth, maxWidth, minHeight, maxHeight, padding, gap, background
        case direction, alignItems, justifyContent, wrap, overflow
        case borderColor, borderStyle, borderWidth, borderRadius, shadow, fullBleed
    }

    public init() {}

    /// The drawer's width for a side: its own width, else the layout's.
    public func sidebarWidth(left: Bool) -> Double? {
        (left ? leftSidebarWidth : rightSidebarWidth) ?? sidebarWidth
    }

    /// `drawerWidth` on a screen this wide; nil where it says none that can be read.
    func drawerWidth(on screen: CGFloat) -> CGFloat? {
        guard let text = drawerWidth?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        guard text.hasSuffix("%") else { return CmsCss.points(text).flatMap { $0 > 0 ? $0 : nil } }
        return Double(text.dropLast()).flatMap { $0 > 0 && $0 <= 100 ? screen * CGFloat($0) / 100 : nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = c.cssValue(.width, number: .size)
        minWidth = c.cssValue(.minWidth, number: .size)
        maxWidth = c.cssValue(.maxWidth, number: .size)
        minHeight = c.cssValue(.minHeight, number: .size)
        maxHeight = c.cssValue(.maxHeight, number: .size)
        padding = c.cssValue(.padding, number: .spacing)
        gap = c.cssValue(.gap, number: .spacing)
        background = c.cssValue(.background)
        direction = c.cssValue(.direction)
        alignItems = c.cssValue(.alignItems)
        justifyContent = c.cssValue(.justifyContent)
        wrap = c.cssValue(.wrap)
        overflow = c.cssValue(.overflow)
        borderColor = c.cssValue(.borderColor)
        borderStyle = c.cssValue(.borderStyle)
        borderWidth = c.cssValue(.borderWidth, number: .pixels)
        borderRadius = c.cssValue(.borderRadius, number: .pixels)
        shadow = c.cssValue(.shadow)
        fullBleed = c.lenientBool(.fullBleed)
    }
}

public struct CmsBindingEntry: Codable, Equatable {
    public var querySlug: String
    public var column: String
    public var format: String?
}

public struct CmsCanvasPosition: Codable, Equatable {
    public var col: Int
    public var row: Int
    public var colSpan: Int
    public var rowSpan: Int
    public var z: Int?
}

public struct CmsBlock: Codable, Identifiable, Equatable {
    public var id: String
    public var slug: String?
    public var name: String?
    public var hidden: Bool?
    public var visibleOn: [String]?   // 'mobile' | 'desktop'
    public var type: String
    public var props: [String: CmsJSON]
    public var frame: CmsBlockFrame?
    public var position: CmsCanvasPosition?
    public var children: CmsPageBlocks?
    public var bindings: [String: CmsBindingEntry]?

    package init(id: String, slug: String? = nil, name: String? = nil, hidden: Bool? = nil, visibleOn: [String]? = nil, type: String,
                 props: [String: CmsJSON], frame: CmsBlockFrame? = nil, position: CmsCanvasPosition? = nil, children: CmsPageBlocks? = nil,
                 bindings: [String: CmsBindingEntry]? = nil) {
        (self.id, self.slug, self.name, self.hidden, self.visibleOn, self.type) = (id, slug, name, hidden, visibleOn, type)
        (self.props, self.frame, self.position, self.children, self.bindings) = (props, frame, position, children, bindings)
    }

    /// An elapsed display may sit directly over the parent surface. Keep
    /// geometry (including overlap and bleed) while omitting card decoration.
    var presentationFrame: CmsBlockFrame? {
        guard type == "elapsedTimer", props.string("surface") == "transparent" else { return frame }
        var result = frame
        result?.background = nil
        result?.borderColor = nil
        result?.borderWidth = nil
        result?.borderStyle = nil
        result?.shadow = nil
        return result
    }

    /// Placed content cells use the same nested containers as page slots.
    /// Include them in traversal so their independent queries and inspector
    /// edits work even when the grid itself has no record source.
    var gridContentSlots: [String: CmsPageBlocks] {
        guard let slots = props.object("gridLayout")?.object("slots") else { return [:] }
        return slots.compactMapValues { json in
            guard let data = try? JSONEncoder().encode(json) else { return nil }
            return try? JSONDecoder().decode(CmsPageBlocks.self, from: data)
        }
    }

    /// Optional fallback block declared in `props.fallback`, rendered when an older
    /// binary does not yet recognize `block.type`. Constructed directly from the
    /// already-decoded `CmsJSON` object (no re-encoding on the main thread).
    var fallbackBlock: CmsBlock? {
        guard let obj = props.object("fallback"),
              let type = obj.string("type"), !type.isEmpty else { return nil }
        let fallbackId = obj.string("id").flatMap { $0.isEmpty ? nil : $0 } ?? "\(id)_fallback"
        let visibleOn = obj["visibleOn"]?.arrayValue?.compactMap { item -> String? in
            if case .string(let s) = item { return s }
            return nil
        }
        return CmsBlock(
            id: fallbackId,
            slug: obj.string("slug"),
            name: obj.string("name"),
            hidden: obj.bool("hidden"),
            visibleOn: visibleOn,
            type: type,
            props: obj.object("props") ?? [:],
            frame: nil,
            position: nil,
            children: nil,
            bindings: nil
        )
    }
}

/// Recursive block container, discriminated by `layout`.
/// The PoC renders `list` with full semantics; `template`/`sidebar` render
/// their slots stacked and `canvas`/`carousel` render items stacked — honest
/// simplifications, not web fallbacks.
public indirect enum CmsPageBlocks: Codable, Equatable {
    case list(items: [CmsBlock], frame: CmsContainerFrame?)
    case template(templateId: String, slots: [String: CmsPageBlocks], frame: CmsContainerFrame?)
    case canvas(items: [CmsBlock], columns: Int?, rowHeight: Int?, frame: CmsContainerFrame?)
    case carousel(items: [CmsBlock], frame: CmsContainerFrame?)
    case sidebar(variant: String, slots: [String: CmsPageBlocks], frame: CmsContainerFrame?)

    private enum CodingKeys: String, CodingKey {
        case layout, items, frame, templateId, slots, columns, rowHeight, variant
        case sidebarWidth, leftSidebarWidth, rightSidebarWidth, drawerWidth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let layout = try c.decode(String.self, forKey: .layout)
        let frame = try c.decodeIfPresent(CmsContainerFrame.self, forKey: .frame)
        switch layout {
        case "list":
            self = .list(items: try c.decode([CmsBlock].self, forKey: .items), frame: frame)
        case "template":
            self = .template(
                templateId: try c.decode(String.self, forKey: .templateId),
                slots: try c.decode([String: CmsPageBlocks].self, forKey: .slots),
                frame: frame
            )
        case "canvas":
            self = .canvas(
                items: try c.decode([CmsBlock].self, forKey: .items),
                columns: try c.decodeIfPresent(Int.self, forKey: .columns),
                rowHeight: try c.decodeIfPresent(Int.self, forKey: .rowHeight),
                frame: frame
            )
        case "carousel":
            self = .carousel(items: try c.decode([CmsBlock].self, forKey: .items), frame: frame)
        case "sidebar":
            // The side widths sit on the layout, beside its slots.
            func width(_ key: CodingKeys) -> Double? {
                (try? c.decodeIfPresent(Double.self, forKey: key)).flatMap { $0.flatMap { $0 > 0 ? $0 : nil } }
            }
            var withWidths = frame
            let widths = (width(.sidebarWidth), width(.leftSidebarWidth), width(.rightSidebarWidth))
            if widths.0 != nil || widths.1 != nil || widths.2 != nil {
                if withWidths == nil { withWidths = CmsContainerFrame() }
                withWidths?.sidebarWidth = widths.0
                withWidths?.leftSidebarWidth = widths.1
                withWidths?.rightSidebarWidth = widths.2
            }
            if let drawer = (try? c.decodeIfPresent(String.self, forKey: .drawerWidth)) ?? width(.drawerWidth).map({ "\($0)" }) {
                if withWidths == nil { withWidths = CmsContainerFrame() }
                withWidths?.drawerWidth = drawer
            }
            self = .sidebar(
                variant: try c.decode(String.self, forKey: .variant),
                slots: try c.decode([String: CmsPageBlocks].self, forKey: .slots),
                frame: withWidths
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .layout, in: c,
                debugDescription: "Unknown CmsPageBlocks layout '\(layout)'"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .list(let items, let frame):
            try c.encode("list", forKey: .layout)
            try c.encode(items, forKey: .items)
            try c.encodeIfPresent(frame, forKey: .frame)
        case .template(let templateId, let slots, let frame):
            try c.encode("template", forKey: .layout)
            try c.encode(templateId, forKey: .templateId)
            try c.encode(slots, forKey: .slots)
            try c.encodeIfPresent(frame, forKey: .frame)
        case .canvas(let items, let columns, let rowHeight, let frame):
            try c.encode("canvas", forKey: .layout)
            try c.encode(items, forKey: .items)
            try c.encodeIfPresent(columns, forKey: .columns)
            try c.encodeIfPresent(rowHeight, forKey: .rowHeight)
            try c.encodeIfPresent(frame, forKey: .frame)
        case .carousel(let items, let frame):
            try c.encode("carousel", forKey: .layout)
            try c.encode(items, forKey: .items)
            try c.encodeIfPresent(frame, forKey: .frame)
        case .sidebar(let variant, let slots, let frame):
            try c.encode("sidebar", forKey: .layout)
            try c.encode(variant, forKey: .variant)
            try c.encode(slots, forKey: .slots)
            try c.encodeIfPresent(frame, forKey: .frame)
            try c.encodeIfPresent(frame?.sidebarWidth, forKey: .sidebarWidth)
            try c.encodeIfPresent(frame?.leftSidebarWidth, forKey: .leftSidebarWidth)
            try c.encodeIfPresent(frame?.rightSidebarWidth, forKey: .rightSidebarWidth)
            try c.encodeIfPresent(frame?.drawerWidth, forKey: .drawerWidth)
        }
    }

    public var containerFrame: CmsContainerFrame? {
        switch self {
        case .list(_, let f), .canvas(_, _, _, let f), .carousel(_, let f),
             .template(_, _, let f), .sidebar(_, _, let f):
            return f
        }
    }

    /// All blocks in this container, recursively (includes block children).
    public func allBlocks() -> [CmsBlock] {
        var result: [CmsBlock] = []
        func collect(_ container: CmsPageBlocks) {
            switch container {
            case .list(let items, _), .canvas(let items, _, _, _), .carousel(let items, _):
                for block in items {
                    result.append(block)
                    if let children = block.children { collect(children) }
                    for slot in block.gridContentSlots.values { collect(slot) }
                }
            case .template(_, let slots, _), .sidebar(_, let slots, _):
                for slot in slots.values { collect(slot) }
            }
        }
        collect(self)
        return result
    }
}

public struct CmsPage: Codable, Identifiable, Equatable {
    public var id: String
    public var slug: String
    public var title: String
    public var documentTitle: String? = nil
    public var bodyType: String       // 'markdown' | 'html' | 'blocks'
    public var body: String?
    public var blocks: CmsPageBlocks?
    public var requiresAuth: Bool?
    /// Roles allowed to view this page (mirrors the web's pageVisibility):
    /// "public" ⇒ everyone; empty/nil falls back to `requiresAuth`.
    public var requiredRoles: [String]?
    /// Native sidebar affordances (authored in page settings): show the
    /// slide-out icon row (default false — it costs a horizontal strip)
    /// and open drawers by edge swipe (default true).
    public var nativeSidebarIcon: Bool?
    public var nativeSidebarEdgeSwipe: Bool?
    /// The page carries its own chrome (sign-in, onboarding): no shell.
    public var hideShell: Bool?
    /// Opt a pushed destination into the tab shell. Does not propagate to its children.
    public var keepTabBarVisible: Bool?
    /// `shown` (default) | `hidden`: no navigation title, and on iPhone the
    /// bar stays hidden at the top of the scroll; a pushed page keeps its back button.
    public var titleDisplay: String?
    /// A slim masthead that comes in over the page's top as it is scrolled (`CmsMasthead.scrolledBlock`), set as `masthead` is.
    public var scrolledMasthead: CmsJSON?
    /// The site's masthead at the top (CmsMasthead.swift): true, a style's name,
    /// or { style, title, subtitle, actions }. Drawn as a masthead block put first.
    public var masthead: CmsJSON?
    /// A shell of the page's own instead of the site's.
    public var shellPageId: String?
    /// `none`: no ☰ bar for the page's side regions (it opens them from its
    /// own button); the edge swipe stays.
    public var mobileBurgers: String?
    /// `{ entitlement, source?, placement? }`: a page for people whose plan has it. The paywall
    /// opens in its place for anybody else, whatever asked for it (docs: cmsSubscriptions.md).
    public var needs: CmsJSON?
    /// `{ placement, source? }`: this page sells for an occasion the site's server knows (signing up,
    /// payday, leaving), whatever led to it.
    public var sells: CmsJSON?
}

/// Role-based page visibility — exact mirror of the web's
/// `src/cms/pageVisibility.ts` (`canViewPage`): owner/admin bypass;
/// `requiredRoles` wins when configured ("public" ⇒ everyone); otherwise the
/// legacy fallback (`requiresAuth === false` ⇒ public, else members only).
public enum CmsPageVisibility {
    static let publicRole = "public"
    static let bypassRoles: Set<String> = ["owner", "admin"]

    public static func canView(_ page: CmsPage, membership: CmsPortalMembership?) -> Bool {
        if let role = membership?.role, bypassRoles.contains(role) { return true }
        if let required = page.requiredRoles, !required.isEmpty {
            if required.contains(publicRole) { return true }
            guard let role = membership?.role else { return false }
            return required.contains(role)
        }
        if page.requiresAuth == false { return true }
        return membership?.isMember == true
    }
}

/// Minimal slice of a CmsDefinition — the renderer needs pages plus query
/// metadata (paramSources) for cascading-parameter resolution.
public struct CmsRenderDefinition: Codable {
    public var components: [CmsJSON]?
    public var id: String
    public var name: String?
    public var pages: [CmsPage]?
    public var queries: [CmsQueryDef]?
    /// Saved views (a base query plus sources), beside the queries.
    public var views: [CmsViewDef]?
    public var theme: CmsPortalThemeConfig?
    /// Page designated as the portal SHELL: it renders as persistent chrome
    /// (nav blocks) and routed pages render inside its `pageOutlet`.
    public var shellPageId: String?
    /// Default entry page for the portal.
    public var landingPageId: String?
    /// Schema-wide shared column views (keyed by slug) — blocks reference one
    /// via `columnViewRef` to share a curated/ordered/labelled field set.
    public var columnViews: [CmsColumnView]?
    /// Schema-wide shared card views (keyed by slug) — the grid's `cards`
    /// projection references one via `cardViewRef` to design the cards
    /// distinctly from its columns (own field set + card chrome).
    public var cardViews: [CmsCardView]?
    public var portalConfig: CmsPortalConfig?
    public var mutations: [CmsMutationDef]?
    public var tables: [CmsTableDef]?
    public var functions: [CmsFunctionDef]?
    public var apiOperations: [CmsJSON]?
    public var recordEditSessions: [CmsJSON]?
    /// Home Screen widgets, as the site declares them (CmsWidgetSync).
    public var widgets: [CmsJSON]?
}

/// Shared column view (`columnViewRef` target): a named, query-scoped set of
/// column config entries (same shape as a block's inline `fields`/`columns`),
/// so multiple blocks share one field definition. Columns stay RAW JSON so
/// each block decodes the keys it cares about (key/valueFrom/label/visible/
/// format/checkbox/image/…).
public struct CmsColumnView: Codable, Equatable {
    public var slug: String
    public var name: String?
    public var querySlug: String?
    public var columns: [CmsJSON]?
}

/// Shared card view (`cardViewRef` target): the card-presentation sibling of
/// `CmsColumnView`. Same RAW-JSON `columns` overlay PLUS `card` chrome
/// (recordCards-compatible props — title/imageColumn/imageShape/imageHeight/
/// cardVariant/showImageInCard) that the grid's cards projection spreads onto
/// the card it renders.
public struct CmsCardView: Codable, Equatable {
    public var slug: String
    public var name: String?
    public var querySlug: String?
    public var columns: [CmsJSON]?
    public var card: CmsJSON?
}

/// Something that is asked before it runs. `label` is the button that goes ahead.
protocol CmsAsks {
    var title: String? { get }
    var message: String { get }
    var label: String { get }
}

extension CmsAsks {
    /// Where its question ends: at the mark, and not one inside a name.
    private var mark: String.Index? {
        message.indices.first { at in
            let next = message.index(after: at)
            return message[at] == "?" && (next == message.endIndex || message[next].isWhitespace)
        }
    }

    /// What heads the alert: its own title, or else the question itself, or for words that ask nothing what the button says.
    var heading: String { title ?? mark.map { String(message[...$0]) } ?? label }

    /// What is said under that. Of a question that is the heading, whatever follows it.
    var detail: String? {
        guard title == nil, let mark else { return message }
        let rest = message[message.index(after: mark)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }
}

/// A question asked before something runs.
struct CmsQuestion: Equatable, CmsAsks {
    var title: String?
    var message: String
    /// The button that goes ahead, and the one that leaves things as they are.
    var label: String
    var cancel = "Cancel"
    var destructive = false
}

/// Extracts unique `@param` names in order of appearance from a SQL statement.
/// Used by native table editing to determine which columns a SQL mutation reads/writes
/// without persisting raw SQL in cached site copies.
enum CmsSqlParams {
    static func extract(from sql: String?) -> [String] {
        guard let sql, !sql.isEmpty else { return [] }
        guard let regex = try? NSRegularExpression(pattern: #"@([a-zA-Z_][a-zA-Z0-9_]*)"#) else { return [] }
        let range = NSRange(sql.startIndex..., in: sql)
        var seen = Set<String>()
        var out: [String] = []
        for match in regex.matches(in: sql, range: range) {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: sql) else { continue }
            let name = String(sql[r])
            if seen.insert(name).inserted { out.append(name) }
        }
        return out
    }
}

/// Minimal table schema slice (`CmsDefinition.tables`) used by native editing blocks
/// (`agGrid`, `fieldGrid`) for column types, labels, choices, nullability, PKs, and edit roles.
public struct CmsTableDef: Codable, Equatable {
    public var slug: String
    public var name: String?
    public var primaryKey: [String]?
    public var editRoles: [String]?
    public var columns: [CmsTableColumnDef]

    static let projectedKeys: Set<String> = ["slug", "name", "primaryKey", "editRoles", "columns"]

    public init(slug: String, name: String? = nil, primaryKey: [String]? = nil,
                editRoles: [String]? = nil, columns: [CmsTableColumnDef] = []) {
        self.slug = slug
        self.name = name
        self.primaryKey = primaryKey
        self.editRoles = editRoles
        self.columns = columns
    }

    private enum CodingKeys: String, CodingKey {
        case slug, name, primaryKey, editRoles, columns
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = try c.decode(String.self, forKey: .slug)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        primaryKey = try? c.decodeIfPresent([String].self, forKey: .primaryKey)
        editRoles = try? c.decodeIfPresent([String].self, forKey: .editRoles)
        columns = (try? c.decodeIfPresent([CmsTableColumnDef].self, forKey: .columns)) ?? []
    }
}

public struct CmsTableColumnDef: Codable, Equatable {
    public var name: String
    public var type: String?
    public var label: String?
    public var description: String?
    public var nullable: Bool?
    public var immutable: Bool?
    public var managed: Bool?
    public var defaultValue: CmsJSON?
    public var options: CmsColumnOptions?
    public var validation: CmsColumnValidation?
    public var conditional: CmsColumnConditional?
    public var generate: CmsJSON?

    public init(name: String, type: String? = nil, label: String? = nil, description: String? = nil,
                nullable: Bool? = nil, immutable: Bool? = nil, managed: Bool? = nil,
                defaultValue: CmsJSON? = nil, options: CmsColumnOptions? = nil,
                validation: CmsColumnValidation? = nil, conditional: CmsColumnConditional? = nil,
                generate: CmsJSON? = nil) {
        self.name = name
        self.type = type
        self.label = label
        self.description = description
        self.nullable = nullable
        self.immutable = immutable
        self.managed = managed
        self.defaultValue = defaultValue
        self.options = options
        self.validation = validation
        self.conditional = conditional
        self.generate = generate
    }

    private enum CodingKeys: String, CodingKey {
        case name, type, label, description, nullable, immutable, managed, defaultValue, options, validation, conditional, generate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        nullable = try? c.decodeIfPresent(Bool.self, forKey: .nullable)
        immutable = try? c.decodeIfPresent(Bool.self, forKey: .immutable)
        managed = try? c.decodeIfPresent(Bool.self, forKey: .managed)
        defaultValue = try? c.decodeIfPresent(CmsJSON.self, forKey: .defaultValue)
        options = try? c.decodeIfPresent(CmsColumnOptions.self, forKey: .options)
        validation = try? c.decodeIfPresent(CmsColumnValidation.self, forKey: .validation)
        conditional = try? c.decodeIfPresent(CmsColumnConditional.self, forKey: .conditional)
        generate = try? c.decodeIfPresent(CmsJSON.self, forKey: .generate)
    }
}

/// Slice of CmsMutation an action needs: how its params resolve, what to
/// ask first, what to say after, and which queries to refresh.
public struct CmsMutationDef: Codable, Equatable {
    public var slug: String
    public var name: String?
    public var paramSources: [String: CmsQueryParamSource]?
    public var confirmMessage: String?
    /// The question's title, its button, and the button that leaves things as they are (the question itself, what was pressed, "Cancel").
    public var confirmTitle: String?
    public var confirmLabel: String?
    public var cancelLabel: String?
    public var destructive: Bool?
    public var successMessage: String?
    public var invalidateQueries: [String]?
    /// Roles allowed to run this mutation (when restricted).
    public var requiredRoles: [String]?
    /// Parameter names referenced by `@param` in the mutation's SQL (extracted on decode/projection; raw SQL is not kept).
    public var sqlParams: [String]?
    /// The action contract: the inputs an action button asks for in a form
    /// before it runs (`CmsActionForm`).
    public var action: CmsActionConfigDef?

    /// What an app reads of an action, for the copy of the site a phone keeps.
    static let read = Set(CodingKeys.allCases.map(\.rawValue))

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case slug, name, paramSources, confirmMessage, confirmTitle, confirmLabel, cancelLabel, destructive, successMessage, invalidateQueries, requiredRoles, sqlParams, action
    }

    private enum ExtraCodingKeys: String, CodingKey {
        case sql
    }

    /// Lenient past the slug: a mutation is a side table to rendering, so an
    /// odd field drops that field, never the site.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = try c.decode(String.self, forKey: .slug)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        paramSources = try? c.decodeIfPresent([String: CmsQueryParamSource].self, forKey: .paramSources)
        confirmMessage = try? c.decodeIfPresent(String.self, forKey: .confirmMessage)
        confirmTitle = try? c.decodeIfPresent(String.self, forKey: .confirmTitle)
        confirmLabel = try? c.decodeIfPresent(String.self, forKey: .confirmLabel)
        cancelLabel = try? c.decodeIfPresent(String.self, forKey: .cancelLabel)
        destructive = try? c.decodeIfPresent(Bool.self, forKey: .destructive)
        successMessage = try? c.decodeIfPresent(String.self, forKey: .successMessage)
        invalidateQueries = try? c.decodeIfPresent([String].self, forKey: .invalidateQueries)
        requiredRoles = try? c.decodeIfPresent([String].self, forKey: .requiredRoles)
        if let decoded = try? c.decodeIfPresent([String].self, forKey: .sqlParams), !decoded.isEmpty {
            sqlParams = decoded
        } else if let extra = try? decoder.container(keyedBy: ExtraCodingKeys.self),
                  let sql = try? extra.decodeIfPresent(String.self, forKey: .sql) {
            let extracted = CmsSqlParams.extract(from: sql)
            sqlParams = extracted.isEmpty ? nil : extracted
        } else {
            sqlParams = nil
        }
        action = try? c.decodeIfPresent(CmsActionConfigDef.self, forKey: .action)
    }

    public init(slug: String, name: String? = nil, paramSources: [String: CmsQueryParamSource]? = nil,
                confirmMessage: String? = nil, successMessage: String? = nil,
                invalidateQueries: [String]? = nil, requiredRoles: [String]? = nil,
                sqlParams: [String]? = nil, action: CmsActionConfigDef? = nil) {
        self.slug = slug; self.name = name; self.paramSources = paramSources
        self.confirmMessage = confirmMessage; self.successMessage = successMessage
        self.invalidateQueries = invalidateQueries; self.requiredRoles = requiredRoles
        self.sqlParams = sqlParams; self.action = action
    }

    /// What it asks before it runs, in its own words where it has them; nil when it asks nothing. `label` is what was pressed.
    /// `words` fills one worded from its form (`confirmMessage: "{asks}"`): filled with nothing, it isn't asked.
    func question(_ label: String, words: (String) -> String = { $0 }) -> CmsQuestion? {
        func said(_ text: String?) -> String? {
            let text = text.map { words($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            return text.isEmpty ? nil : text
        }
        guard let message = said(confirmMessage) else { return nil }
        return CmsQuestion(title: said(confirmTitle), message: message, label: said(confirmLabel) ?? label,
                           cancel: said(cancelLabel) ?? "Cancel", destructive: destructive == true)
    }

    /// Whether its form is the record form (`CmsRecordFormSheet`) rather than
    /// the plain input list: it has a layout (`action.form`), or an input the
    /// plain list can't serve (hidden, computed, a choice that fills others, or a free time).
    /// The web's one dialog serves all of them.
    public var opensRecordForm: Bool {
        action?.form != nil || (action?.inputs ?? []).contains {
            $0.hidden == true || $0.fromComputed != nil || $0.optionsQuery?.fills != nil || $0.choiceStyle == "times"
        }
    }
}

/// Slice of CmsQuery the runtime needs: slug, the SQL text (only to filter
/// paramSources to params actually referenced), the source map, and optional
/// declarative session caching / read-ahead prefetch policies.
public struct CmsQueryDef: Codable, Equatable {
    public var slug: String
    public var sql: String?
    public var paramSources: [String: CmsQueryParamSource]?
    public var cache: CmsQueryCachePolicy?
    public var prefetch: CmsQueryPrefetchPolicy?

    public init(
        slug: String,
        sql: String? = nil,
        paramSources: [String: CmsQueryParamSource]? = nil,
        cache: CmsQueryCachePolicy? = nil,
        prefetch: CmsQueryPrefetchPolicy? = nil
    ) {
        self.slug = slug
        self.sql = sql
        self.paramSources = paramSources
        self.cache = cache
        self.prefetch = prefetch
    }
}

public struct CmsQueryCachePolicy: Codable, Equatable {
    public var staleTimeMs: Double?
    /// Optional across-reload device persistence: `"device"` opts in for infrequent structural data;
    /// `"none"` explicitly opts out. Never set `"device"` on sensitive tax, payroll, or credential queries.
    public var persist: String?
    /// Optional maximum age in milliseconds for device-persisted snapshots (60s..7d; default 24h).
    public var persistMaxAgeMs: Double?

    public init(staleTimeMs: Double? = nil, persist: String? = nil, persistMaxAgeMs: Double? = nil) {
        self.staleTimeMs = staleTimeMs
        self.persist = persist
        self.persistMaxAgeMs = persistMaxAgeMs
    }
}

public struct CmsQueryPrefetchPolicy: Codable, Equatable {
    public var mode: String            // "parent-rows" | "on-boot" | "adjacent-periods"
    public var maxItems: Int?
    public var concurrency: Int?
    public var before: Int?
    public var after: Int?
    public var onBoot: Bool?
    public var defaultPeriod: String?  // "today" | "thisWeek" | "thisMonth" | "thisQuarter" | "thisYear"

    public init(
        mode: String,
        maxItems: Int? = nil,
        concurrency: Int? = nil,
        before: Int? = nil,
        after: Int? = nil,
        onBoot: Bool? = nil,
        defaultPeriod: String? = nil
    ) {
        self.mode = mode
        self.maxItems = maxItems
        self.concurrency = concurrency
        self.before = before
        self.after = after
        self.onBoot = onBoot
        self.defaultPeriod = defaultPeriod
    }
}

/// Mirror of QueryParamSource — three variants folded into one shape exactly
/// as on the wire: shared `parameter`, `datePredicate` range-fold, or plain
/// selection (sourceQuerySlug + column).
public struct CmsQueryParamSource: Codable, Equatable {
    public var sourceQuerySlug: String?
    public var column: String?
    public var mode: String?           // 'single' | 'multi'
    public var debounceMs: Double?
    public var autoRefresh: Bool?
    public var optional: Bool?
    public var datePredicate: CmsDatePredicateSource?
    public var parameter: CmsParameterBindingSource?
}

public struct CmsDatePredicateSource: Codable, Equatable {
    public var `operator`: String      // eq | gt | gte | lt | lte | any
    public var toParam: String
    public var operatorSource: CmsOperatorSource?
}

public struct CmsOperatorSource: Codable, Equatable {
    public var sourceQuerySlug: String
    public var column: String
}

public struct CmsParameterBindingSource: Codable, Equatable {
    public var id: String
    public var kind: String
    public var projection: String
    public var toParam: String?
}

/// Slice of a SiteKey the renderer needs to resolve RLS context.
public struct CmsSiteKeySummary: Decodable, Equatable {
    public var id: String
    public var name: String?
    public var publishableKey: String?
    public var cmsDefinitionId: String?
    /// Its address is `<slug>.ripul.io`, unless it has some of its own.
    public var slug: String?
    /// The site's own addresses, without the scheme.
    public var customDomains: [String]?
    public var enabled: Bool?
    /// The form its people sign in with, when their accounts are on the site's own system.
    public var accountSignIn: CmsAccountSignInForm?

    public init(id: String, name: String? = nil, publishableKey: String? = nil, cmsDefinitionId: String? = nil, slug: String? = nil,
                customDomains: [String]? = nil, enabled: Bool? = nil, accountSignIn: CmsAccountSignInForm? = nil) {
        (self.id, self.name, self.publishableKey, self.cmsDefinitionId, self.slug) = (id, name, publishableKey, cmsDefinitionId, slug)
        (self.customDomains, self.enabled, self.accountSignIn) = (customDomains, enabled, accountSignIn)
    }

    private enum CodingKeys: String, CodingKey { case id, name, publishableKey, cmsDefinitionId, slug, customDomains, enabled, portalAuth, portalAuthOpaque }
    /// The key's opaque sign-in, kept under either name. One this build can't read leaves the key as it is.
    private struct Opaque: Decodable { var signIn: CmsAccountSignInForm? }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        publishableKey = try values.decodeIfPresent(String.self, forKey: .publishableKey)
        cmsDefinitionId = try values.decodeIfPresent(String.self, forKey: .cmsDefinitionId)
        slug = try? values.decodeIfPresent(String.self, forKey: .slug)
        customDomains = try? values.decodeIfPresent([String].self, forKey: .customDomains)
        enabled = try? values.decodeIfPresent(Bool.self, forKey: .enabled)
        accountSignIn = (try? values.decode(Opaque.self, forKey: .portalAuthOpaque))?.signIn ?? (try? values.decode(Opaque.self, forKey: .portalAuth))?.signIn
    }
}

public struct CmsQueryResultColumn: Codable, Equatable {
    public var name: String
    public var type: String?
}

public struct CmsQueryResult: Equatable {
    public var rows: [[String: CmsJSON]]
    public var schema: [CmsQueryResultColumn]

    public init(rows: [[String: CmsJSON]], schema: [CmsQueryResultColumn]) {
        self.rows = rows
        self.schema = schema
    }
}
