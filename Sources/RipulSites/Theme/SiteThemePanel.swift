#if os(iOS)
import SwiftUI
import RipulAgent

/// What is picked: what colours it, how far a change would reach, and the change itself.
struct SiteThemePanel: View {
    @Bindable var studio: SiteThemeStudio
    @StoredDefault("ripul.sites.theme.showsWhere") private var showsWhere = true
    @Environment(\.siteHomeBar) private var homeBar
    @Environment(\.siteIsTyping) private var isTyping

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: SitePanelRoom.gap) {
                    switch studio.pick {
                    case .item(let id): if let item = studio.map.item(id) { content(item) }
                    case .colour(let id): if let colour = studio.map.colour(id) { content(colour) }
                    case nil: SiteThemeStart(studio: studio)
                    }
                }
                .padding(.horizontal, SitePanelRoom.side)
                .padding(.top, 10)
                .padding(.bottom, 24 + homeBar)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(studio.turn)
            // It goes under the name, and not up against it.
            .overlay(alignment: .top) {
                LinearGradient(colors: [SiteShade.ground, SiteShade.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10).allowsHitTesting(false)
            }
            foot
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
    }

    // MARK: - What is picked

    /// Its name stays while the rest scrolls, as a block's does over its settings.
    @ViewBuilder
    private var head: some View {
        switch studio.pick {
        case .item(let id):
            if let item = studio.map.item(id) { SiteThemeHead(title: item.title, about: item.about) { SiteThemeSwatch(css: studio.map.css(of: id), size: SiteSymbolTile.large) } }
        case .colour(let id):
            if let colour = studio.map.colour(id) {
                SiteThemeHead(title: colour.title, about: colour.everything.isEmpty ? "Nothing uses it." : "Used by \(studio.words(reachOf: colour.id)).") { SiteThemeSwatch(css: colour.css, size: SiteSymbolTile.large) }
            }
        case nil:
            if studio.missed != nil {
                SiteThemeHead(title: "The theme doesn’t colour that", about: "It may be a picture, iOS’s own, or a colour set on the block itself.") { SiteSymbolTile(symbol: "questionmark", isLarge: true) }
            } else {
                #if targetEnvironment(macCatalyst)
                let how = "Click a word, a button or a card on a phone to see what colours it."
                #else
                let how = "Tap a word, a button or a card to see what colours it."
                #endif
                SiteThemeHead(title: "Point at anything", about: how) { SiteSymbolTile(symbol: "hand.tap", isLarge: true) }
            }
        }
    }

    // MARK: - Something the theme colours

    @ViewBuilder
    private func content(_ item: SiteThemeMap.Item) -> some View {
        links(from: studio.map.path(from: item.id).map { studio.map.item($0) == nil ? .colour($0) : .item($0) }, on: studio.behind.prefix(3).map { .item($0) })
        reach(item)
        if studio.reach == .item { SiteThemeCard { SiteThemePalette(studio: studio).padding(SitePanelRoom.line) } }
        mixing(titled: studio.reach == .item, compares: true)
        SiteThemeReads(studio: studio, item: item.id)
        if studio.reach == .colour { follows(studio.colour, without: item.id) }
        places(studio.ids(of: .item(item.id)))
        if item.isSet, item.kind == .everySite || item.kind == .part {
            SiteThemeCard { SiteThemeAction("Use the Usual Colour", "arrow.uturn.backward") { studio.leaveToCMS() } }
        }
    }

    /// Where its colour comes from, and what it lies on: each a press away.
    private func links(from: [SiteThemeStudio.Pick], on: [SiteThemeStudio.Pick]) -> some View {
        SiteFlow(spacing: 6) {
            chips("From", from)
            chips("On", on)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func chips(_ words: LocalizedStringKey, _ picks: [SiteThemeStudio.Pick]) -> some View {
        if let first = picks.first {
            // Its first name stays with the words before it, whichever line they are on.
            HStack(spacing: 6) {
                Text(words).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).fixedSize()
                chip(first)
            }
            ForEach(picks.dropFirst(), id: \.self) { chip($0) }
        }
    }

    private func chip(_ pick: SiteThemeStudio.Pick) -> some View { SiteChip(title: studio.title(of: pick), css: studio.css(of: pick)) { studio.take(pick) } }

    /// The two things a change can be, each saying how far it goes before it is made.
    private func reach(_ item: SiteThemeMap.Item) -> some View {
        SiteThemeCard {
            let words = studio.words(reachOf: item.id)
            choice(.item, "Change only \(item.title)", studio.map.changes(with: item.id).count > 1 ? "With what follows it: \(words)." : "\(words).")
            if let colour = studio.colour {
                SiteThemeRule()
                choice(.colour, "Change \(colour.title) everywhere", colour.everything.count < 2 ? "Nothing else uses it." : "\(studio.words(reachOf: colour.id)).")
            }
            if studio.isDark {
                SiteThemeRule()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "moon.fill").foregroundStyle(.ripul(.accent)).accessibilityHidden(true)
                    Text("Dark mode. Another colour chosen here leaves the light mode as it is.").foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                }
                .font(.ripul(SiteText.small))
                .siteThemeLine()
            }
        }
    }

    private func choice(_ reach: SiteThemeStudio.Reach, _ title: String, _ words: String) -> some View {
        let isOn = studio.reach == reach
        return Button { studio.reach = reach } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    SiteSettingName(title)
                    Text(verbatim: words).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.ripul(SiteText.setting, weight: .semibold)).foregroundStyle(.ripul(.accent)).opacity(isOn ? 1 : 0).accessibilityHidden(true)
            }
            .siteThemeLine()
            .contentShape(Rectangle())
        }
        .buttonStyle(SitePressed())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(reach == .item ? "Sites.theme.only" : "Sites.theme.everywhere")
    }

    // MARK: - One of the site's colours

    @ViewBuilder
    private func content(_ colour: SiteThemeMap.Colour) -> some View {
        SiteThemeCard { SiteThemeName(studio: studio, colour: colour).id(colour.id) }
        mixing(titled: false, compares: !colour.everything.isEmpty)
        SiteThemeReads(studio: studio, item: nil)
        follows(colour)
        places(studio.ids(of: .colour(colour.id)))
    }

    @ViewBuilder
    private func follows(_ colour: SiteThemeMap.Colour?, without item: String? = nil) -> some View {
        let all = (colour?.everything ?? []).filter { $0.id != item }
        if !all.isEmpty {
            SiteThemeCard {
                HStack(spacing: 10) { SiteThemeTitle(item == nil ? "What follows it" : "These change too", "arrow.turn.down.right") }.siteThemeLine()
                SiteFlow(spacing: 6) { ForEach(all) { item in SiteChip(title: item.title, css: studio.map.css(of: item.id), isOnCard: true) { studio.take(.item(item.id)) } } }
                    .padding(.horizontal, SitePanelRoom.line).padding(.bottom, SitePanelRoom.line)
            }
        }
    }

    // MARK: - Shared

    @ViewBuilder
    private func mixing(titled: Bool, compares: Bool) -> some View {
        if let css = studio.pick.flatMap(studio.css) {
            SiteThemeCard {
                if titled { HStack(spacing: 10) { SiteThemeTitle("Mix a colour", "slider.horizontal.3") }.siteThemeLine() }
                SiteColourControls(css: css, adjusting: studio.adjust, mix: studio.mix, set: studio.paint)
                if compares {
                    SiteThemeRule()
                    SiteThemeAction("Compare Four Versions", "rectangle.split.3x1") { studio.sheet = .versions }.accessibilityIdentifier("Sites.theme.compare")
                }
            }
        }
    }

    @ViewBuilder
    private func places(_ items: Set<String>) -> some View {
        let all = studio.uses?.places(of: items) ?? []
        if !all.isEmpty {
            SiteThemeCard {
                SiteOpener(isOpen: showsWhere) { showsWhere.toggle() } label: { SiteThemeTitle("Where it is", "doc.on.doc") }.siteThemeLine()
                if showsWhere {
                    ForEach(all.prefix(8), id: \.place) { found in
                        SiteThemeRule()
                        Button { studio.open(found.place) } label: {
                            HStack(spacing: 8) {
                                SiteSettingName(found.place.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(verbatim: "\(found.count)").font(.ripul(SiteText.setting)).monospacedDigit().foregroundStyle(.ripul(.textSecondary))
                                if found.place.isPage { SiteArrow() }
                            }
                            .siteThemeLine()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SitePressed())
                        .disabled(!found.place.isPage)
                    }
                    if all.count > 8 { SiteThemeRule(); Text(verbatim: "and \(all.count - 8) more").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).siteThemeLine() }
                }
            }
        }
    }

    /// While something is typed, its box has the room.
    @ViewBuilder
    private var foot: some View {
        if !isTyping, !studio.changes.isEmpty || studio.showsLive {
            HStack(spacing: 8) {
                SiteHoldButton(title: "Hold to See Live", isHeld: studio.showsLive) { studio.hold($0) }
                Button { studio.sheet = .changes } label: { Text(studio.changes.count == 1 ? "1 Change" : "\(studio.changes.count) Changes").modifier(SiteThemeTile()) }
                    .buttonStyle(SitePressed())
                    .accessibilityIdentifier("Sites.theme.changes")
            }
            .padding(.horizontal, SitePanelRoom.side)
            .padding(.top, 6)
            // As near the home bar as iOS's own bars go: the panel is low, and this is over what it is for.
            .padding(.bottom, max(homeBar - 10, SitePanelRoom.side))
        }
    }
}

