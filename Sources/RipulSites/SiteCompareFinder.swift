#if os(iOS)
import Observation
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// What questions about the site have found so far (`SiteQuestion`), and pictures of it.
///
/// It is kept with the open site, so that whoever goes from the sheet to a page and back finds it as it was. A piece is drawn once,
/// whatever is asked of it after, and again only when its page or its form, or the theme, is another.
@MainActor @Observable
final class SiteCompareFinder {
    /// What is asked.
    var question = SiteQuestion.own.first ?? SiteQuestion(id: "", name: "", same: [:], compare: [])
    /// The piece that somebody wants the others of, where the sheet was opened from one.
    struct Start: Hashable { let home: SiteBlockRef, path: [SiteKey] }
    var start: Start?
    /// The pictures of text boxes have something typed in them, or are of empty ones.
    var isFilled = true
    private(set) var sheets: [SiteQuestion: SiteCompared] = [:]
    /// How many of the pages and forms have been drawn, while they are being.
    private(set) var progress: (done: Int, all: Int)?
    private(set) var hasRead: Set<SiteQuestion> = []
    var sheet: SiteCompared { sheets[question] ?? SiteCompared([], by: []) }

    /// A picture, and its size in points.
    struct Picture { let image: UIImage, size: CGSize }

    /// What is drawn at a time: a page, a form's buttons, or its text boxes.
    private enum Source: Hashable { case page(String), form(String), boxes(String, isFilled: Bool) }
    /// What it was drawn from: with any of it another, so is what comes out. And which pieces were drawn, whether or not there was anything to see.
    private struct Kept { let from: CmsJSON; var drawn: Set<String> = [], reads: [String: SiteThingRead] = [:], order: [String] = [] }
    @ObservationIgnored private var kept: [Source: Kept] = [:]
    @ObservationIgnored private var pieces: [String: (from: CmsJSON, all: [SitePieces.Piece])] = [:]
    @ObservationIgnored private var look: (theme: CmsJSON?, functions: CmsJSON?, platform: CmsThemePlatform, isDark: Bool)?
    /// What each form is called, by its slug, and each page, by its id; and the forms that nothing on the site opens.
    private(set) var names: [String: String] = [:]
    private(set) var unopened: Set<String> = []
    /// Goes up with every picture that comes.
    private(set) var turn = 0
    private struct Shown: Hashable { let id: String, isFilled: Bool }
    /// The corners the site has, for those that are measured.
    @ObservationIgnored private var corners: Set<Int> = []
    private var pictures: [Shown: Picture] = [:]

    /// The picture of a thing as it is asked for now. Of the other way until that has been drawn, for its room.
    func picture(_ id: String) -> (picture: Picture, isIt: Bool)? {
        if let own = pictures[Shown(id: id, isFilled: isFilled || !question.canBeEmpty)] { return (own, true) }
        return pictures[Shown(id: id, isFilled: !isFilled)].map { ($0, false) }
    }

    /// Draw what hasn't been, a page or a form at a time with a breath between, so that the sheet can be looked through meanwhile.
    func read(_ workspace: SiteWorkspace) async {
        let phone = workspace.active
        await read(workspace.editor.document, on: phone?.platform ?? .ios, isDark: phone?.places.runtime?.theme.isDark ?? false, workspace.catalogue)
    }

    /// Know what there is, with nothing drawn: enough to choose what to ask by, and to say how many that would find.
    /// The piece it starts from comes back with all that is so of it.
    func prepare(_ workspace: SiteWorkspace, from start: Start? = nil) async -> SitePieces.Piece? {
        let phone = workspace.active, site = workspace.editor.document
        let specimens = await ready(site, on: phone?.platform ?? .ios, isDark: phone?.places.runtime?.theme.isDark ?? false, workspace.catalogue)
        turn += 1
        guard let start, let specimens, let window = RipulChrome.appWindow(), let own = piece(at: start.path, in: start.home) else { return nil }
        // Drawn, to be asked by how it looks too.
        let read = await SitePieceReader(site, specimens, SiteSketch(window: window, isDark: specimens.isDark)).read([own]).first
        guard let face = read?.thing.face.flatMap({ SiteFace.settled([$0], known: corners).first }) else { return own }
        return own.with(face.facts(isPressed: own.facts[SiteFact.Key.pressed]?.id == "yes"))
    }

