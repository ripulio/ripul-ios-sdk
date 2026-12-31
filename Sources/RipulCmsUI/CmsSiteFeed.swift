import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A site handed to its views by whoever is editing it, instead of read from the server.
///
/// `CmsAppView(feed:)` draws the site as the feed last gave it, and never asks for it itself, so
/// several phones show one draft and a change reaches all of them at once. Their rows still come
/// from the server, through `CmsClientConfig` as always.
@MainActor
public final class CmsSiteFeed {
    public let cmsId: String
    /// The person looking, as the site knows them: which pages they may open.
    public var membership: CmsPortalMembership?
    /// The site key's publishable key, for the blocks that need it (the agent's chat).
    public var publishableKey: String?
    /// See the rows anyone would: queries carry this key instead of the person's own sign-in.
    public var visitorKey: String?
    /// The feed's own, so a draft is never kept as the live site's snapshot.
    let store: CmsSiteSnapshotStore

    public init(cmsId: String) {
        self.cmsId = cmsId
        store = CmsSiteSnapshotStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ripul-site-feed", isDirectory: true)) // main-thread-ok: only a path, nothing is read
    }

    /// Show this. The page on each phone stays, drawn from the new definition.
    public func show(_ snapshot: CmsSiteSnapshot) {
        store.recordMemorySnapshot(snapshot, cmsId: cmsId, visitorSiteKey: nil, liveRefreshedAt: Date())
    }
}

/// One of a block's `items` as it is drawn: which one, and as what.
package struct CmsBlockItem: Hashable, Sendable {
    /// Its place among the items as the site wrote them.
    package var index: Int
    /// The list it is in, where that is another: `inputs` of a form, or further in, `sections.2.items`.
    package var list: String?
    /// Of a card for each kind of row (`cardsBy`), the kind it is drawn for.
    package var kind: String?
    /// The one of a card's looks (`variants`) it has on. Nil is its usual one.
    package var look: String?

    package init(index: Int, list: String? = nil, kind: String? = nil, look: String? = nil) {
        self.index = index
        self.list = list
        self.kind = kind
        self.look = look
    }
}

/// Where each block of a site is on screen, while it is being edited: what is under a finger, and
/// where to draw the outline of what is selected.
///
/// Each block holds an invisible marker view, and its place is asked of UIKit when it is wanted.
/// SwiftUI's own geometry is not enough: a CMS page's scroll view moves its sections without telling it.
@MainActor
public final class CmsBlockPlaces {
    public struct Key: Hashable, Sendable {
        public let pageId: String
        public let blockId: String
        /// The place of one of the block's own `items`: a card among its cards. Nil is the whole block.
        public let item: Int?
        /// The list that place is in, where it is another (`CmsBlockItem.list`).
        package let list: String?

        package init(pageId: String, blockId: String, item: Int? = nil, list: String? = nil) {
            self.pageId = pageId
            self.blockId = blockId
            self.item = item
            self.list = list
        }
    }

    /// Blocks that say where each of their `items` is, so that a tap picks the one touched.
    package static let itemised: Set<String> = ["cards", "linkList"]

    /// What somebody is changing: a block, or a card of one. It is drawn whether or not it would be: hidden, with a condition
    /// that doesn't hold, a design that no row has, a look it doesn't have on. Nobody can change what they can't see.
    package struct Held: Equatable {
        package let blockId: String
        /// The blocks it is in. They are there with it.
        package let within: Set<String>
        package let item: CmsBlockItem?
        /// Of a card for each row, the row of the one that stands for the rest.
        package var row: [String: CmsJSON]?

        package init(blockId: String, within: Set<String> = [], item: CmsBlockItem? = nil, row: [String: CmsJSON]? = nil) {
            (self.blockId, self.within, self.item, self.row) = (blockId, within, item, row)
        }
    }

    // MARK: Forms

