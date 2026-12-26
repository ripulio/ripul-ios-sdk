import SwiftUI
import MarkdownUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Parse the whole document together: reference links and code inside a list or
/// quote depend on surrounding blocks. Cache the parsed tree, not fragments.
enum NativeChatMarkdownDocument {
    private final class Box: NSObject {
        let content: MarkdownContent
        init(_ content: MarkdownContent) { self.content = content }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 1024
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func parse(_ source: String, contextMentions: Bool = false) -> MarkdownContent {
        let key = "\(contextMentions)\u{0}\(source)" as NSString
        if let hit = cache.object(forKey: key) {
            MainThreadSampler.count("markdown.parse.hit")
            return hit.content
        }
        #if DEBUG
        // How long a row's text takes to parse when it is not cached, under `timed:` in
        // [PERFMIN]: a fling through a long chat measured single rows at 10-24 ms on an
        // iPhone 15 Pro Max (11 November 2026).
        let started = DebugProbes.off ? nil : CFAbsoluteTimeGetCurrent()
        defer {
            if let started { MainThreadSampler.record("markdown.parse", ms: (CFAbsoluteTimeGetCurrent() - started) * 1000) }
        }
        #endif
        let display = displaySource(source, contextMentions: contextMentions)
        let content = MarkdownContent(NativeMarkdownMath.prepare(display))
        // Account approximately for the source key and the parsed text/tree.
        cache.setObject(Box(content), forKey: key, cost: source.utf8.count * 4)
        return content
    }

    static func purgeCache() {
        cache.removeAllObjects()
    }

    static func displaySource(_ source: String, contextMentions: Bool) -> String {
        if contextMentions {
            return NativeChatParticipantMentions.prepare(NativeChatContextMentions.prepare(source))
        }
        return NativeChatFileReferences.prepare(source)
    }
}

/// A message cut into its top-level blocks, so a streamed message lays out
/// again only the block that grew (`-perfOn mdBlocks`, off by default).
///
/// The cut is made only at a blank line where it cannot change what the whole
/// message would show: outside a fence, display maths and an HTML block whose
/// end has not come; before a line at the left margin (an indented one may
/// continue a list item or indented code); and not between two items of one
/// list (a list with blank lines between its items is one loose list).
/// Anything uncertain stays in one block, which is always safe: a block is
/// parsed as a document of its own. Reference definitions apply to the whole
/// message, so each block that could use one is parsed with all of them.
/// Every block's text ends at its last non-blank line, so a block is the same
/// string before and after the text after it arrives: the parse cache returns
/// the same tree and its view, being equatable, is not drawn again.
enum NativeChatMarkdownBlocks {
    enum Kind: Equatable { case paragraph, heading, list, quote, code, table, rule }

    struct Block: Identifiable, Equatable {
        /// Its position in the message: a block keeps it as text is appended.
        let id: Int
        /// The block's own Markdown.
        let text: String
        /// What is parsed: the text, and the reference definitions it may use.
        let source: String
        /// Space above it: the larger of its own top margin and the bottom
        /// margin of the block before, as MarkdownUI spaces blocks. None above the first.
        let spacingAbove: CGFloat
    }

    /// The theme's margins (top, bottom) for each kind of top-level block.
    static func margins(_ kind: Kind) -> (top: CGFloat, bottom: CGFloat) {
        switch kind {
        case .paragraph: return (0, 8)
        case .heading: return (8, 4)
        case .list, .quote: return (4, 8)
        case .code, .table: return (8, 8)
        case .rule: return (12, 12)
        }
    }

