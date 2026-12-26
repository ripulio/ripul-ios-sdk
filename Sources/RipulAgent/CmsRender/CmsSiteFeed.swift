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
    /// Of a card for each kind of row (`cardsBy`), the kind it is drawn for.
    package var kind: String?
    /// The one of a card's looks (`variants`) it has on. Nil is its usual one.
    package var look: String?

    package init(index: Int, kind: String? = nil, look: String? = nil) {
        self.index = index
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

        package init(pageId: String, blockId: String, item: Int? = nil) {
            self.pageId = pageId
            self.blockId = blockId
            self.item = item
        }
    }

    /// Blocks that say where each of their `items` is, so that a tap picks the one touched.
    package static let itemised: Set<String> = ["cards", "linkList"]

    /// Told when a block appears, is laid out again or goes.
    public var onChange: ((Key) -> Void)?
    /// Told the slug of the page on screen when it changes. `CmsAppView` says so from its own
    /// navigation: a tab bar's pages appear and go in an order that doesn't tell.
    public var onPage: ((String) -> Void)?
    /// The page on screen.
    public private(set) var page: String?
    /// The site as it is running here: its rows and its colours.
    package internal(set) weak var runtime: CmsRuntime?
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

    private func marker(of key: Key) -> CmsBlockMarker? {
        let all = standing(for: key)
        return all.first { $0 === touched } ?? all.first
    }

    /// The block's marker, for what is around it (the scroll view it moves with).
    public func view(of key: Key) -> UIView? { marker(of: key) }

    /// Any block that is in a window: the way to the window the site is running in.
    package var anyView: UIView? { markers.keys.lazy.compactMap(marker).first }

    /// In the points of `space`, which holds the whole phone. Nil when the block isn't on this phone;
    /// one scrolled off it has a place outside it.
    public func frame(of key: Key, in space: UIView) -> CGRect? {
        marker(of: key).map { $0.convert($0.bounds, to: space) }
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

    /// What words with slots in them (`Good {timeOfDay}`) say now: in each place the item is drawn, the
    /// one touched first. For a block that doesn't tell, for each row of the queries it names.
    package func readings(of text: String, at key: Key, queries: [String], columns: [CmsJSON]?) -> [String] {
        let drawn = standing(for: key).filter { $0.reads != nil }
        if !drawn.isEmpty { return (drawn.filter { $0 === touched } + drawn.filter { $0 !== touched }).compactMap { $0.reads?(text) } }
        guard let runtime else { return [] }
        let rows = queries.flatMap { query -> [[String: CmsJSON]] in
            if case .ok(let result)? = runtime.queries[query] { Array(result.rows.prefix(60)) } else { [] }
        }
        return (rows.isEmpty ? [[:]] : rows).compactMap { row in
            CmsListRowLayout.fill(text, row: row) { CmsCards.presentation($0, columns: columns) }.map { runtime.resolveTemplate($0, rowContext: row) }
        }
    }

    private func find(at point: CGPoint, in space: UIView) -> (key: Key, marker: CmsBlockMarker)? {
        var best: (key: Key, marker: CmsBlockMarker, area: CGFloat)?
        for key in markers.keys where key.pageId == page {
            for marker in standing(for: key) {
                let frame = marker.convert(marker.bounds, to: space)
                guard frame.contains(point) else { continue }
                // An only item fills its block: the item is what was touched.
                let area = frame.width * frame.height - (key.item == nil ? 0 : 1)
                if best.map({ area < $0.area }) ?? true { best = (key, marker, area) }
            }
        }
        return best.map { ($0.key, $0.marker) }
    }

    fileprivate func put(_ marker: CmsBlockMarker, for key: Key) {
        let all = markers[key] ?? .weakObjects()
        guard !all.contains(marker) else { return }
        all.add(marker)
        markers[key] = all
        onChange?(key)
    }

    fileprivate func moved(_ key: Key) { onChange?(key) }

    fileprivate func take(_ marker: CmsBlockMarker, for key: Key) {
        guard let all = markers[key] else { return }
        all.remove(marker)
        if all.allObjects.isEmpty { markers[key] = nil }
        onChange?(key)
    }
    #endif
}

#if canImport(UIKit)
/// Fills a block, draws nothing and takes no touches.
private struct CmsBlockMarkerView: UIViewRepresentable {
    let key: CmsBlockPlaces.Key
    var item: CmsBlockItem?
    var reads: ((String) -> String?)?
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
        marker.reads = reads
        marker.places = places
        places.put(marker, for: key)
    }

    static func dismantleUIView(_ marker: CmsBlockMarker, coordinator: ()) {
        if let key = marker.key { marker.places?.take(marker, for: key) }
    }
}

private final class CmsBlockMarker: UIView {
    var key: CmsBlockPlaces.Key?
    var item: CmsBlockItem?
    var reads: ((String) -> String?)?
    weak var places: CmsBlockPlaces?

    override func layoutSubviews() {
        super.layoutSubviews()
        if let key { places?.moved(key) }
    }

    /// A carousel lays its cards out unseen as well, one over another, to find the tallest.
    var isInSight: Bool {
        guard window != nil else { return false }
        return sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0.01 && $0.layer.opacity > 0.01 }
    }
}
#endif

private struct CmsBlockPlacesKey: EnvironmentKey { static let defaultValue: CmsBlockPlaces? = nil }
private struct CmsPageIDKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// Set around a site that is being edited.
    var cmsBlockPlaces: CmsBlockPlaces? {
        get { self[CmsBlockPlacesKey.self] }
        set { self[CmsBlockPlacesKey.self] = newValue }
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

/// Says where one of a block's items is while the site is being edited, inside the block's own place.
struct CmsBlockItemPlaceModifier: ViewModifier {
    let blockId: String
    /// What a text of its says once its slots are filled.
    var reads: ((String) -> String?)?
    /// Which it is. Asked for only while editing.
    let item: () -> CmsBlockItem?
    @Environment(\.cmsBlockPlaces) private var places
    @Environment(\.cmsPageID) private var pageId

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        if let places, let pageId, let item = item() {
            content.background { CmsBlockMarkerView(key: .init(pageId: pageId, blockId: blockId, item: item.index), item: item, reads: reads, places: places) }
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
