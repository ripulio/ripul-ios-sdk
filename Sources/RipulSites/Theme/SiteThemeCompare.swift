#if os(iOS)
import Observation
import SwiftUI
import RipulCmsCore
import RipulThemeKit

/// The picked colour as it is, deeper, softer and as its neighbour, each on the same screen: to choose by looking, not by
/// guessing. Ripul's `site_theme_versions` page, round pictures of a phone that is open.
struct SiteThemeVersionsView: View {
    let studio: SiteThemeStudio
    @State private var pictures = SiteThemePictures()
    @State private var isMade = false
    @State private var space = CGSize.zero
    @Environment(\.dismiss) private var dismiss

    private var name: String { studio.pick.map { studio.title(of: $0) } ?? "" }

    var body: some View {
        NavigationStack {
            SitesPage(slug: "site_theme_versions", rows: rows, slots: ["theme.version": { [pictures] said in AnyView(SiteThemePicture(pictures: pictures, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
                guard name == "theme.use", let version = pictures.made?.all.first(where: { $0.id == said.string("id") }) else { return }
                if version.colour.kind != .now { studio.use(version.colour.css, called: version.colour.word) }
                dismiss()
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { space = $0 }
            .background(Color.ripul(.surfaceSunken))
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Toggle("Show Where", isOn: $pictures.showsWhere).toggleStyle(.button) }
            }
        }
        .task {
            pictures.made = await studio.versions()
            isMade = true
        }
        #if targetEnvironment(macCatalyst)
        // Four phones side by side: as wide as the window lets it be.
        .frame(width: min(1240, max(640, studio.room.width - 120)), height: min(860, max(480, studio.room.height - 80)))
        #endif
        .accessibilityIdentifier("Sites.theme.versions")
    }

    private var rows: [String: SitesListRows.Rows] {
        let made = pictures.made, isReady = made != nil && space != .zero
        return ["host:site_theme_versions_state": [["isWaiting": SiteSettingsRows.yes(!isReady && !(isMade && made == nil)), "isEmpty": SiteSettingsRows.yes(isMade && made == nil), "isReady": SiteSettingsRows.yes(isReady), "name": .string(name)]],
                "host:site_theme_versions": made.map(cards) ?? []]
    }

    /// All of them at once where there is room, else as many as show well, the rest a swipe away.
    private func cards(_ made: SiteThemeStudio.Versions) -> SitesListRows.Rows {
        guard space != .zero else { return [] }
        let gap: CGFloat = 16, tall = max(120, space.height - 132), across = (space.width - gap * CGFloat(made.all.count + 1)) / CGFloat(made.all.count)
        let width = max(min(across, tall * made.size.width / made.size.height), min(230, space.width * 0.62)).rounded(.down)
        return made.all.map { version in
            let isNow = version.colour.kind == .now
            return ["id": .string(version.id), "title": .string(version.colour.title), "css": SiteThemeRows.hex(version.colour.css), "reads": .string(version.reads?.words ?? ""), "tone": .string(version.reads?.role ?? "mutedText"),
                    "wide": .number(Double(width)), "tall": .number(Double((made.size.height * width / made.size.width).rounded(.down))),
                    "word": .string(isNow ? "Keep It" : "Use This"), "wordInk": .string(isNow ? "mutedText" : "primary"), "does": .string(isNow ? "Keep it as it is" : "Use \(version.colour.title)")]
        }
    }
}

/// The pictures of a comparison, and whether what changes is marked on them.
@MainActor @Observable
private final class SiteThemePictures {
    var made: SiteThemeStudio.Versions?
    var showsWhere = true
}

private struct SiteThemePicture: View {
    let pictures: SiteThemePictures
    let id: String
    @State private var width: CGFloat = 0

    var body: some View {
        if let made = pictures.made, let version = made.all.first(where: { $0.id == id }) {
            let scale = width / made.size.width
            Image(uiImage: version.picture)
                .resizable()
                .overlay(alignment: .topLeading) { if pictures.showsWhere { SiteThemeRings(pieces: made.pieces, scale: scale) } }
                .clipShape(.rect(cornerRadius: 26 * min(1, scale * 1.6), style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4) // theme-exempt: the shadow a phone casts
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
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

/// What this draft changes in the theme, in pictures: each by itself, before and after, and each undone by itself. Ripul's
/// `site_theme_changes` page.
struct SiteThemeChangesView: View {
    let studio: SiteThemeStudio
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SitesPage(slug: "site_theme_changes", rows: ["host:site_theme_changes": SiteThemeRows(studio).changes, "host:site_theme_changes_state": [["isEmpty": SiteSettingsRows.yes(studio.changes.isEmpty)]]],
                      slots: ["theme.beforeAndAfter": { [studio] said in AnyView(SiteThemeBeforeAndAfter(studio: studio, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
                if name == "theme.undo", let change = studio.changes.first(where: { $0.id == said.string("id") }) { studio.undo(change) }
            }
            .background(Color.ripul(.surfaceSunken))
            .navigationTitle(SiteThemeRows.changes(studio.changes.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("Sites.theme.changesView")
    }
}

/// Where one change shows, on a phone that is open: the live theme, and that with this change alone.
private struct SiteThemeBeforeAndAfter: View {
    let studio: SiteThemeStudio
    let id: String
    @State private var pictures: SiteThemeStudio.BeforeAndAfter?
    @State private var isMade = false

    private var change: SiteThemeChange? { studio.changes.first { $0.id == id } }

    var body: some View {
        // Never nothing: work begun by a view that isn't there isn't begun.
        VStack(alignment: .leading, spacing: 0) {
            if let pictures {
                HStack(spacing: 12) {
                    crop(pictures.before, "Live")
                    crop(pictures.after, "This change")
                }
            } else if isMade, let change, !change.changes.isEmpty {
                Text(change.mode == .dark ? "None of the phones you have open shows it in the dark." : "It isn't on the phones you have open.").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: change) {
            guard let change else { return }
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
