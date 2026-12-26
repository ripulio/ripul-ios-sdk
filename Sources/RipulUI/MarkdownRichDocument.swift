import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Semantic inline formatting traits stored on WYSIWYG editor runs and converted to/from Markdown.
public struct MarkdownInlineTraits: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let bold = MarkdownInlineTraits(rawValue: 1 << 0)
    public static let italic = MarkdownInlineTraits(rawValue: 1 << 1)
    public static let strikethrough = MarkdownInlineTraits(rawValue: 1 << 2)
    public static let code = MarkdownInlineTraits(rawValue: 1 << 3)
}

/// One styled run inside a rich Markdown block.
public struct MarkdownRichRun: Equatable, Sendable {
    public var text: String
    public var traits: MarkdownInlineTraits
    public var link: String?

    public init(text: String, traits: MarkdownInlineTraits = [], link: String? = nil) {
        self.text = text
        self.traits = traits
        self.link = link
    }
}

/// Paragraph-level semantic block kind for WYSIWYG Markdown editing.
public enum MarkdownBlockKind: Equatable, Hashable, Sendable {
    case paragraph
    case heading(level: Int)
    case bulletItem(depth: Int)
    case orderedItem(number: Int, depth: Int)
    case taskItem(checked: Bool, depth: Int)
    case blockquote
    case codeBlock(language: String?)
    case thematicBreak
    case rawBlock

    public var isListItem: Bool {
        switch self {
        case .bulletItem, .orderedItem, .taskItem: return true
        default: return false
        }
    }

    public var isCodeLike: Bool {
        switch self {
        case .codeBlock, .rawBlock: return true
        default: return false
        }
    }

    public var listDepth: Int {
        switch self {
        case .bulletItem(let depth), .orderedItem(_, let depth), .taskItem(_, let depth):
            return max(0, depth)
        default:
            return 0
        }
    }

    public var headingLevel: Int? {
        if case .heading(let level) = self { return level }
        return nil
    }
}

/// A single line/paragraph block in the intermediate WYSIWYG Markdown representation.
/// Consecutive `.codeBlock` or `.rawBlock` blocks represent lines of the same fenced/raw block,
/// matching `UITextView` paragraph lines one-to-one so editing, selection, and undo stay native.
public struct MarkdownRichBlock: Equatable, Sendable {
    public var kind: MarkdownBlockKind
    public var runs: [MarkdownRichRun]

    public init(kind: MarkdownBlockKind, runs: [MarkdownRichRun]) {
        self.kind = kind
        self.runs = runs
    }

    public var plainText: String {
        runs.map(\.text).joined()
    }
}

/// Quick-insert templates for structured bug reports and feature specs.
public enum BugDescriptionTemplate: String, CaseIterable, Identifiable, Sendable {
    case bugReport
    case expectedVsActual
    case featureSpec
    case checklist

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .bugReport: return "Bug Report"
        case .expectedVsActual: return "Expected vs Actual"
        case .featureSpec: return "Feature Spec"
        case .checklist: return "Checklist"
        }
    }

    public var icon: String {
        switch self {
        case .bugReport: return "ladybug"
        case .expectedVsActual: return "arrow.left.arrow.right"
        case .featureSpec: return "sparkles"
        case .checklist: return "checklist"
        }
    }

    public var markdown: String {
        switch self {
        case .bugReport:
            return """
            ## Steps to Reproduce
            1. 

            ## Expected


            ## Actual

            """
        case .expectedVsActual:
            return """
            **Expected:** 

            **Actual:** 
            """
        case .featureSpec:
            return """
            ## Problem


            ## Proposed Solution


            ## Acceptance Criteria
            - [ ] 
            """
        case .checklist:
            return """
            - [ ] 
            - [ ] 
            """
        }
    }
}

/// Bidirectional GitHub-Flavored Markdown parser & serializer backed by `cmark-gfm`.
/// Preserves headings, bold/italic/strikethrough/code/links, bullet/ordered/task lists,
/// blockquotes, fenced code blocks, horizontal rules, and keeps exotic blocks (tables, HTML)
/// verbatim as `.rawBlock` lines so editing never corrupts existing agent-written Markdown.
public enum MarkdownRichDocument {
    private static let extensionsRegistered: Void = {
        cmark_gfm_core_extensions_ensure_registered()
    }()

