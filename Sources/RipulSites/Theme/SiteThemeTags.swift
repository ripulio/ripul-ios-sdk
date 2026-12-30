import CoreGraphics
import Foundation
import RipulCmsCore
import RipulCmsUI

/// The names of what is on a phone, each beside something that has it: `Job name → Row title` next to "Tesco".
///
/// One tag for a name, however often it is there: a list of twenty jobs has one *Job name*. It is never over another tag, and
/// over other words only where there is no room beside them. The card, the page, lines and the fade are everywhere, and have
/// none, unless the site has a name of its own for one.
struct SiteThemeTags: Equatable, Sendable {
    /// What a tag says.
    struct Words: Hashable, Sendable {
        let name: String
        /// The next name on the way to its colour. Nil where there is none, or no room to say it.
        var follows: String?
    }

    enum Side: Sendable { case right, left, below, above, inside }

    struct Tag: Hashable, Sendable {
        let item: String
        let words: Words
        /// In the phone's own points.
        let frame: CGRect
        /// What it is beside, and on which side of that.
        let piece: SiteColourPicture.Piece
        let side: Side
    }

    var tags: [Tag] = []

    func tag(at point: CGPoint) -> Tag? { tags.first { $0.frame.insetBy(dx: -3, dy: -4).contains(point) } }

    init() {}

