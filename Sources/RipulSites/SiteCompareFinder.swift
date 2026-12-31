#if os(iOS)
import Observation
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// The site's things of each kind as they have been read so far (`SiteBoxReader`, `SiteButtonReader`), and the pictures of them.
///
/// It is kept with the open site, so that whoever goes from the sheet to a page and back finds it as it was. A page or a form is drawn
/// again only once it, or the theme, is another.
@MainActor @Observable
final class SiteCompareFinder {
    /// The kind that is looked at.
    var kind = SiteKind.buttons
    /// The pictures of text boxes have something typed in them, or are of empty ones.
    var isFilled = true
    private(set) var sheets: [SiteKind: SiteCompared] = [:]
    /// How many of the pages and forms have been drawn, while they are being.
    private(set) var progress: (done: Int, all: Int)?
    private(set) var hasRead: Set<SiteKind> = []
    var sheet: SiteCompared { sheets[kind] ?? SiteCompared([]) }

    /// A picture, and its size in points.
    struct Picture { let image: UIImage, size: CGSize }

    /// What is drawn at a time: a page or a form, for the things of a kind that are on it.
    private enum Source: Hashable { case page(String), form(String) }
    private struct Drawing: Hashable { let kind: SiteKind, source: Source, isFilled: Bool }
    /// What it was drawn from: with any of it another, so is what comes out.
    private struct Kept { let from: CmsJSON, reads: [SiteThingRead] }
    @ObservationIgnored private var kept: [Drawing: Kept] = [:]
    @ObservationIgnored private var look: (theme: CmsJSON?, functions: CmsJSON?, platform: CmsThemePlatform, isDark: Bool)?
    /// What each form is called, by its slug, and each page, by its id; and the forms that nothing on the site opens.
    private(set) var names: [String: String] = [:]
    private(set) var unopened: Set<String> = []
    /// Goes up with every picture that comes.
    private(set) var turn = 0
    private struct Shown: Hashable { let kind: SiteKind, isFilled: Bool }
    /// The corners the site has, for those that are measured.
    @ObservationIgnored private var corners: Set<Int> = []
    private var pictures: [Shown: [String: Picture]] = [:]

    /// The picture of a thing as it is asked for now. Of the other way until that has been drawn, for its room.
    func picture(_ id: String) -> (picture: Picture, isIt: Bool)? {
        if let own = pictures[Shown(kind: kind, isFilled: isFilled || !kind.canBeEmpty)]?[id] { return (own, true) }
        return pictures[Shown(kind: kind, isFilled: !isFilled)]?[id].map { ($0, false) }
    }

    /// Draw what hasn't been, a page or a form at a time with a breath between, so that the sheet can be looked through meanwhile.
    func read(_ workspace: SiteWorkspace) async {
        let phone = workspace.active
        await read(workspace.editor.document, on: phone?.platform ?? .ios, isDark: phone?.places.runtime?.theme.isDark ?? false)
    }

    /// The same of a site that isn't open.
    func read(_ site: SiteDocument, on platform: CmsThemePlatform = .ios, isDark: Bool = false) async {
        let kind = kind, isFilled = isFilled || !kind.canBeEmpty
        guard let window = RipulChrome.appWindow() else { return }
        let theme = await SiteThemeStudio.config(site.themeJSON ?? .object([:])), functions = await Self.functions(site.json["functions"])
        await theme?.fontsAreHere(on: platform)
        guard !Task.isCancelled else { return }
        if let look, look.theme == site.themeJSON, look.functions == site.json["functions"], look.platform == platform, look.isDark == isDark {} else { (kept, pictures, sheets, hasRead) = ([:], [:], [:], []) }
        look = (site.themeJSON, site.json["functions"], platform, isDark)
        let all = await Self.sources(of: kind, in: site), waiting = all.filter { kept[Drawing(kind: kind, source: $0.source, isFilled: isFilled)]?.from != $0.from }
        (names, unopened) = await Self.names(of: site)
        corners = SiteButtons.corners(of: site)
        let specimens = CmsSpecimens(theme: theme, functions: functions, platform: platform, isDark: isDark), sketch = SiteSketch(window: window, isDark: specimens.isDark)
        let boxes = SiteBoxReader(site, specimens, sketch), buttons = SiteButtonReader(site, specimens, sketch)
        var shown = Date()
        if !waiting.isEmpty { progress = (0, waiting.count) }
        defer { progress = nil }
        for (index, one) in waiting.enumerated() {
            let reads = switch (kind, one.source) {
            case (.boxes, .form(let slug)): await boxes.boxes(of: slug, filled: isFilled)
            case (.buttons, .form(let slug)): await buttons.buttons(onForm: slug)
            case (.buttons, .page(let id)): await buttons.buttons(onPage: id)
            case (.boxes, .page): [SiteThingRead]()
            }
            // Put away, or something else asked for: what has been drawn is kept for the next time.
            guard !Task.isCancelled else { return }
            kept[Drawing(kind: kind, source: one.source, isFilled: isFilled)] = Kept(from: one.from, reads: reads)
            pictures[Shown(kind: kind, isFilled: isFilled), default: [:]].merge(reads.map { ($0.thing.id, Picture(image: UIImage(cgImage: $0.picture), size: $0.size)) }) { $1 }
            progress = (index + 1, waiting.count)
            // Put in order now and then: at each page everything on the sheet would move.
            if Date().timeIntervalSince(shown) > 1.2 { gather(kind, all.map(\.source), isFilled); shown = Date() }
            try? await Task.sleep(for: .milliseconds(8))
        }
        gather(kind, all.map(\.source), isFilled)
        hasRead.insert(kind)
    }

