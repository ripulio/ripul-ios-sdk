#if canImport(UIKit)
import CoreText
import SwiftUI
import UIKit
import cmark_gfm
import cmark_gfm_extensions

/// A message's paragraphs and headings laid out with Core Text and drawn by a view of their own,
/// instead of by MarkdownUI's SwiftUI text (`NativeChatPerformance.textDrawnOffMain`,
/// `docs/plans/chat-text-measured-off-main.md`). Each top-level block from
/// `NativeChatMarkdownBlocks.split` is drawn only when it holds nothing but paragraphs and
/// headings of plain, emphasised and strong text; every other block stays on MarkdownUI.
///
/// Nothing here holds mutable state outside its caches: a block's parse, its attributed text and
/// its lines are made by pure functions, so they can run on the warm-up queue or, on a miss, on
/// the main thread, and a `CTLine` once made is immutable and drawn from any thread. The look
/// follows MarkdownUI's exactly: its sizes and line spacings rounded to whole points as it rounds
/// them, its system face (the chat's Markdown theme sets no family), and its block margins.
enum NativeChatDrawnText {
    struct Run: Equatable {
        var text: String
        var bold: Bool
        var italic: Bool
        /// Inline code: MarkdownUI's `.code`, monospaced at 0.88 em on a faint background.
        var code: Bool = false
    }

    enum Marker: Equatable {
        /// A bullet at a depth of lists (1 a disc, 2 a circle, 3 and deeper a square, as
        /// MarkdownUI's `discCircleSquare` by list level).
        case bullet(depth: Int)
        /// A numbered item's "N.".
        case number(String)
    }

    struct Paragraph: Equatable {
        var isHeading: Bool
        var runs: [Run]
        /// A list item's marker, drawn in its list's marker column; nil for other paragraphs.
        var marker: Marker?
        /// The lists it sits in, outermost first, by number within the block: each indents it by its
        /// marker column and the gap after it.
        var lists: [Int] = []
        /// Space above it in its block: the larger of the bottom margin before and its own top
        /// margin, as MarkdownUI spaces blocks, or a list's spacing between its items.
        var spacingAbove: CGFloat = 0
    }

    // MARK: Parsing

    private final class ParsedBox: NSObject {
        let paragraphs: [Paragraph]?
        init(_ paragraphs: [Paragraph]?) { self.paragraphs = paragraphs }
    }

    nonisolated(unsafe) private static let parsed: NSCache<NSString, ParsedBox> = {
        let cache = NSCache<NSString, ParsedBox>()
        cache.countLimit = 4096
        return cache
    }()

    /// The block's paragraphs and headings, or nil when it holds anything this doesn't draw
    /// (lists, quotes, code, tables, links, inline code, images, HTML, strikethrough, maths,
    /// mentions and file references, right-to-left text). Cached; safe from any thread.
    static func paragraphs(_ source: String, contextMentions: Bool) -> [Paragraph]? {
        let key = "\(contextMentions)\u{0}\(source)" as NSString
        if let hit = parsed.object(forKey: key) { return hit.paragraphs }
        let result = drawable(source, contextMentions: contextMentions) ? parse(source) : nil
        parsed.setObject(ParsedBox(result), forKey: key)
        return result
    }

