#if os(iOS)
import Combine
import Foundation
import SwiftUI
import UIKit
import RipulCmsUI

/// A phone on the desk: which page it shows, at what size.
@MainActor
public final class SitePhone: ObservableObject, Identifiable {
    public nonisolated let id = UUID()
    @Published public var setup: RipulPhoneSetup
    /// Light, dark or as this device is, as somebody chose on it: on its menu, or with the site's own setting. Nil is
    /// as the site starts. Each phone is a device of its own, so it changes this one alone.
    @Published public var look: CmsColorMode?
    /// Light or dark as the site is held to it there, whether it starts so or somebody chose: nil once it follows the device.
    @Published var worn: ColorScheme?
    /// What its screen is told. Nil follows the app.
    var isDark: Bool? { (worn ?? look?.forcedColorScheme).map { $0 == .dark } }
    /// The site in another theme on this phone alone, as raw JSON; nil draws the draft's.
    @Published public var theme: CmsJSON?
    /// Its top left corner on the desk, in points at full size.
    @Published public var origin = CGPoint.zero
    /// The page on screen now. It starts as the one asked for and follows taps in the phone.
    @Published public fileprivate(set) var pageId: String
    let firstPageSlug: String
    let places: CmsBlockPlaces
    /// Where what the site opens over everything is drawn, on an iPhone. On a Mac the phone is a window, which keeps that to itself.
    let layer = RipulPhoneLayer()
    let controller: CmsAppController
    /// Holds the phone's screen at its full size, and a view over the page that takes no touches:
    /// lines and rings go on it, in the phone's own points. Both nil until it is on screen.
    weak var glass: UIView?
    weak var overlay: UIView?
    /// Its live screen on an iPhone, kept by whatever shows it (`SitePhoneFrame`).
    weak var screen: UIViewController?
    /// It is in the window over the app, and not on its desk (`SitePhoneFloat`).
    @Published var isFloating = false

    init(pageId: String, slug: String, setup: RipulPhoneSetup, look: CmsColorMode? = nil) {
        self.pageId = pageId
        firstPageSlug = slug
        self.setup = setup
        self.look = look
        places = CmsBlockPlaces()
        #if !targetEnvironment(macCatalyst)
        places.layer = layer
        #endif
        controller = CmsAppController()
    }

    /// The app this is running in, on the page it is showing: no phone of the desk's, but the same to work on.
    init(app: CmsSiteOverlay, pageId: String) {
        self.pageId = pageId
        firstPageSlug = ""
        setup = RipulPhoneSetup()
        places = app.places
        controller = app.controller ?? CmsAppController()
    }
}

/// A site open for work: the draft, the phones showing it, and which one is in hand.
@MainActor
public final class SiteWorkspace: ObservableObject {
    public let editor: SiteEditor
    /// The site as the list has it.
    var site: SiteSummary?
    /// Its own page is there, on whichever of the app's screens.
    var hasDesk = false
    public let catalogue: SiteBlockCatalogue
    /// Whose rows the phones show, and as whom (`SiteShowing.swift`).
    let showing: SiteShowing
    /// The app the site is edited in, when that is the app running it (`SiteAppEditing`). It draws the draft itself.
    let app: CmsSiteOverlay?

    @Published public private(set) var phones: [SitePhone] = []
    @Published public var activeID: SitePhone.ID?
    /// The ways of working on a site, in the switch's order.
    let tools: [any SiteTool] = [SiteBlocksTool(), SiteThemeTool()]
    /// The one in hand. Nil: the phones work as the app does.
    @Published private(set) var tool: (any SiteTool)?
    /// Its panel is up, on an iPhone. A tool raises it when something is picked.
    @Published var showsPanel = false
    /// Where on the screen what covers the page's foot begins: that panel, or a keyboard. Nil with neither.
    @Published var panelTop: CGFloat?
    /// What was seen of the picked thing on the page (`SitePicking.swift`).
    @Published var seen: SiteSeen?
    /// Where the last tap was, in its phone's own points.
    @Published var touched: CGPoint?
    /// Words to put the keyboard in: a tap on those already picked.
    @Published var types: [SiteKey]?
    /// The keyboard is up, so words tapped next are to be typed over too.
    var isTyping = false
    /// A block is being chosen, to go here.
    @Published var adds: SiteAddition?
    /// The sheet that is up: the bar over the page asks for one as the page itself does.
    @Published var sheet: SitePanel?
    /// The name of a new page is being asked for (`SiteNewPage`).
    @Published var isNamingPage = false
    /// Several phones at once, each smaller, on an iPhone.
    @Published var isWide = false { didSet { if isWide != oldValue { together() } } }
    /// What is done on one of them is done on the others (`SitePhoneSync`).
    @Published var isTogether = false { didSet { if isTogether != oldValue { together() } } }
    private(set) var sync: SitePhoneSync?
    private func together() {
        #if targetEnvironment(macCatalyst)
        let isOn = isTogether && phones.count > 1
        #else
        let isOn = isTogether && isWide
        #endif
        guard isOn != (sync != nil) else { return }
        sync?.end()
        sync = isOn ? SitePhoneSync(self) : nil
    }
    /// One phone fills an iPhone's screen, and everything around it is out of the way.
    @Published var isFilled = false
    /// The pages, or what the tool in hand lists, in a sheet.
    @Published var lists: SitePhoneList?
    /// The live site as it was before it was published from here, to go back to.
    @Published var undoes: SiteVersion?
    /// Something that was asked for and didn't happen.
    @Published var problem: String?
    /// Whose pages these are has been read (`borrowsFrom`).
    @Published var saidWhose = false