    /// Parse GFM Markdown into WYSIWYG blocks.
    public static func parse(_ source: String) -> [MarkdownRichBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }

        _ = extensionsRegistered
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else {
            return [MarkdownRichBlock(kind: .paragraph, runs: [MarkdownRichRun(text: normalized)])]
        }
        defer { cmark_parser_free(parser) }

        for name in ["autolink", "strikethrough", "table", "tasklist"] {
            if let syntax = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, syntax)
            }
        }
        cmark_parser_feed(parser, normalized, normalized.utf8.count)
        guard let document = cmark_parser_finish(parser) else {
            return [MarkdownRichBlock(kind: .paragraph, runs: [MarkdownRichRun(text: normalized)])]
        }
        defer { cmark_node_free(document) }

        let sourceLines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownRichBlock] = []
        parseChildren(of: document, sourceLines: sourceLines, into: &blocks)
        return blocks
    }

    /// Serialize WYSIWYG blocks back into clean canonical GitHub-Flavored Markdown.
    public static func serialize(_ blocks: [MarkdownRichBlock]) -> String {
        guard !blocks.isEmpty else { return "" }

        var output = ""
        var index = 0
        var orderedCounters: [Int: Int] = [:]

        func appendSegment(_ segment: String, tightWithPrevious: Bool) {
            if !output.isEmpty {
                output += tightWithPrevious ? "\n" : "\n\n"
            }
            output += segment
        }

        var prevGroup: BlockGroup? = nil

        while index < blocks.count {
            let block = blocks[index]

            switch block.kind {
            case .codeBlock(let language):
                orderedCounters.removeAll()
                var lines: [String] = [block.plainText]
                var cursor = index + 1
                while cursor < blocks.count, case .codeBlock = blocks[cursor].kind {
                    lines.append(blocks[cursor].plainText)
                    cursor += 1
                }
                let body = lines.joined(separator: "\n")
                let maxTicks = longestBacktickRun(in: body)
                let fence = String(repeating: "`", count: max(3, maxTicks + 1))
                let info = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let fenced = "\(fence)\(info)\n\(body)\n\(fence)"
                appendSegment(fenced, tightWithPrevious: false)
                prevGroup = .other
                index = cursor

            case .rawBlock:
                orderedCounters.removeAll()
                var lines: [String] = [block.plainText]
                var cursor = index + 1
                while cursor < blocks.count, case .rawBlock = blocks[cursor].kind {
                    lines.append(blocks[cursor].plainText)
                    cursor += 1
                }
                appendSegment(lines.joined(separator: "\n"), tightWithPrevious: false)
                prevGroup = .other
                index = cursor

            case .blockquote:
                orderedCounters.removeAll()
                let content = serializeRuns(block.runs)
                let quotedLines = content.components(separatedBy: "\n").map { line in
                    line.isEmpty ? ">" : "> \(line)"
                }.joined(separator: "\n")
                appendSegment(quotedLines, tightWithPrevious: prevGroup == .blockquote)
                prevGroup = .blockquote
                index += 1

            case .heading(let rawLevel):
                orderedCounters.removeAll()
                let level = min(max(rawLevel, 1), 6)
                let content = serializeRuns(block.runs).trimmingCharacters(in: .newlines)
                if content.isEmpty {
                    index += 1
                    continue
                }
                appendSegment("\(String(repeating: "#", count: level)) \(content)", tightWithPrevious: false)
                prevGroup = .other
                index += 1

            case .bulletItem(let depth):
                orderedCounters = orderedCounters.filter { $0.key < depth }
                let indent = String(repeating: "  ", count: max(0, depth))
                let content = serializeRuns(block.runs)
                appendSegment("\(indent)- \(content)", tightWithPrevious: prevGroup == .list)
                prevGroup = .list
                index += 1

            case .orderedItem(let number, let depth):
                orderedCounters = orderedCounters.filter { $0.key <= depth }
                let nextNumber: Int
                if prevGroup == .list, let existing = orderedCounters[depth] {
                    nextNumber = existing + 1
                } else {
                    nextNumber = max(1, number)
                }
                orderedCounters[depth] = nextNumber
                let indent = String(repeating: "  ", count: max(0, depth))
                let content = serializeRuns(block.runs)
                appendSegment("\(indent)\(nextNumber). \(content)", tightWithPrevious: prevGroup == .list)
                prevGroup = .list
                index += 1

            case .taskItem(let checked, let depth):
                orderedCounters = orderedCounters.filter { $0.key < depth }
                let indent = String(repeating: "  ", count: max(0, depth))
                let mark = checked ? "x" : " "
                let content = serializeRuns(block.runs)
                appendSegment("\(indent)- [\(mark)] \(content)", tightWithPrevious: prevGroup == .list)
                prevGroup = .list
                index += 1

            case .thematicBreak:
                orderedCounters.removeAll()
                appendSegment("---", tightWithPrevious: false)
                prevGroup = .other
                index += 1

            case .paragraph:
                orderedCounters.removeAll()
                let content = serializeRuns(block.runs)
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // Drop trailing or redundant blank paragraphs cleanly.
                    index += 1
                    continue
                }
                appendSegment(content, tightWithPrevious: false)
                prevGroup = .paragraph
                index += 1
            }
        }

        return output
    }

    /// Serialize an array of styled inline runs into clean GFM inline syntax.
    public static func serializeRuns(_ rawRuns: [MarkdownRichRun]) -> String {
        // 1. Coalesce adjacent runs that share identical traits and link.
        var merged: [MarkdownRichRun] = []
        for run in rawRuns {
            guard !run.text.isEmpty else { continue }
            if let last = merged.last, last.traits == run.traits, last.link == run.link {
                merged[merged.count - 1].text += run.text
            } else {
                merged.append(run)
            }
        }

        // 2. Render each run, pushing leading/trailing whitespace outside emphasis delimiters.
        var result = ""
        for run in merged {
            let text = run.text.replacingOccurrences(of: "\u{2028}", with: "  \n")
            result += formatRun(text: text, traits: run.traits, link: run.link)
        }
        return result
    }

    // MARK: - Private parsing helpers

    private enum BlockGroup {
        case paragraph
        case list
        case blockquote
        case other
    }

    private static func parseChildren(
        of parent: UnsafeMutablePointer<cmark_node>,
        sourceLines: [String],
        into blocks: inout [MarkdownRichBlock]
    ) {
        var child = cmark_node_first_child(parent)
        while let node = child {
            parseBlock(node, sourceLines: sourceLines, into: &blocks)
            child = cmark_node_next(node)
        }
    }

    private static func parseBlock(
        _ node: UnsafeMutablePointer<cmark_node>,
        sourceLines: [String],
        into blocks: inout [MarkdownRichBlock]
    ) {
        let type = cmark_node_get_type(node)
        let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""

        switch type {
        case CMARK_NODE_PARAGRAPH:
            let runs = collectInlines(of: node)
            blocks.append(MarkdownRichBlock(kind: .paragraph, runs: runs))

        case CMARK_NODE_HEADING:
            let level = min(max(Int(cmark_node_get_heading_level(node)), 1), 3)
            let runs = collectInlines(of: node)
            blocks.append(MarkdownRichBlock(kind: .heading(level: level), runs: runs))

        case CMARK_NODE_LIST:
            parseList(node, depth: 0, sourceLines: sourceLines, into: &blocks)

        case CMARK_NODE_BLOCK_QUOTE:
            var inner: [MarkdownRichBlock] = []
            parseChildren(of: node, sourceLines: sourceLines, into: &inner)
            if inner.isEmpty {
                blocks.append(MarkdownRichBlock(kind: .blockquote, runs: []))
            } else {
                for item in inner {
                    blocks.append(MarkdownRichBlock(kind: .blockquote, runs: item.runs))
                }
            }

        case CMARK_NODE_CODE_BLOCK:
            let info = cmark_node_get_fence_info(node).map { String(cString: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let language = (info?.isEmpty == false) ? info : nil
            var literal = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
            if literal.hasSuffix("\n") {
                literal.removeLast()
            }
            let lines = literal.components(separatedBy: "\n")
            for line in lines {
                blocks.append(MarkdownRichBlock(kind: .codeBlock(language: language), runs: [MarkdownRichRun(text: line)]))
            }

        case CMARK_NODE_THEMATIC_BREAK:
            blocks.append(MarkdownRichBlock(kind: .thematicBreak, runs: []))

        default:
            // Preserve tables, HTML blocks, footnotes, or unknown extensions verbatim from source lines.
            if typeName == "table" || type == CMARK_NODE_HTML_BLOCK || type == CMARK_NODE_CUSTOM_BLOCK {
                let raw = sliceSourceLines(for: node, sourceLines: sourceLines)
                let fallback = raw.isEmpty ? (cmark_node_get_literal(node).map { String(cString: $0) } ?? "") : raw
                let trimmed = fallback.trimmingCharacters(in: .newlines)
                if !trimmed.isEmpty {
                    for line in trimmed.components(separatedBy: "\n") {
                        blocks.append(MarkdownRichBlock(kind: .rawBlock, runs: [MarkdownRichRun(text: line)]))
                    }
                }
            } else {
                let raw = sliceSourceLines(for: node, sourceLines: sourceLines)
                if !raw.isEmpty {
                    for line in raw.components(separatedBy: "\n") {
                        blocks.append(MarkdownRichBlock(kind: .rawBlock, runs: [MarkdownRichRun(text: line)]))
                    }
                }
            }
        }
    }

    private static func parseList(
        _ list: UnsafeMutablePointer<cmark_node>,
        depth: Int,
        sourceLines: [String],
        into blocks: inout [MarkdownRichBlock]
    ) {
        let isOrdered = cmark_node_get_list_type(list) == CMARK_ORDERED_LIST
        var number = max(1, Int(cmark_node_get_list_start(list)))

        var child = cmark_node_first_child(list)
        while let item = child {
            let itemTypeName = cmark_node_get_type_string(item).map { String(cString: $0) } ?? ""
            let isTask = itemTypeName == "tasklist"
            let checked = isTask ? cmark_gfm_extensions_get_tasklist_item_checked(item) : false

            let itemKind: MarkdownBlockKind
            if isTask {
                itemKind = .taskItem(checked: checked, depth: depth)
            } else if isOrdered {
                itemKind = .orderedItem(number: number, depth: depth)
            } else {
                itemKind = .bulletItem(depth: depth)
            }

            var firstParagraphConsumed = false
            var itemChild = cmark_node_first_child(item)
            while let sub = itemChild {
                let subType = cmark_node_get_type(sub)
                if subType == CMARK_NODE_PARAGRAPH && !firstParagraphConsumed {
                    firstParagraphConsumed = true
                    blocks.append(MarkdownRichBlock(kind: itemKind, runs: collectInlines(of: sub)))
                } else if subType == CMARK_NODE_LIST {
                    if !firstParagraphConsumed {
                        firstParagraphConsumed = true
                        blocks.append(MarkdownRichBlock(kind: itemKind, runs: []))
                    }
                    parseList(sub, depth: min(depth + 1, 3), sourceLines: sourceLines, into: &blocks)
                } else {
                    if !firstParagraphConsumed {
                        firstParagraphConsumed = true
                        blocks.append(MarkdownRichBlock(kind: itemKind, runs: []))
                    }
                    parseBlock(sub, sourceLines: sourceLines, into: &blocks)
                }
                itemChild = cmark_node_next(sub)
            }

            if !firstParagraphConsumed {
                blocks.append(MarkdownRichBlock(kind: itemKind, runs: []))
            }

            number += 1
            child = cmark_node_next(item)
        }
    }

    private static func collectInlines(of parent: UnsafeMutablePointer<cmark_node>) -> [MarkdownRichRun] {
        var runs: [MarkdownRichRun] = []
        walkInlines(of: parent, traits: [], link: nil, into: &runs)
        return runs
    }

    private static func walkInlines(
        of parent: UnsafeMutablePointer<cmark_node>,
        traits: MarkdownInlineTraits,
        link: String?,
        into runs: inout [MarkdownRichRun]
    ) {
        var child = cmark_node_first_child(parent)
        while let node = child {
            let type = cmark_node_get_type(node)
            let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""

            if typeName == "strikethrough" {
                walkInlines(of: node, traits: traits.union(.strikethrough), link: link, into: &runs)
            } else {
                switch type {
                case CMARK_NODE_TEXT:
                    if let literal = cmark_node_get_literal(node) {
                        appendRun(String(cString: literal), traits: traits, link: link, into: &runs)
                    }
                case CMARK_NODE_SOFTBREAK:
                    appendRun("\u{2028}", traits: traits, link: link, into: &runs)
                case CMARK_NODE_LINEBREAK:
                    appendRun("\u{2028}", traits: traits, link: link, into: &runs)
                case CMARK_NODE_STRONG:
                    walkInlines(of: node, traits: traits.union(.bold), link: link, into: &runs)
                case CMARK_NODE_EMPH:
                    walkInlines(of: node, traits: traits.union(.italic), link: link, into: &runs)
                case CMARK_NODE_CODE:
                    if let literal = cmark_node_get_literal(node) {
                        appendRun(String(cString: literal), traits: traits.union(.code), link: link, into: &runs)
                    }
                case CMARK_NODE_LINK:
                    let url = cmark_node_get_url(node).map { String(cString: $0) }
                    walkInlines(of: node, traits: traits, link: (url?.isEmpty == false ? url : link), into: &runs)
                case CMARK_NODE_IMAGE:
                    let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                    var altRuns: [MarkdownRichRun] = []
                    walkInlines(of: node, traits: [], link: nil, into: &altRuns)
                    let alt = altRuns.map(\.text).joined()
                    appendRun("![\(alt)](\(url))", traits: [], link: nil, into: &runs)
                case CMARK_NODE_HTML_INLINE:
                    if let literal = cmark_node_get_literal(node) {
                        appendRun(String(cString: literal), traits: traits, link: link, into: &runs)
                    }
                default:
                    walkInlines(of: node, traits: traits, link: link, into: &runs)
                }
            }
            child = cmark_node_next(node)
        }
    }

    private static func appendRun(
        _ text: String,
        traits: MarkdownInlineTraits,
        link: String?,
        into runs: inout [MarkdownRichRun]
    ) {
        guard !text.isEmpty else { return }
        if let last = runs.last, last.traits == traits, last.link == link {
            runs[runs.count - 1].text += text
        } else {
            runs.append(MarkdownRichRun(text: text, traits: traits, link: link))
        }
    }

    private static func sliceSourceLines(for node: UnsafeMutablePointer<cmark_node>, sourceLines: [String]) -> String {
        let start = Int(cmark_node_get_start_line(node))
        let end = Int(cmark_node_get_end_line(node))
        guard start >= 1, end >= start, start <= sourceLines.count else { return "" }
        let clampedEnd = min(end, sourceLines.count)
        return sourceLines[(start - 1)..<clampedEnd].joined(separator: "\n")
    }

    // MARK: - Private inline serialization helpers

    private static func formatRun(text: String, traits: MarkdownInlineTraits, link: String?) -> String {
        guard !traits.isEmpty || link != nil else { return text }

        // Split leading/trailing whitespace outside emphasis markers so Markdown stays valid.
        let leadingWS = String(text.prefix(while: { $0 == " " || $0 == "\t" }))
        let afterLeading = String(text.dropFirst(leadingWS.count))
        let trailingWSCount = afterLeading.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
        let trailingWS = trailingWSCount > 0 ? String(afterLeading.suffix(trailingWSCount)) : ""
        let core = trailingWSCount > 0 ? String(afterLeading.dropLast(trailingWSCount)) : afterLeading

        guard !core.isEmpty else { return text }

        var formatted = core
        if traits.contains(.code) {
            let maxTicks = longestBacktickRun(in: formatted)
            let delim = String(repeating: "`", count: maxTicks + 1)
            let needsPad = formatted.hasPrefix("`") || formatted.hasSuffix("`")
                || (formatted.hasPrefix(" ") && formatted.hasSuffix(" ") && !formatted.trimmingCharacters(in: .whitespaces).isEmpty)
            formatted = needsPad ? "\(delim) \(formatted) \(delim)" : "\(delim)\(formatted)\(delim)"
        }
        if traits.contains(.strikethrough) {
            formatted = "~~\(formatted)~~"
        }
        if traits.contains(.bold) && traits.contains(.italic) {
            formatted = "***\(formatted)***"
        } else if traits.contains(.bold) {
            formatted = "**\(formatted)**"
        } else if traits.contains(.italic) {
            formatted = "*\(formatted)*"
        }

        if let link, !link.isEmpty {
            formatted = "[\(formatted)](\(link))"
        }

        return leadingWS + formatted + trailingWS
    }

    private static func longestBacktickRun(in string: String) -> Int {
        var best = 0
        var current = 0
        for ch in string {
            if ch == "`" {
                current += 1
                if current > best { best = current }
            } else {
                current = 0
            }
        }
        return best
    }
}

/// Formatting actions shared by Rich (WYSIWYG) and raw Markdown source modes.
public enum MarkdownFormatAction: Equatable, Sendable {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case heading(Int) // 0 = paragraph, 1..3 = H1..H3
    case bulletList
    case orderedList
    case taskList
    case blockquote
    case codeBlock
    case link(title: String, url: String)
    case divider
}

/// Pure source-level Markdown formatting mutations used when the editor is toggled to Markdown source mode.
public enum MarkdownSourceFormatting {
    public static func apply(
        _ action: MarkdownFormatAction,
        to source: String,
        selection: NSRange
    ) -> (text: String, selection: NSRange) {
        let ns = source as NSString
        let safeLoc = min(max(0, selection.location), ns.length)
        let safeLen = min(max(0, selection.length), ns.length - safeLoc)
        let range = NSRange(location: safeLoc, length: safeLen)

        switch action {
        case .bold:
            return wrap(ns: ns, range: range, prefix: "**", suffix: "**", placeholder: "bold text")
        case .italic:
            return wrap(ns: ns, range: range, prefix: "*", suffix: "*", placeholder: "italic text")
        case .strikethrough:
            return wrap(ns: ns, range: range, prefix: "~~", suffix: "~~", placeholder: "strikethrough")
        case .inlineCode:
            return wrap(ns: ns, range: range, prefix: "`", suffix: "`", placeholder: "code")
        case .heading(let level):
            let prefix = level > 0 ? "\(String(repeating: "#", count: min(max(level, 1), 3))) " : ""
            return toggleLinePrefix(ns: ns, range: range, prefix: prefix, stripPrefixes: ["### ", "## ", "# "])
        case .bulletList:
            return toggleLinePrefix(ns: ns, range: range, prefix: "- ", stripPrefixes: ["- [ ] ", "- [x] ", "- ", "* "])
        case .orderedList:
            return toggleLinePrefix(ns: ns, range: range, prefix: "1. ", stripPrefixes: ["- [ ] ", "- [x] ", "- ", "* "])
        case .taskList:
            return toggleLinePrefix(ns: ns, range: range, prefix: "- [ ] ", stripPrefixes: ["- [ ] ", "- [x] ", "- ", "* "])
        case .blockquote:
            return toggleLinePrefix(ns: ns, range: range, prefix: "> ", stripPrefixes: ["> "])
        case .codeBlock:
            let selected = ns.substring(with: range)
            let needsLeadingNewline = range.location > 0 && ns.substring(with: NSRange(location: range.location - 1, length: 1)) != "\n"
            let lead = needsLeadingNewline ? "\n" : ""
            let inner = selected.isEmpty ? "" : selected
            let insert = "\(lead)```\n\(inner)\n```"
            let updated = ns.replacingCharacters(in: range, with: insert)
            let cursor = range.location + (lead as NSString).length + 4 + (inner as NSString).length
            return (updated, NSRange(location: cursor, length: 0))
        case .link(let title, let url):
            let selected = ns.substring(with: range)
            let label = title.isEmpty ? (selected.isEmpty ? url : selected) : title
            let insert = "[\(label)](\(url))"
            let updated = ns.replacingCharacters(in: range, with: insert)
            return (updated, NSRange(location: range.location + (insert as NSString).length, length: 0))
        case .divider:
            let lead = range.location == 0 ? "" : "\n\n"
            let insert = "\(lead)---\n\n"
            let updated = ns.replacingCharacters(in: range, with: insert)
            return (updated, NSRange(location: range.location + (insert as NSString).length, length: 0))
        }
    }

    private static func wrap(
        ns: NSString,
        range: NSRange,
        prefix: String,
        suffix: String,
        placeholder: String
    ) -> (text: String, selection: NSRange) {
        let selected = ns.substring(with: range)
        let pLen = (prefix as NSString).length
        let sLen = (suffix as NSString).length

        // If already wrapped inside or around selection, unwrap cleanly.
        if selected.hasPrefix(prefix) && selected.hasSuffix(suffix) && selected.count >= prefix.count + suffix.count {
            let inner = String(selected.dropFirst(prefix.count).dropLast(suffix.count))
            let updated = ns.replacingCharacters(in: range, with: inner)
            return (updated, NSRange(location: range.location, length: (inner as NSString).length))
        }

        if range.location >= pLen && range.location + range.length + sLen <= ns.length {
            let before = ns.substring(with: NSRange(location: range.location - pLen, length: pLen))
            let after = ns.substring(with: NSRange(location: range.location + range.length, length: sLen))
            if before == prefix && after == suffix {
                let fullRange = NSRange(location: range.location - pLen, length: range.length + pLen + sLen)
                let updated = ns.replacingCharacters(in: fullRange, with: selected)
                return (updated, NSRange(location: range.location - pLen, length: range.length))
            }
        }

        let inner = selected.isEmpty ? placeholder : selected
        let replacement = prefix + inner + suffix
        let updated = ns.replacingCharacters(in: range, with: replacement)
        return (updated, NSRange(location: range.location + pLen, length: (inner as NSString).length))
    }

    private static func toggleLinePrefix(
        ns: NSString,
        range: NSRange,
        prefix: String,
        stripPrefixes: [String]
    ) -> (text: String, selection: NSRange) {
        let lineRange = ns.lineRange(for: range)
        let linesText = ns.substring(with: lineRange)
        let hasTrailingNewline = linesText.hasSuffix("\n")
        let body = hasTrailingNewline ? String(linesText.dropLast()) : linesText
        let lines = body.components(separatedBy: "\n")

        let allHavePrefix = !prefix.isEmpty && lines.allSatisfy { $0.hasPrefix(prefix) }
        let transformed = lines.map { line -> String in
            if allHavePrefix {
                return String(line.dropFirst(prefix.count))
            }
            var stripped = line
            for candidate in stripPrefixes where stripped.hasPrefix(candidate) {
                stripped = String(stripped.dropFirst(candidate.count))
                break
            }
            // Strip leading ordered list marker like "12. "
            if let dotIdx = stripped.firstIndex(of: "."),
               stripped[..<dotIdx].allSatisfy(\.isNumber),
               !stripped[..<dotIdx].isEmpty {
                let afterDot = stripped.index(after: dotIdx)
                if afterDot < stripped.endIndex, stripped[afterDot] == " " {
                    stripped = String(stripped[stripped.index(after: afterDot)...])
                }
            }
            return prefix + stripped
        }

        let replacement = transformed.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        let updated = ns.replacingCharacters(in: lineRange, with: replacement)
        let newCursor = lineRange.location + (transformed.joined(separator: "\n") as NSString).length
        return (updated, NSRange(location: newCursor, length: 0))
    }
}