    /// The display source is the source unchanged: no file reference, mention or maths turned
    /// into something MarkdownUI draws its own way.
    private static func drawable(_ source: String, contextMentions: Bool) -> Bool {
        let display = NativeChatMarkdownDocument.displaySource(source, contextMentions: contextMentions)
        guard display == source, NativeMarkdownMath.prepare(display) == display else { return false }
        return !source.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            default: return false
            }
        }
    }

    private static let extensionsRegistered: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    /// Parsed as MarkdownUI parses (`CMARK_OPT_DEFAULT` with the GFM extensions), so a bare
    /// address, a strikethrough or a table without a blank line before it is seen and left to it.
    static func parse(_ source: String) -> [Paragraph]? {
        _ = extensionsRegistered
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return nil }
        defer { cmark_parser_free(parser) }
        for name in ["autolink", "strikethrough", "table", "tasklist"] {
            if let syntax = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, syntax) }
        }
        cmark_parser_feed(parser, source, source.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(document) }
        var paragraphs: [Paragraph] = []
        var previousBottom: CGFloat?
        func place(_ paragraph: Paragraph, top: CGFloat, bottom: CGFloat) {
            var paragraph = paragraph
            paragraph.spacingAbove = previousBottom.map { max($0, top) } ?? 0
            paragraphs.append(paragraph)
            previousBottom = bottom
        }
        var child = cmark_node_first_child(document)
        while let node = child {
            switch cmark_node_get_type(node) {
            case CMARK_NODE_PARAGRAPH, CMARK_NODE_HEADING:
                let isHeading = cmark_node_get_type(node) == CMARK_NODE_HEADING
                guard let runs = runs(of: node, bold: isHeading) else { return nil }
                let margins = NativeChatMarkdownBlocks.margins(isHeading ? .heading : .paragraph)
                place(Paragraph(isHeading: isHeading, runs: runs), top: margins.top, bottom: margins.bottom)
            case CMARK_NODE_LIST:
                var lists = 0
                guard let items = listParagraphs(of: node, path: [], lists: &lists) else { return nil }
                // The list's margins (4, 8) against the blocks around it; the first item's own
                // spacing comes from its list (`listParagraphs`).
                let list = NativeChatMarkdownBlocks.margins(.list)
                for (index, item) in items.enumerated() {
                    if index == 0 { place(item, top: list.top, bottom: list.bottom) } else { paragraphs.append(item) }
                }
            default:
                return nil
            }
            child = cmark_node_next(node)
        }
        return paragraphs.isEmpty ? nil : paragraphs
    }

    private static func runs(of node: UnsafeMutablePointer<cmark_node>, bold: Bool) -> [Run]? {
        var runs: [Run] = []
        var skipWhitespace = false
        guard inlines(of: node, bold: bold, italic: false, into: &runs, skipWhitespace: &skipWhitespace) else { return nil }
        return runs
    }

    /// A list's items as paragraphs with their markers, spaced as MarkdownUI spaces them (measured
    /// from its pixels, 22 November 2026): items 2 pt apart when the list is tight and 8 pt when it
    /// is loose, but 4 pt above an item that holds a nested list in a tight one; a nested list 4 pt
    /// below its item's paragraph when tight, 8 when loose. An item is one paragraph, or one
    /// paragraph and one list; anything else (two paragraphs, code, a quote, a task) is left to
    /// MarkdownUI, as is a loose item of two paragraphs, whose bullet MarkdownUI centres on the item.
    /// The first paragraph's `spacingAbove` is left for the caller.
    private static func listParagraphs(of list: UnsafeMutablePointer<cmark_node>, path: [Int], lists: inout Int) -> [Paragraph]? {
        let id = lists
        lists += 1
        let path = path + [id]
        let tight = cmark_node_get_list_tight(list) != 0
        let numbered = cmark_node_get_list_type(list) == CMARK_ORDERED_LIST
        guard numbered || cmark_node_get_list_type(list) == CMARK_BULLET_LIST else { return nil }
        var number = Int(cmark_node_get_list_start(list))
        var result: [Paragraph] = []
        var child = cmark_node_first_child(list)
        while let item = child {
            guard cmark_node_get_type(item) == CMARK_NODE_ITEM,
                  cmark_node_get_type_string(item).map({ String(cString: $0) }) == "item",
                  let paragraph = cmark_node_first_child(item),
                  cmark_node_get_type(paragraph) == CMARK_NODE_PARAGRAPH,
                  let runs = runs(of: paragraph, bold: false) else { return nil }
            var nested: [Paragraph] = []
            if let sublist = cmark_node_next(paragraph) {
                guard cmark_node_get_type(sublist) == CMARK_NODE_LIST, cmark_node_next(sublist) == nil,
                      let inner = listParagraphs(of: sublist, path: path, lists: &lists) else { return nil }
                nested = inner
                nested[0].spacingAbove = tight ? 4 : 8
            }
            let marker: Marker = numbered ? .number("\(number).") : .bullet(depth: path.count)
            let spacing: CGFloat = result.isEmpty ? 0 : (tight ? (nested.isEmpty ? 2 : 4) : 8)
            result.append(Paragraph(isHeading: false, runs: runs, marker: marker, lists: path, spacingAbove: spacing))
            result += nested
            number += 1
            child = cmark_node_next(item)
        }
        return result.isEmpty ? nil : result
    }

    /// Soft breaks are line breaks (`.markdownSoftBreakMode(.lineBreak)`), and as in MarkdownUI's
    /// `TextInlineRenderer` the whitespace that starts the text after one is dropped. A break is
    /// U+2028, a line separator: a new line inside the paragraph, not a new paragraph.
    private static func inlines(
        of parent: UnsafeMutablePointer<cmark_node>, bold: Bool, italic: Bool,
        into runs: inout [Run], skipWhitespace: inout Bool
    ) -> Bool {
        var child = cmark_node_first_child(parent)
        while let node = child {
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT:
                var text = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                if skipWhitespace {
                    skipWhitespace = false
                    if text.first?.isWhitespace == true { text = String(text.drop(while: \.isWhitespace)) }
                }
                append(text, bold: bold, italic: italic, to: &runs)
            case CMARK_NODE_SOFTBREAK:
                append("\u{2028}", bold: bold, italic: italic, to: &runs)
                skipWhitespace = true
            case CMARK_NODE_LINEBREAK:
                append("\u{2028}", bold: bold, italic: italic, to: &runs)
                skipWhitespace = false
            case CMARK_NODE_EMPH:
                guard inlines(of: node, bold: bold, italic: true, into: &runs, skipWhitespace: &skipWhitespace) else { return false }
            case CMARK_NODE_CODE:
                let text = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
                skipWhitespace = false
                append(text, bold: bold, italic: italic, code: true, to: &runs)
            case CMARK_NODE_STRONG:
                guard inlines(of: node, bold: true, italic: italic, into: &runs, skipWhitespace: &skipWhitespace) else { return false }
            default:
                return false
            }
            child = cmark_node_next(node)
        }
        return true
    }

    private static func append(_ text: String, bold: Bool, italic: Bool, code: Bool = false, to runs: inout [Run]) {
        guard !text.isEmpty else { return }
        if let last = runs.last, last.bold == bold, last.italic == italic, last.code == code {
            runs[runs.count - 1].text += text
        } else {
            runs.append(Run(text: text, bold: bold, italic: italic, code: code))
        }
    }

    // MARK: Style

    /// Fonts and spacings for one Dynamic Type size and theme version. Immutable once made.
    final class Palette: @unchecked Sendable {
        /// MarkdownUI's base size: 14.5 pt under `@ScaledMetric(relativeTo: .body)`, read from the
        /// drawn view's own `@ScaledMetric`, so it is SwiftUI's on every platform (on Mac Catalyst
        /// `UIFontMetrics` scales it differently, 22 November 2026).
        let base: CGFloat
        let themeVersion: Int
        /// Indexed by `fontIndex(bold:italic:)`.
        let bodyFonts: [UIFont]
        let headingFonts: [UIFont]
        /// Inline code's monospaced faces, also indexed by `fontIndex(bold:italic:)`.
        let bodyCodeFonts: [UIFont]
        let headingCodeFonts: [UIFont]
        let bodyLineSpacing: CGFloat
        let headingLineSpacing: CGFloat
        /// A bulleted list's marker column (`round(1.5 em)`, MarkdownUI's `minBulletWidth`), the
        /// gap after it (SwiftUI's default spacing from an image to text, 8 pt, measured), and the
        /// bullet's diameter (its `circle.fill` at `round(1 em / 3)`).
        let bulletColumn: CGFloat
        let bulletGap: CGFloat = 8
        let bulletDiameter: CGFloat
        /// A numbered item's marker: the body face with monospaced digits.
        let numberFont: UIFont

        init(base: CGFloat, themeVersion: Int) {
            self.base = base
            self.themeVersion = themeVersion
            // MarkdownUI's base: `FontSize(14.5)` under `@ScaledMetric(relativeTo: .body)`; every
            // size and `.em` spacing it then rounds to whole points (`FontProperties.scaledSize`,
            // `RelativeSize.points`).
            let bodySize = base.rounded()
            let headingSize = (base * 1.1).rounded()
            bodyFonts = Self.fonts(size: bodySize)
            headingFonts = Self.fonts(size: headingSize)
            // `.em(0.88)` multiplies the scale before MarkdownUI rounds: 13 pt in a paragraph at
            // the default size, and 14 pt (not 16 x 0.88 rounded) in a 1.1 em heading.
            bodyCodeFonts = Self.fonts(size: (base * 0.88).rounded(), monospaced: true)
            headingCodeFonts = Self.fonts(size: (base * 1.1 * 0.88).rounded(), monospaced: true)
            bulletColumn = (1.5 * bodySize).rounded()
            bulletDiameter = (bodySize / 3).rounded()
            // theme-exempt: MarkdownUI's number marker is the system face with monospaced digits
            numberFont = UIFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .regular)
            bodyLineSpacing = (0.2 * bodySize).rounded()
            headingLineSpacing = (0.15 * bodySize).rounded()
        }

        static func fontIndex(bold: Bool, italic: Bool) -> Int { (bold ? 2 : 0) + (italic ? 1 : 0) }

        /// Regular, italic, semibold and semibold italic, each made with its weight and slant
        /// together: asking a semibold face for italic alone gives the regular italic.
        private static func fonts(size: CGFloat, monospaced: Bool = false) -> [UIFont] {
            [UIFont.Weight.regular, .semibold].flatMap { weight -> [UIFont] in
                // theme-exempt: MarkdownUI draws message text in the system face and its code in that face's monospaced variant (NativeChatMarkdownTheme sets no family); drawn text must match it
                let upright = monospaced ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
                guard let slanted = upright.fontDescriptor.withSymbolicTraits(.traitItalic) else { return [upright, upright] }
                var traits = slanted.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any] ?? [:]
                traits[.weight] = weight
                let italic = UIFont(descriptor: slanted.addingAttributes([.traits: traits]), size: size)
                return [upright, italic]
            }
        }
    }

    private static let paletteLock = NSLock()
    nonisolated(unsafe) private static var palettes: [CGFloat: Palette] = [:]

    static func palette(base: CGFloat) -> Palette {
        let version = RipulTheme.version
        paletteLock.lock()
        if let hit = palettes[base], hit.themeVersion == version { paletteLock.unlock(); return hit }
        paletteLock.unlock()
        let made = Palette(base: base, themeVersion: version)
        paletteLock.lock()
        if palettes.count > 16 { palettes.removeAll() }
        palettes[base] = made
        paletteLock.unlock()
        return made
    }

    /// One paragraph as Core Text takes it. The colour comes from the context when drawn, so a
    /// layout serves light and dark alike.
    static func attributedString(_ paragraph: Paragraph, palette: Palette) -> NSAttributedString {
        let fonts = paragraph.isHeading ? palette.headingFonts : palette.bodyFonts
        let codeFonts = paragraph.isHeading ? palette.headingCodeFonts : palette.bodyCodeFonts
        let string = NSMutableAttributedString()
        for run in paragraph.runs {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: (run.code ? codeFonts : fonts)[Palette.fontIndex(bold: run.bold, italic: run.italic)],
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]
            if run.code { attributes[codeKey] = true }
            string.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return string
    }

    /// Marks inline code's characters, so its runs can be found on each line.
    static let codeKey = NSAttributedString.Key("io.ripul.drawnText.code")

    // MARK: Layout

    /// A block's lines, placed: immutable, drawable from any thread.
    final class Layout: @unchecked Sendable {
        struct Line {
            let line: CTLine
            /// The baseline's distance from the block's top.
            let baseline: CGFloat
            let top: CGFloat
            let bottom: CGFloat
            /// Where the line starts: a list item's lines start after its marker column.
            var x: CGFloat = 0
            /// Inline code's backgrounds on this line, each from its first character to its last,
            /// as rects in the block (none drawn into the line spacing between lines).
            var codeRects: [CGRect] = []
        }

        let lines: [Line]
        /// Lists' bullets in the block, and their kind (`Marker.bullet`'s depth).
        let bullets: [(rect: CGRect, depth: Int)]
        /// Numbered items' markers: each line, right-aligned in its list's column on its item's
        /// first baseline (the x of its start and the baseline).
        let numbers: [(line: CTLine, origin: CGPoint)]
        let height: CGFloat
        /// The widest line, and the width it was laid out at.
        let width: CGFloat
        let laidOutAt: CGFloat
        let text: String
        let isHeadingOnly: Bool

        init(lines: [Line], bullets: [(rect: CGRect, depth: Int)] = [], numbers: [(line: CTLine, origin: CGPoint)] = [],
             height: CGFloat, width: CGFloat, laidOutAt: CGFloat, text: String, isHeadingOnly: Bool) {
            self.lines = lines
            self.bullets = bullets
            self.numbers = numbers
            self.height = height
            self.width = width
            self.laidOutAt = laidOutAt
            self.text = text
            self.isHeadingOnly = isHeadingOnly
        }

        /// Bytes it roughly holds, for the cache's cost.
        var cost: Int { text.utf8.count * 6 + lines.count * 256 }
    }

    /// Lays the paragraphs out at `width`, one typesetter a paragraph, spacing paragraphs and
    /// headings as MarkdownUI spaces its blocks (`NativeChatMarkdownBlocks.margins`). A line is as
    /// tall as its own typographic bounds (fallback glyphs, emoji, included) and the paragraph's
    /// line spacing goes between its lines, never after the last, as SwiftUI's `lineSpacing` does.
    static func layout(_ paragraphs: [Paragraph], palette: Palette, width: CGFloat) -> Layout {
        var lines: [Layout.Line] = []
        var bullets: [(rect: CGRect, depth: Int)] = []
        var numbers: [(line: CTLine, origin: CGPoint)] = []
        var y: CGFloat = 0
        var widest: CGFloat = 0
        var plain: [String] = []
        // Each list's marker column: a bulleted list's round(1.5 em); a numbered list's as wide as
        // its widest "N." and no narrower, as MarkdownUI shares the column across its items (in a
        // list of ten the text starts at 31.67 pt, not 31, measured).
        var numberLines: [Int: CTLine] = [:]
        var columns: [Int: CGFloat] = [:]
        for (index, paragraph) in paragraphs.enumerated() {
            guard let list = paragraph.lists.last else { continue }
            var column = columns[list] ?? palette.bulletColumn
            if case .number(let text)? = paragraph.marker {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    .font: palette.numberFont,
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
                ]))
                numberLines[index] = line
                column = max(column, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
            }
            columns[list] = column
        }
        for (index, paragraph) in paragraphs.enumerated() {
            if index > 0 { y += paragraph.spacingAbove }
            let string = attributedString(paragraph, palette: palette)
            let prefix: String
            switch paragraph.marker {
            case .bullet?: prefix = "• "
            case .number(let text)?: prefix = text + " "
            case nil: prefix = ""
            }
            plain.append(prefix + string.string.replacingOccurrences(of: "\u{2028}", with: "\n"))
            let spacing = paragraph.isHeading ? palette.headingLineSpacing : palette.bodyLineSpacing
            let x = paragraph.lists.reduce(0) { $0 + (columns[$1] ?? palette.bulletColumn) + palette.bulletGap }
            let first = lines.count
            appendLines(of: string, spacing: spacing, x: x, width: max(1, width - x), y: &y, widest: &widest, into: &lines)
            guard let list = paragraph.lists.last, lines.count > first else { continue }
            let line = lines[first]
            let columnEnd = x - palette.bulletGap
            switch paragraph.marker {
            case .bullet(let depth)?:
                // Right-aligned in the column, centred a third of a point below the middle of the
                // first line, where MarkdownUI's measured 5 pt bullet sits in a 19 pt line.
                let d = palette.bulletDiameter
                let centre = line.top + (line.bottom - line.top) / 2 + 1.0 / 3
                bullets.append((CGRect(x: columnEnd - d - 1.0 / 3, y: centre - d / 2, width: d, height: d), depth))
            case .number?:
                if let number = numberLines[index] {
                    let advance = CGFloat(CTLineGetTypographicBounds(number, nil, nil, nil))
                    numbers.append((number, CGPoint(x: columnEnd - advance, y: line.baseline)))
                }
            case nil:
                break
            }
            _ = list
        }
        return Layout(lines: lines, bullets: bullets, numbers: numbers, height: y, width: min(width, widest.rounded(.up)),
                      laidOutAt: width, text: plain.joined(separator: "\n"),
                      isHeadingOnly: !paragraphs.isEmpty && paragraphs.allSatisfy(\.isHeading))
    }

    /// One paragraph's lines, as a test lays out a single string.
    static func layout(_ string: NSAttributedString, spacing: CGFloat, width: CGFloat) -> Layout {
        var lines: [Layout.Line] = []
        var y: CGFloat = 0
        var widest: CGFloat = 0
        appendLines(of: string, spacing: spacing, x: 0, width: width, y: &y, widest: &widest, into: &lines)
        return Layout(lines: lines, height: y, width: min(width, widest.rounded(.up)), laidOutAt: width,
                      text: string.string, isHeadingOnly: false)
    }

    private static func appendLines(
        of string: NSAttributedString, spacing: CGFloat, x: CGFloat, width: CGFloat,
        y: inout CGFloat, widest: inout CGFloat, into lines: inout [Layout.Line]
    ) {
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let length = string.length
        var start = 0
        var first = true
        repeat {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: min(count, length - start)))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
                - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            let height = lineHeight(of: line, fallback: ascent + descent + leading)
            if !first { y += spacing }
            first = false
            let top = y
            lines.append(Layout.Line(line: line, baseline: top + ascent, top: top, bottom: top + height, x: x,
                                     codeRects: codeRects(in: line, baseline: top + ascent, ascent: ascent, descent: descent,
                                                          string: string, visibleWidth: lineWidth)
                                         .map { $0.offsetBy(dx: x, dy: 0) }))
            y += height
            widest = max(widest, x + lineWidth)
            start += count
        } while start < length
    }

    /// Inline code's backgrounds on a line: one rect for each stretch of code characters, from the
    /// offset of its first to the offset after its last, with no padding and square corners, the
    /// line's ascent above the baseline and its descent below. MarkdownUI's (SwiftUI's) is 18 pt
    /// tall in a 19 pt line at the default size, a third of a point below the line's top
    /// (measured, 22 November 2026): within two thirds of a point of this, at 8% opacity.
    private static func codeRects(in line: CTLine, baseline: CGFloat, ascent: CGFloat, descent: CGFloat,
                                  string: NSAttributedString, visibleWidth: CGFloat) -> [CGRect] {
        let range = CTLineGetStringRange(line)
        guard range.length > 0 else { return [] }
        var rects: [CGRect] = []
        string.enumerateAttribute(codeKey, in: NSRange(location: range.location, length: range.length)) { value, span, _ in
            guard value != nil else { return }
            let start = CTLineGetOffsetForStringIndex(line, span.location, nil)
            let end = min(CTLineGetOffsetForStringIndex(line, span.location + span.length, nil), max(start, visibleWidth))
            guard end > start else { return }
            rects.append(CGRect(x: start, y: baseline - ascent, width: end - start, height: ascent + descent))
        }
        return rects
    }

    /// A line is as tall as the tallest of its fonts' line heights as UIKit's string drawing
    /// gives them, which is what SwiftUI's `Text` lays lines out at: 19 pt for the 15 pt system
    /// face, where Core Text's ascent and descent make 17.67 (measured against SwiftUI from 11 to
    /// 53 pt, both weights, one and two lines, 22 November 2026: equal at every size).
    static func lineHeight(of line: CTLine, fallback: CGFloat) -> CGFloat {
        var tallest: CGFloat = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { continue }
            tallest = max(tallest, lineHeight(of: value as! CTFont))
        }
        return tallest > 0 ? tallest : fallback
    }

    private static let lineHeightLock = NSLock()
    nonisolated(unsafe) private static var lineHeights: [String: CGFloat] = [:]

    /// One font's line height from UIKit's string drawing, which is safe off the main thread.
    private static func lineHeight(of font: CTFont) -> CGFloat {
        let key = "\(CTFontCopyPostScriptName(font))\u{0}\(CTFontGetSize(font))"
        lineHeightLock.lock()
        if let known = lineHeights[key] { lineHeightLock.unlock(); return known }
        lineHeightLock.unlock()
        let measured = ("Hg" as NSString).boundingRect(
            with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin],
            attributes: [.font: font as UIFont], context: nil).height
        lineHeightLock.lock()
        if lineHeights.count > 256 { lineHeights.removeAll() }
        lineHeights[key] = measured
        lineHeightLock.unlock()
        return measured
    }

    // MARK: Cache

    nonisolated(unsafe) private static let layouts: NSCache<NSString, Layout> = {
        let cache = NSCache<NSString, Layout>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    private static func key(_ source: String, contextMentions: Bool, palette: Palette, width: CGFloat) -> NSString {
        "\(palette.themeVersion)\u{0}\(palette.base)\u{0}\(Int((width * 2).rounded()))\u{0}\(contextMentions)\u{0}\(source)" as NSString
    }

    /// The block's layout at `width` if the cache holds it, without making one.
    static func cachedLayout(source: String, contextMentions: Bool, palette: Palette, width: CGFloat) -> Layout? {
        guard width.isFinite, width > 0 else { return nil }
        let width = (width * 2).rounded() / 2
        return layouts.object(forKey: key(source, contextMentions: contextMentions, palette: palette, width: width))
    }

    /// The block's layout at `width`, from the cache or made now on the calling thread. Nil when
    /// the block isn't drawn. Width is kept to half a point, as the key holds it.
    static func layout(source: String, contextMentions: Bool, palette: Palette, width: CGFloat) -> Layout? {
        guard width.isFinite, width > 0 else { return nil }
        let width = (width * 2).rounded() / 2
        let key = key(source, contextMentions: contextMentions, palette: palette, width: width)
        if let hit = layouts.object(forKey: key) {
            MainThreadSampler.count("drawnText.hit")
            return hit
        }
        guard let paragraphs = paragraphs(source, contextMentions: contextMentions) else { return nil }
        MainThreadSampler.count("drawnText.miss")
        let made = layout(paragraphs, palette: palette, width: width)
        layouts.setObject(made, forKey: key, cost: made.cost)
        return made
    }

    static func purgeCaches(includeParsed: Bool) {
        layouts.removeAllObjects()
        if includeParsed {
            parsed.removeAllObjects()
        }
    }
}