    /// A form is on no page: it is kept with what it saves, and opens over whichever page asks for it. So it goes by that here,
    /// as if it were a block, and its boxes as if they were the block's items.
    private nonisolated static let formPrefix = "form:"
    package nonisolated static func blockId(ofForm slug: String) -> String { formPrefix + slug }
    package nonisolated static func form(ofBlock id: String) -> String? { id.hasPrefix(formPrefix) ? String(id.dropFirst(formPrefix.count)) : nil }
    package nonisolated static func key(ofForm slug: String, item: Int? = nil, list: String? = nil) -> Key { Key(pageId: "", blockId: blockId(ofForm: slug), item: item, list: list) }

    /// A piece of a design that is drawn alone.
    package nonisolated static func key(ofPiece mark: String, of home: String) -> Key { Key(pageId: "#pieces", blockId: home, list: mark) }

    /// A form as it is on the phone now.
    package struct Form: Equatable, Sendable {
        /// The saved action that keeps it.
        package let slug: String
        /// Its boxes, by their place in `inputs`: the ones it asks for as it was opened, and those of them that are on it now.
        package var asks: Set<Int> = []
        package var shows: Set<Int> = []
        /// It is over the page, and not a part of it.
        package var isOver = true

        package init(slug: String, asks: Set<Int> = [], shows: Set<Int> = [], isOver: Bool = true) { (self.slug, self.asks, self.shows, self.isOver) = (slug, asks, shows, isOver) }
    }

    /// The one that is over the page now, the last to have come up. Nil with none.
    package private(set) var form: Form? { didSet { if form != oldValue { onForm?(form) } } }
    /// Told when a form comes up over the page or goes, and when what is on it changes.
    package var onForm: ((Form?) -> Void)?

    package private(set) var held: Held?
    package func hold(_ next: Held?) {
        guard held != next else { return }
        held = next
        runtime?.held = next
    }

    /// Told when a block appears, is laid out again or goes.
    public var onChange: ((Key) -> Void)?
    /// Told the slug of the page on screen when it changes. `CmsAppView` says so from its own
    /// navigation: a tab bar's pages appear and go in an order that doesn't tell.
    public var onPage: ((String) -> Void)?
    /// The page on screen.
    public private(set) var page: String?
    /// The site as it is running here: its rows and its colours.
    package internal(set) weak var runtime: CmsRuntime? {
        didSet {
            guard runtime !== oldValue else { return }
            if held != nil { runtime?.held = held }
            if formsArePages { runtime?.formsArePages = true }
        }
    }
    /// On an iPhone a sheet is over the whole of the screen, and so over whatever the site is changed with. While it is being
    /// changed a form opens as a page, and one that is open as a sheet becomes one, with what was typed in it.
    package var formsArePages = false { didSet { if formsArePages != oldValue { runtime?.formsArePages = formsArePages } } }
    #if os(iOS)
    /// Where what the site opens over everything is drawn, on a phone that is a view in an app.
    package var layer: RipulPhoneLayer?
    #endif

    public init() {}

    func shows(_ page: CmsPage) {
        guard self.page != page.id else { return }
        self.page = page.id
        onPage?(page.slug)
    }

    #if canImport(UIKit)
    /// Every marker standing for a block. It has two for a moment when its page is drawn another way
    /// (a page with a pinned header, once the header has been measured), and the one on its way out
    /// may be the last to have spoken.
    private var markers: [Key: NSHashTable<CmsBlockMarker>] = [:]
    /// The one a tap found. A card drawn for each row of a query has as many, and the one touched is
    /// the one meant.
    private weak var touched: CmsBlockMarker?

    private func standing(for key: Key) -> [CmsBlockMarker] {
        markers[key]?.allObjects.filter { $0.bounds.width > 0 && $0.bounds.height > 0 && $0.isInSight } ?? []
    }

    /// What has come up over the page, in the order it came: a form, and a form of that form's over it.
    private var over: [Weak] = []
    private struct Weak { weak var marker: CmsBlockMarker? }
    /// The last of them that is there. The page and what is on it stay where they were, under a sheet.
    private var front: CmsBlockMarker? { over.last { $0.marker?.isInSight == true }?.marker }