    private var lastTool: String?
    /// Take up the tool that was put down, after using the app for a moment.
    func carryOn() { use(lastTool ?? tools.first?.id) }

    /// Take a tool in hand by its id, or none.
    func use(_ id: String?) {
        let next = borrowsFrom == nil ? tools.first { $0.id == id } : nil
        guard next?.id != tool?.id else { return }
        if let tool { lastTool = tool.id }
        tool?.ended(self)
        showsPanel = false
        tool = next
        // The app asks who it is before it is used. Whoever takes up a tool has come for the pages.
        if next == nil { showing.ask() } else { showing.skip() }
        next?.began(self)
        phones.filter { $0.overlay != nil }.forEach { next?.appeared($0, in: self) }
    }

    /// The site these pages belong to, when this one only shows them (a wrapper). They are looked
    /// at here and changed there.
    public let borrowsFrom: SiteSummary?

    public var active: SitePhone? { phones.first { $0.id == activeID } ?? phones.first }

    private let snapshots = SiteSnapshots()
    /// The site as it was last drawn.
    private(set) var drawnSite: CmsSiteSnapshot?
    private var watching: [AnyCancellable] = []
    private var drawing: Task<Void, Never>?
    private var isWaiting = false
    private var trying: Task<Void, Never>?

    init(editor: SiteEditor, catalogue: SiteBlockCatalogue, clientConfig: CmsClientConfig, siteKey: CmsSiteKeySummary? = nil,
         membership: CmsPortalMembership? = nil, visitorKey: String? = nil, doors: [SiteDoor] = [], freshToken: @escaping () async -> String? = { nil },
         borrowsFrom: SiteSummary? = nil, app: CmsSiteOverlay? = nil) {
        self.editor = editor
        self.app = app
        self.borrowsFrom = borrowsFrom
        tool = borrowsFrom == nil ? tools.first : nil
        self.catalogue = catalogue
        var config = clientConfig
        // The rows a phone shows are the ones this site key's rules allow, as on the site itself.
        config.siteKeyId = siteKey?.id
        // Nothing is for sale here, so a site that sells is drawn, and tried, with samples.
        config.selling = .samples()
        showing = SiteShowing(cmsId: editor.readsFrom, config: config, key: siteKey?.publishableKey, visitorKey: visitorKey, membership: membership, doors: doors, freshToken: freshToken)
        showing.site = { [weak self] in self?.drawnSite }
        editor.$document.removeDuplicates().sink { [weak self] site in self?.draw(site) }.store(in: &watching)
        editor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
        editor.$document.map(\.pageIds).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] in self?.leavePages(notIn: $0) }.store(in: &watching)
    }

    /// A page that was deleted, or a new one undone, takes its phones with it. The last phone goes home.
    private func leavePages(notIn ids: [String]) {
        for phone in phones where !ids.contains(phone.pageId) {
            if phones.count > 1 { close(phone) }
            else if let home = pages.first(where: \.isHome) ?? pages.first { phone.controller.open(pageSlug: home.slug) }
        }
    }

    /// Put the site on every phone. Changes faster than it can be drawn skip to the latest.
    private func draw(_ site: SiteDocument) {
        guard drawing == nil else { isWaiting = true; return }
        drawing = Task { [weak self, snapshots] in
            let snapshot = await snapshots.snapshot(of: site)
            guard let self else { return }
            drawnSite = snapshot
            if let app { app.draw(snapshot) } else { showing.run.feed.show(snapshot) }
            drawing = nil
            if isWaiting { isWaiting = false; draw(editor.document) }
        }
    }

    /// Once the phones show the site as it is now.
    func drawn() async {
        while let drawing { await drawing.value }
        await Task.yield()
    }

    // MARK: - Pages

    /// A page as the lists show it.
    public struct Page: Identifiable, Equatable, Sendable {
        public let id: String
        public let slug: String
        public let title: String
        /// The tab that opens it.
        public let symbol: String?
        public let isHome: Bool
        /// The frame around the other pages: its tab bar and menus.
        public let isShell: Bool
        public let needsSignIn: Bool
    }

    /// The tabs' pages first, in their order, then the rest as the site keeps them.
    public var pages: [Page] {
        let site = editor.document
        let tabs = site.tabs
        let home = site.json.string("landingPageId"), shell = site.json.string("shellPageId")
        let all = site.rawPages.compactMap(\.objectValue).compactMap { page -> Page? in
            guard let id = page.string("id"), let slug = page.string("slug") else { return nil }
            let title = page.string("title") ?? ""
            return Page(id: id, slug: slug, title: title.isEmpty ? slug : title, symbol: tabs.first { $0.pageSlug == slug }.flatMap { CmsNavIcon.symbol(for: $0.symbol) },
                        isHome: id == home, isShell: id == shell, needsSignIn: page.bool("requiresAuth") != false && page["requiredRoles"] == nil)
        }
        let order = Dictionary(tabs.enumerated().compactMap { index, tab in tab.pageSlug.map { ($0, index) } }, uniquingKeysWith: { first, _ in first })
        return all.enumerated().sorted { a, b in
            let x = order[a.element.slug] ?? Int.max, y = order[b.element.slug] ?? Int.max
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
    }

    public func page(_ id: String?) -> Page? { id.flatMap { id in pages.first { $0.id == id } } }

    // MARK: - Phones

    /// The Mac desk's visible viewport (inside its margins) and zoom level, used for multi-row phone grid layout.
    var deskViewport: CGSize = .zero
    var deskZoom: CGFloat = 1
    /// True once a phone has been dragged manually on the desk; cleared when arranged back into a grid.
    var hasCustomDeskLayout = false

    /// Put a page on a phone of its own, beside the others, and take it in hand.
    @discardableResult
    public func open(_ page: Page, on setup: RipulPhoneSetup? = nil) -> SitePhone {
        let phone = SitePhone(pageId: page.id, slug: page.slug, setup: setup ?? active?.setup ?? RipulPhoneSetup(), look: active?.look)
        phone.origin = SiteDeskLayout.spot(beside: phones.map(\.frame), for: phone.setup.size)
        take(phone)
        if !hasCustomDeskLayout, phones.count > 1, deskViewport.width > 0, deskViewport.height > 0 {
            arrangeGrid(at: deskZoom)
        }
        return phone
    }

    /// The app this is running in, as the one phone there is.
    func openApp(_ app: CmsSiteOverlay) -> SitePhone {
        let home = pages.first(where: \.isHome) ?? pages.first
        let phone = SitePhone(app: app, pageId: app.places.page ?? home?.id ?? "")
        take(phone)
        // Nothing of Sites' own draws it: a theme tried on it is the app's to wear.
        phone.$theme.dropFirst().removeDuplicates().sink { [weak self, weak app] json in
            self?.trying?.cancel()
            guard let json else { app?.theme = nil; return }
            self?.trying = Task {
                let theme = await SiteSnapshots.themes.theme(json)
                if !Task.isCancelled { app?.theme = theme }
            }
        }.store(in: &watching)
        return phone
    }

    private func take(_ phone: SitePhone) {
        phone.places.onPage = { [weak self, weak phone] slug in
            guard let phone, let id = self?.editor.document.page(slug: slug)?.string("id"), phone.pageId != id else { return }
            phone.pageId = id
        }
        phones.append(phone)
        activeID = phone.id
        together()
        #if !targetEnvironment(macCatalyst)
        // Side by side they are drawn to one scale. A Mac's desk sizes each by itself, at every point of a drag.
        phone.$setup.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
        #endif
        phone.$pageId.dropFirst().receive(on: RunLoop.main).sink { [weak self, weak phone] _ in
            if let phone { self?.turnedPage(on: phone) }
        }.store(in: &watching)
    }

    /// A tap in a phone moved it to another page: the lists follow, and what was picked on the page before is let go.
    private func turnedPage(on phone: SitePhone) {
        objectWillChange.send()
        guard phone.id == active?.id, let selection = editor.selection, selection.pageId != phone.pageId,
              page(selection.pageId)?.isShell != true else { return }
        editor.selection = nil
    }

    /// Show a page in the phone in hand, or on a new one when there is none.
    public func show(_ page: Page) {
        guard let active else { open(page); return }
        if active.pageId != page.id { active.controller.open(pageSlug: page.slug) }
        activeID = active.id
    }

    /// The same page on a phone of each size sold now, arranged in a grid that fits the desk.
    public func openEverySize(of page: Page) {
        let missing = RipulPhone.sizes.filter { model in !phones.contains { $0.pageId == page.id && $0.setup.phone == model && $0.setup.custom == nil && !$0.setup.isTurned } }
        for model in missing { open(page, on: RipulPhoneSetup(phone: model)) }
        if !hasCustomDeskLayout, phones.count > 1, deskViewport.width > 0, deskViewport.height > 0 {
            arrangeGrid()
        }
    }

    /// The one beside it is in hand next.
    public func close(_ phone: SitePhone) {
        guard let place = phones.firstIndex(where: { $0.id == phone.id }) else { return }
        #if !targetEnvironment(macCatalyst)
        if phone.isFloating { SitePhoneFloat.shared.end() }
        #endif
        phones.remove(at: place)
        if activeID == phone.id { activeID = phones.isEmpty ? nil : phones[min(place, phones.count - 1)].id }
        if !hasCustomDeskLayout, phones.count > 1, deskViewport.width > 0, deskViewport.height > 0 {
            arrangeGrid(at: deskZoom)
        } else if phones.count <= 1 {
            phones.first?.origin = .zero
            hasCustomDeskLayout = false
        }
        together()
    }

    /// Close every phone except the active one, returning to a single phone.
    public func keepOnlyActivePhone() {
        guard let keep = active else { return }
        let others = phones.filter { $0.id != keep.id }
        for phone in others {
            #if !targetEnvironment(macCatalyst)
            if phone.isFloating { SitePhoneFloat.shared.end() }
            #endif
        }
        phones = [keep]
        activeID = keep.id
        keep.origin = .zero
        hasCustomDeskLayout = false
        together()
    }

    /// Arrange the open phones into a balanced multi-row grid for the current desk viewport and optional zoom.
    @discardableResult
    func arrangeGrid(at zoom: CGFloat? = nil, ordered: [SitePhone]? = nil) -> Bool {
        let list = ordered ?? phones
        guard !list.isEmpty else { return false }
        let origins = SiteDeskLayout.grid(sizes: list.map(\.setup.size), in: deskViewport, zoom: zoom)
        var changed = false
        for (phone, origin) in zip(list, origins) {
            if abs(phone.origin.x - origin.x) > 0.5 || abs(phone.origin.y - origin.y) > 0.5 {
                phone.origin = origin
                changed = true
            }
        }
        return changed
    }

    /// Arrange the phones into a neat grid in reading order (top-to-bottom, left-to-right).
    public func tidy() {
        hasCustomDeskLayout = false
        let band = SiteDeskLayout.rowGap
        let ordered = phones.sorted { a, b in
            let rowA = Int((a.origin.y / band).rounded())
            let rowB = Int((b.origin.y / band).rounded())
            return rowA == rowB ? a.origin.x < b.origin.x : rowA < rowB
        }
        if deskViewport.width > 0, deskViewport.height > 0 {
            arrangeGrid(ordered: ordered)
        } else {
            var x: CGFloat = 0
            for phone in ordered {
                phone.origin = CGPoint(x: x, y: 0)
                x += phone.setup.size.width + SiteDeskLayout.gap
            }
        }
    }

    // MARK: - What the settings offer

    public struct Colour { let name: String, label: String, colour: Color }

    /// The theme's colours by the names a page uses, as the phone in hand resolves them.
    var colours: [Colour] {
        guard let runtime = active?.places.runtime else { return [] }
        let roles = [("color.primary", "Primary"), ("color.secondary", "Secondary"), ("color.text.primary", "Text"), ("color.text.secondary", "Muted text"),
                     ("color.background", "Background"), ("color.paper", "Paper"), ("color.divider", "Divider")]
        let own = runtime.theme.ownColourNames.map { ($0, SiteFieldShape.words(String($0.dropFirst($0.hasPrefix("color.") ? 6 : 0)))) }
        return (roles + own).compactMap { name, label in runtime.color(name).map { Colour(name: name, label: label, colour: $0) } }
    }

    /// One of the theme's, by its role alone.
    func colour(ofRole role: String) -> Colour? {
        guard CmsPaletteRole(rawValue: role) != nil, let runtime = active?.places.runtime else { return nil }
        return (runtime.color("color.\(role)") ?? runtime.color("color.\(role).primary")).map { Colour(name: role, label: SiteFieldShape.words(role), colour: $0) }
    }

    /// The columns of a query, from the rows any phone has loaded.
    func columns(of query: String) -> [String] {
        for runtime in phones.compactMap(\.places.runtime) {
            if case .ok(let result) = runtime.queries[query], let row = result.rows.first { return row.keys.sorted() }
        }
        return []
    }

    func title(of ref: SiteBlockRef) -> String {
        guard let block = editor.document.block(ref) else { return "" }
        return SiteDocument.title(block, type: catalogue[block.string("type") ?? ""])
    }

}