// MARK: Warm-up

extension NativeChatDrawnText {
    /// The last few widths blocks were measured at (each kind of bubble lays its text out at a
    /// width of its own, a group bubble at two), learned rather than worked out from the views,
    /// so a new bubble or a rotation needs nothing here: a new width is a miss, measured on the
    /// main thread once, and the next warm-up uses it. Main thread only.
    @MainActor private static var recentWidths: [CGFloat] = []

    /// The palette blocks were last measured with: the warm-up lays out at its sizes. Main only.
    @MainActor static var lastPalette: Palette?

    @MainActor static func noteWidth(_ width: CGFloat) {
        let width = (width * 2).rounded() / 2
        if let index = recentWidths.firstIndex(of: width) {
            if index == recentWidths.count - 1 { return }
            recentWidths.remove(at: index)
        }
        recentWidths.append(width)
        if recentWidths.count > 4 { recentWidths.removeFirst() }
    }

    /// Messages warmed since the widths, Dynamic Type size or theme last changed. Main thread only.
    @MainActor private static var warmed: Set<Int> = []
    @MainActor private static var warmedSetting = ""

    /// The message's length and ends, not its whole text: this runs on the main thread for every
    /// message in each update, and a message that matched another by chance is only not warmed.
    private static func warmKey(_ message: (content: String, contextMentions: Bool)) -> Int {
        var hasher = Hasher()
        let utf8 = message.content.utf8
        hasher.combine(utf8.count)
        for byte in utf8.prefix(64) { hasher.combine(byte) }
        for byte in utf8.suffix(64) { hasher.combine(byte) }
        hasher.combine(message.contextMentions)
        return hasher.finalize()
    }