    static func split(_ content: String) -> [Block] {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        var chunks: [[Substring]] = []
        var current: [Substring] = []
        var definitions: [Substring] = []
        var fence: (char: Character, count: Int)?
        var displayMathOpen = false
        var bracketMathDepth = 0
        var htmlEnd: String?
        var chunkHasListItem = false
        var blankSinceContent = false

        func close() {
            while let last = current.last, isBlank(last) { current.removeLast() }
            if !current.isEmpty { chunks.append(current) }
            current = []
            chunkHasListItem = false
        }

        for line in lines {
            let blank = isBlank(line)
            if !blank, blankSinceContent, !current.isEmpty, fence == nil, !displayMathOpen,
               bracketMathDepth <= 0, htmlEnd == nil, let first = line.first, first != " ", first != "\t",
               !(chunkHasListItem && isListItem(line)) {
                close()
            }
            current.append(line)
            if blank {
                if fence == nil { blankSinceContent = true }
                continue
            }
            blankSinceContent = false
            let body = blockBody(line)
            if let open = fence {
                let run = body.prefix { $0 == open.char }.count
                if run >= open.count, body.dropFirst(run).allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\r" }) {
                    fence = nil
                }
                continue
            }
            if let char = body.first, char == "`" || char == "~" {
                let run = body.prefix { $0 == char }.count
                if run >= 3 { fence = (char, run); continue }
            }
            if line.first != " ", line.first != "\t", isListItem(line) { chunkHasListItem = true }
            if isDefinition(line) { definitions.append(line) }
            if line.contains("$$"), occurrences(of: "$$", in: line) % 2 == 1 { displayMathOpen.toggle() }
            if line.contains("\\[") || line.contains("\\]") {
                bracketMathDepth += occurrences(of: "\\[", in: line) - occurrences(of: "\\]", in: line)
            }
            if let end = htmlEnd {
                if line.lowercased().contains(end) { htmlEnd = nil }
            } else if line.contains("<") {
                let lower = line.lowercased()
                for (open, end) in htmlBlocks {
                    if let start = lower.range(of: open), !lower[start.upperBound...].contains(end) {
                        htmlEnd = end
                        break
                    }
                }
            }
        }
        close()

        let definitionText = definitions.joined(separator: "\n")
        var blocks: [Block] = []
        var previousBottom: CGFloat?
        for chunk in chunks {
            // A block of definitions alone draws nothing; the others carry them.
            if chunk.allSatisfy({ isBlank($0) || isDefinition($0) }) { continue }
            let text = chunk.joined(separator: "\n")
            let source = definitionText.isEmpty || !text.contains("[") ? text : text + "\n\n" + definitionText
            let first = firstKind(chunk)
            let spacing = previousBottom.map { max($0, margins(first).top) } ?? 0
            blocks.append(Block(id: blocks.count, text: text, source: source, spacingAbove: spacing))
            previousBottom = margins(lastKind(chunk)).bottom
        }
        return blocks
    }

    private static let htmlBlocks: [(String, String)] = [
        ("<!--", "-->"), ("<pre", "</pre>"), ("<script", "</script>"),
        ("<style", "</style>"), ("<textarea", "</textarea>"),
    ]

    private static func isBlank(_ line: Substring) -> Bool {
        line.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
    }

    private static func occurrences(of needle: String, in line: Substring) -> Int {
        line.components(separatedBy: needle).count - 1
    }

    /// The line past its indent, quote markers and a list marker: where a fence would begin.
    private static func blockBody(_ line: Substring) -> Substring {
        var rest = line.drop { $0 == " " || $0 == "\t" || $0 == ">" }
        if let marker = listMarkerLength(rest) { rest = rest.dropFirst(marker).drop { $0 == " " } }
        return rest
    }

    /// The length of a list marker and the space after it, at the line's start.
    private static func listMarkerLength(_ line: Substring) -> Int? {
        guard let first = line.first else { return nil }
        if first == "-" || first == "*" || first == "+" {
            return line.dropFirst().first == " " ? 2 : nil
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }.count
        guard (1...9).contains(digits) else { return nil }
        let rest = line.dropFirst(digits)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return digits + 2
    }

    private static func isListItem(_ line: Substring) -> Bool {
        let body = line.drop { $0 == " " }
        return listMarkerLength(body) != nil && !isRule(line)
    }

    private static func isRule(_ line: Substring) -> Bool {
        let marks = line.filter { $0 != " " && $0 != "\t" }
        guard marks.count >= 3, let mark = marks.first, mark == "-" || mark == "*" || mark == "_" else { return false }
        return marks.allSatisfy { $0 == mark } && line.prefix { $0 == " " }.count <= 3
    }

