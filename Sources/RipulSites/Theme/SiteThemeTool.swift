#if os(iOS)
import Combine
import SwiftUI
import RipulCmsUI

/// Editing the site's colours: point at anything on a phone to see what colours it, and change that.
@MainActor
final class SiteThemeTool: SiteTool {
    let id = "theme"
    let symbol = "paintpalette"
    let title: LocalizedStringKey = "Theme"
    let listTitle: LocalizedStringKey = "Fonts and Colours"

    /// Kept while another tool is in hand, so coming back finds what was picked.
    private(set) var studio: SiteThemeStudio?
    private var lenses: [SitePhone.ID: SiteThemeLens] = [:]
    private var watching: Set<AnyCancellable> = []
    private var settling: Task<Void, Never>?
    private var flat: [SitePhone.ID: (key: SiteColourKey, config: CmsPortalThemeConfig)] = [:]
    private weak var workspace: SiteWorkspace?

    func list(_ workspace: SiteWorkspace) -> AnyView { studio.map { AnyView(SiteThemeList(studio: $0, workspace: workspace)) } ?? AnyView(Color.clear) }
    func panel(_ workspace: SiteWorkspace) -> AnyView { studio.map { AnyView(SiteThemePanel(studio: $0, workspace: workspace, showsList: workspace.showsOutline)) } ?? AnyView(Color.clear) }

    func began(_ workspace: SiteWorkspace) {
        self.workspace = workspace
        let studio = studio ?? SiteThemeStudio(workspace: workspace)
        self.studio = studio
        studio.onShow = { [weak self] in self?.show() }
        studio.onResize = { [weak self] in self?.lenses.values.forEach { $0.unsettle() } }
        studio.find = { [weak self] in self?.find($0, in: $1) }
        studio.onMix = { [weak self] in self?.show(mixed: $0) ?? false }
        studio.wake()
        workspace.$phones.sink { [weak self] in self?.fit($0) }.store(in: &watching)
    }

    func ended(_ workspace: SiteWorkspace) {
        studio?.sleep()
        settling?.cancel()
        readying?.cancel()
        readied = []
        lenses.values.forEach { $0.remove() }
        (lenses, watching, flat) = ([:], [], [:])
    }

    func hasPicked(_ workspace: SiteWorkspace) -> Bool { studio?.hasPicked ?? false }
    func closedPanel(_ workspace: SiteWorkspace) {
        studio?.take(nil)
        studio?.isOpen = false
    }
    var opensUp: Bool { true }
    var isPanelOpen: Bool { get { studio?.isOpen ?? false } set { studio?.isOpen = newValue } }
    var isPanelQuiet: Bool { studio?.isAdjusting ?? false }

    func lens(of phone: SitePhone) -> SiteThemeLens? { lenses[phone.id] }

    // MARK: - The phones

    private func fit(_ phones: [SitePhone]) {
        for (id, lens) in lenses where !phones.contains(where: { $0.id == id }) {
            lens.remove()
            (lenses[id], flat[id]) = (nil, nil)
        }
        for phone in phones where lenses[phone.id] == nil {
            let lens = SiteThemeLens(phone: phone)
            lens.shell = workspace?.editor.document.json.string("shellPageId")
            lens.onMove = { [weak self] in self?.settle() }
            lenses[phone.id] = lens
            // Turned, resized, put in the dark, or shown as on another device.
            phone.$setup.map { _ in () }.merge(with: phone.$look.map { _ in () }, phone.$platform.map { _ in () }).dropFirst(3).receive(on: RunLoop.main).sink { [weak self] in self?.settle() }.store(in: &watching)
        }
        settle()
    }

    func appeared(_ phone: SitePhone, in workspace: SiteWorkspace) { settle() }
    func moved(_ phone: SitePhone, in workspace: SiteWorkspace) { lenses[phone.id]?.moved() }

