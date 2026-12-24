#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import RipulAgent

/// How large a site is in each view of the list.
struct SiteTileSize {
    /// The narrowest a picture's tile may be, so as many stand side by side as can.
    let column: CGFloat
    /// The phone on it, of which the top is seen.
    let phone: CGSize
    let corner: CGFloat

    init(_ layout: RipulCollectionLayout) {
        #if targetEnvironment(macCatalyst)
        let isMac = true
        #else
        let isMac = false
        #endif
        switch layout {
        case .list: (column, phone, corner) = (0, CGSize(width: 40, height: 54), 9)
        case .grid: (column, phone, corner) = isMac ? (230, CGSize(width: 140, height: 168), 18) : (158, CGSize(width: 112, height: 132), 18)
        case .large: (column, phone, corner) = isMac ? (380, CGSize(width: 250, height: 330), 30) : (300, CGSize(width: 236, height: 300), 30)
        }
    }
}

/// A site in the list, to open, hold down for what else can be done with it, or drag into a folder.
struct SiteTile: View {
    let model: SitesModel
    let row: SiteShelf.Row
    let layout: RipulCollectionLayout
    /// The folder it is in, among sites found by name.
    let place: String?
    let isOpening: Bool
    /// Counts the sites closed since the list appeared: each may have left a new picture.
    let visits: Int

    private var site: SiteSummary { row.site }

    var body: some View {
        Button { model.choose(site) } label: { if layout.showsPictures { card } else { line } }
            .buttonStyle(.plain)
            .modifier(SitesTileHold(model: model, thing: .site(site.id)) { SiteItems(model: model, row: row) })
            .help(site.summary ?? "")
            .accessibilityIdentifier("Sites.card.\(site.slug ?? site.id)")
    }

    private var line: some View {
        HStack(spacing: 12) {
            SiteFace(site: site, size: SiteTileSize(.list), visits: visits)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: site.name).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
                HStack(spacing: 8) { kind; date }
                if place != nil || !row.parts.isEmpty { HStack(spacing: 8) { parts; whereItIs } }
            }
            Spacer(minLength: 0)
            if isOpening { ProgressView() } else { SiteDrafts(count: site.draftCount) }
            Image(systemName: "chevron.right").font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary))
        }
        .modifier(SiteTileText())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SiteTileGround())
    }

    private var card: some View {
        let size = SiteTileSize(layout)
        return VStack(alignment: .leading, spacing: 0) {
            // The top of a phone, standing on the site's own colour.
            SiteFace(site: site, size: SiteTileSize(phone: CGSize(width: size.phone.width, height: size.phone.height + 40), corner: size.corner), visits: visits)
                .padding(.top, 16)
                .modifier(SiteTileHead(height: size.phone.height, alignment: .top, colour: SiteFace.colour(of: site).opacity(0.16)))
                .overlay { if isOpening { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ripul(.surface).opacity(0.6)) } }
                .overlay(alignment: .topTrailing) { SiteDrafts(count: site.draftCount).padding(8) }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: site.name).font(.ripul(SiteText.name, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(SiteText.nameLines, reservesSpace: true)
                HStack(spacing: 8) { kind }
                parts
                whereItIs
                date
            }
            .modifier(SiteTileText())
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(SiteTileGround())
    }

    @ViewBuilder private var kind: some View {
        Label(site.isApp ? "App" : "Website", systemImage: site.isApp ? "iphone" : "globe")
        Text(verbatim: site.pageCount == 1 ? "1 page" : "\(site.pageCount) pages")
        if site.showsPagesOf != nil { Label("Wrapper", systemImage: "square.on.square").labelStyle(.iconOnly).help("It shows another site's pages") }
    }
    @ViewBuilder private var parts: some View {
        if !row.parts.isEmpty { Text(verbatim: row.parts.count == 1 ? "With \(row.name(of: row.parts[0]))" : "With \(row.parts.count) others") }
    }
    @ViewBuilder private var whereItIs: some View { if let place { Label { Text(verbatim: place) } icon: { Image(systemName: "folder") } } }
    @ViewBuilder private var date: some View { if let date = site.updatedAt { Text(date, format: .relative(presentation: .named)) } }
}

/// A folder in the list, showing the first of the sites in it.
struct SiteFolderTile: View {
    let model: SitesModel
    let folder: SiteFolder
    let layout: RipulCollectionLayout
    /// "3 sites".
    let contents: String
    /// Up to four of them, for its picture.
    let first: [SiteSummary]
    /// When one in it last was.
    let changed: Date?
    /// The folder it is in, among those found by name.
    let place: String?
    let visits: Int

    var body: some View {
        Button { model.go(to: folder.id) } label: { if layout.showsPictures { card } else { line } }
            .buttonStyle(.plain)
            // Held over it for a moment, what is dragged opens it.
            .springLoadingBehavior(.enabled)
            .modifier(SitesTileHold(model: model, thing: .folder(folder.id)) { SiteFolderItems(model: model, folder: folder) })
            .accessibilityIdentifier("Sites.folder.\(folder.name)")
    }