    /// The same of a site that isn't open.
    func read(_ site: SiteDocument, on platform: CmsThemePlatform = .ios, isDark: Bool = false, _ catalogue: SiteBlockCatalogue) async {
        let question = question, isFilled = isFilled || !question.canBeEmpty
        guard let window = RipulChrome.appWindow(), let specimens = await ready(site, on: platform, isDark: isDark, catalogue) else { return }
        let sketch = SiteSketch(window: window, isDark: specimens.isDark)
        let all = sources(for: question, in: site, isFilled)
        for one in all where kept[one.source]?.from != one.from { kept[one.source] = Kept(from: one.from) }
        let waiting = all.filter { one in if case .page = one.source { one.pieces.contains { kept[one.source]?.drawn.contains($0.id) != true } } else { kept[one.source]?.drawn.isEmpty != false } }
        let boxes = SiteBoxReader(site, specimens, sketch), reader = SitePieceReader(site, specimens, sketch)
        var shown = Date()
        if !waiting.isEmpty { progress = (0, waiting.count) }
        defer { progress = nil }
        for (index, one) in waiting.enumerated() {
            let new = one.pieces.filter { kept[one.source]?.drawn.contains($0.id) != true }
            let reads = switch one.source {
            case .boxes(let slug, let isFilled): await boxes.boxes(of: slug, filled: isFilled)
            case .form(let slug): await reader.buttons(onForm: slug)
            case .page: await reader.read(new)
            }
            // Put away, or something else asked for: what has been drawn is kept for the next time.
            guard !Task.isCancelled else { return }
            kept[one.source]?.drawn.formUnion(one.pieces.isEmpty ? ["all"] : new.map(\.id))
            for read in reads { kept[one.source]?.reads[read.thing.id] = read }
            kept[one.source]?.order += reads.map(\.thing.id)
            pictures.merge(reads.map { (Shown(id: $0.thing.id, isFilled: isFilled), Picture(image: UIImage(cgImage: $0.picture), size: $0.size)) }) { $1 }
            progress = (index + 1, waiting.count)
            // Put in order now and then: at each page everything on the sheet would move.
            if Date().timeIntervalSince(shown) > 1.2 { gather(question, all, isFilled); shown = Date() }
            try? await Task.sleep(for: .milliseconds(8))
        }
        gather(question, all, isFilled)
        hasRead.insert(question)
    }

    /// The app's own views in the site's theme, with every piece known. Nil when nobody waits for it any more.
    private func ready(_ site: SiteDocument, on platform: CmsThemePlatform, isDark: Bool, _ catalogue: SiteBlockCatalogue) async -> CmsSpecimens? {
        let theme = await SiteThemeStudio.config(site.themeJSON ?? .object([:])), functions = await Self.functions(site.json["functions"])
        await theme?.fontsAreHere(on: platform)
        guard !Task.isCancelled else { return nil }
        if let look, look.theme == site.themeJSON, look.functions == site.json["functions"], look.platform == platform, look.isDark == isDark {} else { (kept, pieces, pictures, sheets, hasRead) = ([:], [:], [:], [:], []) }
        look = (site.themeJSON, site.json["functions"], platform, isDark)
        (names, unopened) = await Self.names(of: site)
        corners = SitePieces.corners(of: site)
        let specimens = CmsSpecimens(theme: theme, functions: functions, platform: platform, isDark: isDark)
        await list(site, catalogue, specimens)
        return Task.isCancelled ? nil : specimens
    }

    private typealias Asked = (source: Source, from: CmsJSON, pieces: [SitePieces.Piece])

