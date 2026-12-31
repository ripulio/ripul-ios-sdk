#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI

/// Reads the text boxes off a site's forms: each form is drawn once, whole and out of sight, and what can be typed in on it is a text
/// box, whatever the site calls it.
@MainActor
struct SiteBoxReader {
    typealias Read = SiteThingRead

    private let site: SiteDocument
    private let specimens: CmsSpecimens
    private let sketch: SiteSketch
    private var isDark: Bool { sketch.isDark }
    /// Tall enough for the longest form there is. What a list has is only made as it comes into sight.
    private static let height: CGFloat = 4200

    init(_ site: SiteDocument, _ specimens: CmsSpecimens, _ sketch: SiteSketch) { (self.site, self.specimens, self.sketch) = (site, specimens, sketch) }

    /// The boxes of one form from the top down, and then those of the lists on it that have a form of their own. `filled`: with
    /// something likely typed in each.
    func boxes(of slug: String, filled: Bool) async -> [Read] {
        let kept = (site.json["mutations"]?.arrayValue ?? []).lazy.compactMap(\.objectValue).first { $0.string("slug") == slug }
        guard let kept, let block = site.form(slug), let mutation = await Self.whole(kept) else { return [] }
        let inputs = SiteForm.boxes(in: block)
        guard inputs.contains(where: { $0.bool("hidden") != true && (SiteForm.likely($0) != nil || SiteForm.hasOwnForm($0)) }) else { return [] }
        func values(_ boxes: [[String: CmsJSON]]) -> [String: CmsJSON] {
            filled ? boxes.reduce(into: [:]) { out, box in if box.bool("hidden") != true, let name = box.string("name") { out[name] = SiteForm.likely(box) } } : [:]
        }
        let places = CmsBlockPlaces()
        var all = await look(at: specimens.form(mutation, values: values(inputs), places: places), of: slug, places, inputs.indices.map { index in
            (path: SiteForm.inputs + [.index(index)], key: CmsBlockPlaces.key(ofForm: slug, item: index, list: "inputs"), box: inputs[index])
        })
        for (index, box) in inputs.enumerated() where box.bool("hidden") != true && SiteForm.hasOwnForm(box) {
            guard !Task.isCancelled else { return all }
            let fields = (box["fields"]?.arrayValue ?? []).map { $0.objectValue ?? [:] }, own = CmsBlockPlaces()
            guard fields.contains(where: { $0.bool("hidden") != true && SiteForm.likely($0) != nil }), let form = specimens.item(ofBox: index, on: mutation, values: values(fields), places: own) else { continue }
            all += await look(at: form, of: slug, own, fields.indices.map { place in
                (path: SiteForm.inputs + [.index(index), "fields", .index(place)], key: CmsBlockPlaces.key(ofForm: slug, item: place, list: "inputs.\(index).fields"), box: fields[place])
            })
        }
        return all
    }

    private nonisolated static func whole(_ kept: [String: CmsJSON]) async -> CmsMutationDef? {
        guard let data = try? SiteJSON.encode(.object(SiteForm.whole(kept))) else { return nil }
        return try? JSONDecoder().decode(CmsMutationDef.self, from: data)
    }

    // MARK: - One screen of it

    private struct Found {
        let path: [SiteKey], title: String
        /// What is typed in, and all of the box with its name.
        let field: CGRect, place: CGRect
        let name: SiteBoxLook.Place, nameWords: SiteBoxLook.Words?, typed: SiteBoxLook.Words
        let isAtEnd: Bool, isTall: Bool
    }

    private func look(at form: AnyView, of slug: String, _ places: CmsBlockPlaces, _ asked: [(path: [SiteKey], key: CmsBlockPlaces.Key, box: [String: CmsJSON])]) async -> [Read] {
        let seen = await sketch.draw(form, height: Self.height, still: { view in Self.fields(in: view).map { $0.convert($0.bounds, to: view) } }) { find(on: $0, places, asked) }
        guard let seen else { return [] }
        return await Self.cut(seen.found, from: seen.drawn, of: slug)
    }

