#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI

/// Reads the buttons off a site: those of a page, drawn a card at a time with nothing else on it (`SiteButtons`), and those of a form,
/// on the form as it opens.
@MainActor
struct SiteButtonReader {
    private let site: SiteDocument
    private let specimens: CmsSpecimens
    private let sketch: SiteSketch
    /// As much as is drawn in one piece as finely as the screen shows it: a corner is measured by it.
    private static let most: CGFloat = 2400

    init(_ site: SiteDocument, _ specimens: CmsSpecimens, _ sketch: SiteSketch) { (self.site, self.specimens, self.sketch) = (site, specimens, sketch) }

    private struct Asked { let home: SiteBlockRef, path: [SiteKey], title: String?, words: [SiteKey]?, key: CmsBlockPlaces.Key }

    func buttons(onPage id: String) async -> [SiteThingRead] {
        var out: [SiteThingRead] = [], waiting = SiteButtons.all(on: id, of: site)[...]
        while !waiting.isEmpty, !Task.isCancelled {
            // So many as surely fit on one drawing.
            var some: [SiteButtons.Drawn] = [], room = Self.most - 40
            while let next = waiting.first, some.isEmpty || room > CGFloat(next.buttons.count) * 84 + 60 { some.append(next); room -= CGFloat(next.buttons.count) * 84 + 60; waiting.removeFirst() }
            let places = CmsBlockPlaces()
            let asked = some.flatMap { one in one.buttons.map { Asked(home: $0.home, path: $0.path, title: $0.title, words: $0.words, key: CmsBlockPlaces.key(ofPiece: $0.mark, of: one.design.home)) } }
            out += await look(at: specimens.designs(some.map(\.design), places: places), height: Self.most, places, asked)
        }
        return out
    }

    /// A form's Save, or the Next of its first step, and what stands beside it; and what adds one more to each of its lists.
    func buttons(onForm slug: String) async -> [SiteThingRead] {
        guard let kept = (site.json["mutations"]?.arrayValue ?? []).lazy.compactMap(\.objectValue).first(where: { $0.string("slug") == slug }), let block = site.form(slug) else { return [] }
        let home = SiteBlockRef(form: slug, over: "")
        func values(_ boxes: [[String: CmsJSON]]) -> [String: CmsJSON] { boxes.reduce(into: [:]) { out, box in if box.bool("hidden") != true, let name = box.string("name") { out[name] = SiteForm.likely(box) } } }
        let inputs = SiteForm.boxes(in: block)
        let own = ["save", "next", "cancel", "action", "delete"].map { mark in Asked(home: home, path: ["props", .key("#" + mark)], title: nil, words: mark == "save" ? ["props", "submitLabel"] : nil, key: CmsBlockPlaces.key(ofPiece: mark, of: slug)) }
        let adds = inputs.enumerated().filter { $1.bool("hidden") != true && $1.string("addLabel") != nil }.map { index, box in
            Asked(home: home, path: SiteForm.inputs + [.index(index)], title: box.string("addLabel"), words: SiteForm.inputs + [.index(index), "addLabel"], key: CmsBlockPlaces.key(ofPiece: "add.\(box.string("name") ?? "")", of: slug))
        }
        // One in steps has a button of its own at the foot of each, and no other. What it asks for is on a page that is drawn whole.
        let hasSteps = block.object("props")?["steps"]?.arrayValue?.isEmpty == false
        var out: [SiteThingRead] = []
        if hasSteps, let form = await Self.read(kept) {
            let places = CmsBlockPlaces()
            out = await look(at: specimens.form(form, values: values(inputs), places: places), height: 874, places, own)
        }
        if !hasSteps || !adds.isEmpty, !Task.isCancelled, let whole = await Self.read(SiteForm.whole(kept)) {
            let places = CmsBlockPlaces()
            out += await look(at: specimens.form(whole, values: values(inputs), places: places), height: 4200, places, (hasSteps ? [] : own) + adds)
        }
        return out
    }