    private func lookOver() {
        over.removeAll { $0.marker?.places == nil }
        // A list's own form over it is a part of the same one.
        form = over.last { $0.marker?.form != nil && $0.marker?.isInSight == true }?.marker?.form
    }

    private func marker(of key: Key) -> CmsBlockMarker? {
        let all = standing(for: key)
        return all.first { $0 === touched } ?? all.first
    }

    /// It is on this phone now, in sight or a scroll away.
    package func isDrawn(_ key: Key) -> Bool { !standing(for: key).isEmpty }

    /// The block's marker, for what is around it (the scroll view it moves with).
    public func view(of key: Key) -> UIView? { marker(of: key) }

    /// Any block that is in a window: the way to the window the site is running in.
    package var anyView: UIView? { markers.keys.lazy.compactMap(marker).first }

    /// In the points of `space`, which holds the whole phone. Nil when the block isn't on this phone;
    /// one scrolled off it has a place outside it.
    public func frame(of key: Key, in space: UIView) -> CGRect? {
        // A part of a form may be several rows of a list, each with a marker.
        if Self.form(ofBlock: key.blockId) != nil {
            let all = standing(for: key)
            return all.isEmpty ? nil : all.map { $0.convert($0.bounds, to: space) }.reduce(CGRect.null) { $0.union($1) }
        }
        return marker(of: key).map { $0.convert($0.bounds, to: space) }
    }

    /// The innermost block of the page on screen at a point, or the item of it that is there: of those
    /// that hold the point, the smallest.
    public func block(at point: CGPoint, in space: UIView) -> Key? { find(at: point, in: space)?.key }

    /// The same, and which of the block's items is there.
    package func item(at point: CGPoint, in space: UIView) -> (key: Key, item: CmsBlockItem?)? {
        find(at: point, in: space).map { ($0.key, $0.marker.item) }
    }

    /// Of several cards drawn from one of a block's items, the one here is the one meant from now on.
    package func touch(_ point: CGPoint, in space: UIView) { touched = find(at: point, in: space)?.marker }

    /// A row that something is drawn from now, and what a text says there with its slots (`Good {timeOfDay}`) filled in. Nil is
    /// a text that says nothing there.
    package struct Drawn {
        /// Which card it is, and as what. Nil for a row that no card is drawn from.
        package var item: CmsBlockItem?
        package let row: [String: CmsJSON]
        package let reads: (String) -> String?
        /// Whether a condition holds there, as a piece of a layout asks it.
        package let holds: (CmsJSON) -> Bool
    }

    /// Each place the item is drawn: the one touched first, and the others as they stand on the page. Of a card for each kind
    /// of row, those of one `kind`. None for a block that doesn't tell.
    package func drawn(at key: Key, kind: String? = nil) -> [Drawn] {
        inOrder(key, kind).filter { $0.reads != nil }.map { marker in Drawn(item: marker.item, row: marker.row ?? [:], reads: marker.reads ?? { _ in nil }, holds: holds(on: marker.row ?? [:])) }
    }


    /// The one touched, and then the others down the page.
    private func inOrder(_ key: Key, _ kind: String?) -> [CmsBlockMarker] {
        let all = down(standing(for: key).filter { kind == nil || $0.item?.kind == kind })
        guard let first = all.first(where: { $0 === touched }) else { return all }
        return [first] + all.filter { $0 !== first }
    }

    private func down(_ all: [CmsBlockMarker]) -> [CmsBlockMarker] {
        all.map { (marker: $0, at: $0.convert($0.bounds, to: nil).origin) }.sorted { ($0.at.y.rounded(), $0.at.x) < ($1.at.y.rounded(), $1.at.x) }.map(\.marker)
    }

    /// Where each of them is, the one touched first.
    package func frames(of key: Key, kind: String?, in space: UIView) -> [CGRect] { inOrder(key, kind).map { $0.convert($0.bounds, to: space) } }

