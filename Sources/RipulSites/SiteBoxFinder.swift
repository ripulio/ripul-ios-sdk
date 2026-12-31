#if os(iOS)
import Observation
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// The site's text boxes as they have been read so far (`SiteBoxReader`), and the pictures of them.
///
/// It is kept with the open site, so that whoever goes from the sheet to a form and back finds it as it was. A form is drawn again
/// only once it, or the theme, is another.
@MainActor @Observable
final class SiteBoxFinder {
    private(set) var sheet = SiteBoxSheet([])
    /// How many of the forms have been drawn, while they are being.
    private(set) var progress: (done: Int, all: Int)?
    private(set) var hasRead = false
    /// The pictures are of boxes with something typed in them, or of empty ones.
    var isFilled = true

    /// A picture, and its size in points.
    struct Picture { let image: UIImage, size: CGSize }

    /// What a form was drawn from: with any of it another, so is what comes out.
    private struct Drawing: Hashable { let form: String, isFilled: Bool }
    private struct Kept { let from: CmsJSON, reads: [SiteBoxReader.Read] }
    @ObservationIgnored private var kept: [Drawing: Kept] = [:]
    @ObservationIgnored private var look: (theme: CmsJSON?, functions: CmsJSON?, platform: CmsThemePlatform, isDark: Bool)?
    /// What each form is called, and the ones that nothing on the site opens.
    private(set) var names: [String: String] = [:]
    private(set) var unopened: Set<String> = []
    /// Goes up with every picture that comes.
    private(set) var turn = 0
    private var pictures: [Drawing: [String: Picture]] = [:]

    /// The picture of a box as it is asked for now. Of the other way until that has been drawn, for its room.
    func picture(_ id: String) -> (picture: Picture, isIt: Bool)? {
        let form = String(id.prefix { $0 != "/" })
        if let own = pictures[Drawing(form: form, isFilled: isFilled)]?[id] { return (own, true) }
        return pictures[Drawing(form: form, isFilled: !isFilled)]?[id].map { ($0, false) }
    }

    /// Draw what hasn't been, a form at a time with a breath between, so that the sheet can be looked through meanwhile.
    func read(_ workspace: SiteWorkspace) async {
        let phone = workspace.active
        await read(workspace.editor.document, on: phone?.platform ?? .ios, isDark: phone?.places.runtime?.theme.isDark ?? false)
    }

    /// The same of a site that isn't open.
    func read(_ site: SiteDocument, on platform: CmsThemePlatform = .ios, isDark: Bool = false) async {
        let isFilled = isFilled
        guard let window = RipulChrome.appWindow() else { return }
        let theme = await SiteThemeStudio.config(site.themeJSON ?? .object([:])), functions = await Self.functions(site.json["functions"])
        await theme?.fontsAreHere(on: platform)
        guard !Task.isCancelled else { return }
        if let look, look.theme == site.themeJSON, look.functions == site.json["functions"], look.platform == platform, look.isDark == isDark {} else { (kept, pictures) = ([:], [:]) }
        look = (site.themeJSON, site.json["functions"], platform, isDark)
        let actions = Dictionary((site.json["mutations"]?.arrayValue ?? []).compactMap { one in one.objectValue?.string("slug").map { ($0, one) } }) { first, _ in first }, forms = site.forms
        let waiting = forms.filter { kept[Drawing(form: $0, isFilled: isFilled)]?.from != actions[$0] }
        (names, unopened) = await Self.forms(of: site)
        let reader = SiteBoxReader(site, theme: theme, functions: functions, platform: platform, isDark: isDark, in: window)
        var shown = Date()
        if !waiting.isEmpty { progress = (0, waiting.count) }
        defer { progress = nil }
        for (index, form) in waiting.enumerated() {
            let reads = await reader.boxes(of: form, filled: isFilled)
            // Put away, or another way asked for: what has been drawn is kept for the next time.
            guard !Task.isCancelled else { return }
            let drawing = Drawing(form: form, isFilled: isFilled)
            kept[drawing] = Kept(from: actions[form] ?? .null, reads: reads)
            pictures[drawing] = Dictionary(reads.map { ($0.box.id, Picture(image: UIImage(cgImage: $0.picture), size: $0.size)) }) { first, _ in first }
            progress = (index + 1, waiting.count)
            // Put in order now and then: at each form everything on the sheet would move.
            if Date().timeIntervalSince(shown) > 1.2 { gather(forms, isFilled); shown = Date() }
            try? await Task.sleep(for: .milliseconds(8))
        }
        gather(forms, isFilled)
        hasRead = true
    }

