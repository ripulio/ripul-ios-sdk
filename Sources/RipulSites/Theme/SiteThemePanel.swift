#if os(iOS)
import SwiftUI
import RipulCmsUI

/// What is picked: what colours it, how far a change would reach, and the change itself. Ripul's `site_theme` page
/// (`site_theme_mac` on a Mac), under its name (`site_theme_head`), and once there are changes over a foot
/// (`site_theme_foot`).
///
/// A colour nobody named goes by its value, so what is picked has another name at each step of a slider. The page starts
/// at its top for each new `turn` of the studio's, and never for that: sliders made again under a finger are never let go
/// of, and the colour on the phones would not reach the draft.
struct SiteThemePanel: View {
    @Bindable var studio: SiteThemeStudio
    @StoredDefault("ripul.sites.theme.showsWhere") private var showsWhere = true
    /// The last name typed is one a colour can't have.
    @State private var isRefused = false
    @Environment(\.siteHomeBar) private var homeBar
    @Environment(\.siteIsTyping) private var isTyping

    #if targetEnvironment(macCatalyst)
    private static let page = "site_theme_mac"
    #else
    private static let page = "site_theme"
    #endif
    /// The same, larger: each thing on it says what it does, and what to change is chosen by a picture of the page.
    private static let whole = "site_theme_open"
    private static let top = "Sites.theme.top"
    @State private var showsWires = false

    var body: some View {
        let rows = SiteThemeRows(studio)
        VStack(spacing: 0) {
            // Its name stays while the rest scrolls, as a block's does over its settings.
            SitesPage(slug: "site_theme_head", rows: ["host:site_theme_head": [rows.head]], slots: ["theme.now": { [studio] _ in AnyView(SiteThemeOpener(studio: studio)) }],
                      within: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12 + SitePanelRoom.close), act: act)
            ScrollViewReader { reader in
                ScrollView {
                    // In a stack said to be one: side by side in the scroller itself, the mark for its top stood half way down.
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.top)
                        SitesPage(slug: studio.isOpen ? Self.whole : Self.page, rows: ["host:site_theme": [rows.panel(showsWhere: showsWhere, showsWires: showsWires, isRefused: isRefused)]],
                                  slots: ["theme.side": { [studio] said in AnyView(SiteThemeSide(studio: studio, reach: .init(id: said.string("id") ?? ""))) },
                                          "theme.mix": { [studio] _ in AnyView(SiteThemeMixing(studio: studio)) }, "theme.reads": { [studio] _ in AnyView(SiteThemeReads(studio: studio)) }],
                                  within: EdgeInsets(top: 10, leading: SitePanelRoom.side, bottom: 24 + homeBar, trailing: SitePanelRoom.side), act: act)
                    }
                }
                // A page view reads its page once, and the other size of it begins at its own top.
                .id(studio.isOpen)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: studio.turn) {
                    isRefused = false
                    reader.scrollTo(Self.top, anchor: .top)
                }
                // It goes under the name, and not up against it.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [SiteShade.ground, SiteShade.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10).allowsHitTesting(false)
                }
            }
            // While something is typed, its box has the room. While the live theme is looked at it stays: it is what puts the draft back.
            if !isTyping && !studio.changes.isEmpty || studio.showsLive { foot(rows) }
        }
        .ripulSheet(item: $studio.sheet, size: studio.sheet == .changes ? .page : .fitted) { sheet in
            switch sheet {
            case .versions: SiteThemeVersionsView(studio: studio)
            case .changes: SiteThemeChangesView(studio: studio)
            }
        }
        // What is in it keeps names of its own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.theme.panel")
        // Once the page is still in its new colour, or in its new place over a larger panel.
        .task(id: Looks(isOpen: studio.isOpen, turn: studio.turn, colour: studio.isAdjusting ? nil : studio.pickedRow.flatMap(studio.css), reach: studio.reach)) {
            guard studio.isOpen, !studio.isAdjusting else { return }
            for wait in [350, 900] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled { return }
                await studio.lookAtEach()
                if studio.seen != nil { return }
            }
        }
    }

    private struct Looks: Equatable { let isOpen: Bool, turn: Int, colour: String?, reach: SiteThemeStudio.Reach }

    private func foot(_ rows: SiteThemeRows) -> some View {
        SitesPage(slug: "site_theme_foot", rows: ["host:site_theme_foot": [rows.foot]],
                  slots: ["theme.hold": { [studio] _ in AnyView(SiteThemeHold(studio: studio)) }],
                  // As near the home bar as iOS's own bars go: the panel is low, and this is over what it is for.
                  within: EdgeInsets(top: 6, leading: SitePanelRoom.side, bottom: max(homeBar - 10, SitePanelRoom.side), trailing: SitePanelRoom.side), act: act)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        let id = said.string("id") ?? ""
        switch name {
        case "theme.take": studio.take(SiteThemeRows.pick(id))
        case "theme.light": studio.point(at: id, said.string("on") == "true")
        case "theme.reach": studio.go(.init(id: said.string("to") ?? ""))
        case "theme.split": studio.saveAsNew()
        case "theme.back": studio.putBack()
        case "theme.wires": withAnimation(.snappy) { showsWires.toggle() }
        case "theme.link": if let colour = studio.listed.colour(id) { studio.link(to: colour) }
        case "theme.name": rename(to: said.string("to") ?? "")
        case "theme.where": withAnimation(.snappy) { showsWhere.toggle() }
        case "theme.open": if let place = SiteThemeRows(studio).place(id) { studio.open(place) }
        case "theme.usual": studio.leaveToCMS()
        case "theme.edit": if let block = studio.missed?.block { studio.edit(block) }
        case "theme.names": studio.showsNames.toggle()
        case "theme.size": if let size = Double(said.string("to") ?? ""), CmsLettering.sizes.contains(size) { studio.letter(size: size) }
        case "theme.weight": if let weight = said.string("id"), CmsLettering.weights.contains(weight) { studio.letter(weight: weight) }
        case "theme.unletter": studio.unletter()
        case "theme.compare": studio.sheet = .versions
        case "theme.changes": studio.sheet = .changes
        default: break
        }
    }

    /// Naming a colour, so it can be changed in one place.
    private func rename(to name: String) {
        guard case .colour(let id) = studio.pick, let colour = studio.map.colour(id) else { return }
        let words = name.trimmingCharacters(in: .whitespaces)
        isRefused = !words.isEmpty && words != colour.name && !studio.rename(colour.id, to: words)
    }
}