    private static func isDefinition(_ line: Substring) -> Bool {
        let body = line.drop { $0 == " " }
        guard body.first == "[", body.contains("]:"), line.prefix(while: { $0 == " " }).count <= 3 else { return false }
        return body.range(of: #"^\[[^\]]+\]:\s*\S"#, options: .regularExpression) != nil
    }

    private static func isSetextUnderline(_ line: Substring) -> Bool {
        let marks = line.trimmingCharacters(in: .whitespaces)
        guard let mark = marks.first, mark == "=" || mark == "-" else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    private static func firstKind(_ chunk: [Substring]) -> Kind {
        guard let line = chunk.first(where: { !isBlank($0) }) else { return .paragraph }
        let body = line.drop { $0 == " " }
        if body.hasPrefix("#") {
            let hashes = body.prefix { $0 == "#" }.count
            if hashes <= 6, body.dropFirst(hashes).first.map({ $0 == " " }) ?? true { return .heading }
        }
        if body.hasPrefix("```") || body.hasPrefix("~~~") { return .code }
        if body.hasPrefix(">") { return .quote }
        if isRule(line) { return .rule }
        if isListItem(line) { return .list }
        if line.hasPrefix("    ") || line.hasPrefix("\t") { return .code }
        if body.hasPrefix("|") { return .table }
        if chunk.count > 1 {
            let next = chunk[1]
            if isSetextUnderline(next) { return .heading }
            if next.contains("|"), next.contains("-"),
               next.allSatisfy({ "|-: \t".contains($0) }) { return .table }
        }
        return .paragraph
    }

    /// Only a heading or a rule ends with a bottom margin other than a paragraph's.
    private static func lastKind(_ chunk: [Substring]) -> Kind {
        guard let index = chunk.lastIndex(where: { !isBlank($0) }) else { return .paragraph }
        let line = chunk[index]
        let previous = index > 0 ? chunk[index - 1] : nil
        let afterText = previous.map { !isBlank($0) } ?? false
        if isSetextUnderline(line), afterText, !isListItem(previous ?? "") {
            return .heading
        }
        if isRule(line) { return .rule }
        let body = line.drop { $0 == " " }
        if body.hasPrefix("#") {
            let hashes = body.prefix { $0 == "#" }.count
            if hashes <= 6, body.dropFirst(hashes).first.map({ $0 == " " }) ?? true { return .heading }
        }
        return .paragraph
    }
    private static func margin(_ kind: Kind) -> BlockMargin {
        let value = margins(kind)
        return BlockMargin(top: value.top, bottom: value.bottom)
    }

    static let blockMargins = MarkdownBlockMargins(
        heading: margin(.heading),
        paragraph: margin(.paragraph),
        blockquote: margin(.quote),
        codeBlock: margin(.code),
        list: margin(.list),
        listItem: BlockMargin(top: 2, bottom: 2),
        table: margin(.table),
        thematicBreak: margin(.rule)
    )

    static let documentBlockMargins = MarkdownBlockMargins(
        heading: BlockMargin(top: 14, bottom: 6),
        paragraph: BlockMargin(top: 0, bottom: 8),
        blockquote: BlockMargin(top: 6, bottom: 10),
        codeBlock: BlockMargin(top: 8, bottom: 10),
        list: BlockMargin(top: 4, bottom: 8),
        listItem: BlockMargin(top: 3, bottom: 3),
        table: BlockMargin(top: 8, bottom: 10),
        thematicBreak: BlockMargin(top: 14, bottom: 14)
    )
}

@available(iOS 16.0, macOS 14.0, *)
package struct NativeChatMarkdownBody: View, Equatable {
    let content: String
    let contextMentions: Bool
    private let document: MarkdownContent?
    private let blocks: [NativeChatMarkdownBlocks.Block]
    private let themeVersion: Int
    /// Whether the text can be selected; nil follows Native Chat Performance > Select
    /// text in messages (`NativeChatMarkdownBench` sets it, to time both).
    private let selectable: Bool?
    /// Paragraphs and headings drawn off SwiftUI's text (`textDrawnOffMain`), block by block.
    private let drawsText: Bool
    @ScaledMetric(relativeTo: .body) private var mathFontSize: CGFloat = 14.5

    /// - Parameter streamsByBlock: lay out a block at a time (`-perfOn mdBlocks`),
    ///   for text that grows while it streams.
    package init(
        content: String,
        contextMentions: Bool = false,
        streamsByBlock: Bool = false,
        selectable: Bool? = nil
    ) {
        self.content = content
        self.contextMentions = contextMentions
        self.selectable = selectable
        #if canImport(UIKit)
        self.drawsText = NativeChatPerformance.isEnabled(.textDrawnOffMain)
        #else
        self.drawsText = false
        #endif
        if drawsText || (streamsByBlock && PerfSwitch.isOn("mdBlocks")) {
            self.document = nil
            self.blocks = NativeChatMarkdownBlocks.split(content)
        } else {
            self.document = NativeChatMarkdownDocument.parse(content, contextMentions: contextMentions)
            self.blocks = []
        }
        self.themeVersion = RipulTheme.version
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content && lhs.contextMentions == rhs.contextMentions
            && lhs.themeVersion == rhs.themeVersion
            && lhs.selectable == rhs.selectable
            && lhs.drawsText == rhs.drawsText
            && (lhs.document == nil) == (rhs.document == nil)
    }

    package var body: some View {
        let content = rendered
            .markdownTheme(NativeChatMarkdownTheme.theme)
            .markdownBlockMargins(NativeChatMarkdownBlocks.blockMargins)
            // The web chat uses marked's breaks:true. Keep authored newlines.
            .markdownSoftBreakMode(.lineBreak)
            .markdownImageProvider(NativeChatMarkdownTheme.mathImageProvider(fontSize: mathFontSize))
            .markdownInlineImageFlow()
            .frame(maxWidth: .infinity, alignment: .leading)
        if selectable ?? true {
            content.textSelection(.enabled)
        } else {
            content
        }
    }

    @ViewBuilder private var rendered: some View {
        if let document {
            Markdown(document)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if drawsText {
                    ForEach(drawnRuns) { run in
                        runView(run)
                            .padding(.top, run.spacingAbove)
                    }
                } else {
                    ForEach(blocks) { block in
                        markdownBlock(block)
                            .padding(.top, block.spacingAbove)
                    }
                }
            }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
extension NativeChatMarkdownBody {
    /// Neighbouring blocks drawn alike (`textDrawnOffMain`): drawn ones as one view, the others as
    /// one MarkdownUI document again, spaced inside as MarkdownUI spaces a whole message. Its id is
    /// its first block's, which stays as text is appended.
    struct DrawnRun: Identifiable {
        let id: Int
        let drawn: Bool
        let blocks: [NativeChatMarkdownBlocks.Block]
        var spacingAbove: CGFloat { blocks.first?.spacingAbove ?? 0 }
    }

    fileprivate var drawnRuns: [DrawnRun] {
        var runs: [DrawnRun] = []
        for block in blocks {
            #if canImport(UIKit)
            let drawn = NativeChatDrawnText.paragraphs(block.source, contextMentions: contextMentions) != nil
            #else
            let drawn = false
            #endif
            if let last = runs.last, last.drawn == drawn {
                runs[runs.count - 1] = DrawnRun(id: last.id, drawn: drawn, blocks: last.blocks + [block])
            } else {
                runs.append(DrawnRun(id: block.id, drawn: drawn, blocks: [block]))
            }
        }
        return runs
    }

    @ViewBuilder fileprivate func runView(_ run: DrawnRun) -> some View {
        #if canImport(UIKit)
        let _ = MainThreadSampler.count(run.drawn ? "drawnText.run.drawn" : "drawnText.run.markdown")
        if run.drawn {
            NativeChatDrawnTextBlock(
                parts: run.blocks.map { NativeChatDrawnText.Part(source: $0.source, spacingAbove: $0.spacingAbove) },
                contextMentions: contextMentions, themeVersion: themeVersion)
        } else {
            markdownRun(run)
        }
        #else
        markdownRun(run)
        #endif
    }

    /// The run's blocks as one document: the split keeps every block's text whole, so joined they
    /// read as the message read there.
    private func markdownRun(_ run: DrawnRun) -> some View {
        // Each block's source carries the message's reference definitions after its text; the
        // run takes them once.
        let definitions = run.blocks.lazy.compactMap { block in
            block.source == block.text ? nil : String(block.source.dropFirst(block.text.count + 2))
        }.first
        let source = run.blocks.map(\.text).joined(separator: "\n\n") + (definitions.map { "\n\n" + $0 } ?? "")
        return NativeChatMarkdownBlockView(source: source, contextMentions: contextMentions, themeVersion: themeVersion)
            .equatable()
            .nativeChatRowStateScope("block:\(run.id)")
    }

    fileprivate func markdownBlock(_ block: NativeChatMarkdownBlocks.Block) -> some View {
        NativeChatMarkdownBlockView(source: block.source, contextMentions: contextMentions,
                                    themeVersion: themeVersion)
            .equatable()
            // Code blocks and tables key their state by position
            // in their own document, which starts again in each block.
            .nativeChatRowStateScope("block:\(block.id)")
    }
}

/// One top-level block, drawn again only when its own text changes.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatMarkdownBlockView: View, Equatable {
    let source: String
    let contextMentions: Bool
    let themeVersion: Int
    private let document: MarkdownContent

    init(source: String, contextMentions: Bool, themeVersion: Int) {
        self.source = source
        self.contextMentions = contextMentions
        self.themeVersion = themeVersion
        self.document = NativeChatMarkdownDocument.parse(source, contextMentions: contextMentions)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.contextMentions == rhs.contextMentions
            && lhs.themeVersion == rhs.themeVersion
    }

    var body: some View {
        Markdown(document)
    }
}

/// The web chat's compact reading rhythm, expressed using native controls and
/// semantic theme colours. MarkdownUI scales its base font with Dynamic Type.
@available(iOS 16.0, macOS 14.0, *)
enum NativeChatMarkdownTheme {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cachedThemes: (version: Int, themes: [Bool: Theme])?
    nonisolated(unsafe) private static var cachedDocumentTheme: (version: Int, theme: Theme)?
    nonisolated(unsafe) private static var cachedMathProviders: [CGFloat: (version: Int, provider: NativeMarkdownMathImageProvider)] = [:]

    static var theme: Theme {
        theme(fastCellStyle: true)
    }

    static var documentTheme: Theme {
        let version = RipulTheme.version
        lock.lock()
        if let hit = cachedDocumentTheme, hit.version == version {
            lock.unlock()
            return hit.theme
        }
        lock.unlock()
        let built = buildDocumentTheme()
        lock.lock()
        cachedDocumentTheme = (version, built)
        lock.unlock()
        return built
    }

    static func theme(fastCellStyle: Bool) -> Theme {
        let version = RipulTheme.version
        lock.lock()
        if let hit = cachedThemes, hit.version == version, let cached = hit.themes[fastCellStyle] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let built = buildTheme(fastCellStyle: fastCellStyle)
        lock.lock()
        if cachedThemes?.version == version {
            cachedThemes?.themes[fastCellStyle] = built
        } else {
            cachedThemes = (version, [fastCellStyle: built])
        }
        lock.unlock()
        return built
    }

    static func mathImageProvider(fontSize: CGFloat) -> NativeMarkdownMathImageProvider {
        let version = RipulTheme.version
        lock.lock()
        if let hit = cachedMathProviders[fontSize], hit.version == version {
            lock.unlock()
            return hit.provider
        }
        lock.unlock()
        let built = NativeMarkdownMathImageProvider(fontSize: fontSize, color: .ripul(.text))
        lock.lock()
        if cachedMathProviders.count >= 16 { cachedMathProviders.removeAll() }
        cachedMathProviders[fontSize] = (version, built)
        lock.unlock()
        return built
    }

    private static func buildTheme(fastCellStyle: Bool) -> Theme {
        Theme.basic
            .text {
                FontSize(14.5)
                ForegroundColor(.ripul(.text))
            }
            .strong { FontWeight(.semibold) }
            .link {
                ForegroundColor(.ripul(.info))
                UnderlineStyle(.single)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.88))
                BackgroundColor(Color.ripul(.text).opacity(0.08))
            }
            .headings(fontWeight: .semibold, fontSize: .em(1.1), lineSpacing: .em(0.15))
            .paragraph(lineSpacing: .em(0.2))
            .blockquote { blockquoteBase($0) }
            .codeBlock { codeBlockBase($0) }
            .table { makeTable($0, fastCellStyle: fastCellStyle) }
            .tableCell { NativeChatMarkdownTableCell(configuration: $0) }
            .thematicBreak { thematicBreakBase() }
    }

    /// Editorial document theme for CMS artefacts and SwiftUI `List`-hosted sheets.
    /// Supplies explicit bullet and task list markers so `MarkdownUI` bypasses
    /// `BulletedListLayout`'s hidden `minHeight: 100` `Label` probe, which `SwiftUI.List`
    /// collapses on iOS (~+78 pt vertical gaps and misaligned dots).
    private static func buildDocumentTheme() -> Theme {
        var theme = Theme.basic
            .text {
                FontSize(15)
                ForegroundColor(.ripul(.text))
            }
            .strong { FontWeight(.semibold) }
            .link {
                ForegroundColor(.ripul(.accent))
                UnderlineStyle(.single)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.88))
                BackgroundColor(Color.ripul(.text).opacity(0.08))
            }
            .paragraph(lineSpacing: .em(0.24))
            .bulletedListMarker { configuration in
                let symbol: String = {
                    switch configuration.listLevel {
                    case 1: return "•"
                    case 2: return "◦"
                    default: return "▪︎"
                    }
                }()
                Text(symbol)
                    .font(.ripul(size: configuration.listLevel == 1 ? 15 : 13.5, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(minWidth: 16, alignment: .trailing)
            }
            .taskListMarker { configuration in
                Image(systemName: configuration.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.ripulIcon(size: 14, weight: .medium))
                    .foregroundStyle(configuration.isCompleted ? .ripul(.success) : .ripul(.textSecondary))
                    .frame(minWidth: 18, alignment: .trailing)
            }
            .blockquote { blockquoteBase($0) }
            .codeBlock { codeBlockBase($0) }
            .table { makeTable($0, fastCellStyle: true) }
            .tableCell { NativeChatMarkdownTableCell(configuration: $0) }
            .thematicBreak { thematicBreakBase() }
        theme.heading1 = .heading(fontWeight: .bold, fontSize: .em(1.36), lineSpacing: .em(0.14))
        theme.heading2 = .heading(fontWeight: .bold, fontSize: .em(1.2), lineSpacing: .em(0.16))
        theme.heading3 = .heading(fontWeight: .semibold, fontSize: .em(1.06), lineSpacing: .em(0.16))
        theme.heading4 = .heading(fontWeight: .semibold, fontSize: .em(1.0), lineSpacing: .em(0.16))
        theme.heading5 = .heading(fontWeight: .semibold, fontSize: .em(0.96), lineSpacing: .em(0.16))
        theme.heading6 = .heading(fontWeight: .semibold, fontSize: .em(0.92), lineSpacing: .em(0.16))
        return theme
    }

    static func makeTable(_ configuration: BlockConfiguration, fastCellStyle: Bool) -> some View {
        NativeChatMarkdownTable(configuration: configuration, fastCellStyle: fastCellStyle)
    }

    private static func blockquoteBase(_ configuration: BlockConfiguration) -> some View {
        configuration.label
            .markdownTextStyle { ForegroundColor(.ripul(.textSecondary)) }
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.ripul(.separator))
                    .frame(width: 3)
            }
    }

    private static func codeBlockBase(_ configuration: CodeBlockConfiguration) -> some View {
        NativeMarkdownFencedBlock(source: configuration.content, language: configuration.language)
            .nativeChatRowStateScope("code:" + configuration.blockPath.map(String.init).joined(separator: "."))
    }

    private static func thematicBreakBase() -> some View {
        Rectangle()
            .fill(Color.ripul(.separator))
            .frame(height: 1)
    }
}