    /// The pages and forms that may have some, as the site keeps them, each with what it is drawn from.
    private func sources(for question: SiteQuestion, in site: SiteDocument, _ isFilled: Bool) -> [Asked] {
        let pages = (site.json["pages"]?.arrayValue ?? []).compactMap { page -> Asked? in
            guard let id = page.objectValue?.string("id"), let meant = pieces[id]?.all.filter({ question.means($0.facts) != false }), !meant.isEmpty else { return nil }
            return (.page(id), page, meant)
        }
        let actions = Dictionary((site.json["mutations"]?.arrayValue ?? []).compactMap { one in one.objectValue?.string("slug").map { ($0, one) } }) { first, _ in first }
        // What is on a form is found on the drawing: only what kind of thing that can be is known before.
        let forms: [Asked] = question.mayMean(SitePieces.button) ? site.forms.map { (.form($0), actions[$0] ?? .null, []) } : []
        let boxes: [Asked] = question.mayMean([SitePieces.kind("textBox", nil), SitePieces.pressed("no")]) ? site.forms.map { (.boxes($0, isFilled: isFilled), actions[$0] ?? .null, []) } : []
        return pages + forms + boxes
    }

    /// Every piece of every page, with what is so of it that needs no drawing. Of a page that is as it was, the ones there were.
    private func list(_ site: SiteDocument, _ catalogue: SiteBlockCatalogue, _ specimens: CmsSpecimens) async {
        for page in site.json["pages"]?.arrayValue ?? [] {
            guard let id = page.objectValue?.string("id"), pieces[id]?.from != page else { continue }
            let all = await Self.pieces(on: id, of: site, catalogue)
            guard !Task.isCancelled else { return }
            pieces[id] = (page, all.map { piece in
                // How words are lettered the theme says, as it does to whatever draws them.
                var words: SiteLettered?
                switch (piece.draw, piece.design.kind) {
                case (.node(let json, _), _): words = specimens.lettered(json).map { SiteLettered(size: $0.size, weight: ["medium": 500, "semibold": 600, "bold": 700][$0.weight] ?? 400, $0.colour, isDark: specimens.isDark) }
                case (.line(let key, _), .card(let card, let style)) where card["tone"] == nil:
                    let own = specimens.lettered(line: key, ofCard: style)
                    words = SiteLettered(size: own.size, weight: own.weight, own.colour, isDark: specimens.isDark)
                default: break
                }
                guard let words else { return piece }
                return piece.with(SiteFace(ground: .bare, words: words).facts(isPressed: false))
            })
        }
    }

    private nonisolated static func pieces(on id: String, of site: SiteDocument, _ catalogue: SiteBlockCatalogue) async -> [SitePieces.Piece] { SitePieces.all(on: id, of: site, catalogue) }

    /// How many a question means, before anything is drawn for it, and whether that is all there is to know.
    func count(_ question: SiteQuestion) -> (things: Int, pages: Int, isSure: Bool) {
        var things = 0, pages = 0, isSure = !question.mayMean(SitePieces.button) && !question.mayMean([SitePieces.kind("textBox", nil), SitePieces.pressed("no")])
        for (_, page) in pieces {
            let meant = page.all.compactMap { question.means($0.facts) == false ? nil : question.means($0.facts) == true }
            things += meant.count
            pages += meant.isEmpty ? 0 : 1
            if meant.contains(false) { isSure = false }
        }
        return (things, pages, isSure)
    }

    /// A piece as it is known: what is picked on a page is one of these.
    func piece(at path: [SiteKey], in home: SiteBlockRef) -> SitePieces.Piece? {
        let every = pieces[home.pageId]?.all ?? [], all = every.filter { $0.home == home }, id = home.blockId + "/" + SiteForm.written(path)
        // Written just the same somewhere else on the page, that one stands for it.
        if let own = every.first(where: { $0.id == id || $0.twins.contains(id) }) { return own }
        // It, or else the nearest thing that it is in.
        return all.filter { path.starts(with: $0.path) }.max { $0.path.count < $1.path.count }
    }