    private static let warmQueue = DispatchQueue(label: "io.ripul.chatText.layout", qos: .utility)
    private static let warmLock = NSLock()
    nonisolated(unsafe) private static var warmGeneration: UInt64 = 0

    /// Lays out the messages' drawn blocks at the widths seen lately, last message first, on the
    /// warm-up queue, so a row joining the window finds its blocks in the cache. A newer warm-up
    /// stops this one. `-perfOff drawnTextWarm` (DEBUG) leaves it out, for an A/B.
    @MainActor static func warm(_ messages: [(content: String, contextMentions: Bool)]) {
        guard !messages.isEmpty, !recentWidths.isEmpty, let palette = lastPalette,
              NativeChatPerformance.isEnabled(.textDrawnOffMain) else { return }
        #if DEBUG
        if PerfSwitch.isOff("drawnTextWarm") { return }
        #endif
        let widths = recentWidths
        // A message already warmed at these widths is skipped without splitting it again: an update
        // that names no changed rows hands over the whole chat, and while a reply streams that came
        // every 33 ms (on the Test iPhone 12 the streaming chat then drew about half its frames).
        let setting = "\(palette.themeVersion)\u{0}\(palette.base)\u{0}\(widths)"
        if warmedSetting != setting { warmedSetting = setting; warmed.removeAll(keepingCapacity: true) }
        let messages = messages.filter { warmed.insert(Self.warmKey($0)).inserted }
        if warmed.count > 4096 { warmed.removeAll(keepingCapacity: true) }
        guard !messages.isEmpty else { return }
        MainThreadSampler.count("drawnText.warm")
        warmLock.lock()
        warmGeneration &+= 1
        let generation = warmGeneration
        warmLock.unlock()
        warmQueue.async {
            func stale() -> Bool {
                warmLock.lock(); defer { warmLock.unlock() }
                return warmGeneration != generation
            }
            for message in messages.reversed() {
                if stale() { return }
                for block in NativeChatMarkdownBlocks.split(message.content) {
                    for width in widths {
                        _ = layout(source: block.source, contextMentions: message.contextMentions,
                                   palette: palette, width: width)
                    }
                }
            }
        }
    }