extension SiteThemeUses.Place {
    var isPage: Bool { if case .page = self { return true }; return false }
}

/// What is picked, over what can be done with it. As tall as a block's, and in the same place.
private struct SiteThemeHead<Lead: View>: View {
    let title: String
    let about: String?
    @ViewBuilder let lead: () -> Lead

    var body: some View {
        HStack(spacing: 12) {
            lead()
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.ripul(.headline)).foregroundStyle(.ripul(.text)).lineLimit(1).minimumScaleFactor(0.8)
                if let about { Text(verbatim: about).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12 + SitePanelRoom.close)
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }
}

/// Nothing is picked yet: somewhere to start.
private struct SiteThemeStart: View {
    let studio: SiteThemeStudio

    /// The ones that show the most.
    private var most: [SiteThemeMap.Item] {
        let count = Dictionary(uniqueKeysWithValues: studio.map.allItems.map { ($0.id, studio.uses?.count([$0.id]) ?? 0) })
        let items = studio.map.allItems.filter { $0.kind == .everySite || $0.kind == .own }
        return Array(items.sorted { (count[$1.id] ?? 0, $0.id) < (count[$0.id] ?? 0, $1.id) }.prefix(5))
    }

    var body: some View {
        if let block = studio.missed?.block { SiteThemeCard { SiteThemeAction("Edit \(studio.title(of: block))", "pencil") { studio.edit(block) } } }
        SiteThemeCard {
            HStack(spacing: 10) { SiteThemeTitle("Used the most", "paintpalette") }.siteThemeLine()
            ForEach(most) { item in
                SiteThemeRule()
                Button { studio.take(.item(item.id)) } label: {
                    HStack(spacing: 10) {
                        SiteThemeSwatch(css: studio.map.css(of: item.id), size: SiteSymbolTile.small)
                        SiteSettingName(item.title).lineLimit(1)
                        Spacer(minLength: 0)
                        SiteArrow()
                    }
                    .siteThemeLine()
                    .contentShape(Rectangle())
                }
                .buttonStyle(SitePressed())
                .onHover { studio.light($0 ? .item(item.id) : nil) }
            }
        }
    }
}

