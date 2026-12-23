#if os(iOS)
import SwiftUI
import RipulAgent

/// What the settings of one block read and write, whatever they are.
@MainActor
struct SiteFieldContext {
    let ref: SiteBlockRef
    /// The block as it is now.
    let block: [String: CmsJSON]
    let workspace: SiteWorkspace
    /// The block's settings with its kind's defaults under them.
    let props: [String: CmsJSON]
    /// The settings that are opened, to show what is in them.
    let open: Binding<Set<[SiteKey]>>

    var site: SiteDocument { workspace.editor.document }

    func value(_ path: [SiteKey]) -> CmsJSON? { CmsJSON.object(block)[path] }

    func set(_ path: [SiteKey], to value: CmsJSON?, name: String) { workspace.editor.set(ref, path, to: value, name: name) }

    /// Whether words typed at a path differ from what the site has there, or from `usual` where it has nothing.
    /// A box says its words again as it takes the keyboard, and that is no change. Asked of the site as it is
    /// now: what a row was drawn with can be a letter behind somebody typing fast.
    func differ(_ words: String, at path: [SiteKey], usual: CmsJSON? = nil) -> Bool {
        let now = site.block(ref).flatMap { CmsJSON.object($0)[path] } ?? usual
        return words != now?.displayString ?? ""
    }

    func isOpen(_ path: [SiteKey]) -> Bool { open.wrappedValue.contains(path) }
    func toggle(_ path: [SiteKey]) { open.wrappedValue.formSymmetricDifference([path]) }

    /// Names to pick from, for a setting that names another part of the site.
    func names(_ kind: String) -> [(value: String, label: String)] {
        func list(_ key: String) -> [(String, String)] {
            (site.json[key]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { item in
                (item.string("slug") ?? item.string("id")).map { ($0, item.string("name") ?? $0) }
            }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        }
        switch kind {
        case "query": return list("queries") + list("views")
        case "mutation": return list("mutations")
        case "table": return list("tables")
        case "columnView": return list("columnViews")
        case "cardView": return list("cardViews")
        case "fileStore": return list("fileStores")
        case "pageSlug": return workspace.pages.map { ($0.slug, $0.title) }
        case "grid", "block", "columnDefs":
            var out: [(String, String)] = []
            site.walk(ref.pageId) { _, blocks in
                for block in blocks.compactMap(\.objectValue) {
                    let type = block.string("type") ?? ""
                    guard let slug = block.string("slug"), kind == "block" || (kind == "grid" && type == "agGrid") || (kind == "columnDefs" && type == "columnDefs") else { continue }
                    out.append((slug, SiteDocument.title(block, type: workspace.catalogue[type])))
                }
                return true
            }
            return out
        default: return []
        }
    }

    /// What a written setting may say, where that is a list of names: another part of the site, or a
    /// style, its theme's own after the ones every site has.
    func choices(for field: SiteBlockCatalogue.Field) -> (names: [(value: String, label: String)], none: String)? {
        guard case .text(_, _, let kind) = field.kind else { return nil }
        let (key, everySite): (String, [String])
        switch field.key {
        case "listStyle": (key, everySite) = ("listStyles", ["system", "plain", "cards"])
        case "cardStyle": (key, everySite) = ("cardStyles", ["plain", "elevated", "outlined"])
        case "style" where block.string("type") == "masthead": (key, everySite) = ("mastheads", ["standard"])
        default:
            guard let kind else { return nil }
            let list = names(kind)
            if list.isEmpty { return nil }
            return (names: list, none: field.emptyLabel ?? "None")
        }
        let own = (site.json.object("theme")?.object(key) ?? [:]).keys.sorted().filter { !everySite.contains($0) }
        return (names: (everySite + own).map { (value: $0, label: SiteFieldShape.words($0)) }, none: "The site's usual")
    }

    /// The columns a query gives, read from the rows a phone has shown.
    func columns(of query: String?) -> [String] { query.map(workspace.columns(of:)) ?? [] }
}

// MARK: - A line

/// One line of the settings: how far in it stands, and what it stands on.
struct SiteSettingLine: ViewModifier {
    /// How many settings it is inside of.
    var depth = 0
    /// It is what was tapped, or is being typed in.
    var isLit = false

    private static let side = SitePanelRoom.line
    #if targetEnvironment(macCatalyst)
    private static let air: CGFloat = 3
    #else
    private static let air: CGFloat = 6
    #endif

    func body(content: Content) -> some View {
        content
            .padding(.vertical, Self.air)
            .frame(maxWidth: .infinity, minHeight: SiteRow.height, alignment: .leading)
            .listRowInsets(EdgeInsets(top: 0, leading: Self.side * CGFloat(depth + 1), bottom: 0, trailing: Self.side))
            .listRowBackground(SiteShade.card.overlay(Color.ripul(.accent).opacity(isLit ? 0.12 : 0)))
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

/// What a setting is called.
struct SiteSettingName: View {
    let words: String

    init(_ words: String) { self.words = words }

    var body: some View { Text(verbatim: words).font(.ripul(SiteText.setting)).foregroundStyle(Color.ripul(.text)).lineLimit(2) }
}

/// A setting whose value needs the whole width: its name small, over it.
struct SiteStackedLine<Content: View>: View {
    let name: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name).font(.ripul(SiteText.small, weight: .medium)).foregroundStyle(.ripul(.textSecondary)).lineLimit(1)
            content()
        }
    }
}

/// Points at what a line leads to, or down at what it has opened.
struct SiteArrow: View {
    var isOpen = false

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.ripul(SiteText.small, weight: .semibold))
            .foregroundStyle(.ripul(.textTertiary))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .accessibilityHidden(true)
    }
}

/// A line that shows more under it when it is pressed.
struct SiteOpener<Label: View>: View {
    let isOpen: Bool
    var hasArrow = true
    let toggle: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                label()
                if hasArrow { SiteArrow(isOpen: isOpen) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SitePressed())
        .accessibilityValue(isOpen ? Text("Open") : Text("Closed"))
    }
}

/// What explains a setting: its first lines, and the rest when they are pressed.
struct SiteHelp: View {
    let text: String
    @State private var isWhole = false

    var body: some View {
        Text(verbatim: text)
            .font(.ripul(SiteText.small))
            .foregroundStyle(.ripul(.textSecondary))
            .lineLimit(isWhole ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
            .onTapGesture { isWhole.toggle() }
    }
}

/// "3 items", "On", a colour's name: a closed setting in a word.
enum SiteFieldSummary {
    static func of(_ value: CmsJSON?) -> String? {
        switch value {
        case .array(let list): list.isEmpty ? "None" : "\(list.count)"
        case .object(let object): object.string("text") ?? object.string("label") ?? (object.isEmpty ? "None" : "Set")
        case .string(let text): text
        default: nil
        }
    }
}

extension SiteBlockCatalogue.Field {
    /// It is several settings, and not one.
    var holdsMore: Bool {
        switch kind {
        case .group, .list, .pairs, .words, .typography, .styledText, .choices, .columns, .link: true
        default: false
        }
    }
}
#endif
