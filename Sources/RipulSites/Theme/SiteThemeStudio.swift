#if os(iOS)
import Combine
import Observation
import SwiftUI
import RipulAgent

/// The theme editor's own state: what is picked, how far a change to it reaches, and the changes made.
///
/// Every change goes through `SiteEditor`, so it shares the site's one draft and one undo.
@MainActor @Observable
final class SiteThemeStudio {
    /// Something picked: one of the things the theme colours, or one of its colours.
    enum Pick: Hashable, Sendable {
        case item(String), colour(String)
    }

    /// What a change is made to: the thing picked alone, or the colour it has, wherever that is used.
    enum Reach: Hashable, Sendable { case item, colour }

    /// The draft's theme, from each colour to all that follows it, in the mode the phone in hand is in.
    private(set) var map = SiteThemeMap(theme: nil)
    /// The same for the list, which stays as it was while a slider is in hand: a colour on its way round the
    /// wheel goes through every family, and its row would go with it.
    private(set) var listed = SiteThemeMap(theme: nil)
    /// The row of what is picked, by the name it has there.
    private(set) var pickedRow: Pick?
    /// Where the site names each. Nil until it has been read.
    private(set) var uses: SiteThemeUses?
    private(set) var isDark = false
    /// The theme people have now, to look at. Nil until it has been read.
    private(set) var live: CmsJSON?
    /// The one the draft was made from. Others may have changed the live one since, and that is not the draft's doing.
    private(set) var before: CmsJSON?
    /// The draft they were read for.
    @ObservationIgnored private var readFor: String?
    /// What the draft changes.
    private(set) var changes: [SiteThemeChange] = []
    /// The colours and items among them, by id.
    private(set) var changed: Set<String> = []

    private(set) var pick: Pick?
    /// Goes up with each new pick, and not when a picked colour is given another value.
    private(set) var turn = 0
    /// What the thing picked on a phone lies on, nearest first.
    private(set) var behind: [String] = []
    /// A tap found nothing of the theme's: the block that was there, if any.
    private(set) var missed: Missed?
    struct Missed: Equatable { let block: SiteBlockRef? }
    var reach = Reach.item { didSet { if reach != oldValue { aim = nil; onShow() } } }

    /// What is up over the panel.
    enum Sheet: String, Identifiable { case versions, changes; var id: String { rawValue } }
    var sheet: Sheet?

    /// Pointed at in the list: lit up on every phone.
    private(set) var lit: Pick?
    /// Under the pointer on a phone: marked in the list.
    var under: String?
    /// A slider is in hand. Nothing is drawn over the phones, so the colour can be seen for itself.
    private(set) var isAdjusting = false
    /// The phones show the live theme, for as long as someone holds the button.
    private(set) var showsLive = false

    @ObservationIgnored private let editor: SiteEditor
    @ObservationIgnored private weak var workspace: SiteWorkspace?
    /// Told when what is drawn over the phones should change.
    @ObservationIgnored var onShow: () -> Void = {}
    /// The phone a set of things shows best on, with where on it they are: one in the light, in the dark, or either.
    @ObservationIgnored var find: (Set<String>, SiteThemeChange.Mode) -> (phone: SitePhone, pieces: [SiteColourPicture.Piece])? = { _, _ in nil }

    @ObservationIgnored private var watching: Set<AnyCancellable> = []
    @ObservationIgnored private var drawn: SiteDocument?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var comparing: Task<Void, Never>?
    @ObservationIgnored private var aim: Aim?
    /// A colour being mixed: on the phones, and not in the draft yet.
    @ObservationIgnored private var mixed: Painting?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    /// Shows a colour being mixed on every phone at once, without drawing them again. False when they can't
    /// yet. Nil: the phones have it themselves now.
    @ObservationIgnored var onMix: (CmsRGBA?) -> Bool = { _ in false }
    @ObservationIgnored private var trying: Task<Void, Never>?
    @ObservationIgnored private var wanted: (turn: Int, theme: CmsJSON?) = (0, nil)
    @ObservationIgnored private var isEditing = false
    /// The items that had the picked colour directly, to find it by when an undo gives it another value.
    @ObservationIgnored private var holders: [String] = []

    init(workspace: SiteWorkspace) {
        self.workspace = workspace
        editor = workspace.editor
    }

    // MARK: - Awake while the tool is in hand