/// Naming a colour, so it can be changed in one place.
private struct SiteThemeName: View {
    let studio: SiteThemeStudio
    let colour: SiteThemeMap.Colour
    @State private var name = ""
    @State private var isRefused = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                SiteSettingName("Name")
                TextField(colour.name == nil ? "Give it one: plum" : "", text: $name)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.ripul(SiteText.setting))
                    .foregroundStyle(.ripul(.text))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isTyping)
                    .onSubmit(use)
                    .onChange(of: isTyping) { _, typing in if !typing { use() } }
                    .accessibilityIdentifier("Sites.theme.name")
            }
            if isRefused { Text("Letters and digits, a small letter first, and not one the theme has already.").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.danger)).fixedSize(horizontal: false, vertical: true) }
        }
        .siteThemeLine()
        // The words are a thin line in it, and a finger lands anywhere on it.
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
        .onAppear { name = colour.name ?? "" }
    }

    private func use() {
        let words = name.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, words != colour.name else { (name, isRefused) = (colour.name ?? "", false); return }
        isRefused = !studio.rename(colour.id, to: words)
    }
}

/// The theme's own colours, to have the picked thing use one.
private struct SiteThemePalette: View {
    let studio: SiteThemeStudio

    /// A colour, with the room its ring takes when it is the one in use.
    #if targetEnvironment(macCatalyst)
    private static let cell: CGFloat = 30
    #else
    private static let cell: CGFloat = 40
    #endif

    var body: some View {
        let now = studio.colour?.id
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell, maximum: Self.cell * 1.3), spacing: 2)], spacing: 2) {
            ForEach(SiteColourFamily.sorted(studio.map.colours).flatMap(\.colours)) { colour in
                Button { studio.link(to: colour) } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(CmsCss.color(colour.css) ?? .clear)
                        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.ripul(.separator)) }
                        .padding(3)
                        .overlay { if colour.id == now { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.ripul(.accent), lineWidth: 2) } }
                        .frame(height: Self.cell)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SitePressed())
                .help(Text(verbatim: colour.title))
                .accessibilityLabel(Text(verbatim: colour.title))
                .accessibilityAddTraits(colour.id == now ? .isSelected : [])
            }
        }
        // The rings reach out of it, so the colours themselves stand under the words of the other cards.
        .padding(-3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.theme.palette")
    }
}

/// Whether words in it, or on it, can be read, and a shade that can when they can't.
private struct SiteThemeReads: View {
    let studio: SiteThemeStudio
    /// Nil for a picked colour: whichever of what follows it is hard to read.
    let item: String?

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
}
#endif