extension SitePhone {
    var frame: CGRect { CGRect(origin: origin, size: setup.size) }

    /// The size of its screen. The app this is running in has a screen of its own, whatever model it would be.
    var size: CGSize { glass?.bounds.size ?? setup.size }

    /// The innermost block at a point of the phone's screen.
    func block(at point: CGPoint) -> SiteBlockRef? {
        glass.flatMap { places.block(at: point, in: $0) }.map { SiteBlockRef(pageId: $0.pageId, blockId: $0.blockId) }
    }

    /// The block there, and which of its items.
    func item(at point: CGPoint) -> (block: SiteBlockRef, item: CmsBlockItem?)? {
        glass.flatMap { places.item(at: point, in: $0) }.map { (SiteBlockRef(pageId: $0.key.pageId, blockId: $0.key.blockId), $0.item) }
    }

    /// The same, for a tap: of several cards one template draws, the one touched is the one outlined.
    func pick(at point: CGPoint) -> (block: SiteBlockRef, item: CmsBlockItem?)? {
        if let glass { places.touch(point, in: glass) }
        return item(at: point)
    }

    /// Where a block, or one of its items, is on the phone's screen, or would be if it weren't scrolled off it.
    func frame(of ref: SiteBlockRef, item: Int? = nil) -> CGRect? {
        glass.flatMap { places.frame(of: .init(pageId: ref.pageId, blockId: ref.blockId, item: item), in: $0) }
    }