    private func gather(_ forms: [String], _ isFilled: Bool) {
        let boxes = forms.flatMap { (kept[Drawing(form: $0, isFilled: isFilled)]?.reads ?? []).map(\.box) }
        // Empty or not they look the same. What came first stays, and nothing on the sheet moves for a picture.
        if isFilled || sheet.count < boxes.count { sheet = SiteBoxSheet(boxes) }
        turn += 1
    }

    private nonisolated static func forms(of site: SiteDocument) async -> ([String: String], Set<String>) {
        (Dictionary((site.json["mutations"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { one in one.string("slug").map { ($0, one.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? SiteFieldShape.words($0)) } }) { first, _ in first }, site.unopenedForms)
    }

    private nonisolated static func functions(_ json: CmsJSON?) async -> [CmsFunctionDef] {
        (json?.arrayValue ?? []).compactMap { one in (try? SiteJSON.encode(one)).flatMap { try? JSONDecoder().decode(CmsFunctionDef.self, from: $0) } }
    }
}

// MARK: - For Ripul's pages

/// What the pages of the sheet are given to draw: `site_boxes`, and `site_boxes_alike` for one look or one name.
@MainActor
struct SiteBoxRows {
    typealias Row = [String: CmsJSON]
    let finder: SiteBoxFinder

    private static func yes(_ isSo: Bool) -> CmsJSON { SiteSettingsRows.yes(isSo) }
    private static func count(_ count: Int, _ one: String, _ many: String) -> String { "\(count) \(count == 1 ? one : many)" }
    private func form(_ slug: String) -> String { finder.names[slug] ?? slug }

    /// "Notes, Job name, Tax code and 5 more".
    static func few(_ names: [String], most: Int = 3) -> String {
        guard names.count > most + 1 else { return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") }
        return names.prefix(most).joined(separator: ", ") + " and \(names.count - most) more"
    }

    var state: Row {
        let sheet = finder.sheet, progress = finder.progress
        return [
            "isReading": Self.yes(progress != nil || !finder.hasRead), "reads": .string(progress.map { "Drawing the forms: \($0.done) of \($0.all)" } ?? "Reading the site"),
            "isEmpty": Self.yes(finder.hasRead && progress == nil && sheet.count == 0), "hasAny": Self.yes(sheet.count > 0),
            "says": .string("\(Self.count(sheet.count, "box", "boxes")) on \(Self.count(sheet.forms, "form", "forms")), in \(Self.count(sheet.groups.count, "look", "looks"))"),
            "way": .string(finder.isFilled ? "filled" : "empty"), "ways": .array([.object(["value": .string("filled"), "label": .string("Filled In")]), .object(["value": .string("empty"), "label": .string("Empty")])]),
            "hasNames": Self.yes(!sheet.names.isEmpty), "names": .string(sheet.names.count == 1 ? "1 name looks different from form to form" : "\(sheet.names.count) names look different from form to form"),
            "namesSay": .string(Self.few(sheet.names.map(\.title))),
        ]
    }

    /// A card for each look: how many have it, and one or two of them.
    var looks: [Row] {
        finder.sheet.groups.map { group in
            // Two of a common one, from two forms, to see that they are alike.
            let first = group.boxes.first, second = group.boxes.count >= 20 ? group.boxes.first { $0.form != first?.form && $0.title != first?.title } : nil
            let samples = [first, second].compactMap(\.self), left = group.boxes.count - samples.count
            return ["id": .string(group.id), "section": .string(group.isOdd ? "Odd ones out" : ""), "count": .string("\(group.boxes.count)"), "title": .string(group.title), "like": .string(group.like ?? ""), "hasMore": Self.yes(left > 0),
                    "samples": .array(samples.enumerated().map { index, box in
                        .object(["id": .string(box.id), "title": .string(box.title), "form": .string(form(box.form)), "more": .string(index == samples.count - 1 && left > 0 ? "\(left) more" : "")])
                    })]
        }
    }

    /// Each box of these looks, one after another.
    func boxes(_ groups: [SiteBoxSheet.Group], named: Bool) -> [Row] {
        groups.flatMap { group in
            group.boxes.map { box in
                ["key": .string(box.id), "section": .string(named ? group.title : ""), "title": .string(named ? form(box.form) : box.title), "form": .string(named ? "" : form(box.form)),
                 "note": .string(finder.unopened.contains(box.form) ? "No page opens this form" : "")]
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
