#if os(iOS)
import UIKit
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// A site's things of one kind in words for an agent, and in one picture when that is asked for (`RipulSiteCompareTool`).
@MainActor
struct SiteCompareAnswer {
    private let site: String, question: SiteQuestion?, look: String?, name: String?, place: String?, pictures: Bool, dark: Bool

    init(_ asked: [String: Any]) {
        func word(_ key: String) -> String? { (asked[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        (site, look, name, place) = (word("site") ?? "", word("look"), word("name"), word("place"))
        let named = word("kind")?.lowercased(), same = (asked["same"] as? [String: Any] ?? [:]).mapValues { ($0 as? [Any])?.map { "\($0)" } ?? ["\($0)"] }
        // One that comes with Ripul, or one that was made up for this.
        question = same.isEmpty ? SiteQuestion.own.first { [$0.id, $0.name.lowercased(), $0.name.lowercased().replacing(" ", with: "_")].contains(named) }
            : SiteQuestion(id: "asked", name: "", same: same, compare: (asked["compare"] as? [Any] ?? []).map { "\($0)" })
        (pictures, dark) = (asked["pictures"] as? Bool ?? false, asked["dark"] as? Bool ?? false)
    }

    /// The last site asked for: the next question is as a rule of the same one, and only what has changed is drawn again.
    private static var last: (site: String, finder: SiteCompareFinder)?

    func answer(from server: SitesClient) async throws -> [String: Any] {
        guard !site.isEmpty else { return ["success": false, "error": "Say which site: its id, cms_…"] }
        guard let question else { return ["success": false, "error": "Say which kind (" + SiteQuestion.own.map(\.id).joined(separator: ", ") + "), or make a question with same and compare."] }
        let document = try await server.site(site), finder = Self.last?.site == site ? Self.last?.finder ?? SiteCompareFinder() : SiteCompareFinder()
        Self.last = (site, finder)
        finder.question = question
        await finder.read(document, isDark: dark, await SiteBlockCatalogue.bundled())
        return finder.hasRead.contains(question) ? said(finder) : ["success": false, "error": "Nothing could be drawn: Ripul has no window open."]
    }

    /// What there is to say of them, without the site.
    func said(_ finder: SiteCompareFinder) -> [String: Any] {
        let sheet = finder.sheet
        func called(_ thing: SiteThing) -> String { finder.names[thing.source] ?? thing.source }
        var out: [String: Any] = [
            "success": true, "kind": finder.question.id, "count": sheet.count, "forms": sheet.forms, "pages": sheet.pages,
            "looks": sheet.groups.map { group -> [String: Any] in
                var one: [String: Any] = ["look": group.title, "count": group.things.count]
                if group.isOdd { one["odd"] = true }
                if let like = group.like { one["like"] = like }
                return one
            },
            "namesThatDiffer": sheet.names.map { name -> [String: Any] in
                ["name": name.title, "looks": name.groups.map { ["look": $0.title, "places": $0.things.map(called)] as [String: Any] }]
            },
        ]
        guard look != nil || name != nil || place != nil || pictures else { return out }
        let chosen = sheet.groups.filter { look == nil || (look == "odd" ? $0.isOdd : $0.title.lowercased() == look?.lowercased()) }.flatMap { group in
            group.things.filter { (name == nil || $0.title.lowercased() == name?.lowercased()) && (place == nil || [$0.source.lowercased(), called($0).lowercased()].contains(place?.lowercased())) }.map { (group: group, thing: $0) }
        }
        out["things"] = chosen.map { group, thing -> [String: Any] in
            var one: [String: Any] = ["name": thing.title, "place": called(thing), "path": SiteForm.written(thing.path), "look": group.title]
            if let form = thing.home.form { one["form"] = form } else { (one["page"], one["block"]) = (thing.home.pageId, thing.home.blockId) }
            // All that is so of it, by what it is about: a question can be asked of any of these.
            one["facts"] = Dictionary(thing.facts.all.map { ($0.key, $0.shown) }) { first, _ in first }
            if finder.unopened.contains(thing.home.form ?? "") { one["opened"] = "No page opens this form" }
            return one
        }
        if pictures, let picture = Self.picture(chosen.prefix(24).compactMap { one in finder.picture(one.thing.id).map { ($0.picture, "\(one.thing.title) · \(called(one.thing))") } }) {
            out["picture"] = picture.jpegData(compressionQuality: 0.8)?.base64EncodedString()
            if chosen.count > 24 { out["pictureHas"] = "The first 24 of \(chosen.count)" }
        }
        return out
    }

    /// Several things on one ground, two across, each over what it is.
    private static func picture(_ things: [(SiteCompareFinder.Picture, String)]) -> UIImage? {
        guard !things.isEmpty else { return nil }
        let width: CGFloat = 380, gap: CGFloat = 14, words: CGFloat = 20, across = things.count > 1 ? 2 : 1
        var places: [CGPoint] = [], y = gap
        for row in stride(from: 0, to: things.count, by: across) {
            let own = things[row..<min(row + across, things.count)]
            for column in own.indices { places.append(CGPoint(x: gap + CGFloat(column - row) * (width + gap), y: y)) }
            y += (own.map(\.0.size.height).max() ?? 0) + words + gap
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        return UIGraphicsImageRenderer(size: CGSize(width: gap + CGFloat(across) * (width + gap), height: y), format: format).image { context in
            UIColor.systemGray5.setFill() // theme-exempt: the ground of a picture for an agent
            context.fill(context.format.bounds)
            for (place, thing) in zip(places, things) {
                thing.0.image.draw(in: CGRect(origin: place, size: thing.0.size))
                (thing.1 as NSString).draw(at: CGPoint(x: place.x, y: place.y + thing.0.size.height + 3), withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black]) // theme-exempt: as above
            }
        }
    }
}
#endif
