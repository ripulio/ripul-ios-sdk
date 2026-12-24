#if os(iOS)
import SwiftUI
import RipulAgent

/// Every site, or those in one folder: the folders first, then the sites, recent ones before the rest. At the top they
/// are also found by name.
struct SitesHome: View {
    @ObservedObject var model: SitesModel
    /// Nil: the top, with what was put away at its end.
    var folder: SiteFolder.ID?
    @State private var words = ""
    @State private var showsAway = false

    private var shelf: SiteShelf { model.shelf }

    /// By name, each is there by itself, whatever it goes with and wherever it was put.
    private var found: (folders: [SiteFolder], rows: [SiteShelf.Row])? {
        let asked = words.lowercased().split(separator: " ")
        guard !asked.isEmpty else { return nil }
        func has(_ texts: String?...) -> Bool {
            let text = texts.compactMap { $0?.lowercased() }.joined(separator: " ")
            return asked.allSatisfy { text.contains($0) }
        }
        return (shelf.folders.filter { has($0.name) },
                (model.sites ?? []).filter { has($0.name, $0.slug, $0.summary) }.map { SiteShelf.Row(site: $0, parts: [], folder: shelf.place(of: $0.id)) })
    }

    var body: some View {
        let folders = shelf.folders(in: folder), rows = shelf.rows(in: folder)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let folder { SitesTrail(model: model, folder: folder) } else { search }
                if let problem = model.problem, model.list == nil {
                    ContentUnavailableView {
                        RipulEmptyStateLabel("Couldn't read your sites", systemImage: "wifi.exclamationmark")
                    } description: { Text(verbatim: problem) } actions: { Button("Try Again") { Task { await model.load() } } }
                } else if model.list == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let found {
                    if found.folders.isEmpty, found.rows.isEmpty { ContentUnavailableView(themed: "Nothing by that name", systemImage: "rectangle.3.group") } else { tiles(found.folders, found.rows, areFound: true) }
                } else if folder != nil, folders.isEmpty, rows.isEmpty {
                    ContentUnavailableView(themed: "Nothing in this folder", systemImage: "folder", description: Text("Drag a site onto a folder, or hold one down and choose Move to Folder."))
                        .frame(maxWidth: .infinity)
                } else if folders.isEmpty, rows.isEmpty, shelf.away.isEmpty {
                    ContentUnavailableView(themed: "No sites yet", systemImage: "rectangle.3.group")
                } else {
                    tiles(folders, rows)
                    if folder == nil, !shelf.away.isEmpty { away }
                }
            }
            .padding(16)
        }
        // What was brought into a folder's page can be let go of anywhere on it.
        .modifier(SitesSpot(model: model, spot: folder.map { SiteShelf.Spot.folder($0) }, corner: 0))
        .background(Color.ripul(.surfaceSunken))
        .refreshable { await model.load() }
        .accessibilityIdentifier("Sites.home")
    }

    @ViewBuilder
    private func tiles(_ folders: [SiteFolder], _ rows: [SiteShelf.Row], areFound: Bool = false) -> some View {
        let layout = model.layout, size = SiteTileSize(layout)
        let all = Group {
            ForEach(folders) { folder in
                let inside = shelf.sites(under: folder.id), above = shelf.path(to: folder.id).dropLast().last
                SiteFolderTile(model: model, folder: folder, layout: layout, contents: shelf.contents(of: folder.id), first: Array(inside.prefix(4)),
                               changed: inside.compactMap(\.updatedAt).max(), place: areFound ? above.map { shelf.name(of: $0.id) } : nil, visits: model.visits)
            }
            ForEach(rows) { row in
                SiteTile(model: model, row: row, layout: layout, place: areFound ? row.folder.map { shelf.name(of: $0) } : nil,
                         isOpening: model.opening == row.id || row.parts.contains { $0.id == model.opening }, visits: model.visits)
            }
        }
        if layout.showsPictures {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size.column), spacing: 14, alignment: .top)], spacing: 14) { all }
        } else {
            LazyVStack(spacing: 8) { all }
        }
    }

    /// Those that were put away, folded.
    private var away: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(.snappy) { showsAway.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Put Away").font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text))
                    Text(verbatim: "\(shelf.away.count)").font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary))
                    Image(systemName: "chevron.right").font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)).rotationEffect(.degrees(showsAway ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SitesSpot(model: model, spot: .away, corner: 10))
            .accessibilityValue(showsAway ? Text("Open") : Text("Closed"))
            .accessibilityIdentifier("Sites.away")
            if showsAway { tiles([], shelf.away) }
        }
        .padding(.top, 6)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.ripul(.textTertiary))
            TextField("Find a site", text: $words).textFieldStyle(.plain).autocorrectionDisabled()
            if !words.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { words = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.ripul(.textTertiary)) }
        }
        .font(.ripul(SiteText.row))
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 10))
        .frame(maxWidth: 420)
    }
}

/// The way to the folder on screen. Each step of it goes back there, and takes what should go there.
private struct SitesTrail: View {
    @ObservedObject var model: SitesModel
    let folder: SiteFolder.ID

    var body: some View {
        ViewThatFits(in: .horizontal) {
            steps
            // Too long a way begins off the screen: where it ends is what is seen.
            ScrollView(.horizontal, showsIndicators: false) { steps }.defaultScrollAnchor(.trailing)
        }
    }

    private var steps: some View {
        let way = model.shelf.path(to: folder)
        return HStack(spacing: 6) {
            step(nil, "Sites", "rectangle.3.group")
            ForEach(way.dropLast()) { arrow; step($0.id, $0.name, "folder") }
            arrow
            Text(verbatim: way.last?.name ?? "").foregroundStyle(.ripul(.textSecondary)).padding(.horizontal, 4)
        }
        .font(.ripul(SiteText.label, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
        // For the outline of what is held over a step.
        .padding(2)
    }

    private var arrow: some View { Image(systemName: "chevron.right").font(.ripul(SiteText.tiny, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)) }

    private func step(_ id: SiteFolder.ID?, _ name: String, _ symbol: String) -> some View {
        Button { model.go(to: id) } label: {
            Label { Text(verbatim: name) } icon: { Image(systemName: symbol).foregroundStyle(.tint) }
                .foregroundStyle(.ripul(.text))
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color.ripul(.surface), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .springLoadingBehavior(.enabled)
        .modifier(SitesSpot(model: model, spot: .folder(id), corner: 22))
        .accessibilityIdentifier("Sites.trail.\(id == nil ? "top" : name)")
    }
}
#endif