    /// The next of them down the page, or the one before, is the one meant from now on.
    package func turn(_ key: Key, kind: String?, by step: Int) {
        let all = down(standing(for: key).filter { kind == nil || $0.item?.kind == kind })
        guard !all.isEmpty else { return }
        let now = all.firstIndex { $0 === touched } ?? 0
        touched = all[(now + step + all.count) % all.count]
    }

    /// Another query's rows are asked for as a layout asks for them.
    private func holds(on row: [String: CmsJSON]) -> (CmsJSON) -> Bool {
        { [weak runtime] condition in
            CmsPrimitives.holds(condition, row: row) { slug in if case .ok(let result)? = runtime?.state(for: slug) { .ready(result.rows) } else { .loading } }
        }
    }

    /// The same for each row a query or a view has given, as a text is filled in from it. Nil while it has given nothing.
    package func drawn(from query: String, columns: [CmsJSON]? = nil) -> [Drawn]? {
        guard let runtime, case .ok(let result) = runtime.state(for: query) else { return nil }
        return result.rows.prefix(60).map { drawn(from: $0, columns: columns) }
    }

    package func drawn(from row: [String: CmsJSON], columns: [CmsJSON]? = nil) -> Drawn {
        Drawn(row: row, reads: { [weak runtime] text in
            CmsListRowLayout.fill(text, row: row) { CmsCards.presentation($0, columns: columns) }.map { runtime?.resolveTemplate($0, rowContext: row) ?? $0 }
        }, holds: holds(on: row))
    }

    /// What a text says now: in each place the item is drawn, the one touched first. For a block that doesn't tell, for each
    /// row of the queries it names.
    package func readings(of text: String, at key: Key, kind: String? = nil, queries: [String], columns: [CmsJSON]?) -> [String] {
        let drawn = drawn(at: key, kind: kind)
        if !drawn.isEmpty { return drawn.compactMap { $0.reads(text) } }
        guard runtime != nil else { return [] }
        let rows = queries.flatMap { self.drawn(from: $0, columns: columns) ?? [] }
        return (rows.isEmpty ? [self.drawn(from: [:], columns: columns)] : rows).compactMap { $0.reads(text) }
    }

    private func find(at point: CGPoint, in space: UIView) -> (key: Key, marker: CmsBlockMarker)? {
        var best: (key: Key, marker: CmsBlockMarker, depth: Int, area: CGFloat)?
        // With a form up, what is on the page under it isn't there to be touched.
        let layer = front?.over
        for key in markers.keys where key.pageId == page || Self.form(ofBlock: key.blockId) != nil {
            for marker in standing(for: key) where marker.over == layer {
                let frame = marker.convert(marker.bounds, to: space)
                guard frame.contains(point) else { continue }
                // An only item fills its block: the item is what was touched.
                let area = frame.width * frame.height - (key.item == nil ? 0 : 1), depth = Self.depth(of: key)
                if best.map({ depth > $0.depth || depth == $0.depth && area < $0.area }) ?? true { best = (key, marker, depth, area) }
            }
        }
        return best.map { ($0.key, $0.marker) }
    }

    /// How far into a form a part of it is. A box taller than the screen is larger than the page of the form it scrolls on, and is what
    /// was touched all the same.
    private static func depth(of key: Key) -> Int {
        guard key.item != nil, let list = key.list?.split(separator: ".").last else { return 0 }
        return switch list { case "steps": 1; case "sections": 2; case "items": 3; default: 4 }
    }

    fileprivate func put(_ marker: CmsBlockMarker, for key: Key) {
        let all = markers[key] ?? .weakObjects()
        guard !all.contains(marker) else { return }
        all.add(marker)
        markers[key] = all
        onChange?(key)
    }

