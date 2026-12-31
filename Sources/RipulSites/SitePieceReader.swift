#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI

/// Reads the pieces of a site off a drawing of them: those of a page, drawn a card at a time with nothing else on it (`SitePieces`), and
/// the buttons of a form, on the form as it opens.
@MainActor
struct SitePieceReader {
    private let site: SiteDocument
    private let specimens: CmsSpecimens
    private let sketch: SiteSketch
    /// As much as is drawn in one piece as finely as the screen shows it: a corner is measured by it.
    private static let most: CGFloat = 2400

    init(_ site: SiteDocument, _ specimens: CmsSpecimens, _ sketch: SiteSketch) { (self.site, self.specimens, self.sketch) = (site, specimens, sketch) }

    /// How much of what is on it a piece is known by: its words or its symbol, or, for what holds several things, only its ground.
    private enum Shows: Sendable { case words, symbol, ground }
    private struct Asked { let home: SiteBlockRef, path: [SiteKey], title: String?, words: [SiteKey]?, facts: SiteFacts, shows: Shows, key: CmsBlockPlaces.Key }

    func read(_ pieces: [SitePieces.Piece]) async -> [SiteThingRead] {
        var out = await read(pieces, each: 84), there = Set(out.map(\.thing.id))
        // What was drawn past the end of its drawing, with more room for each.
        let missed = pieces.filter { !there.contains($0.id) }
        if !missed.isEmpty, !Task.isCancelled { out += await read(missed, each: 480); there.formUnion(out.map(\.thing.id)) }
        return out
    }

    private func read(_ pieces: [SitePieces.Piece], each: CGFloat) async -> [SiteThingRead] {
        var out: [SiteThingRead] = [], waiting = SitePieces.specimens(of: pieces)[...]
        while !waiting.isEmpty, !Task.isCancelled {
            // So many as surely fit on one drawing.
            var some: [(specimen: CmsSpecimen, marks: [(piece: SitePieces.Piece, mark: String)])] = [], room = Self.most - 40
            func tall(_ one: [(piece: SitePieces.Piece, mark: String)]) -> CGFloat { one.reduce(60) { sum, next in if case .card = next.piece.draw { sum + max(each, 360) } else { sum + each } } }
            while let next = waiting.first, some.isEmpty || room > tall(next.marks) { some.append(next); room -= tall(next.marks); waiting.removeFirst() }
            let places = CmsBlockPlaces()
            let asked = some.flatMap { one in one.marks.map { piece, mark in
                Asked(home: piece.home, path: piece.path, title: piece.title, words: piece.words, facts: piece.facts, shows: Self.shows(piece.facts), key: CmsBlockPlaces.key(ofPiece: mark, of: one.specimen.home))
            } }
            out += await look(at: specimens.designs(some.map(\.specimen), places: places), height: Self.most, places, asked)
        }
        return out
    }

    private static func shows(_ facts: SiteFacts) -> Shows {
        switch facts[SiteFact.Key.says]?.id {
        case "one": .words
        case "symbol": .symbol
        case "more": .ground
        default: switch facts[SiteFact.Key.kind]?.id { case "text", "badge", "timer", "button", "markdown": .words; case "icon": .symbol; default: .ground }
        }
    }

    /// A form's Save, or the Next of its first step, and what stands beside it; and what adds one more to each of its lists.
    func buttons(onForm slug: String) async -> [SiteThingRead] {
        guard let kept = (site.json["mutations"]?.arrayValue ?? []).lazy.compactMap(\.objectValue).first(where: { $0.string("slug") == slug }), let block = site.form(slug) else { return [] }
        let home = SiteBlockRef(form: slug, over: "")
        func values(_ boxes: [[String: CmsJSON]]) -> [String: CmsJSON] { boxes.reduce(into: [:]) { out, box in if box.bool("hidden") != true, let name = box.string("name") { out[name] = SiteForm.likely(box) } } }
        let inputs = SiteForm.boxes(in: block)
        let own = ["save", "next", "cancel", "action", "delete"].map { mark in Asked(home: home, path: ["props", .key("#" + mark)], title: nil, words: mark == "save" ? ["props", "submitLabel"] : nil, facts: SiteFacts(SitePieces.button), shows: .words, key: CmsBlockPlaces.key(ofPiece: mark, of: slug)) }
        let adds = inputs.enumerated().filter { $1.bool("hidden") != true && $1.string("addLabel") != nil }.map { index, box in
            Asked(home: home, path: SiteForm.inputs + [.index(index)], title: box.string("addLabel"), words: SiteForm.inputs + [.index(index), "addLabel"], facts: SiteFacts(SitePieces.button), shows: .words, key: CmsBlockPlaces.key(ofPiece: "add.\(box.string("name") ?? "")", of: slug))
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

    private struct Found: Sendable { let home: SiteBlockRef, path: [SiteKey], title: String, says: [SiteKey]?, facts: SiteFacts, shows: Shows, place: CGRect, words: CGRect?, lettered: SiteLettered?, isOneLine: Bool }

    private func look(at content: AnyView, height: CGFloat, _ places: CmsBlockPlaces, _ asked: [Asked]) async -> [SiteThingRead] {
        guard !asked.isEmpty else { return [] }
        let isDark = sketch.isDark
        let seen = await sketch.draw(content, height: height, still: { view in asked.compactMap { places.frame(of: $0.key, in: view) } }) { view -> [(found: [Found], drawn: SiteDrawn, top: CGFloat)] in
            let ink = SiteInk.lettered(on: view)
            let found = asked.compactMap { one -> Found? in
                guard let place = places.frame(of: one.key, in: view), place.width > 4, place.height > 4, place.minY >= 0, place.maxY <= height else { return nil }
                let own = ink.filter { place.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.seen.frame.midX, y: $0.seen.frame.midY)) }
                let words = own.isEmpty ? nil : own.map(\.tight).reduce(CGRect.null) { $0.union($1) }, first = own.first
                return Found(home: one.home, path: one.path, title: one.title ?? own.map(\.seen.text).joined(separator: " "), says: one.words, facts: one.facts, shows: one.shows, place: place, words: words,
                             lettered: first.map { SiteLettered($0.font, $0.ink, weight: $0.weight, isDark: isDark) }, isOneLine: words.map { $0.height < (first?.font?.pointSize ?? 0) * 1.9 } ?? true)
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
                let (under, shape, frame) = ground.button(one.shows == .ground ? nil : words, in: place, isWhole: one.shows == .ground), isBare = under == .bare
                let cut = ground.room(round: (isBare ? words.map { place.intersection($0.insetBy(dx: -40, dy: -14)) } ?? place : frame).insetBy(dx: -1, dy: -1), most: CGSize(width: 14, height: 12))
                guard let picture = SiteDrawn.cut(cut, from: whole, at: drawn.scale) else { return nil }
                // One that was to have words and came out with none has a symbol in their place: a page's round button.
                let hasWords = one.shows == .words && one.lettered != nil, hasSymbol = !hasWords && (one.shows == .symbol || one.shows == .words && one.facts[SiteFact.Key.kind]?.id == "button")
                let face = SiteFace(ground: under, shape: isBare ? nil : shape, height: isBare || !one.isOneLine || one.shows == .ground ? nil : Int(frame.height.rounded()),
                                    words: hasWords ? one.lettered : nil, symbol: hasSymbol ? ground.symbol(in: isBare ? place : frame) ?? "#000000" : nil)
                return SiteThingRead(thing: SiteThing(home: one.home, path: one.path, title: one.title, words: one.says, facts: one.facts, face: face), picture: picture, size: cut.size)
            }
        }
    }
}
#endif