private final class NativeTableViewportState {
    var availableWidth: CGFloat = 0
    var placedWidth: CGFloat = 0
    var contentWidth: CGFloat = 0
    var measuredAtAvailableWidth: CGFloat?
    /// Width at which the last unconstrained-height (`proposal.height == nil`) sizing query measured the table.
    /// `Layout` parents that pass a concrete `height` during `subview.place` can trigger a late `ScrollView`
    /// measurement at `placedWidth` without updating the parent's already-chosen row height.
    var sizedAtAvailableWidth: CGFloat?
    var scheduledResizeWidth: CGFloat?
    var lastUnsettledMeasuredWidth: CGFloat?
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatMarkdownTable: View {
    let configuration: BlockConfiguration
    let fastCellStyle: Bool
    @Environment(\.markdownBlockPath) private var blockPath
    @NativeRowState("table.width") private var widthMode = NativeChatTableWidth.balanced
    @State private var viewport = NativeTableViewportState()
    @State private var resizeRevision = 0
    @ScaledMetric(relativeTo: .body) private var columnScale = 1.0

    private static let directCellStyle = MarkdownTableCellStyle(
        headerFontWeight: .semibold,
        lineSpacing: .em(0.2),
        padding: EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
    )

    private var tableKey: String { blockPath.map(String.init).joined(separator: ".") }

    var body: some View {
        let mode = _widthMode.value(subscope: tableKey)
        let _ = resizeRevision
        NativeTableViewportLayout(
            viewport: viewport,
            onViewportResize: { DispatchQueue.main.async { resizeRevision &+= 1 } }
        ) {
            ScrollView(.horizontal) {
                configuration.label
                    .markdownTableLayout(.adaptive(
                        availableWidth: {
                            let width = viewport.placedWidth > 0 ? viewport.placedWidth : viewport.availableWidth
                            viewport.measuredAtAvailableWidth = width
                            if let scheduled = viewport.scheduledResizeWidth, abs(scheduled - width) <= 0.5 {
                                viewport.scheduledResizeWidth = nil
                            }
                            return width * mode.viewportMultiplier
                        },
                        minimumColumnWidth: mode.minimumColumnWidth * columnScale,
                        maximumColumnWidth: mode.maximumColumnWidth * columnScale,
                        overflow: .minimum,
                        onMeasureWidth: { viewport.contentWidth = $0 }
                    ))
                    .markdownTableCellStyle(fastCellStyle ? Self.directCellStyle : nil)
                    .markdownTableBorderStyle(.init(color: .ripul(.separator)))
                    .markdownTableBackgroundStyle(.alternatingRows(
                        Color.clear, Color.ripul(.text).opacity(0.035),
                        header: Color.ripul(.text).opacity(0.06)
                    ))
            }
            NativeTableWidthControl(
                tableKey: tableKey,
                mode: mode,
                onSelect: { selected in
                    _widthMode.setValue(selected, subscope: tableKey)
                }
            )
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeTableViewportLayout: Layout {
    let viewport: NativeTableViewportState
    let onViewportResize: () -> Void

    func explicitAlignment(
        of guide: HorizontalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGFloat? {
        nil
    }

    func explicitAlignment(
        of guide: VerticalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGFloat? {
        nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let scroll = subviews.first else { return .zero }
        if viewport.placedWidth <= 0, let width = proposal.width, width.isFinite, width > 0 {
            viewport.availableWidth = width
        }
        let size = scroll.sizeThatFits(proposal)
        if proposal.height == nil {
            viewport.sizedAtAvailableWidth = viewport.measuredAtAvailableWidth
        }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard let scroll = subviews.first else { return }
        let sizedWidth = viewport.sizedAtAvailableWidth ?? viewport.measuredAtAvailableWidth
        if bounds.width.isFinite, bounds.width > 0 {
            viewport.placedWidth = bounds.width
            viewport.availableWidth = bounds.width
        }
        scroll.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
        if bounds.width.isFinite, bounds.width > 0, let measuredWidth = sizedWidth {
            if abs(measuredWidth - bounds.width) <= 0.5 {
                viewport.lastUnsettledMeasuredWidth = nil
            } else if viewport.lastUnsettledMeasuredWidth.map({ abs($0 - bounds.width) > 0.5 }) ?? true,
                      viewport.scheduledResizeWidth.map({ abs($0 - bounds.width) > 0.5 }) ?? true {
                viewport.lastUnsettledMeasuredWidth = measuredWidth
                viewport.scheduledResizeWidth = bounds.width
                onViewportResize()
            }
        }
        if subviews.count > 1 {
            let contentWidth = viewport.contentWidth > 0 ? viewport.contentWidth : bounds.width
            let trailingX = bounds.maxX - max(0, bounds.width - contentWidth)
            subviews[1].place(
                at: CGPoint(x: trailingX, y: bounds.minY - 8),
                anchor: .topTrailing,
                proposal: ProposedViewSize(width: 44, height: 44)
            )
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeTableWidthControl: View {
    let tableKey: String
    let mode: NativeChatTableWidth
    let onSelect: (NativeChatTableWidth) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Image(systemName: "arrow.left.and.right")
                .font(.ripulIcon(size: 11, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                .frame(width: 28, height: 18)
                .background(Color.ripul(.surface), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            NativeTableWidthMenuTrigger(
                tableKey: tableKey,
                mode: mode,
                onSelect: onSelect
            )
        }
        .frame(width: 44, height: 44, alignment: .top)
    }
}

#if canImport(UIKit)
@available(iOS 16.0, *)
private struct NativeTableWidthMenuTrigger: UIViewRepresentable {
    let tableKey: String
    let mode: NativeChatTableWidth
    let onSelect: (NativeChatTableWidth) -> Void

    final class Coordinator {
        var mode: NativeChatTableWidth
        var onSelect: (NativeChatTableWidth) -> Void

        init(mode: NativeChatTableWidth, onSelect: @escaping (NativeChatTableWidth) -> Void) {
            self.mode = mode
            self.onSelect = onSelect
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(mode: mode, onSelect: onSelect)
    }

    func makeUIView(context: Context) -> UIButton {
        let coordinator = context.coordinator
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(title: "Table width", children: [
            UIDeferredMenuElement.uncached { [weak coordinator] completion in
                guard let coordinator else {
                    completion([])
                    return
                }
                let current = coordinator.mode
                let actions = NativeChatTableWidth.allCases.map { option in
                    UIAction(
                        title: option.title,
                        state: option == current ? .on : .off
                    ) { _ in
                        coordinator.onSelect(option)
                    }
                }
                completion(actions)
            }
        ])
        applyAccessibility(to: button)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.mode = mode
        context.coordinator.onSelect = onSelect
        applyAccessibility(to: button)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }

    private func applyAccessibility(to button: UIButton) {
        button.accessibilityLabel = "Table width"
        button.accessibilityValue = mode.title
        button.accessibilityIdentifier = "NativeChat.table.width.\(tableKey)"
    }
}
#elseif canImport(AppKit)
@available(macOS 14.0, *)
private struct NativeTableWidthMenuTrigger: NSViewRepresentable {
    let tableKey: String
    let mode: NativeChatTableWidth
    let onSelect: (NativeChatTableWidth) -> Void

    func makeNSView(context: Context) -> LazyTableWidthNSButton {
        let button = LazyTableWidthNSButton(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
        button.configure(tableKey: tableKey, mode: mode, onSelect: onSelect)
        return button
    }

    func updateNSView(_ button: LazyTableWidthNSButton, context: Context) {
        button.configure(tableKey: tableKey, mode: mode, onSelect: onSelect)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LazyTableWidthNSButton, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }
}

@available(macOS 14.0, *)
private final class LazyTableWidthNSButton: NSButton {
    private var currentMode: NativeChatTableWidth = .balanced
    private var onSelect: ((NativeChatTableWidth) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        isTransparent = true
        title = ""
        imagePosition = .noImage
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        tableKey: String,
        mode: NativeChatTableWidth,
        onSelect: @escaping (NativeChatTableWidth) -> Void
    ) {
        self.currentMode = mode
        self.onSelect = onSelect
        setAccessibilityLabel("Table width")
        setAccessibilityValue(mode.title)
        setAccessibilityIdentifier("NativeChat.table.width.\(tableKey)")
        toolTip = "Table width: \(mode.title)"
        if let menu {
            syncStates(in: menu)
        }
    }

    override func mouseDown(with event: NSEvent) {
        openMenu()
    }

    override func performClick(_ sender: Any?) {
        openMenu()
    }

    private func openMenu() {
        let built = buildMenu()
        self.menu = built
        built.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "Table width")
        for option in NativeChatTableWidth.allCases {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(selectOption(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == currentMode ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func syncStates(in menu: NSMenu) {
        for item in menu.items {
            if let raw = item.representedObject as? String,
               let option = NativeChatTableWidth(rawValue: raw) {
                item.state = option == currentMode ? .on : .off
            }
        }
    }

    @objc private func selectOption(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = NativeChatTableWidth(rawValue: raw) else { return }
        currentMode = option
        if let menu { syncStates(in: menu) }
        onSelect?(option)
    }
}
#endif

/// Width budgets for a table; never change the enclosing message's width.
enum NativeChatTableWidth: String, CaseIterable {
    case fit, balanced, wide

    var title: String {
        switch self {
        case .fit: return "Fit"
        case .balanced: return "Balanced"
        case .wide: return "Wide"
        }
    }

    var viewportMultiplier: CGFloat {
        switch self {
        case .fit: return 1
        case .balanced: return 1.5
        case .wide: return 2.5
        }
    }

    var minimumColumnWidth: CGFloat {
        switch self {
        case .fit: return 44
        case .balanced: return 80
        case .wide: return 96
        }
    }

    var maximumColumnWidth: CGFloat {
        switch self {
        case .fit: return 320
        case .balanced: return 400
        case .wide: return 640
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatMarkdownTableCell: View {
    let configuration: TableCellConfiguration

    var body: some View {
        configuration.label
            .markdownTextStyle {
                if configuration.row == 0 { FontWeight(.semibold) }
            }
            .multilineTextAlignment(configuration.alignment)
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.2))
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private var alignment: Alignment {
        switch configuration.alignment {
        case .leading: return .topLeading
        case .center: return .top
        case .trailing: return .topTrailing
        }
    }
}
