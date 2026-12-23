import CoreGraphics
import Foundation

/// Which settings say the words seen on a page.
///
/// A person wants to change what they see, and a block's settings are kept as suits the block. So the
/// words are read off the page as it is drawn (`SiteInk`) and looked for among the settings: whichever
/// text, once its slots are filled, says that. Nothing is known here about any kind of block.
enum SiteSight {
    /// Words as they are drawn, and where.
    struct Seen: Equatable {
        let text: String
        let frame: CGRect
        /// On the screen now, and not scrolled off it or out of the table it is in.
        var isInSight = true
    }

    /// For each thing seen, the settings that say it, by their place in `phrases`. `readings` gives
    /// what one may say now: each of the ways, for one drawn once for every row of a query.
    static func match(_ seen: [Seen], to phrases: [SitePhrase], readings: (SitePhrase) -> [String]) -> [[Int]] {
        var words: [String: [Int]] = [:], codes: [String: [Int]] = [:], spaced: [(said: String, setting: Int)] = []
        for (index, phrase) in phrases.enumerated() {
            // As it is kept, too: not everything that shows a text fills its slots.
            for reading in Set(readings(phrase) + [phrase.text]) where !reading.isEmpty {
                // A name or a code is what is seen only when it is that to the letter.
                guard phrase.mayBeWords else { codes[reading, default: []].append(index); continue }
                for piece in Set([reading] + pieces(of: reading)) { words[letters(piece), default: []].append(index) }
                spaced.append((plain(reading), index))
            }
        }
        words[""] = nil
        var out = seen.map { thing -> [Int] in
            let said = letters(thing.text)
            if let whole = words[said] ?? codes[thing.text] { return whole }
            let beside = among(plain(thing.text), spaced)
            if !beside.isEmpty { return beside }
            // Cut short for want of room. The dots that say so don't always come off the drawing.
            let start = said.hasSuffix("…") ? String(said.dropLast()) : said
            guard start.count >= (start == said ? 12 : 4) else { return [] }
            return Set(words.filter { $0.key.hasPrefix(start) }.flatMap(\.value)).sorted()
        }
        // The same words kept in several places are seen in the order they are kept, when there are as many.
        for (kept, places) in Dictionary(grouping: out.indices.filter { out[$0].count > 1 }, by: { out[$0] }) where kept.count == places.count {
            for (place, setting) in zip(inOrder(places, of: seen), kept) { out[place] = [setting] }
        }
        return out
    }

    /// Down the page, and along each line.
    static func inOrder(_ places: [Int], of seen: [Seen]) -> [Int] {
        places.sorted { a, b in
            let (one, other) = (seen[a].frame, seen[b].frame)
            let (line, next) = (Int(one.midY / 8), Int(other.midY / 8))
            return line == next ? one.minX < other.minX : line < next
        }
    }

    /// Words with something from the data or the app beside them: "Worked · 3 shifts". The longest first.
    private static func among(_ said: String, _ words: [(said: String, setting: Int)]) -> [Int] {
        var left = said, out: [Int] = []
        let held = words.filter { $0.said.count > 3 && $0.said.count < said.count && said.contains($0.said) }
        for (reading, settings) in Dictionary(grouping: held, by: \.said).sorted(by: { $0.key.count > $1.key.count }) {
            guard let range = left.range(of: reading), isEdge(left, range.lowerBound, before: true), isEdge(left, range.upperBound, before: false) else { continue }
            out += settings.map(\.setting)
            left.replaceSubrange(range, with: "\u{0}")
        }
        return out
    }

    /// The lines of a long text and the cells of a table in it, each drawn by itself, without the marks
    /// that make them a list's or a link.
    private static func pieces(of text: String) -> [String] {
        guard text.contains("\n") else { return [] }
        return text.split(whereSeparator: { $0.isNewline || $0 == "|" }).map { line in
            String(line).replacing(#/^\s*(?:[-+>•]|[0-9]+[.)])\s+/#, with: "").replacing(#/\[([^\]]*)\]\([^)]*\)/#) { $0.output.1 }
        }
    }

    private static func isEdge(_ text: String, _ at: String.Index, before: Bool) -> Bool {
        if before { return at == text.startIndex || !text[text.index(before: at)].isLetter }
        return at == text.endIndex || !text[at].isLetter
    }

    /// Letter case, line ends, Markdown's marks and what only says how a character is drawn are the
    /// drawing's business.
    static func plain(_ text: String) -> String {
        let shown = text.lowercased().unicodeScalars.filter { !"*`#".unicodeScalars.contains($0) && !$0.properties.isDefaultIgnorableCodePoint }
        return String(String.UnicodeScalarView(shown)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// And so are spaces: letters set wide apart are read as if each stood alone.
    static func letters(_ text: String) -> String { plain(text).filter { !$0.isWhitespace } }
}
