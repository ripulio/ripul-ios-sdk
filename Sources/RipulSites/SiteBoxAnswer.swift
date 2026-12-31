#if os(iOS)
import UIKit
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// A site's text boxes in words for an agent, and in one picture when that is asked for (`RipulSiteTextBoxesTool`).
@MainActor
struct SiteBoxAnswer {
    private let site: String, look: String?, name: String?, form: String?, pictures: Bool, dark: Bool

    init(_ asked: [String: Any]) {
        func word(_ key: String) -> String? { (asked[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        (site, look, name, form) = (word("site") ?? "", word("look"), word("name"), word("form"))
        (pictures, dark) = (asked["pictures"] as? Bool ?? false, asked["dark"] as? Bool ?? false)
    }

    /// The last site asked for: the next question is as a rule of the same one, and only what has changed is drawn again.
    private static var last: (site: String, finder: SiteBoxFinder)?

    func answer(from server: SitesClient) async throws -> [String: Any] {
        guard !site.isEmpty else { return ["success": false, "error": "Say which site: its id, cms_…"] }
        let document = try await server.site(site), finder = Self.last?.site == site ? Self.last?.finder ?? SiteBoxFinder() : SiteBoxFinder()
        Self.last = (site, finder)
        await finder.read(document, isDark: dark)
        return finder.hasRead ? said(finder) : ["success": false, "error": "The forms could not be drawn: Ripul has no window open."]
    }

    /// What there is to say of them, without the site.
    func said(_ finder: SiteBoxFinder) -> [String: Any] {
        let sheet = finder.sheet
        func called(_ slug: String) -> String { finder.names[slug] ?? slug }
        var out: [String: Any] = [
            "success": true, "count": sheet.count, "forms": sheet.forms,
            "looks": sheet.groups.map { group -> [String: Any] in
                var one: [String: Any] = ["look": group.title, "count": group.boxes.count]
                if group.isOdd { one["odd"] = true }
                if let like = group.like { one["like"] = like }
                return one
            },
            "namesThatDiffer": sheet.names.map { name -> [String: Any] in
                ["name": name.title, "looks": name.groups.map { ["look": $0.title, "forms": $0.boxes.map { called($0.form) }] as [String: Any] }]
            },
        ]
        guard look != nil || name != nil || form != nil || pictures else { return out }
        let chosen = sheet.groups.filter { look == nil || (look == "odd" ? $0.isOdd : $0.title.lowercased() == look?.lowercased()) }.flatMap { group in
            group.boxes.filter { (name == nil || $0.title.lowercased() == name?.lowercased()) && (form == nil || $0.form == form) }.map { (group: group, box: $0) }
        }
        out["boxes"] = chosen.map { group, box -> [String: Any] in
            var one: [String: Any] = ["name": box.title, "form": box.form, "formName": called(box.form), "path": SiteForm.written(box.path), "look": group.title,
                                      "typed": "\(box.look.typed.size.formatted()) \(SiteBoxLook.weight(box.look.typed.weight)) \(box.look.typed.ink)"]
            if let words = box.look.nameWords { one["label"] = "\(words.size.formatted()) \(SiteBoxLook.weight(words.weight)) \(words.ink)" }
            if case .filled(let css) = box.look.frame { one["fill"] = css }
            if finder.unopened.contains(box.form) { one["opened"] = "No page opens this form" }
            return one
        }
        if pictures, let picture = Self.picture(chosen.prefix(24).compactMap { one in finder.picture(one.box.id).map { ($0.picture, "\(one.box.title) · \(called(one.box.form))") } }) {
            out["picture"] = picture.jpegData(compressionQuality: 0.8)?.base64EncodedString()
            if chosen.count > 24 { out["pictureHas"] = "The first 24 of \(chosen.count)" }
        }
        return out
    }

    /// Several boxes on one ground, two across, each over what it is.
    private static func picture(_ boxes: [(SiteBoxFinder.Picture, String)]) -> UIImage? {
        guard !boxes.isEmpty else { return nil }
        let width: CGFloat = 380, gap: CGFloat = 14, words: CGFloat = 20, across = boxes.count > 1 ? 2 : 1
        var places: [CGPoint] = [], y = gap
        for row in stride(from: 0, to: boxes.count, by: across) {
            let own = boxes[row..<min(row + across, boxes.count)]
            for column in own.indices { places.append(CGPoint(x: gap + CGFloat(column - row) * (width + gap), y: y)) }
            y += (own.map(\.0.size.height).max() ?? 0) + words + gap
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        return UIGraphicsImageRenderer(size: CGSize(width: gap + CGFloat(across) * (width + gap), height: y), format: format).image { context in
            UIColor.systemGray5.setFill() // theme-exempt: the ground of a picture for an agent
            context.fill(context.format.bounds)
            for (place, box) in zip(places, boxes) {
                box.0.image.draw(in: CGRect(origin: place, size: box.0.size))
                (box.1 as NSString).draw(at: CGPoint(x: place.x, y: place.y + box.0.size.height + 3), withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black]) // theme-exempt: as above
            }
        }
    }
}
#endif