    private func gather(_ kind: SiteKind, _ sources: [Source], _ isFilled: Bool) {
        var things = sources.flatMap { (kept[Drawing(kind: kind, source: $0, isFilled: isFilled)]?.reads ?? []).map(\.thing) }
        if kind == .buttons {
            let looks = SiteButtonLook.settled(things.compactMap { if case .button(let look) = $0.look { look } else { nil } }, known: corners)
            things = zip(things, looks).map { SiteThing(home: $0.home, path: $0.path, title: $0.title, words: $0.words, look: .button($1)) }
        }
        // Empty or not they look the same. What came first stays, and nothing on the sheet moves for a picture.
        if isFilled || (sheets[kind]?.count ?? 0) < things.count { sheets[kind] = SiteCompared(things) }
        turn += 1
    }

    /// The pages and forms that may have some, as the site keeps them, each with what it is drawn from.
    private nonisolated static func sources(of kind: SiteKind, in site: SiteDocument) async -> [(source: Source, from: CmsJSON)] {
        let actions = Dictionary((site.json["mutations"]?.arrayValue ?? []).compactMap { one in one.objectValue?.string("slug").map { ($0, one) } }) { first, _ in first }
        let forms = site.forms.map { (source: Source.form($0), from: actions[$0] ?? .null) }
        guard kind == .buttons else { return forms }
        return (site.json["pages"]?.arrayValue ?? []).compactMap { page in page.objectValue?.string("id").map { (source: Source.page($0), from: page) } } + forms
    }