    /// Everything written on the screen, but for what a tool wrote over it.
    func words() -> [SiteSight.Seen] {
        guard let glass else { return [] }
        let wasHidden = overlay?.isHidden ?? false
        overlay?.isHidden = true
        defer { overlay?.isHidden = wasHidden }
        return SiteInk.words(on: glass)
    }

    /// iOS's own bar, with the page's title in it.
    private var bar: UINavigationBar? {
        func find(_ view: UIView) -> UINavigationBar? {
            if view.isHidden || view.alpha < 0.01 { return nil }
            if let bar = view as? UINavigationBar { return bar }
            // The last is the one in front.
            return view.subviews.reversed().lazy.compactMap(find).first
        }
        return glass.flatMap(find)
    }

    var barFrame: CGRect? { bar.flatMap { bar in glass.map { bar.convert(bar.bounds, to: $0) } } }

    /// On that bar, and not on a button of it.
    func isOnBar(_ point: CGPoint) -> Bool {
        var view = glass?.hitTest(point, with: nil)
        while let here = view {
            if here is UINavigationBar { return true }
            view = here.superview
        }
        return false
    }

    /// The phone's screen as it is now, without what a tool drew over it. Nil when it isn't on screen.
    func picture(scale: CGFloat = 2) -> UIImage? {
        // On a Mac the glass is the phone's own window, and a window is in no other.
        guard let glass, (glass as? UIWindow ?? glass.window) != nil else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let wasHidden = overlay?.isHidden ?? false
        overlay?.isHidden = true
        defer { overlay?.isHidden = wasHidden }
        return UIGraphicsImageRenderer(bounds: glass.bounds, format: format).image { _ in glass.drawHierarchy(in: glass.bounds, afterScreenUpdates: true) }
    }
}
#endif