    func wake() {
        guard watching.isEmpty else { return }
        editor.$document.sink { [weak self] in self?.follow($0) }.store(in: &watching)
        editor.$draft.removeDuplicates { $0?.id == $1?.id }.receive(on: RunLoop.main).sink { [weak self] draft in self?.readLive(draft) }.store(in: &watching)
        workspace?.$activeID.receive(on: RunLoop.main).sink { [weak self] _ in self?.seeMode() }.store(in: &watching)
    }

    func sleep() {
        settle()
        hold(false)
        watching = []
        reading?.cancel()
        comparing?.cancel()
        (lit, under, isAdjusting) = (nil, nil, false)
    }

    /// Light or dark, as the phone in hand is drawn.
    func seeMode() {
        let dark = workspace?.active?.places.runtime?.theme.isDark ?? false
        guard dark != isDark else { return }
        isDark = dark
        aim = nil
        map = SiteThemeMap(theme: editor.document.themeJSON, dark: dark)
        list()
        compareSoon()
    }

    private func follow(_ site: SiteDocument) {
        let theme = site.themeJSON
        if drawn == nil || theme != drawn?.themeJSON {
            if !isEditing { (aim, mixed) = (nil, nil); _ = onMix(nil) }  // an undo, or someone else's change
            map = SiteThemeMap(theme: theme, dark: isDark)
            keepPick()
            list()
            compareSoon()
            onShow()
        }
        let parts = ["pages", "mutations", "functions", "queries", "views", "columnViews", "cardViews", "widgets"]
        if uses == nil || parts.contains(where: { site.json[$0] != drawn?.json[$0] }) { countUses(site) }
        drawn = site
        seeLive(site)
    }

    /// What is picked, where an undo or someone else's change has left it.
    private func keepPick() {
        switch pick {
        case .item(let id) where map.item(id) == nil: pick = nil
        case .colour(let id) where map.colour(id) == nil: pick = holders.lazy.compactMap { [map] in map.colour(of: $0) }.first.map { Pick.colour($0.id) }
        default: break
        }
        if case .colour(let id) = pick { holders = map.colour(id)?.followers.map(\.item.id) ?? [] }
    }

    private func list() {
        guard !isAdjusting else { return }
        if listed != map { listed = map }
        if pickedRow != pick { pickedRow = pick }
    }

    private func countUses(_ site: SiteDocument) {
        reading?.cancel()
        reading = Task { [weak self, isFirst = uses == nil] in
            if !isFirst { try? await Task.sleep(for: .seconds(1)) }  // someone may be typing
            guard !Task.isCancelled else { return }
            let uses = await Task.detached(priority: .utility) { SiteThemeUses(site) }.value
            if !Task.isCancelled { self?.uses = uses }
        }
    }

    /// With no draft and nothing to undo, what is open is the live site itself: also just after a publish,
    /// going back from one, or throwing a draft away.
    private func seeLive(_ site: SiteDocument) {
        let theme = Self.theme(of: site)
        guard editor.draft == nil, !editor.canUndo, live != theme || before != theme else { return }
        (live, before) = (theme, theme)
        compareSoon()
    }

    /// A draft is made from the live site as it is by then, which others may have changed since it was opened here.
    private func readLive(_ draft: SiteDraft?) {
        if draft == nil { seeLive(editor.document) }
        guard before == nil || (draft != nil && draft?.id != readFor) else { return }
        readFor = draft?.id
        Task { [weak self, editor] in
            let start = try? await editor.beforeDraft()
            var now = start
            // The live one is the same, unless somebody has published since.
            if start == nil || draft?.isBehind == true { now = (try? await editor.live()) ?? start }
            guard let now, let self, editor.draft?.id == draft?.id else { return }
            (live, before) = (Self.theme(of: now), Self.theme(of: start ?? now))
            compareSoon()
        }
    }

    /// A site with no theme yet has an empty one, not one still to be read.
    private static func theme(of site: SiteDocument) -> CmsJSON { site.themeJSON ?? .object([:]) }

