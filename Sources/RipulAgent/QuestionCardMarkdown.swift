import Foundation

/// Markdown formatting and plain-text preview helpers shared across native
/// question cards (Waiting on You, inline chat cards, answered cards,
/// embedded interaction panels, and question discussion threads).
public enum QuestionCardMarkdown {
    private static let allowedInlineSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    /// Parse compact inline Markdown (bold, italic, strikethrough, inline code,
    /// links, preserved line breaks) for option descriptions, withdrawal notes,
    /// and decision context. Unsafe link schemes are stripped while keeping the
    /// link's visible text.
    public static func inlineAttributed(_ text: String) -> AttributedString {
        guard !text.isEmpty else { return AttributedString() }
        guard var parsed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(text)
        }
        sanitizeLinks(in: &parsed)
        return parsed
    }

    /// Build a compact inline-Markdown preview suitable for 1–2 line summaries
    /// (such as answered question cards), stripping block-level markers like
    /// headings, list bullets, blockquotes, and code fences without ever routing
    /// untrusted question text through `LocalizedStringKey`.
    public static func previewAttributed(_ text: String) -> AttributedString {
        let collapsed = collapseBlockMarkdownForPreview(text)
        return inlineAttributed(collapsed)
    }

    /// Extract a clean plain-text title from a Markdown question body (for
    /// discussion thread titles and compact labels).
    public static func plainTitle(_ text: String, maxLength: Int = 100) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                if line.hasPrefix("```") || line.hasPrefix("~~~") { return false }
                if isTableSeparator(line) || isHorizontalRule(line) { return false }
                return true
            }
        guard let first = lines.first else { return "" }
        let stripped = stripInlineMarkdown(stripBlockPrefix(first))
        guard stripped.count > maxLength, maxLength > 1 else { return stripped }
        let prefix = String(stripped.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces)
        return prefix + "…"
    }

    /// Remove links whose scheme is outside the read-only Markdown trust policy.
    public static func isAllowedLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if allowedInlineSchemes.contains(scheme) { return true }
        if scheme == "ripul" {
            let host = url.host?.lowercased() ?? ""
            return host == "open-chat" || host == "chat" || host == "chat-reference"
        }
        return false
    }

    private static func sanitizeLinks(in attributed: inout AttributedString) {
        var unsafeRanges: [Range<AttributedString.Index>] = []
        for run in attributed.runs {
            if let url = run.link, !isAllowedLink(url) {
                unsafeRanges.append(run.range)
            }
        }
        for range in unsafeRanges {
            attributed[range].link = nil
        }
    }

    private static func collapseBlockMarkdownForPreview(_ text: String) -> String {
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var parts: [String] = []
        var inCodeFence = false
        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence.toggle()
                continue
            }
            guard !trimmed.isEmpty else { continue }
            if inCodeFence {
                parts.append(trimmed)
                continue
            }
            if isTableSeparator(trimmed) || isHorizontalRule(trimmed) { continue }
            let cleaned = stripBlockPrefix(trimmed)
            if !cleaned.isEmpty { parts.append(cleaned) }
        }
        let joined = parts.joined(separator: " ")
        return joined.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

    private static func stripBlockPrefix(_ line: String) -> String {
        var result = line
        // Headings: `# Title`
        if let range = result.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
            result.removeSubrange(range)
        }
        // Blockquotes: `> Quote`
        if let range = result.range(of: #"^(?:>\s*)+"#, options: .regularExpression) {
            result.removeSubrange(range)
        }
        // Task lists & bullet/ordered list markers
        if let range = result.range(of: #"^(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?"#, options: .regularExpression) {
            result.removeSubrange(range)
        }
        // Pipe-delimited table row
        if result.hasPrefix("|"), result.hasSuffix("|"), result.count >= 2 {
            let inner = result.dropFirst().dropLast()
            result = inner
                .split(separator: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func stripInlineMarkdown(_ line: String) -> String {
        var out = line
        let replacements: [(String, String)] = [
            (#"!\[([^\]]*)\]\([^)]+\)"#, "$1"),
            (#"\[([^\]]+)\]\([^)]+\)"#, "$1"),
            (#"<(https?://[^>]+)>"#, "$1"),
            (#"`([^`]+)`"#, "$1"),
            (#"\*\*([^*]+)\*\*"#, "$1"),
            (#"__([^_]+)__"#, "$1"),
            (#"(^|[^\w*])\*([^*\s](?:[^*]*[^*\s])?)\*(?!\w)"#, "$1$2"),
            (#"(^|[^\w_])_([^_\s](?:[^_]*[^_\s])?)_(?!\w)"#, "$1$2"),
            (#"~~([^~]+)~~"#, "$1"),
            (#"\s+"#, " "),
        ]
        for (pattern, template) in replacements {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        line.range(of: #"^\|?[\s:-]+\|[\s|:-]*$"#, options: .regularExpression) != nil
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        line.range(of: #"^(?:---+|\*\*\*+|___+)$"#, options: .regularExpression) != nil
    }
}