    /// Something came up over the page, or says something else of itself.
    fileprivate func came(_ marker: CmsBlockMarker) {
        if !over.contains(where: { $0.marker === marker }) { over.append(Weak(marker: marker)) }
        lookOver()
    }

    fileprivate func moved(_ key: Key) { onChange?(key) }
    /// Put in a window, or taken out of it: a page came over the one it is on.
    fileprivate func turned() { lookOver() }

    fileprivate func take(_ marker: CmsBlockMarker, for key: Key) {
        if over.contains(where: { $0.marker === marker }) {
            over.removeAll { $0.marker === marker }
            lookOver()
        }
        guard let all = markers[key] else { return }
        all.remove(marker)
        if all.allObjects.isEmpty { markers[key] = nil }
        onChange?(key)
    }
    #else
    /// Nothing is edited where there is no UIKit.
    package func isDrawn(_ key: Key) -> Bool { false }
    #endif
}

#if canImport(UIKit)
/// Fills a block, draws nothing and takes no touches.
private struct CmsBlockMarkerView: UIViewRepresentable {
    let key: CmsBlockPlaces.Key
    var item: CmsBlockItem?
    var row: [String: CmsJSON]?
    var reads: ((String) -> String?)?
    /// What it is on, over the page, and the form that is when this stands for the whole of it.
    var over: UUID?
    var form: CmsBlockPlaces.Form?
    /// It is all there is on that, and not one of the things there.
    var isOver = false
    let places: CmsBlockPlaces

    func makeUIView(context: Context) -> CmsBlockMarker {
        let marker = CmsBlockMarker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: CmsBlockMarker, context: Context) {
        if let old = marker.key, old != key { places.take(marker, for: old) }
        marker.key = key
        marker.item = item
        (marker.row, marker.reads, marker.over, marker.form) = (row, reads, over, form)
        marker.places = places
        places.put(marker, for: key)
        marker.isOver = isOver
        if isOver { places.came(marker) }
    }

    static func dismantleUIView(_ marker: CmsBlockMarker, coordinator: ()) {
        if let key = marker.key { marker.places?.take(marker, for: key) }
    }
}

private final class CmsBlockMarker: UIView {
    var key: CmsBlockPlaces.Key?
    var item: CmsBlockItem?
    /// What it is on, over the page. Nil on the page.
    var over: UUID?
    var isOver = false
    var form: CmsBlockPlaces.Form?
    /// What it is drawn from.
    var row: [String: CmsJSON]?
    var reads: ((String) -> String?)?
    weak var places: CmsBlockPlaces?

    override func layoutSubviews() {
        super.layoutSubviews()
        if let key { places?.moved(key) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if isOver { places?.turned() }
    }

    /// A carousel lays its cards out unseen as well, one over another, to find the tallest.
    var isInSight: Bool {
        guard window != nil else { return false }
        return sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0.01 && $0.layer.opacity > 0.01 }
    }
}
#endif

private struct CmsPieceHomeKey: EnvironmentKey { static let defaultValue: String? = nil }
private struct CmsFormPlaceKey: EnvironmentKey { static let defaultValue: CmsFormPlace? = nil }
private struct CmsBlockPlacesKey: EnvironmentKey { static let defaultValue: CmsBlockPlaces? = nil }
private struct CmsPageIDKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// Set around a site that is being edited.
    var cmsBlockPlaces: CmsBlockPlaces? {
        get { self[CmsBlockPlacesKey.self] }
        set { self[CmsBlockPlacesKey.self] = newValue }
    }

    /// The design being drawn alone, set with `cmsBlockPlaces` (`CmsSpecimens`). Nil everywhere else, in the editor too.
    var cmsPieceHome: String? {
        get { self[CmsPieceHomeKey.self] }
        set { self[CmsPieceHomeKey.self] = newValue }
    }

    /// The form being drawn, set with `cmsBlockPlaces`.
    var cmsFormPlace: CmsFormPlace? {
        get { self[CmsFormPlaceKey.self] }
        set { self[CmsFormPlaceKey.self] = newValue }
    }

    /// The page being drawn, set with `cmsBlockPlaces`.
    var cmsPageID: String? {
        get { self[CmsPageIDKey.self] }
        set { self[CmsPageIDKey.self] = newValue }
    }
}