/// The colour that is picked as it is now, at each step of a slider.
private struct SiteThemeNow: View {
    let studio: SiteThemeStudio
    var body: some View { SiteThemeSwatch(css: studio.pick.flatMap(studio.css), size: 40) }
}

/// The same, and the way to the panel's larger size: where a colour is, people look for more colours.
private struct SiteThemeOpener: View {
    let studio: SiteThemeStudio

    var body: some View {
        Button { withAnimation(.snappy) { studio.isOpen.toggle() } } label: {
            SiteThemeNow(studio: studio)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: studio.isOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.ripul(.caption2, weight: .bold)).scaleEffect(0.8)
                        .foregroundStyle(.ripul(.text))
                        .frame(width: 19, height: 19)
                        .background(SiteShade.card, in: .circle)
                        .overlay { Circle().strokeBorder(Color.ripul(.separator)) }
                        // The page it stands on is cut off just under it.
                        .offset(x: 6, y: 1)
                }
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(SitePressed())
        .accessibilityLabel(studio.isOpen ? "Show less" : "Show more, with what each thing does")
        .accessibilityIdentifier("Sites.theme.more")
    }
}

/// The page with one of the two choices made. Until there is another colour the two are the same page, with lines round what
/// each would change.
private struct SiteThemeSide: View {
    let studio: SiteThemeStudio
    let reach: SiteThemeStudio.Reach
    @State private var width: CGFloat = 0