    /// Waits for the warm-up queue to finish what it was given (tests).
    static func waitForWarmUp() { warmQueue.sync {} }

    /// The text a row's message draws, and whether it is drawn with context mentions (a person's
    /// or a relayed agent's message) or not (a reply).
    static func warmable(_ row: NativeChatRow) -> (content: String, contextMentions: Bool)? {
        switch row {
        case .user(let message) where !message.content.isEmpty: return (message.content, true)
        case .assistant(let message) where !message.content.isEmpty && message.askUser == nil: return (message.content, false)
        default: return nil
        }
    }
}

extension NativeChatDrawnText {
    /// One block of a drawn run: its source and the space above it in the message.
    struct Part: Equatable {
        let source: String
        let spacingAbove: CGFloat
    }

    /// A run of neighbouring drawn blocks laid out at `width`: each block's layout and its top.
    /// Nil if any block isn't drawn.
    static func run(_ parts: [Part], contextMentions: Bool, palette: Palette, width: CGFloat)
        -> (blocks: [(layout: Layout, top: CGFloat)], height: CGFloat)? {
        var blocks: [(layout: Layout, top: CGFloat)] = []
        var y: CGFloat = 0
        for (index, part) in parts.enumerated() {
            guard let layout = layout(source: part.source, contextMentions: contextMentions, palette: palette, width: width) else { return nil }
            if index > 0 { y += part.spacingAbove }
            blocks.append((layout, y))
            y += layout.height
        }
        return (blocks, y)
    }
}