/// Says where a block is while the site is being edited. Nothing at all otherwise.
struct CmsBlockPlaceModifier: ViewModifier {
    let blockId: String
    @Environment(\.cmsBlockPlaces) private var places
    @Environment(\.cmsPageID) private var pageId
    /// A pinned block's own list holds only the room it takes (`CmsPinnedPlaceModifier`): the block is elsewhere.
    @Environment(\.cmsPinnedFlowId) private var pinnedId

    func body(content: Content) -> some View {
        if let places, let pageId, pinnedId != blockId {
            #if canImport(UIKit)
            content.background { CmsBlockMarkerView(key: .init(pageId: pageId, blockId: blockId), places: places) }
            #else
            content
            #endif
        } else {
            content
        }
    }
}

/// Says where a piece of a design is while that is drawn alone, for whoever reads it off the drawing. Nothing at all otherwise.
struct CmsPieceMark: ViewModifier {
    let mark: String
    @Environment(\.cmsPieceHome) private var home
    @Environment(\.cmsBlockPlaces) private var places

    init(_ mark: String) { self.mark = mark }

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let home, let places { content.background { CmsBlockMarkerView(key: CmsBlockPlaces.key(ofPiece: mark, of: home), places: places) } } else { content }
        #else
        content
        #endif
    }
}