    var body: some View {
        let seen = studio.seen, side = seen?.sides[reach]
        ZStack {
            Color.ripul(.surfaceSunken)
            if let seen, let side {
                Image(uiImage: side.picture).resizable()
                    .overlay(alignment: .topLeading) { if !seen.isChanged { SiteThemeRings(pieces: side.pieces, scale: width / seen.size.width) } }
            } else {
                Image(systemName: "photo").font(.ripul(.title3)).foregroundStyle(.ripul(.textQuaternary))
            }
        }
        .aspectRatio(seen?.size ?? SiteThemeStudio.Seen.shape, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityHidden(true)
    }
}

/// The sliders, on lines of the page's card.
private struct SiteThemeMixing: View {
    let studio: SiteThemeStudio

    var body: some View {
        if let css = studio.pick.flatMap(studio.css) {
            VStack(spacing: 0) { SiteColourControls(css: css, adjusting: studio.adjust, mix: studio.mix, set: studio.paint) }.id(studio.turn)
        }
    }
}

/// The live theme on every phone, for as long as it is held and however it is let go.
private struct SiteThemeHold: View {
    let studio: SiteThemeStudio
    var body: some View { SiteHoldButton(title: "Hold to See Live", isHeld: studio.showsLive) { studio.hold($0) }.onDisappear { studio.hold(false) } }
}

/// Whether words in it, or on it, can be read, and a shade that can when they can't.
private struct SiteThemeReads: View {
    let studio: SiteThemeStudio
    /// Nil for a picked colour: whichever of what follows it is hard to read.
    private var item: String? { if case .item(let id) = studio.pick { return id }; return nil }

    private struct Found: Identifiable { let title: String; let check: SiteThemeReading.Check; let better: String?; var id: String { title + check.id } }

    private var found: [Found] {
        let ids = item.map { [$0] } ?? studio.colour?.everything.map(\.id) ?? []
        let all = ids.flatMap { id -> [Found] in
            let read = SiteThemeReading(id, map: studio.map, use: studio.uses?.use(of: id) ?? .init(), dark: studio.isDark)
            return read.checks.map { Found(title: item == nil ? "\(studio.title(of: .item(id))), \($0.title.prefix(1).lowercased() + $0.title.dropFirst())" : $0.title, check: $0, better: read.better) }
        }
        return item == nil ? Array(all.filter { $0.check.verdict != .well }.sorted { $0.check.contrast < $1.check.contrast }.prefix(3)) : all
    }

    var body: some View {
        let found = found
        if !found.isEmpty {
            SiteThemeCard {
                HStack(spacing: 10) { SiteThemeTitle(item == nil ? "Hard to read" : "Can it be read?", "eyeglasses") }.siteThemeLine()
                ForEach(found) { found in
                    SiteThemeRule()
                    HStack(spacing: 12) {
                        Text(verbatim: "Aa").font(.ripul(SiteText.setting, weight: .semibold)).foregroundStyle(found.check.ink.color)
                            .frame(width: SiteSymbolTile.large, height: SiteSymbolTile.large).background(found.check.behind.color, in: .rect(cornerRadius: 8, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.ripul(.separator)) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: found.check.verdict.words).font(.ripul(SiteText.setting)).foregroundStyle(found.check.verdict.tone)
                            Text(verbatim: "\(found.title). Contrast \(String(format: "%.1f", found.check.contrast)) to 1.").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .siteThemeLine()
                }
                if let better = found.compactMap(\.better).first {
                    SiteThemeRule()
                    SiteThemeAction(words: "Use a Shade That Reads Well", act: { studio.use(better, called: "Deep") }) { SiteThemeSwatch(css: better, size: 18) }
                        .accessibilityIdentifier("Sites.theme.readable")
                }
            }
        }
    }
}

extension SiteThemeReading.Verdict {
    var tone: RipulColorStyle { self == .well ? .ripul(.success) : self == .whenLarge ? .ripul(.text) : .ripul(.danger) }
    /// The same, as a page names it.
    var role: String { self == .well ? "success" : self == .whenLarge ? "text" : "error" }
}
#endif