    private nonisolated static func read(_ kept: [String: CmsJSON]) async -> CmsMutationDef? {
        (try? SiteJSON.encode(.object(kept))).flatMap { try? JSONDecoder().decode(CmsMutationDef.self, from: $0) }
    }

    // MARK: - One drawing of them

    private struct Found: Sendable { let home: SiteBlockRef, path: [SiteKey], title: String, says: [SiteKey]?, place: CGRect, words: CGRect?, lettered: SiteLettered?, isOneLine: Bool }

    private func look(at content: AnyView, height: CGFloat, _ places: CmsBlockPlaces, _ asked: [Asked]) async -> [SiteThingRead] {
        guard !asked.isEmpty else { return [] }
        let isDark = sketch.isDark
        let seen = await sketch.draw(content, height: height, still: { view in asked.compactMap { places.frame(of: $0.key, in: view) } }) { view -> [(found: [Found], drawn: SiteDrawn, top: CGFloat)] in
            let ink = SiteInk.lettered(on: view)
            let found = asked.compactMap { one -> Found? in
                guard let place = places.frame(of: one.key, in: view), place.width > 4, place.height > 4, place.minY >= 0, place.maxY <= height else { return nil }
                let own = ink.filter { place.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.seen.frame.midX, y: $0.seen.frame.midY)) }
                let words = own.isEmpty ? nil : own.map(\.tight).reduce(CGRect.null) { $0.union($1) }, first = own.first
                return Found(home: one.home, path: one.path, title: one.title ?? own.map(\.seen.text).joined(separator: " "), says: one.words, place: place, words: words,
                             lettered: first.map { SiteLettered($0.font, $0.ink, isDark: isDark) }, isOneLine: words.map { $0.height < (first?.font?.pointSize ?? 0) * 1.9 } ?? true)
            }.sorted { $0.place.minY < $1.place.minY }
            // As many drawings as there are places far apart: Save is at the foot of a form, and what is over it may be long.
            var near: [[Found]] = []
            for one in found { if let last = near.last?.map(\.place.maxY).max(), one.place.minY - last < 400 { near[near.count - 1].append(one) } else { near.append([one]) } }
            return near.compactMap { some in
                let from = max(0, ((some.map(\.place.minY).min() ?? 0) - 24).rounded(.down)), to = min(height, (some.map(\.place.maxY).max() ?? 0) + 24)
                return SiteDrawn(view, from: from, height: to - from).map { (some, $0, from) }
            }
        }
        var out: [SiteThingRead] = []
        for part in seen ?? [] { out += await Self.cut(part.found, from: part.drawn, down: part.top) }
        return out
    }

    private nonisolated static func cut(_ found: [Found], from drawn: SiteDrawn, down top: CGFloat) async -> [SiteThingRead] {
        guard let whole = drawn.image else { return [] }
        return drawn.pixels.withUnsafeBytes { (pixels: UnsafeRawBufferPointer) -> [SiteThingRead] in
            let ground = SiteGround(pixels: pixels.bindMemory(to: UInt8.self), width: drawn.width, height: drawn.height, scale: drawn.scale)
            return found.compactMap { one in
                let place = one.place.offsetBy(dx: 0, dy: -top), words = one.words?.offsetBy(dx: 0, dy: -top)
                let (under, shape, frame) = ground.button(words, in: place), isBare = under == .bare
                let cut = ground.room(round: (isBare ? words.map { place.intersection($0.insetBy(dx: -40, dy: -14)) } ?? place : frame).insetBy(dx: -1, dy: -1), most: CGSize(width: 14, height: 12))
                guard let picture = SiteDrawn.cut(cut, from: whole, at: drawn.scale) else { return nil }
                let look = SiteButtonLook(ground: under, shape: isBare ? nil : shape, height: isBare || !one.isOneLine ? nil : Int(frame.height.rounded()), words: one.lettered)
                return SiteThingRead(thing: SiteThing(home: one.home, path: one.path, title: one.title, words: one.says, look: .button(look)), picture: picture, size: cut.size)
            }
        }
    }
}
#endif