/// A run of neighbouring drawn blocks in a message, one view for all of them, sized from their
/// layouts so SwiftUI lays out no text. A message is a few runs, drawn and MarkdownUI's in turn:
/// a view a block cost more than the text it saved (on a Mac, an agent's reply of seven blocks
/// took 2.6 ms block by block against 2.4 ms whole through MarkdownUI, 22 November 2026).
struct NativeChatDrawnTextBlock: UIViewRepresentable {
    let parts: [NativeChatDrawnText.Part]
    let contextMentions: Bool
    let themeVersion: Int
    /// MarkdownUI's base size, scaled as MarkdownUI scales it.
    @ScaledMetric(relativeTo: .body) private var base: CGFloat = 14.5

    func makeUIView(context: Context) -> NativeChatDrawnTextView {
        NativeChatDrawnTextView()
    }

    func updateUIView(_ view: NativeChatDrawnTextView, context: Context) {
        view.configure(parts: parts, contextMentions: contextMentions, palette: palette(context.environment))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NativeChatDrawnTextView, context: Context) -> CGSize? {
        let palette = palette(context.environment)
        guard let width = proposal.width, width.isFinite else {
            // An ideal-size probe: each paragraph on one line, not cached.
            var widest: CGFloat = 0, height: CGFloat = 0
            for (index, part) in parts.enumerated() {
                guard let paragraphs = NativeChatDrawnText.paragraphs(part.source, contextMentions: contextMentions) else { return nil }
                let layout = NativeChatDrawnText.layout(paragraphs, palette: palette, width: 100_000)
                widest = max(widest, layout.width)
                height += layout.height + (index > 0 ? part.spacingAbove : 0)
            }
            return CGSize(width: widest, height: height.rounded(.up))
        }
        guard width > 0 else { return .zero }
        NativeChatDrawnText.noteWidth(width)
        NativeChatDrawnText.lastPalette = palette
        guard let run = NativeChatDrawnText.run(parts, contextMentions: contextMentions, palette: palette, width: width) else {
            return nil
        }
        return CGSize(width: width, height: run.height.rounded(.up))
    }