    /// Look at the phones once nothing has moved for a moment, the one in hand first. One at a time, with a
    /// breath between, so the screen keeps up. One that isn't on screen is looked at when it appears.
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, let studio, !studio.isAdjusting, !studio.showsLive else { return }
            studio.seeMode()
            let active = workspace?.active?.id
            for lens in lenses.values.sorted(by: { a, b in a.phone.id == active && b.phone.id != active }) {
                guard let flat = await flatTheme(for: lens.phone), !Task.isCancelled else { return }
                await lens.look(in: flat)
                show()
                try? await Task.sleep(for: .milliseconds(20))
            }
            await readyToMix()
        }
    }

    /// The site in flat colours for what is on a phone, made again only when it has other things to colour or other styles.
    func flatTheme(for phone: SitePhone) async -> (key: SiteColourKey, config: CmsPortalThemeConfig)? {
        guard let workspace else { return nil }
        let site = workspace.editor.document
        let around = [phone.places.page ?? phone.pageId, site.json.string("shellPageId")].compactMap { id in id.flatMap { site.page($0) }.map(CmsJSON.object) }
        let key = SiteColourKey(theme: site.themeJSON, page: around)
        if let had = flat[phone.id], had.key.ids == key.ids, had.key.theme == key.theme { return had }
        let made = await SiteThemeStudio.config(key.theme).map { (key: key, config: $0) }
        flat[phone.id] = made
        return made
    }

    private func find(_ items: Set<String>, in mode: SiteThemeChange.Mode) -> (phone: SitePhone, pieces: [SiteColourPicture.Piece])? {
        // Where it shows the most: on the one in hand, unless another shows it a good deal more.
        let active = workspace?.active?.id
        return lenses.values.filter { mode == .both || $0.isDark == (mode == .dark) }.compactMap { lens in lens.picture.map { (phone: lens.phone, pieces: $0.outlines(of: items)) } }.filter { !$0.pieces.isEmpty }
            .max { a, b in a.pieces.count * (a.phone.id == active ? 2 : 1) < b.pieces.count * (b.phone.id == active ? 2 : 1) }
    }

    private func show() {
        guard let studio else { return }
        let quiet = studio.isAdjusting || studio.showsLive
        if studio.mixes != readied { readySoon() }
        let picked = quiet ? [] : studio.ids(of: studio.pick), lit = quiet ? nil : studio.lit.map { studio.ids(of: $0) }
        // Everything is dim but what is lit, and a colour being mixed is looked at for itself.
        let map = studio.showsNames && !quiet && lit == nil ? studio.map : nil
        for lens in lenses.values { lens.show(picked: picked, lit: lit, names: map, uses: studio.uses, theme: studio.theme) }
    }

    // MARK: - Mixing

    /// What the phones were last readied for.
    private var readied: Set<String> = []
    private var readying: Task<Void, Never>?

    /// Someone who picks a thing may take a slider next: have the phones ready for it.
    private func readySoon() {
        guard let studio else { return }
        readied = studio.mixes
        readying?.cancel()
        readying = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled else { return }
            await readyToMix()
        }
    }

    private func readyToMix() async {
        guard let studio, !studio.mixes.isEmpty else { return }
        let items = studio.mixes, colours = studio.colours
        // Each off the main thread, and all at once.
        await withTaskGroup(of: Void.self) { group in for lens in lenses.values where lens.isDark == studio.isDark { group.addTask { @MainActor in await lens.ready(items, colours: colours) } } }
    }

    /// Put a colour being mixed on the phones without drawing them again. False when one isn't ready for that.
    private func show(mixed colour: CmsRGBA?) -> Bool {
        guard let studio else { return false }
        let items = studio.mixes
        // One in the other mode may follow other links: it has the change once it is drawn.
        return lenses.values.reduce(true) { ready, lens in lens.show(lens.isDark == studio.isDark ? colour : nil, for: items) && ready }
    }

    // MARK: - Pointing

    func tapped(_ point: CGPoint, on phone: SitePhone, in workspace: SiteWorkspace) {
        Task {
            guard let studio, let lens = lenses[phone.id], let flat = await flatTheme(for: phone) else { return }
            studio.seeMode()
            // The name that was under the finger, before anything is looked at again.
            let tag = lens.tag(at: point)
            await lens.look(in: flat)
            #if targetEnvironment(macCatalyst)
            let slop: CGFloat = 3
            #else
            let slop: CGFloat = 8  // a fingertip
            #endif
            if let picture = lens.picture, let piece = tag?.piece ?? picture.piece(at: point, within: slop) {
                let point = tag == nil ? point : CGPoint(x: piece.frame.midX, y: piece.frame.midY)
                studio.take(.item(piece.item), behind: picture.behind(piece))
                #if !targetEnvironment(macCatalyst)
                if let block = phone.block(at: point) { (phone.overlay as? SitePhoneMarks)?.keepInSight(piece.frame, of: block) }
                #endif
            } else {
                studio.miss(phone.block(at: point))
            }
            workspace.showsPanel = true
            // What was tapped is what is wanted, whichever side the panel is on.
            workspace.showsOutline = false
        }
    }

    func hovered(_ point: CGPoint?, on phone: SitePhone, in workspace: SiteWorkspace) {
        guard let studio, let lens = lenses[phone.id] else { return }
        let piece = studio.isAdjusting || !lens.isCurrent ? nil : point.flatMap { lens.tag(at: $0)?.piece ?? lens.picture?.piece(at: $0) }
        lens.point(at: piece, named: piece.map { studio.title(of: .item($0.item)) })
        if studio.under != piece?.item { studio.under = piece?.item }
    }
}
#endif
