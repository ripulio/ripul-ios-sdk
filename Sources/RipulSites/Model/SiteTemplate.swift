import Foundation

/// Words with values among them, which every app fills in for what it is drawing: "{role_label} · {shifts} shifts".
///
/// What is a value here is what the web and the apps alike take for one (`SLOT` in the web's `listRowModel.ts`). Anything
/// else in braces is words, and stays as it was written.
struct SiteTemplate: Equatable {
    /// One value: which it is, and how it is written.
    struct Value: Hashable {
        /// As the site keeps it: `{pay|£#,##0.00}`.
        let written: String
        let name: String
        let format: String?

        init(_ name: String, as format: String? = nil) {
            let format = format.flatMap { $0.isEmpty ? nil : $0 }
            (self.name, self.format, written) = (name, format, format.map { "{\(name)|\($0)}" } ?? "{\(name)}")
        }

        fileprivate init(written: String, name: String, format: String?) { (self.written, self.name, self.format) = (written, name, format.flatMap { $0.isEmpty ? nil : $0 }) }
    }

    enum Piece: Equatable { case words(String), value(Value) }

    private(set) var pieces: [Piece] = []

    private static let value = try! NSRegularExpression(pattern: #"\{([A-Za-z0-9_.]+)(?:\|([^{}]*))?\}"#)
    /// Stands for a value where the text is counted a character at a time, as a box to type in counts a picture among words.
    static let mark = "\u{FFFC}"

    init(_ text: String) {
        let whole = text as NSString
        var from = 0
        for match in Self.value.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            say(whole.substring(with: NSRange(location: from, length: match.range.location - from)))
            let format = match.range(at: 2)
            pieces.append(.value(Value(written: whole.substring(with: match.range), name: whole.substring(with: match.range(at: 1)),
                                       format: format.location == NSNotFound ? nil : whole.substring(with: format))))
            from = NSMaxRange(match.range)
        }
        say(whole.substring(from: from))
    }

    /// From a box: its characters, each mark among them the next of these values.
    init(shown: String, values: [Value]) {
        for (index, words) in shown.components(separatedBy: Self.mark).enumerated() {
            if index > 0, values.indices.contains(index - 1) { pieces.append(.value(values[index - 1])) }
            say(words)
        }
    }

    private mutating func say(_ words: String) {
        guard !words.isEmpty else { return }
        if case .words(let last)? = pieces.last { pieces[pieces.count - 1] = .words(last + words) } else { pieces.append(.words(words)) }
    }

    /// As the site keeps it: what it was read from, to the letter.
    var text: String { pieces.map { switch $0 { case .words(let words): words; case .value(let value): value.written } }.joined() }
    /// A character for each value.
    var shown: String { pieces.map { switch $0 { case .words(let words): words; case .value: Self.mark } }.joined() }
    var values: [Value] { pieces.compactMap { if case .value(let value) = $0 { value } else { nil } } }

    // MARK: - Changes

    /// With a value where somebody was typing, in place of what was chosen there and apart from the words it lands against.
    /// The place is counted in the characters of `shown`, and what is given back is where to go on typing.
    func putting(_ value: Value, in place: Range<Int>) -> (template: SiteTemplate, place: Int) {
        let shown = shown as NSString
        let from = min(max(place.lowerBound, 0), shown.length), to = min(max(place.upperBound, from), shown.length)
        let before = shown.substring(to: from), after = shown.substring(from: to)
        let gone = Self.marks(in: shown.substring(with: NSRange(location: from, length: to - from))), at = Self.marks(in: before)
        var values = values
        values.replaceSubrange(at..<(at + gone), with: [value])
        let lead = before.last.map(Self.isSolid) == true ? " " : "", tail = after.first.map(Self.isSolid) == true ? " " : ""
        return (SiteTemplate(shown: before + lead + Self.mark + tail + after, values: values), from + lead.utf16.count + 1 + tail.utf16.count)
    }

    private static func marks(in text: String) -> Int { text.components(separatedBy: mark).count - 1 }
    /// A letter, a digit or another value, which a value put against it would run into.
    private static func isSolid(_ character: Character) -> Bool { character.isLetter || character.isNumber || String(character) == mark }

    /// With another in the place of one of its values.
    func changing(_ index: Int, to value: Value) -> SiteTemplate {
        var values = values
        guard values.indices.contains(index) else { return self }
        values[index] = value
        return SiteTemplate(shown: shown, values: values)
    }

    /// Without one of its values, nor what only joined it to the others: "Role · Pay" without its pay is "Role".
    func without(_ index: Int) -> SiteTemplate {
        guard var at = pieces.indices.filter({ if case .value = pieces[$0] { true } else { false } }).dropFirst(index).first else { return self }
        var pieces = pieces
        func joins(_ index: Int) -> Bool {
            guard pieces.indices.contains(index), case .words(let words) = pieces[index] else { return false }
            return !words.contains { $0.isLetter || $0.isNumber }
        }
        pieces.remove(at: at)
        // Of two that join, the one that can be seen stays: "Role · Pay Hours" without its pay is "Role · Hours".
        func isSpace(_ index: Int) -> Bool { if case .words(let words) = pieces[index] { words.allSatisfy(\.isWhitespace) } else { false } }
        let before = at >= 2 && joins(at - 1), after = pieces.count > at + 1 && joins(at)
        if before, !(after && isSpace(at) && !isSpace(at - 1)) { pieces.remove(at: at - 1); at -= 1 } else if after { pieces.remove(at: at) }
        // The words on either side of it meet, a space apart.
        if at > 0, pieces.indices.contains(at), case .words(let before) = pieces[at - 1], case .words(let after) = pieces[at], before.hasSuffix(" "), after.hasPrefix(" ") {
            pieces[at] = .words(String(after.dropFirst()))
        }
        var next = SiteTemplate("")
        for piece in pieces { if case .words(let words) = piece { next.say(words) } else { next.pieces.append(piece) } }
        if at >= pieces.count, case .words(let last)? = next.pieces.last { next.pieces[next.pieces.count - 1] = .words(last.replacing(#/\s+$/#, with: "")) }
        if at == 0, case .words(let first)? = next.pieces.first { next.pieces[0] = .words(first.replacing(#/^\s+/#, with: "")) }
        next.pieces.removeAll { $0 == .words("") }
        return next
    }

    // MARK: - With nothing to show

    /// The words that go when one of its values has nothing to show, as every app leaves them out (`CmsListRowLayout.fill`, and
    /// `CmsPrimitives.fill` in a layout). Nil for its only value, which takes the whole text with it.
    func wordsGoing(with index: Int, inLayout: Bool) -> [String]? {
        guard values.count > 1, values.indices.contains(index) else { return nil }
        // Before each value, and after the last.
        var words = [""]
        for piece in pieces { switch piece { case .words(let said): words[words.count - 1] += said; case .value: words.append("") } }
        let going = index == 0 ? [words[0], words[1]] : index == values.count - 1 ? [words[index], words[index + 1]] : [words[inLayout ? index + 1 : index]]
        return going.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