    private func gather(_ question: SiteQuestion, _ sources: [Asked], _ isFilled: Bool) {
        var things = sources.flatMap { one -> [SiteThing] in
            guard let own = kept[one.source] else { return [] }
            return (one.pieces.isEmpty ? own.order : one.pieces.map(\.id)).compactMap { own.reads[$0]?.thing }
        }
        let places = things.indices.filter { things[$0].face != nil }, faces = SiteFace.settled(places.compactMap { things[$0].face }, known: corners)
        for (index, face) in zip(places, faces) {
            things[index].face = face
            things[index].facts = things[index].facts.with(face.facts(isPressed: things[index].facts[SiteFact.Key.pressed]?.id == "yes"))
        }
        things = things.filter { question.means($0.facts) == true }
        // Empty or not they look the same. What came first stays, and nothing on the sheet moves for a picture.
        if isFilled || (sheets[question]?.count ?? 0) < things.count { sheets[question] = SiteCompared(things, by: question.compare) }
        turn += 1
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

/// What the pages of the sheet are given to draw: `site_questions`, `site_ask` for one that is being made, `site_found` for what one
/// found, and `site_compare_alike` for one look or one name of that.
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

    /// The questions there are: those somebody saved, and the ones that come with Ripul.
    func questions(_ saved: [SiteQuestion]) -> [Row] {
        (saved.map { ($0, "Your questions") } + SiteQuestion.own.map { ($0, "From Ripul") }).map { question, section in
            ["key": .string(question.id), "section": .string(section), "name": .string(question.name), "says": .string(Self.about(question)), "isOwn": Self.yes(section == "From Ripul"),
             "count": .string(finder.sheets[question].map { "\($0.count)" } ?? "")]
        }
    }

    private static let words = [SiteFact.Key.ink: "colour", SiteFact.Key.under: "what is under it", SiteFact.Key.lines: "room", SiteFact.Key.side: "side", SiteFact.Key.symbol: "symbol", SiteFact.Key.kind: "what it is",
                                SiteFact.Key.place: "page", SiteFact.Key.nameInk: "", SiteFact.Key.nameSize: "", SiteFact.Key.nameWeight: "", "themed": "whether it follows the theme"]
    /// "By colour, corners and height".
    private static func about(_ question: SiteQuestion) -> String {
        let by = question.compare.map { words[$0] ?? SiteFieldShape.words($0.replacing("set.", with: "")).lowercased() }.filter { !$0.isEmpty }
        return by.isEmpty ? "All together" : "By " + few(by, most: 4)
    }

    /// What a question is made of, from the piece that it started from.
    func asking(_ question: SiteQuestion, _ piece: SitePieces.Piece?) -> (state: Row, facts: [Row]) {
        let count = finder.count(question)
        let facts = (piece?.facts.all ?? []).map { fact -> Row in
            let way = question.way(of: fact.key)
            return ["key": .string(fact.key), "label": .string(fact.label), "shown": .string(fact.shown), "way": .string(way.rawValue), "wayWords": .string(way.rawValue.capitalizedFirst),
                    "ink": .string(way == .same ? "primary" : way == .compare ? "warning" : "mutedText"),
                    "ways": .array(SiteQuestion.Way.allCases.map { .object(["id": .string($0.rawValue), "label": .string($0.rawValue.capitalizedFirst), "isIn": .bool($0 == way)]) })]
        }
        return (["title": .string(piece?.title ?? ""), "place": .string(piece.map { "\($0.facts[SiteFact.Key.kind]?.shown ?? "Thing") on \(finder.names[$0.home.pageId] ?? "this page")" } ?? ""), "isReady": Self.yes(piece != nil),
                 "found": .string("\(count.isSure ? "" : "Up to ")\(count.things) on \(Self.count(count.pages, "page", "pages"))")], facts)
    }

    var state: Row {
        let question = finder.question, sheet = finder.sheet, progress = finder.progress, hasRead = finder.hasRead.contains(question)
        let places = [(sheet.pages, "page", "pages"), (sheet.forms, "form", "forms")].filter { $0.0 > 0 }.map { Self.count($0.0, $0.1, $0.2) }.joined(separator: " and ")
        return [
            "isReading": Self.yes(progress != nil || !hasRead), "reads": .string(progress.map { "Drawing the pages and forms: \($0.done) of \($0.all)" } ?? "Reading the site"),
            "isEmpty": Self.yes(hasRead && progress == nil && sheet.count == 0), "none": .string("Nothing found"), "noneSays": .string("There are none on this site’s pages and forms."), "hasAny": Self.yes(sheet.count > 0),
            "says": .string("\(question.count(sheet.count)) on \(places), in \(Self.count(sheet.groups.count, "look", "looks"))"), "canBeEmpty": Self.yes(question.canBeEmpty && sheet.count > 0),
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