    private nonisolated static func names(of site: SiteDocument) async -> ([String: String], Set<String>) {
        let forms = (site.json["mutations"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { one in one.string("slug").map { ($0, one.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? SiteFieldShape.words($0)) } }
        let pages = (site.json["pages"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { page in page.string("id").map { ($0, page.string("title").flatMap { $0.isEmpty ? nil : $0 } ?? SiteFieldShape.words(page.string("slug") ?? "")) } }
        return (Dictionary(pages + forms) { $1 }, site.unopenedForms)
    }

    private nonisolated static func functions(_ json: CmsJSON?) async -> [CmsFunctionDef] {
        (json?.arrayValue ?? []).compactMap { one in (try? SiteJSON.encode(one)).flatMap { try? JSONDecoder().decode(CmsFunctionDef.self, from: $0) } }
    }
}

// MARK: - For Ripul's pages

/// What the pages of the sheet are given to draw: `site_compare`, and `site_compare_alike` for one look or one name.
@MainActor
struct SiteCompareRows {
    typealias Row = [String: CmsJSON]
    let finder: SiteCompareFinder

    private static func yes(_ isSo: Bool) -> CmsJSON { SiteSettingsRows.yes(isSo) }
    private static func count(_ count: Int, _ one: String, _ many: String) -> String { "\(count) \(count == 1 ? one : many)" }
    private func source(_ thing: SiteThing) -> String { finder.names[thing.source] ?? thing.source }

    /// "Notes, Job name, Tax code and 5 more".
    static func few(_ names: [String], most: Int = 3) -> String {
        guard names.count > most + 1 else { return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") }
        return names.prefix(most).joined(separator: ", ") + " and \(names.count - most) more"
    }

    var state: Row {
        let kind = finder.kind, sheet = finder.sheet, progress = finder.progress, hasRead = finder.hasRead.contains(kind)
        let places = [(sheet.pages, "page", "pages"), (sheet.forms, "form", "forms")].filter { $0.0 > 0 }.map { Self.count($0.0, $0.1, $0.2) }.joined(separator: " and ")
        return [
            "kind": .string(kind.rawValue), "kinds": .array(SiteKind.allCases.map { .object(["value": .string($0.rawValue), "label": .string($0.title)]) }),
            "isReading": Self.yes(progress != nil || !hasRead), "reads": .string(progress.map { "Drawing the \(kind == .boxes ? "forms" : "pages and forms"): \($0.done) of \($0.all)" } ?? "Reading the site"),
            "isEmpty": Self.yes(hasRead && progress == nil && sheet.count == 0), "none": .string("No \(kind.title.lowercased())"),
            "noneSays": .string(kind == .boxes ? "None of this site’s forms has anything to type in." : "There are none on this site’s pages and forms."), "hasAny": Self.yes(sheet.count > 0),
            "says": .string("\(kind.count(sheet.count)) on \(places), in \(Self.count(sheet.groups.count, "look", "looks"))"), "canBeEmpty": Self.yes(kind.canBeEmpty && sheet.count > 0),
            "way": .string(finder.isFilled ? "filled" : "empty"), "ways": .array([.object(["value": .string("filled"), "label": .string("Filled In")]), .object(["value": .string("empty"), "label": .string("Empty")])]),
            "hasNames": Self.yes(!sheet.names.isEmpty), "names": .string(sheet.names.count == 1 ? "1 name looks different from place to place" : "\(sheet.names.count) names look different from place to place"),
            "namesSay": .string(Self.few(sheet.names.map(\.title))),
        ]
    }

    /// A card for each look: how many have it, and one or two of them.
    var looks: [Row] {
        finder.sheet.groups.map { group in
            // Two of a common one, from two places, to see that they are alike.
            let first = group.things.first, second = group.things.count >= 20 ? group.things.first { $0.source != first?.source && $0.title != first?.title } : nil
            let samples = [first, second].compactMap(\.self), left = group.things.count - samples.count
            // Two small ones stand side by side.
            let isBeside = samples.count == 2 && samples.allSatisfy { (finder.picture($0.id)?.picture.size.width ?? .infinity) < 168 }
            return ["id": .string(group.id), "section": .string(group.isOdd ? "Odd ones out" : ""), "count": .string("\(group.things.count)"), "title": .string(group.title), "like": .string(group.like ?? ""), "hasMore": Self.yes(left > 0), "isBeside": Self.yes(isBeside),
                    "samples": .array(samples.enumerated().map { index, thing in
                        .object(["id": .string(thing.id), "title": .string(thing.title), "place": .string(source(thing)), "more": .string(index == samples.count - 1 && left > 0 ? "\(left) more" : "")])
                    })]
        }
    }

    /// Each thing of these looks, one after another.
    func things(_ groups: [SiteCompared.Group], named: Bool) -> [Row] {
        groups.flatMap { group in
            group.things.map { thing in
                ["key": .string(thing.id), "section": .string(named ? group.title : ""), "title": .string(named ? source(thing) : thing.title), "place": .string(named ? "" : source(thing)),
                 "note": .string(finder.unopened.contains(thing.home.form ?? "") ? "No page opens this form" : "")]
            }
        }
    }
}

extension SiteDocument {
    /// The forms that nothing else on the site names: no page, no other form, no widget. What is counted of them doesn't open them.
    var unopenedForms: Set<String> {
        var left = Set(forms)
        func look(_ value: CmsJSON, in own: String?) {
            switch value {
            case .string(let word): if word != own { left.remove(word) }
            case .object(let object): for (key, value) in object where key != "analytics" { look(value, in: own) }
            case .array(let list): for value in list { look(value, in: own) }
            default: break
            }
        }
        for (key, value) in json where key != "analytics" {
            guard key == "mutations" else { look(value, in: nil); continue }
            for one in value.arrayValue ?? [] { look(one, in: one.objectValue?.string("slug")) }
        }
        return left
    }
}
#endif