    private var line: some View {
        let size = SiteTileSize(.list)
        return HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.ripul(.title2)).foregroundStyle(.tint).frame(width: size.phone.width, height: size.phone.height)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: folder.name).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
                HStack(spacing: 8) { Text(verbatim: contents); date }
                whereItIs
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary))
        }
        .modifier(SiteTileText())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SiteTileGround())
    }

    private var card: some View {
        let size = SiteTileSize(layout)
        return VStack(alignment: .leading, spacing: 0) {
            pictures(size).modifier(SiteTileHead(height: size.phone.height, alignment: .center, colour: Color.accentColor.opacity(0.12)))
            VStack(alignment: .leading, spacing: 3) {
                Label { Text(verbatim: folder.name).foregroundStyle(.ripul(.text)) } icon: { Image(systemName: "folder.fill").foregroundStyle(.tint) }
                    .font(.ripul(SiteText.name, weight: .semibold))
                    .lineLimit(SiteText.nameLines, reservesSpace: true)
                // As many lines as a site has, so the two are as tall side by side.
                Text(verbatim: contents)
                whereItIs
                if changed == nil { Text(verbatim: " ").accessibilityHidden(true) } else { date }
            }
            .modifier(SiteTileText())
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(SiteTileGround())
    }

    /// Up to four of them, two by two.
    @ViewBuilder
    private func pictures(_ size: SiteTileSize) -> some View {
        if first.isEmpty {
            Image(systemName: "folder").font(.ripul(.largeTitle)).foregroundStyle(.tint)
        } else {
            let gap: CGFloat = layout == .large ? 14 : 8, height = (size.phone.height - 3 * gap) / 2
            let face = SiteTileSize(phone: CGSize(width: height * 0.72, height: height), corner: size.corner * 0.45)
            Grid(horizontalSpacing: gap * 1.5, verticalSpacing: gap) {
                ForEach(0..<2) { line in
                    GridRow {
                        ForEach(0..<2) { place in
                            let index = line * 2 + place
                            if index < first.count { SiteFace(site: first[index], size: face, visits: visits) } else { Color.clear.frame(width: face.phone.width, height: face.phone.height) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var whereItIs: some View { if let place { Label { Text(verbatim: place) } icon: { Image(systemName: "folder") } } }
    @ViewBuilder private var date: some View { if let changed { Text(changed, format: .relative(presentation: .named)) } }
}

/// The top of a site's home page as it last looked here, on its phone, or its letter until it has been opened.
private struct SiteFace: View {
    let site: SiteSummary
    let size: SiteTileSize
    let visits: Int
    @State private var picture: UIImage?

    static func colour(of site: SiteSummary) -> Color { site.colour.flatMap { CmsCss.color($0) } ?? Color.ripul(.accent) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.corner, style: .continuous)
        Group {
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(Self.colour(of: site).gradient)
                    Text(verbatim: site.name.prefix(1).uppercased())
                        .font(.ripul(size.phone.width > 100 ? .largeTitle : .title3, weight: .semibold))
                        .foregroundStyle(.white) // theme-exempt: a letter on the site's own colour
                }
            }
        }
        .frame(width: size.phone.width, height: size.phone.height, alignment: .top)
        .clipShape(shape) // scroll-ok: one small picture to a tile
        .overlay { shape.strokeBorder(Color(white: 0.07), lineWidth: size.phone.width > 100 ? 3 : 1.5) } // theme-exempt: the colour of a phone's edge
        .accessibilityHidden(true)
        .task(id: visits) { picture = await SitePictures.shared.picture(of: site.id, width: size.phone.width) }
    }
}

private struct SiteDrafts: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(verbatim: count == 1 ? "Draft" : "\(count) drafts")
                .font(.ripul(SiteText.tiny, weight: .semibold))
                .foregroundStyle(.ripul(.accent))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.ripul(.surface), in: .capsule)
        }
    }
}

private struct SiteTileText: ViewModifier {
    func body(content: Content) -> some View { content.font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).lineLimit(1) }
}

/// The upper part of a tile with a picture: square where the words begin.
private struct SiteTileHead: ViewModifier {
    let height: CGFloat
    let alignment: Alignment
    let colour: Color

    func body(content: Content) -> some View {
        ZStack(alignment: alignment) {
            colour
            content
        }
        .frame(height: height, alignment: alignment)
        .frame(maxWidth: .infinity)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous))
    }
}

private struct SiteTileGround: ViewModifier {
    func body(content: Content) -> some View { content.background(Color.ripul(.surface), in: .rect(cornerRadius: 14)).contentShape(Rectangle()) }
}

// MARK: - Holding down and dragging

/// Held down, a tile offers what can be done with it. Moved then, it is dragged, and what is dragged can be let go of on it.
private struct SitesTileHold<Items: View>: ViewModifier {
    let model: SitesModel
    let thing: SiteShelf.Thing
    @ViewBuilder let items: () -> Items