    private func find(on view: UIView, _ places: CmsBlockPlaces, _ asked: [(path: [SiteKey], key: CmsBlockPlaces.Key, box: [String: CmsJSON])]) -> (found: [Found], drawn: SiteDrawn)? {
        let fields = Self.fields(in: view)
        let words = SiteInk.lettered(on: view), frames = asked.compactMap { one in places.frame(of: one.key, in: view).map { (one: one, frame: $0) } }
        let typedIn = fields.map { $0.convert($0.bounds, to: view) }
        let found = zip(fields, typedIn).compactMap { field, frame -> Found? in
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            // The box it is in, and not the row or the card that is in.
            guard frame.width > 4, frame.height > 4, let own = frames.filter({ $0.frame.contains(centre) }).min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                  own.one.box["options"]?.objectValue == nil, own.one.box["optionsQuery"]?.objectValue == nil else { return nil }
            let title = SiteForm.name(of: own.one.box)
            let beside = words.filter { word in own.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: word.seen.frame.midX, y: word.seen.frame.midY)) && !typedIn.contains { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: word.seen.frame.midX, y: word.seen.frame.midY)) } }
            // Its name is what it is called; one that says something else for it begins it.
            let name = beside.first { $0.seen.text.lowercased() == title.lowercased() } ?? beside.filter { $0.seen.frame.minY < frame.midY && $0.seen.frame.minX < frame.midX }.min { $0.seen.frame.minY < $1.seen.frame.minY }
            let (font, ink, isAtEnd) = Self.typed(field)
            return Found(path: own.one.path, title: title, field: frame, place: own.frame.union(frame),
                         name: name.map { $0.seen.frame.midY < frame.minY + 2 ? .over : .before } ?? .none, nameWords: name.flatMap { word in word.font.map { SiteLettered($0, word.ink, weight: word.weight, isDark: isDark) } },
                         typed: SiteLettered(font, ink, isDark: isDark), isAtEnd: isAtEnd, isTall: field is UITextView)
        }
        guard let end = found.map(\.place.maxY).max(), let drawn = SiteDrawn(view, height: min(Self.height, end + 24)) else { return nil }
        return (found, drawn)
    }

    private static func fields(in view: UIView) -> [UIView] {
        if view.isHidden || view.alpha < 0.01 { return [] }
        return view is UITextField || view is UITextView ? [view] : view.subviews.flatMap(fields)
    }

    private static func typed(_ field: UIView) -> (UIFont?, UIColor?, Bool) {
        let (font, ink, side): (UIFont?, UIColor?, NSTextAlignment) = (field as? UITextField).map { ($0.font, $0.textColor, $0.textAlignment) } ?? (field as? UITextView).map { ($0.font, $0.textColor, $0.textAlignment) } ?? (nil, nil, .natural)
        return (font, ink, side == .right)
    }

    // MARK: - What only the picture says

    private nonisolated static func cut(_ found: [Found], from drawn: SiteDrawn, of slug: String) async -> [Read] {
        guard let whole = drawn.image else { return [] }
        return drawn.pixels.withUnsafeBytes { (pixels: UnsafeRawBufferPointer) -> [Read] in
            let look = SiteGround(pixels: pixels.bindMemory(to: UInt8.self), width: drawn.width, height: drawn.height, scale: drawn.scale)
            return found.compactMap { one in
                let cut = look.room(round: one.place, most: CGSize(width: 12, height: 10))
                guard let picture = SiteDrawn.cut(cut, from: whole, at: drawn.scale) else { return nil }
                let seen = SiteBoxLook(name: one.name, nameWords: one.nameWords, typed: one.typed, isAtEnd: one.isAtEnd, frame: look.frame(of: one.field, in: one.place), isTall: one.isTall)
                let facts = SiteFacts(seen.facts + [SitePieces.kind("textBox", "Text box"), SitePieces.pressed("no")])
                return Read(thing: SiteThing(home: SiteBlockRef(form: slug, over: ""), path: one.path, title: one.title, facts: facts), picture: picture, size: cut.size)
            }
        }
    }
}
#endif
