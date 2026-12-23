#if os(iOS)
import SwiftUI
import RipulAgent

/// The picked colour as it is, deeper, softer and as its neighbour, each on the same screen: to choose by
/// looking, not by guessing.
struct SiteThemeVersionsView: View {
    let studio: SiteThemeStudio
    @State private var made: SiteThemeStudio.Versions?
    @State private var isMade = false
    @State private var showsWhere = true
    @State private var space = CGSize.zero
    @Environment(\.dismiss) private var dismiss

    private var name: String { studio.pick.map { studio.title(of: $0) } ?? "" }

    var body: some View {
        NavigationStack {
            Group {
                if let made { pictures(made) }
                else if isMade {
                    ContentUnavailableView(themed: "\(name) isn't on the phones you have open", systemImage: "eye.slash", description: Text("Open a page that has it, then compare."))
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .background(Color.ripul(.surfaceSunken))
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Toggle("Show Where", isOn: $showsWhere).toggleStyle(.button) }
            }
        }
        .task {
            made = await studio.versions()
            isMade = true
        }
        #if targetEnvironment(macCatalyst)
        // Four phones side by side: as wide as the window lets it be.
        .frame(width: min(1240, max(640, studio.room.width - 120)), height: min(860, max(480, studio.room.height - 80)))
        #endif
        .accessibilityIdentifier("Sites.theme.versions")
    }

    private func pictures(_ made: SiteThemeStudio.Versions) -> some View {
        // All of them at once where there is room, else as many as show well, the rest a swipe away.
        let gap: CGFloat = 18, tall = max(120, space.height - 118)
        let across = (space.width - gap * CGFloat(made.all.count + 1)) / CGFloat(made.all.count)
        let width = max(min(across, tall * made.size.width / made.size.height), min(230, space.width * 0.62))
        return ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: gap) {
                if space != .zero { ForEach(made.all) { version in card(version, made, width: width) } }
            }
            .padding(gap)
            .frame(minWidth: space.width, minHeight: space.height)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { space = $0 }
    }

    private func card(_ version: SiteThemeStudio.Version, _ made: SiteThemeStudio.Versions, width: CGFloat) -> some View {
        let isNow = version.colour.kind == .now, scale = width / made.size.width
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SiteThemeSwatch(css: version.colour.css, size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: version.colour.title).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
                    if let reads = version.reads { Text(verbatim: reads.words).font(.ripul(SiteText.small)).foregroundStyle(reads.tone).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 34)
            Button {
                if !isNow { studio.use(version.colour.css, called: version.colour.word) }
                dismiss()
            } label: {
                VStack(spacing: 10) {
                    Image(uiImage: version.picture)
                        .resizable()
                        .frame(width: width, height: made.size.height * scale)
                        .overlay(alignment: .topLeading) { if showsWhere { SiteThemeRings(pieces: made.pieces, scale: scale) } }
                        .clipShape(.rect(cornerRadius: 26 * min(1, scale * 1.6), style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4) // theme-exempt: the shadow a phone casts
                    Text(isNow ? "Keep It" : "Use This").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(isNow ? .ripul(.textSecondary) : .ripul(.accent))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: isNow ? "Keep it as it is" : "Use \(version.colour.title)"))
            .accessibilityIdentifier("Sites.theme.version.\(version.colour.title)")
        }
        .frame(width: width)
    }
}

/// Lines around the pieces that change, on a picture.
struct SiteThemeRings: View {
    let pieces: [SiteColourPicture.Piece]
    let scale: CGFloat

    var body: some View {
        Canvas { context, _ in
            for piece in pieces where piece.frame.height < 240 {
                let frame = piece.frame.insetBy(dx: -3, dy: -3).applying(CGAffineTransform(scaleX: scale, y: scale))
                let path = piece.isRound ? Path(ellipseIn: frame) : Path(roundedRect: frame, cornerRadius: min(6, frame.height / 2))
                context.stroke(path, with: .color(.white), lineWidth: 2.5) // theme-exempt: lines that show on any colour
                context.stroke(path, with: .color(.black), lineWidth: 1) // theme-exempt: lines that show on any colour
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What this draft changes in the theme, in pictures: each by itself, before and after, and each undone by itself.
struct SiteThemeChangesView: View {
    let studio: SiteThemeStudio
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if studio.changes.isEmpty { ContentUnavailableView(themed: "No changes to the theme", systemImage: "paintpalette").padding(.top, 60) }
                    ForEach(studio.changes) { SiteThemeChangeCard(studio: studio, change: $0) }
                }
                .padding(16)
            }
            .background(Color.ripul(.surfaceSunken))
            .navigationTitle(studio.changes.count == 1 ? "1 Change" : "\(studio.changes.count) Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("Sites.theme.changesView")
    }
}

private struct SiteThemeChangeCard: View {
    let studio: SiteThemeStudio
    let change: SiteThemeChange
    @State private var pictures: SiteThemeStudio.BeforeAndAfter?
    @State private var isMade = false

    private var reach: String {
        let places = studio.uses?.count(change.changes) ?? 0, things = change.changes.count
        return (things == 1 ? "1 thing" : "\(things) things") + (places == 0 ? "" : places == 1 ? ", 1 place" : ", \(places) places")
    }

    var body: some View {
        let colours = studio.colours(of: change)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 5) {
                    if let from = colours.from { SiteThemeSwatch(css: from, size: 26) }
                    if colours.from != nil, colours.to != nil { Image(systemName: "arrow.right").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary)) }
                    if let to = colours.to { SiteThemeSwatch(css: to, size: 26) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: change.line).font(.ripul(SiteText.row, weight: .medium)).foregroundStyle(.ripul(.text))
                    if !change.changes.isEmpty { Text(verbatim: reach).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
                }
                Spacer(minLength: 8)
                Button("Undo This") { studio.undo(change) }.buttonStyle(.bordered).font(.ripul(SiteText.label))
            }
            if let pictures {
                HStack(spacing: 12) {
                    crop(pictures.before, "Live")
                    crop(pictures.after, "This change")
                }
            } else if isMade, !change.changes.isEmpty {
                Text(change.mode == .dark ? "None of the phones you have open shows it in the dark." : "It isn't on the phones you have open.").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary))
            }
        }
        .padding(16)
        .background(Color.ripul(.surface), in: .rect(cornerRadius: SitePanelRoom.corner, style: .continuous))
        .task(id: change) {
            pictures = await studio.pictures(of: change)
            isMade = true
        }
    }

    private func crop(_ picture: UIImage, _ title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
            Image(uiImage: picture).resizable().aspectRatio(contentMode: .fit)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.ripul(.separator)) }
        }
    }
}
#endif