    private func compareSoon() {
        comparing?.cancel()
        comparing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, let before else { return }
            let draft = editor.document.themeJSON
            let found = await Task.detached(priority: .userInitiated) { SiteThemeChange.between(before, draft) }.value
            guard !Task.isCancelled else { return }
            changes = found
            changed = Set(found.compactMap { change -> String? in
                switch change.what {
                case .colour(let name, _, _): return name
                case .link(let item, _, _): return item.id
                case .added(let name, let item), .removed(let name, let item): return item?.id ?? name
                case .other: return nil
                }
            })
        }
    }

    // MARK: - Picking

    func take(_ pick: Pick?, behind: [String] = []) {
        settle()
        self.pick = pick
        self.behind = behind
        (missed, aim, lit, holders) = (nil, nil, nil, [])
        reach = .item
        turn += 1
        keepPick()
        list()
        onShow()
    }

    func miss(_ block: SiteBlockRef?) {
        take(nil)
        missed = Missed(block: block)
    }

    func light(_ pick: Pick?) {
        guard lit != pick else { return }
        lit = pick
        onShow()
    }

    func adjust(_ isAdjusting: Bool) {
        guard self.isAdjusting != isAdjusting else { return }
        self.isAdjusting = isAdjusting
        if !isAdjusting { settle() }
        list()
        onShow()
    }

    /// Show the live theme on every phone while a button is held.
    func hold(_ showsLive: Bool) {
        guard self.showsLive != showsLive else { return }
        self.showsLive = showsLive
        workspace?.phones.forEach { $0.theme = showsLive ? live : nil }
        onShow()
    }

    /// Everything that changes with something: itself, and all that follows it.
    func ids(of pick: Pick?) -> Set<String> {
        switch pick {
        case .item(let id), .colour(let id): return Set(map.changes(with: id).map(\.id))
        case nil: return []
        }
    }

    func title(of pick: Pick) -> String {
        switch pick {
        case .item(let id): return map.item(id)?.title ?? id
        case .colour(let id): return map.colour(id)?.title ?? id
        }
    }

    func css(of pick: Pick) -> String? {
        switch pick {
        case .item(let id): return map.css(of: id)
        case .colour(let id): return map.colour(id)?.css
        }
    }

    /// The colour a change reaches everything through: the one picked, or the one the picked item has.
    var colour: SiteThemeMap.Colour? {
        switch pick {
        case .item(let id): return map.colour(of: id)
        case .colour(let id): return map.colour(id)
        case nil: return nil
        }
    }

    /// Everything a colour mixed now would be given to.
    var mixes: Set<String> {
        guard case .item(let id) = pick, reach == .colour, let colour = map.colour(of: id) else { return ids(of: pick) }
        return ids(of: .colour(colour.id))
    }

    /// The colour everything has now, as `0x6F2D80`.
    var colours: [String: UInt32] {
        Dictionary(uniqueKeysWithValues: map.allItems.compactMap { item in
            map.css(of: item.id).flatMap { CmsRGBA(css: $0) }.map { c in (item.id, UInt32((c.r * 255).rounded()) << 16 | UInt32((c.g * 255).rounded()) << 8 | UInt32((c.b * 255).rounded())) }
        })
    }

    /// "9 things, 143 places": how much changes with an item or a colour, and how much of that the site names.
    func words(reachOf id: String) -> String {
        let all = map.changes(with: id), places = uses?.count(all.map(\.id)) ?? 0
        let things = all.count == 1 ? "1 thing" : "\(all.count) things"
        return places == 0 ? things : things + (places == 1 ? ", 1 place" : ", \(places) places")
    }

    // MARK: - Changing

    /// What a new value is given to. Settled when the change begins: a slider passes other colours on its
    /// way, and must not take hold of them.
    private enum Aim { case named(String), items([String]), own(item: String, name: String) }

    private func settledAim() -> Aim? {
        if let aim { return aim }
        func whole(_ colour: SiteThemeMap.Colour?) -> Aim? {
            colour.map { colour in colour.name.map(Aim.named) ?? .items(colour.followers.map(\.item.id)) }
        }
        switch pick {
        case nil: return nil
        case .colour(let id): return whole(map.colour(id))
        case .item(let id):
            guard let item = map.item(id) else { return nil }
            let now = map.colour(of: id)
            if reach == .colour { return whole(now) }
            guard map.colours.contains(where: { $0.name != nil }) else { return .items([id]) }
            // Its own already, in light and in dark: that one changes.
            let theme = editor.document.themeJSON
            if item.isSet, let name = now?.name, item.link == name, [false, true].allSatisfy({ dark in
                (SiteThemeMap(theme: theme, dark: dark).colour(name)?.everything ?? []).allSatisfy { $0.id == id }
            }) { return .named(name) }
            let taken = Set(map.colours.compactMap(\.name) + map.allItems.map(\.id))
            return .own(item: id, name: SiteDocument.newName(like: now?.name ?? item.key, "", taken: taken))
        }
    }

    private struct Painting {
        let name: String
        /// Changes to one thing in a row are one step of undo.
        let field: String
        let change: (inout SiteDocument) -> Bool
    }

    private func painting(_ css: String) -> Painting? {
        guard let colour = CmsRGBA(css: css)?.css, let aim = settledAim() else { return nil }
        self.aim = aim
        let dark = isDark
        switch aim {
        case .named(let name): return Painting(name: "Change \(name)", field: name) { $0.recolour(name, to: colour) }
        case .items(let items):
            if case .colour = pick { holders = items }
            return Painting(name: "Change \(pick.map { title(of: $0) } ?? "Colour")", field: items.joined()) { $0.paint(items, colour, dark: dark) }
        case .own(let item, let name): return Painting(name: "Change \(title(of: .item(item)))", field: item) { $0.giveOwn(item, name, colour, dark: dark) }
        }
    }

    /// Give what is picked another colour.
    func paint(_ css: String) {
        guard let painting = painting(css) else { return }
        (mixed, resting) = (nil, nil)
        edit(painting.name, field: painting.field, painting.change)
    }

    /// The same as a slider moves: on the phones at every step, and in the draft once it is let go or rests.
    func mix(_ css: String) {
        guard let painting = painting(css) else { return }
        mixed = painting
        var site = editor.document
        _ = painting.change(&site)
        map = SiteThemeMap(theme: site.themeJSON, dark: isDark)
        keepPick()
        drawing?.cancel()
        // Every frame when the phones can show it by itself, and drawn for real when the slider rests: what is
        // written on it may need to be dark now, and a shade that follows it is worked out again.
        if onMix(CmsRGBA(css: css)) {
            drawing = Task { [weak self, theme = site.themeJSON] in
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled { self?.put(theme) }
            }
        } else {
            put(site.themeJSON)
        }
        resting?.cancel()
        guard !isAdjusting else { return }
        resting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self?.settle() }
        }
    }

    /// What has been mixed so far goes in the draft.
    private func settle() {
        guard let painting = mixed else { return }
        resting?.cancel()
        drawing?.cancel()
        mixed = nil
        let before = editor.document
        defer {
            // The phones keep the mixed colour over them until they have drawn it themselves.
            drawing = Task { [weak self, workspace] in
                await workspace?.drawn()
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { _ = self?.onMix(nil) }
            }
        }
        edit(painting.name, field: painting.field, painting.change)
        // Mixed back to what it was: nothing to save, but the phones wear the last step.
        if editor.document == before { map = SiteThemeMap(theme: before.themeJSON, dark: isDark); keepPick(); put(before.themeJSON) } else { trying?.cancel(); trying = nil }
    }

    /// Put a theme straight on the phones, past the draft. Drawing a phone again takes most of the time, so
    /// the one in hand has every step and the others take turns, until all have the last.
    private func put(_ theme: CmsJSON?) {
        wanted = (wanted.turn + 1, theme)
        guard trying == nil else { return }
        trying = Task { [weak self] in
            var worn: [SitePhone.ID: Int] = [:], round = 0
            while !Task.isCancelled, let self, let workspace { // perf-ok: only while a colour is being mixed, until every phone has the last one
                let (turn, theme) = wanted
                guard let config = await Self.config(theme), !Task.isCancelled else { break }
                @MainActor func wear(_ phone: SitePhone) {
                    worn[phone.id] = turn
                    guard let runtime = phone.places.runtime else { return }
                    runtime.themeConfig = config
                    runtime.rebuildTheme()
                }
                let active = workspace.active?.id, late = workspace.phones.filter { worn[$0.id] != turn }
                if late.isEmpty { break }
                round += 1
                if let phone = late.first(where: { $0.id == active }) { wear(phone) }
                // One of the others: every third step while there are newer ones to come, else at once.
                if wanted.turn == turn || round % 3 == 0, let phone = late.filter({ $0.id != active }).min(by: { worn[$0.id] ?? 0 < worn[$1.id] ?? 0 }) { wear(phone) }
                // The hand on the slider, and the screen, before the next.
                try? await Task.sleep(for: .milliseconds(4))
            }
            if let self, !Task.isCancelled { trying = nil }
        }
    }

    /// Have the picked item use one of the theme's colours.
    func link(to colour: SiteThemeMap.Colour) {
        settle()
        guard case .item(let id) = pick else { return }
        let dark = isDark
        aim = nil
        edit("Change \(title(of: .item(id)))", tidies: true) { $0.relink(id, to: colour.name ?? colour.css, dark: dark) }
    }

    /// Take one of the versions compared, or a shade that reads better.
    func use(_ css: String, called word: String) {
        settle()
        if case .item(let id) = pick, reach == .item {
            let dark = isDark
            edit("Change \(title(of: .item(id)))", tidies: true) { $0.give(id, colour: css, called: word, dark: dark) }
        } else {
            paint(css)
        }
        aim = nil
    }

    func leaveToCMS() {
        settle()
        guard case .item(let id) = pick else { return }
        edit("Reset \(title(of: .item(id)))", tidies: true) { $0.leaveToCMS(id) }
        aim = nil
    }

    /// Name a colour, or rename it. False when it can't be called that.
    @discardableResult
    func rename(_ id: String, to name: String) -> Bool {
        settle()
        guard editor.document.canName(name), let colour = map.colour(id) else { return false }
        pick = .colour(name)
        if let old = colour.name { edit("Rename \(old)") { $0.renameColour(old, to: name) } } else { edit("Name \(name)") { $0.nameColour(id, name) } }
        return true
    }

    func undo(_ change: SiteThemeChange) {
        guard let before else { return }
        aim = nil
        edit("Undo a Change", tidies: true) { site in
            let theme = change.undone(live: before, draft: site.themeJSON)
            guard theme != site.themeJSON else { return false }
            site.set(["theme"], to: theme)
            return true
        }
    }

    /// - Parameter tidies: Then take away the colours this draft made and stopped using.
    private func edit(_ name: String, field: String? = nil, tidies: Bool = false, _ change: @escaping (inout SiteDocument) -> Bool) {
        let kept = tidies ? before.map { Set(SiteThemeMap(theme: $0).colours.compactMap(\.name)) } : nil
        isEditing = true
        editor.change(name, field: field.map { "theme/" + $0 }) { site in
            guard change(&site) else { return false }
            if let kept { site.removeStrays(keeping: kept) }
            return true
        }
        isEditing = false
    }

    // MARK: - Trying themes on

    /// The theme with another colour given to what is picked, as `use` would.
    private func theme(giving css: String, called word: String) -> CmsJSON? {
        var site = editor.document
        if case .item(let id) = pick, reach == .item {
            site.give(id, colour: css, called: word, dark: isDark)
        } else {
            switch settledAim() {
            case .named(let name): site.recolour(name, to: css)
            case .items(let items): site.paint(items, css, dark: isDark)
            case .own(let item, let name): site.giveOwn(item, name, css, dark: isDark)
            case nil: return nil
            }
        }
        return site.themeJSON
    }

    /// Ready to be drawn. Off the main thread: a theme with its styles takes a moment to read.
    nonisolated static func config(_ theme: CmsJSON?) async -> CmsPortalThemeConfig? {
        guard let theme, let data = try? SiteJSON.encode(theme) else { return nil }
        return try? JSONDecoder().decode(CmsPortalThemeConfig.self, from: data)
    }

    struct Version: Identifiable {
        let colour: SiteColourVersion
        let picture: UIImage
        /// The hardest of its words to read. Nil when nothing in it is words.
        let reads: SiteThemeReading.Verdict?
        var id: String { colour.id }
    }

    struct Versions {
        let all: [Version]
        /// Where what changes is, on every one of them.
        let pieces: [SiteColourPicture.Piece]
        let size: CGSize
    }

    /// The picked colour as it is, deeper, softer and as its nearest neighbour, each on the same screen at
    /// the same moment. Nil when it isn't on any phone that is open.
    func versions() async -> Versions? {
        guard let pick, let css = css(of: pick), let seen = find(ids(of: pick), isDark ? .dark : .light) else { return nil }
        // A colour nobody named goes by what has it: "Like Accent".
        let named = Dictionary(map.colours.compactMap { colour in (colour.name ?? colour.followers.first?.item.title).map { ($0, colour.css) } }, uniquingKeysWith: { first, _ in first })
        let versions = SiteColourVersion.versions(of: css, among: named)
        var themes: [(version: SiteColourVersion, config: CmsPortalThemeConfig, reads: SiteThemeReading.Verdict?)] = []
        for version in versions {
            let theme = version.kind == .now ? editor.document.themeJSON : theme(giving: version.css, called: version.word)
            guard let config = await Self.config(theme) else { continue }
            var reads: SiteThemeReading.Verdict?
            if case .item(let id) = pick {
                let map = SiteThemeMap(theme: theme, dark: isDark)
                reads = SiteThemeReading(id, map: map, use: uses?.use(of: id) ?? .init(), dark: isDark).checks.min { $0.contrast < $1.contrast }?.verdict
            }
            themes.append((version, config, reads))
        }
        let pictures = SiteThemeCamera.pictures(of: seen.phone, wearing: themes.map(\.config))
        guard pictures.count == themes.count else { return nil }
        return Versions(all: zip(themes, pictures).map { Version(colour: $0.version, picture: $1, reads: $0.reads) }, pieces: seen.pieces, size: seen.phone.size)
    }

    /// The colour a change takes something from, and the one it gives it. Nil for either when there is none to show.
    func colours(of change: SiteThemeChange) -> (from: String?, to: String?) {
        // Seen in both modes, it is the light one that is shown.
        let was = SiteThemeMap(theme: before, dark: change.mode == .dark), map = SiteThemeMap(theme: editor.document.themeJSON, dark: change.mode == .dark)
        switch change.what {
        case .colour(_, let from, let to): return (from, to)
        case .link(let item, _, _): return (was.css(of: item.id), map.css(of: item.id))
        case .added(let name, let item): return (nil, item.map { map.css(of: $0.id) } ?? map.colour(name)?.css)
        case .removed(let name, let item): return (item.map { was.css(of: $0.id) } ?? was.colour(name)?.css, nil)
        case .other: return (nil, nil)
        }
    }

    /// The part of a screen where a change shows, without it and with it.
    struct BeforeAndAfter { let before: UIImage, after: UIImage }

    /// One change alone, on the live theme, before and after. Nil when no open phone shows it.
    func pictures(of change: SiteThemeChange) async -> BeforeAndAfter? {
        guard let live, let seen = find(Set(change.changes), change.mode), let first = seen.pieces.filter({ $0.frame.height < 200 }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) ?? seen.pieces.first,
              let before = await Self.config(live), let after = await Self.config(change.alone(live: live, draft: editor.document.themeJSON)) else { return nil }
        let pictures = SiteThemeCamera.pictures(of: seen.phone, wearing: [before, after])
        guard pictures.count == 2 else { return nil }
        let size = seen.phone.size, height = min(size.height, size.width * 0.6)
        let part = CGRect(x: 0, y: min(max(first.frame.midY - height / 2, 0), size.height - height), width: size.width, height: height)
        let cut = pictures.map { picture -> UIImage in
            let pixels = part.applying(CGAffineTransform(scaleX: picture.scale, y: picture.scale)).integral
            return picture.cgImage?.cropping(to: pixels).map { UIImage(cgImage: $0, scale: picture.scale, orientation: .up) } ?? picture
        }
        return BeforeAndAfter(before: cut[0], after: cut[1])
    }

    /// The app's own window, for a sheet that wants all the room there is.
    var room: CGSize {
        let scene = workspace?.phones.lazy.compactMap(\.glass).compactMap { ($0 as? UIWindow ?? $0.window)?.windowScene }.first
        return scene?.windows.map(\.bounds.size).max { $0.width * $0.height < $1.width * $1.height } ?? .zero
    }

    // MARK: - Going to it

    /// Put a page on the phone in hand.
    func open(_ place: SiteThemeUses.Place) {
        guard case .page(let id, _) = place, let page = workspace?.page(id) else { return }
        workspace?.show(page)
    }

    /// Change the colour a block has written on it: that is the Blocks tool's.
    func edit(_ block: SiteBlockRef) {
        workspace?.use("blocks")
        editor.selection = block
    }

    func title(of block: SiteBlockRef) -> String { workspace?.title(of: block) ?? "" }
}
#endif