/// Says where one of a block's items is while the site is being edited, inside the block's own place.
struct CmsBlockItemPlaceModifier: ViewModifier {
    let blockId: String
    /// The row it is drawn from, and what a text of its says once its slots are filled.
    var row: [String: CmsJSON]?
    var reads: ((String) -> String?)?
    /// Which it is. Asked for only while editing.
    let item: () -> CmsBlockItem?
    @Environment(\.cmsBlockPlaces) private var places
    @Environment(\.cmsPageID) private var pageId

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let places, let pageId, let item = item() {
            content.background { CmsBlockMarkerView(key: .init(pageId: pageId, blockId: blockId, item: item.index), item: item, row: row, reads: reads, places: places) }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Names the page for the blocks inside it, while the site is being edited.
struct CmsPagePlaceModifier: ViewModifier {
    let pageId: String
    @Environment(\.cmsBlockPlaces) private var places

    func body(content: Content) -> some View {
        if places == nil { content } else { content.environment(\.cmsPageID, pageId) }
    }
}

// MARK: - Forms

/// The form that boxes are drawn on, while the site is being edited.
struct CmsFormPlace: Equatable {
    let slug: String
    /// Where its boxes are kept: `inputs`, or `inputs.5.fields` for those of one thing of a list.
    var list = "inputs"
    /// The place of each in that list, by its name.
    var names: [String: Int]
    /// What it is on, over the page. Nil for one that is a part of its page.
    let over: UUID?

    static func names(_ inputs: [CmsActionInputDef]) -> [String: Int] { Dictionary(inputs.enumerated().map { ($1.name, $0) }) { first, _ in first } }
}

/// Around a form: which it is, and what is on it now. Nothing at all unless the site is being edited.
struct CmsFormMark: ViewModifier {
    /// The saved action that keeps it. Nil for one that the app makes up, which nobody can change here.
    let mutation: CmsMutationDef?
    var isOver = true
    /// The boxes it asks for as it was opened, and those of them that are on it now. Asked for only while editing.
    var asks: () -> Set<String> = { [] }
    var shows: () -> Set<String> = { [] }
    /// What its boxes hold now, and what a text of its says once its slots are filled in from them.
    var row: () -> [String: CmsJSON] = { [:] }
    var reads: ((String) -> String?)?
    /// Told what somebody picked on it, to bring that up.
    var bringsUp: CmsFormBringsUp?
    @Environment(\.cmsBlockPlaces) private var places
    @State private var id = UUID()

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let places {
            let names = CmsFormPlace.names(mutation?.action?.inputs ?? []), slug = mutation?.slug ?? ""
            let form = CmsBlockPlaces.Form(slug: slug, asks: Set(asks().compactMap { names[$0] }), shows: Set(shows().compactMap { names[$0] }), isOver: isOver)
            content
                .background { CmsBlockMarkerView(key: CmsBlockPlaces.key(ofForm: slug), row: row(), reads: reads, over: isOver ? id : nil, form: form, isOver: isOver, places: places) }
                .background { bringsUp.map { CmsFormBringsUpView(does: $0, blockId: CmsBlockPlaces.blockId(ofForm: slug)) } }
                .environment(\.cmsFormPlace, mutation == nil ? nil : CmsFormPlace(slug: slug, names: names, over: isOver ? id : nil))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct CmsFormBringsUp {
    let runtime: CmsRuntime
    let bring: (CmsBlockItem?) -> Void
}

/// Listens on each page of a form by itself. A step that is under another is not told of anything until it is on the screen again.
private struct CmsFormBringsUpView: View {
    let does: CmsFormBringsUp
    let blockId: String
    @ObservedObject private var runtime: CmsRuntime

    init(does: CmsFormBringsUp, blockId: String) {
        (self.does, self.blockId) = (does, blockId)
        runtime = does.runtime
    }

    var body: some View {
        Color.clear.onChange(of: runtime.held.flatMap { $0.blockId == blockId ? $0.item : nil }, initial: true) { _, part in does.bring(part) }.accessibilityHidden(true)
    }
}

/// The same around a plain list of an action's boxes. One thing of a list is on the form its list is on, and says so there.
struct CmsFormOfAction: ViewModifier {
    let mutation: CmsMutationDef?
    let shows: () -> Set<String>

    func body(content: Content) -> some View {
        if let mutation { content.modifier(CmsFormMark(mutation: mutation, asks: shows, shows: shows)) } else { content }
    }
}

/// Around the form of one thing of a list on a form, which stands over that: its boxes are the list's own (`fields`).
struct CmsFormItemMark: ViewModifier {
    /// The list, a box of the form it is on.
    let list: String
    let fields: [CmsActionInputDef]
    @Environment(\.cmsBlockPlaces) private var places
    @Environment(\.cmsFormPlace) private var form
    @State private var id = UUID()

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let places, let form, let index = form.names[list] {
            content
                .background { CmsBlockMarkerView(key: CmsBlockPlaces.key(ofForm: form.slug, item: index, list: form.list), item: CmsBlockItem(index: index, list: form.list), over: id, isOver: true, places: places) }
                .environment(\.cmsFormPlace, CmsFormPlace(slug: form.slug, list: "\(form.list).\(index).fields", names: CmsFormPlace.names(fields), over: id))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Says where a box of a form is, or another part of it, while the site is being edited. Nothing at all otherwise.
struct CmsFormPartPlace: ViewModifier {
    /// A box, by its name.
    var name: String?
    /// Any other part: the list it is in, from the form down (`sections`, `sections.2.items`), and its place there.
    var list: String?
    var index: Int?
    @Environment(\.cmsBlockPlaces) private var places
    @Environment(\.cmsFormPlace) private var form

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let places, let form, let index = name.map({ form.names[$0] }) ?? index {
            let list = list ?? form.list
            content.background { CmsBlockMarkerView(key: CmsBlockPlaces.key(ofForm: form.slug, item: index, list: list), item: CmsBlockItem(index: index, list: list), over: form.over, places: places) }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Says where a box is on its form while the site is being edited.
    func cmsFormBox(_ name: String) -> some View { modifier(CmsFormPartPlace(name: name)) }
    /// The same of another part of the form.
    func cmsFormPart(_ list: String, _ index: Int?) -> some View { modifier(CmsFormPartPlace(list: list, index: index)) }
}