    private var spot: SiteShelf.Spot {
        switch thing {
        case .site(let id): .site(id)
        case .folder(let id): .folder(id)
        }
    }

    func body(content: Content) -> some View {
        content
            .contentShape([.contextMenuPreview, .dragPreview], .rect(cornerRadius: 14))
            .modifier(SitesSpot(model: model, spot: spot, corner: 14))
            .onDrag {
                model.lifted = thing
                return NSItemProvider(object: thing.text as NSString)
            }
            .contextMenu(menuItems: items)
    }
}

/// Somewhere a dragged site or folder can be let go of. Outlined while that would do something.
struct SitesSpot: ViewModifier {
    let model: SitesModel
    /// Nil: nothing goes here.
    let spot: SiteShelf.Spot?
    let corner: CGFloat
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isOver { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.tint, lineWidth: 3).allowsHitTesting(false) }
            }
            .onDrop(of: [.utf8PlainText], delegate: Drop(model: model, spot: spot, isOver: $isOver))
            .animation(.snappy, value: isOver)
    }

    private struct Drop: DropDelegate {
        let model: SitesModel
        let spot: SiteShelf.Spot?
        @Binding var isOver: Bool

        private var landing: (thing: SiteShelf.Thing, on: SiteShelf.Landing)? {
            guard let spot, let thing = model.lifted, let landing = model.shelf.landing(of: thing, on: spot) else { return nil }
            return (thing, landing)
        }

        // A place that does nothing takes it all the same, to say so quietly: turned away, what is dragged wears a sign.
        func validateDrop(info: DropInfo) -> Bool { model.lifted != nil && info.hasItemsConforming(to: [.utf8PlainText]) }
        func dropEntered(info: DropInfo) { isOver = landing != nil }
        func dropExited(info: DropInfo) { isOver = false }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: landing == nil ? .cancel : .move) }

        func performDrop(info: DropInfo) -> Bool {
            isOver = false
            guard let landing, let carried = info.itemProviders(for: [.utf8PlainText]).first else { return false }
            _ = carried.loadObject(ofClass: NSString.self) { text, _ in
                // Words dragged in from another app are none of these.
                guard (text as? String) == landing.thing.text else { return }
                Task { @MainActor in model.land(landing.thing, landing.on) }
            }
            return true
        }
    }
}

private extension SiteTileSize {
    init(phone: CGSize, corner: CGFloat) { (column, self.phone, self.corner) = (0, phone, corner) }
}

// MARK: - What can be done

/// With a site, from holding it down.
struct SiteItems: View {
    @ObservedObject var model: SitesModel
    let row: SiteShelf.Row

    var body: some View {
        let site = row.site
        ForEach(row.parts) { part in Button("Open \(row.name(of: part))", systemImage: "square.on.square") { model.choose(part) } }
        Button("Rename…", systemImage: "pencil") { model.renames = site }
        RipulMenu { MenuIcons {
            SiteDestinations(model: model, folders: model.shelf.destinations(), here: row.folder) { model.move(site.id, to: $0) }
            Button("New Folder…", systemImage: "folder.badge.plus") { model.naming = .init(parent: row.folder, sites: [site.id]) }
        }} label: { Label("Move to Folder", systemImage: "folder") }
        if site.isAway {
            Button("Bring Back", systemImage: "tray.and.arrow.up") { model.putAway(site, false) }
        } else {
            Button("Put Away", systemImage: "archivebox") { model.putAway(site, true) }
        }
        Button("Delete…", systemImage: "trash", role: .destructive) { model.askToDelete(site) }
    }
}

/// With a folder: from holding it down, and from its own page's menu.
struct SiteFolderItems: View {
    @ObservedObject var model: SitesModel
    let folder: SiteFolder

    var body: some View {
        let shelf = model.shelf, here = shelf.path(to: folder.id).dropLast().last?.id, places = shelf.destinations(for: folder.id)
        Button("Rename…", systemImage: "pencil") { model.naming = .init(folder: folder) }
        if !places.isEmpty || here != nil {
            RipulMenu { MenuIcons { SiteDestinations(model: model, folders: places, here: here) { model.move(folder, to: $0) } }} label: { Label("Move to Folder", systemImage: "folder") }
        }
        Button("Delete Folder…", systemImage: "trash", role: .destructive) { model.askToDelete(folder) }
    }
}

private struct SiteDestinations: View {
    let model: SitesModel
    let folders: [SiteFolder]
    let here: SiteFolder.ID?
    let move: (SiteFolder.ID?) -> Void

    var body: some View {
        if here != nil { Button("Out of “\(here.map { model.shelf.name(of: $0) } ?? "")”", systemImage: "arrow.up.left") { move(nil) } }
        ForEach(folders) { place in
            Button(model.shelf.name(of: place.id), systemImage: place.id == here ? "checkmark" : "folder") { move(place.id) }.disabled(place.id == here)
        }
    }
}
#endif