    /// - Parameters:
    ///   - room: What of the phone's screen a tag may be on.
    ///   - bars: Glass over the page, which a tag leaves alone if it can.
    ///   - gap: Between a tag and what it is beside.
    ///   - isThere: Whether the site has a name on this page. A photo can come near the colour a name is looked for in.
    ///   - size: How large a tag with these words is, in the phone's own points.
    init(_ picture: SiteColourPicture, of map: SiteThemeMap, in room: CGRect, bars: [CGRect] = [], gap: CGFloat = 6, isThere: (String) -> Bool = { _ in true }, size: (Words) -> CGSize) {
        // A line of words, an icon, a button: something a tag would hide.
        let things = picture.pieces.map(\.frame).filter { $0.height <= 64 && min($0.width, $0.height) > 2.5 && ($0.width < room.width * 0.9 || $0.height <= 30) } + bars
        func hidden(by frame: CGRect) -> CGFloat {
            things.reduce(0) { sum, thing in let both = thing.intersection(frame); return both.isNull ? sum : sum + both.width * both.height } / (frame.width * frame.height)
        }

        let hasForm = !picture.items.isDisjoint(with: [CmsThemePart.formLabel, .formHint, .formValue].map(SiteThemeMap.id(of:)))
        let found: [(item: SiteThemeMap.Item, spots: [Spot])] = picture.items.compactMap { id in
            guard let item = map.item(id), Self.isWorthATag(item), isThere(id), hasForm || !id.hasPrefix("components.form.") else { return nil }
            let spots = Self.spots(of: id, in: picture, room)
            return spots.isEmpty ? nil : (item, spots)
        }
        // One that is there once has the first choice of place: another can be named beside the next that has it.
        for (item, spots) in found.sorted(by: { ($0.spots.count, $0.spots[0].piece.frame.minY, $0.item.id) < ($1.spots.count, $1.spots[0].piece.frame.minY, $1.item.id) }) {
            let long = Self.words(for: item, in: map), short = Words(name: long.name)
            var best: (cost: CGFloat, tag: Tag)?
            for (index, spot) in spots.prefix(8).enumerated() {
                for words in long == short ? [short] : [long, short] {
                    let size = size(words)
                    for (side, origin) in Self.places(for: size, by: spot, in: room, gap: gap) {
                        let frame = CGRect(origin: origin, size: size)
                        guard room.contains(frame), !tags.contains(where: { $0.frame.insetBy(dx: -3, dy: -3).intersects(frame) }) else { continue }
                        let cost = hidden(by: frame) * 100 + (words == long ? 0 : 14) + CGFloat(index) * 4 + (side == .right ? 0 : side == .left ? 3 : side == .inside ? 5 : 7)
                        if cost < best?.cost ?? .infinity { best = (cost, Tag(item: item.id, words: words, frame: frame, piece: spot.piece, side: side)) }
                    }
                }
            }
            if let best { tags.append(best.tag) }
        }
        tags.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    // MARK: - What it says

    static func words(for item: SiteThemeMap.Item, in map: SiteThemeMap) -> Words {
        // A colour nobody named says nothing here: its square is on the panel.
        let next = map.path(from: item.id).first.flatMap { SiteThemeMap.isColour($0) ? nil : $0 }
        return Words(name: item.title, follows: next.map { map.item($0)?.title ?? $0 })
    }

    /// Everywhere, and so in the way: what words stand on, and the lines between them.
    private static let ground: Set<String> = Set([CmsGround.background, .paper, .surfaceMuted, .tint, .divider].map(\.rawValue))
    private enum CmsGround: String { case background, paper, surfaceMuted, tint, divider }

    private static func isWorthATag(_ item: SiteThemeMap.Item) -> Bool {
        switch item.kind {
        case .everySite: return !ground.contains(item.id)
        case .own: return true
        case .part: return item.id != SiteThemeMap.id(of: .formLine)
        case .fade: return false
        }
    }

    // MARK: - Where it goes

    /// Something with the name, and where its last line ends when it is a paragraph.
    private struct Spot {
        let piece: SiteColourPicture.Piece
        var end: CGRect?
        /// The header, a card: a tag for it goes on it.
        var isArea = false
    }

    /// Names that only colour a shadow, which nobody would look for beside a card.
    static func shadows(in theme: CmsJSON?) -> Set<String> {
        var found: Set<String> = [], elsewhere: Set<String> = []
        func walk(_ json: CmsJSON, _ inShadow: Bool) {
            switch json {
            case .object(let object): for (key, value) in object { walk(value, inShadow || key.lowercased().contains("shadow")) }
            case .array(let list): for value in list { walk(value, inShadow) }
            case .string(let text): if let name = CmsColourName(text)?.name { if inShadow { found.insert(name) } else { elsewhere.insert(name) } }
            default: break
            }
        }
        for key in ["cardStyles", "listStyles", "mastheads"] { if let styles = theme?.objectValue?[key] { walk(styles, false) } }
        return found.subtracting(elsewhere)
    }

    private static func spots(of id: String, in picture: SiteColourPicture, _ room: CGRect) -> [Spot] {
        let lines = picture.pieces(of: [id])
        return picture.outlines(of: [id]).filter { $0.isSure && $0.frame.intersects(room) && max($0.frame.width, $0.frame.height) >= 8 && min($0.frame.width, $0.frame.height) >= 3 && !$0.isTooFlat }.map { piece in
            let last = lines.filter { piece.frame.contains($0.frame) && $0.frame != piece.frame }.max { $0.frame.maxY < $1.frame.maxY }
            return Spot(piece: piece, end: last?.frame, isArea: piece.frame.height > 64 && piece.frame.width > room.width * 0.4)
        }
    }

    /// Places for a tag, the best first.
    private static func places(for size: CGSize, by spot: Spot, in room: CGRect, gap: CGFloat) -> [(Side, CGPoint)] {
        let it = spot.piece.frame
        if spot.isArea {
            let seen = it.intersection(room).insetBy(dx: gap, dy: gap)
            guard seen.width > size.width, seen.height > size.height else { return [] }
            let left = seen.minX, right = seen.maxX - size.width, top = seen.minY, foot = seen.maxY - size.height
            return [(right, top), (left, top), (right, foot), (left, foot), (right, seen.midY - size.height / 2)].map { (.inside, CGPoint(x: $0.0, y: $0.1)) }
        }
        var out: [(Side, CGPoint)] = [(.right, CGPoint(x: it.maxX + gap, y: it.midY - size.height / 2))]
        if let end = spot.end { out.insert((.right, CGPoint(x: end.maxX + gap, y: end.midY - size.height / 2)), at: 0) }
        out.append((.left, CGPoint(x: it.minX - gap - size.width, y: it.midY - size.height / 2)))
        func within(_ x: CGFloat) -> CGFloat { min(max(x, room.minX), room.maxX - size.width) }
        for x in [within(it.minX), within(it.maxX - size.width), within(it.midX - size.width / 2)] {
            out.append((.below, CGPoint(x: x, y: it.maxY + gap)))
            out.append((.above, CGPoint(x: x, y: it.minY - gap - size.height)))
        }
        return out
    }
}

private extension SiteColourPicture.Piece {
    /// The end of a wash or of a faded button, and no letter: a minus is this flat too, and names itself elsewhere.
    var isTooFlat: Bool { frame.height < 7 && frame.width > frame.height * 2.5 && frame.width < 40 }
}