    private func palette(_ environment: EnvironmentValues) -> NativeChatDrawnText.Palette {
        NativeChatDrawnText.palette(base: base)
    }
}

/// Draws a run's finished lines. It takes no touches, so the row's tap and reply swipe reach
/// the row as they do over MarkdownUI's text.
final class NativeChatDrawnTextView: UIView {
    private var parts: [NativeChatDrawnText.Part] = []
    private var contextMentions = false
    private var palette: NativeChatDrawnText.Palette?
    private var blocks: [(layout: NativeChatDrawnText.Layout, top: CGFloat)] = []
    private var laidOutAt: CGFloat = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: NativeChatDrawnTextView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(parts: [NativeChatDrawnText.Part], contextMentions: Bool, palette: NativeChatDrawnText.Palette) {
        guard parts != self.parts || contextMentions != self.contextMentions || palette !== self.palette else { return }
        self.parts = parts
        self.contextMentions = contextMentions
        self.palette = palette
        laidOutAt = -1
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let palette, bounds.width > 0, abs(laidOutAt - bounds.width) > 0.25 else { return }
        laidOutAt = bounds.width
        blocks = NativeChatDrawnText.run(parts, contextMentions: contextMentions, palette: palette, width: bounds.width)?.blocks ?? []
        accessibilityLabel = blocks.map(\.layout.text).joined(separator: "\n")
        accessibilityTraits = !blocks.isEmpty && blocks.allSatisfy(\.layout.isHeadingOnly) ? [.staticText, .header] : .staticText
        setNeedsDisplay()
    }

