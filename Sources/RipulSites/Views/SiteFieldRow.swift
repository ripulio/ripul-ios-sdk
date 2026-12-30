#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulThemeKit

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
    /// The thing in the block that is picked, and whether the designs that look just as it does are changed with it.
    var item: SiteItem?
    var changesAlike = true
    /// The words that are listed over all the settings, by where they are kept.
    var listed: Set<[SiteKey]> = []
    /// The pieces of a design that say the same as another does, by that other: how they look is changed with it, where it is the same.
    var twins: [[SiteKey]: [[SiteKey]]] = [:]
    /// What of the block a person sees on the page.
    let onPage: SiteOnPage

    var site: SiteDocument { workspace.editor.document }

    /// Nothing at all is what an empty one is taken for.
    func value(_ path: [SiteKey]) -> CmsJSON? { CmsJSON.object(block)[path].flatMap { $0 == .null ? nil : $0 } }

    /// The places a setting is kept: its own, and the same in each design that is changed with this one.
    func everywhere(_ paths: [[SiteKey]]) -> [[SiteKey]] {
        let all = paths + paths.flatMap { path in
            guard let piece = twins.first(where: { path.count > $0.key.count && path.starts(with: $0.key) }) else { return [[SiteKey]]() }
            return piece.value.map { $0 + path[piece.key.count...] }.filter { !paths.contains($0) && value($0) == value(path) }
        }
        return changesAlike ? all + all.flatMap { item?.alike($0) ?? [] } : all
    }

    func set(_ path: [SiteKey], to value: CmsJSON?, name: String) { workspace.editor.set(ref, everywhere([path]), to: value, name: name) }

    /// What a text says, as its block is now or as it was drawn.
    func text(of phrase: SitePhrase, in block: [String: CmsJSON]? = nil) -> String? {
        let json = CmsJSON.object(block ?? self.block)
        return phrase.isOfRow ? SiteRowText.text(at: phrase.path, in: json) : json[phrase.path]?.stringValue
    }

    /// Say this in a text, wherever it is kept.
    func say(_ text: String, in phrase: SitePhrase, name: String, isTyped: Bool = true) {
        workspace.editor.set(ref, everywhere([phrase.path] + phrase.copies), to: text, name: name, isOfRow: phrase.isOfRow, isTyped: isTyped)
    }

    /// Whether words typed at a path differ from what the site has there, or from `usual` where it has nothing.
    /// A box says its words again as it takes the keyboard, and that is no change. Asked of the site as it is
    /// now: what a row was drawn with can be a letter behind somebody typing fast.
    func differ(_ words: String, at path: [SiteKey], usual: CmsJSON? = nil) -> Bool {
        let now = site.block(ref).flatMap { CmsJSON.object($0)[path] } ?? usual
        return words != now?.displayString ?? ""
    }

    func isOpen(_ path: [SiteKey]) -> Bool { open.wrappedValue.contains(path) }
    func toggle(_ path: [SiteKey]) { open.wrappedValue.formSymmetricDifference([path]) }

    /// The settings that are listed now, and the ones that wait under Add. One that is asked for is opened, and is the site's
    /// once something is put in it.
    func asked(_ all: [SiteAsked]) -> (listed: [SiteAsked], waiting: [SiteAsked]) {
        SiteAsked.sorted(all) { path in value(path).map { $0 != .string("") } == true || isOpen(path) }
    }

    var summary: SiteFieldSummary { SiteFieldSummary { kind, slug in names(kind).first { $0.value == slug }?.label } }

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
        case "imageSource": return list("imageSources")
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
    func choices(for field: SiteBlockCatalogue.Field, at path: [SiteKey] = []) -> (names: [(value: String, label: String)], none: String)? {
        guard case .text(_, _, let kind) = field.kind else { return nil }
        // One of the box's own.
        if kind == "choice" {
            let own = value(Array(path.dropLast()))?.objectValue.flatMap { SiteFormBox($0, rows: workspace.rows) }?.choices ?? []
            return own.isEmpty ? nil : (names: own.map { ($0.value, $0.label) }, none: "Nothing chosen")
        }
        if kind == "masthead" {
            let own = (site.json.object("theme")?.object("mastheads") ?? [:]).keys.sorted().filter { $0 != "standard" }
            return (names: [("standard", "Standard")] + own.map { ($0, SiteFieldShape.words($0)) } + [("none", "No header")], none: "The site’s usual")
        }
        let (key, everySite): (String, [String])
        switch field.key {
        case "listStyle": (key, everySite) = ("listStyles", ["system", "plain", "cards"])
        case "cardStyle": (key, everySite) = ("cardStyles", ["plain", "elevated", "outlined"])
        case "style" where block.string("type") == "masthead": (key, everySite) = ("mastheads", ["standard"])
        default:
            guard let kind else { return nil }
            let list = kind == "cardTone" ? tones : names(kind)
            if list.isEmpty { return nil }
            return (names: list, none: field.asking.unset ?? field.emptyLabel ?? "None")
        }
        let own = (site.json.object("theme")?.object(key) ?? [:]).keys.sorted().filter { !everySite.contains($0) }
        return (names: (everySite + own).map { (value: $0, label: SiteFieldShape.words($0)) }, none: "The site's usual")
    }

    /// It names one of the theme's styles, which every block that names it shares.
    func isThemeStyle(_ field: SiteBlockCatalogue.Field) -> Bool {
        if case .text(_, _, "masthead") = field.kind { return true }
        return ["listStyle", "cardStyle"].contains(field.key) || field.key == "style" && block.string("type") == "masthead"
    }

    /// The colour styles a card can take: the ones every card style has, and then the site's own.
    private var tones: [(value: String, label: String)] {
        let every = ["tint", "success", "warning", "error"], styles = (site.json.object("theme")?.object("cardStyles") ?? [:]).values
        let own = Set(styles.compactMap { $0.objectValue?.object("tones") }.flatMap(\.keys)).subtracting(every).sorted()
        return (every + own).map { ($0, SiteFieldShape.words($0)) }
    }

    /// What the action named beside a setting asks for: the name of each box of its form, and the words over it.
    func asks(beside path: [SiteKey]) -> [(name: String, label: String)] {
        let home = Array(path.dropLast())
        guard let slug = ["mutationSlug", "run"].lazy.compactMap({ value(home + [.key($0)])?.stringValue }).first,
              let action = site.json["mutations"]?.arrayValue?.lazy.compactMap(\.objectValue).first(where: { $0.string("slug") == slug })?.object("action") else { return [] }
        return (action["inputs"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { input in
            (input.string("name") ?? input.string("key")).map { ($0, input.string("label") ?? SiteValue.label($0, among: [])) }
        }
    }

    /// The rows that a setting names a value of: of the list named beside it or beside what it is in, or else of the one its place
    /// is drawn from. `titleQuery>column` is the rows kept inside a value of a list's own; with no name at all, nobody here knows.
    func source(_ queryKey: String, at path: [SiteKey]) -> SiteTextSource {
        guard !queryKey.isEmpty else { return SiteTextSource() }
        let names = queryKey.split(separator: ">").map(String.init)
        func own(_ key: String) -> String? {
            var home = Array(path.dropLast())
            while home.count > 1 {
                if let own = value(home + [.key(key)])?.stringValue, !own.isEmpty { return own }
                home.removeLast()
            }
            return props.string(key).flatMap { $0.isEmpty ? nil : $0 }
        }
        let place = SiteTextSource(of: path, in: block)
        guard let list = own(names[0]) else { return names[0] == "querySlug" ? place : SiteTextSource() }
        // As the page has them: a card's own rows, or another list's.
        return names.count > 1 ? SiteTextSource(list: list, inside: own(names[1]).map { [$0] } ?? [], isOther: true) : list == place.list ? place : SiteTextSource(list: list, isOther: true)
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