    private static var bulletImages: [String: UIImage] = [:]

    /// A nested list's bullet: `circle` at depth 2, `square.fill` deeper, at the bullet's size.
    private static func bulletImage(depth: Int, diameter: CGFloat, colour: UIColor) -> UIImage? {
        let name = depth == 2 ? "circle" : "square.fill"
        let key = "\(name)\u{0}\(diameter)\u{0}\(colour.hashValue)"
        if let known = bulletImages[key] { return known }
        let made = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: diameter))?
            .withTintColor(colour, renderingMode: .alwaysOriginal)
        if bulletImages.count > 32 { bulletImages.removeAll() }
        bulletImages[key] = made
        return made
    }

    override func draw(_ rect: CGRect) {
        guard !blocks.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let text = UIColor.ripul(.text).resolvedColor(with: traitCollection)
        // Inline code's backgrounds and lists' bullets first, in the view's own space (top down).
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        // As MarkdownUI's `Color.ripul(.text).opacity(0.08)`: the opacity multiplies the theme's own.
        context.setFillColor(text.cgColor.copy(alpha: text.cgColor.alpha * 0.08) ?? text.cgColor)
        for block in blocks {
            for line in block.layout.lines {
                for rect in line.codeRects { context.fill(rect.offsetBy(dx: 0, dy: block.top)) }
            }
        }
        context.setFillColor(text.cgColor)
        for block in blocks {
            for bullet in block.layout.bullets {
                let rect = bullet.rect.offsetBy(dx: 0, dy: block.top)
                if bullet.depth <= 1 {
                    context.fillEllipse(in: rect)
                } else {
                    // The system's own `circle` and `square.fill`, as MarkdownUI draws them.
                    Self.bulletImage(depth: bullet.depth, diameter: rect.width, colour: text)?.draw(in: rect)
                }
            }
        }
        context.restoreGState()
        context.setFillColor(text.cgColor)
        for block in blocks {
            for number in block.layout.numbers where block.top + number.origin.y >= rect.minY - 40 && block.top + number.origin.y <= rect.maxY + 40 {
                context.textPosition = CGPoint(x: number.origin.x, y: bounds.height - block.top - number.origin.y)
                CTLineDraw(number.line, context)
            }
        }
        var count = 0
        for block in blocks where block.top + block.layout.height >= rect.minY && block.top <= rect.maxY {
            for line in block.layout.lines where block.top + line.bottom >= rect.minY && block.top + line.top <= rect.maxY {
                context.textPosition = CGPoint(x: line.x, y: bounds.height - block.top - line.baseline)
                CTLineDraw(line.line, context)
                count += 1
            }
        }
        #if DEBUG
        if let started {
            let ms = (CACurrentMediaTime() - started) * 1000
            if ms >= 1 {
                PerfJournal.append(String(format: "[MDDRAW] %.1fms h=%.0f lines=%d", ms, bounds.height, count))
            }
        }
        #endif
    }
}
#endif
