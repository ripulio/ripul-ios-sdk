#if os(iOS)
import RipulThemeKit
import SwiftUI
import UIKit

/// Visual mode for `RipulMarkdownEditor`.
public enum RipulMarkdownEditorMode: String, CaseIterable, Sendable {
    case rich
    case markdown

    public var label: String {
        switch self {
        case .rich: return "Rich"
        case .markdown: return "MD"
        }
    }
}

/// Active formatting state at the current caret or selection in `RipulMarkdownEditor`.
struct RipulMarkdownActiveFormat: Equatable {
    var traits: MarkdownInlineTraits = []
    var blockKind: MarkdownBlockKind = .paragraph
    var linkURL: String? = nil
    var canUndo: Bool = false
    var canRedo: Bool = false
}

// MARK: - Custom Semantic AttributedString Keys

private extension NSAttributedString.Key {
    static let ripulBlockKind = NSAttributedString.Key("io.ripul.markdown.blockKind")
    static let ripulInlineTraits = NSAttributedString.Key("io.ripul.markdown.inlineTraits")
    static let ripulLinkURL = NSAttributedString.Key("io.ripul.markdown.linkURL")
    static let ripulPrefixMarker = NSAttributedString.Key("io.ripul.markdown.prefixMarker")
}

private extension MarkdownBlockKind {
    /// Deterministic string key stored in `NSAttributedString` attributes for reliable ObjC equality and Undo.
    var attrToken: String {
        switch self {
        case .paragraph: return "p"
        case .heading(let level): return "h\(min(max(level, 1), 3))"
        case .bulletItem(let depth): return "ul:\(max(0, depth))"
        case .orderedItem(let number, let depth): return "ol:\(max(1, number)):\(max(0, depth))"
        case .taskItem(let checked, let depth): return "todo:\(checked ? 1 : 0):\(max(0, depth))"
        case .blockquote: return "quote"
        case .codeBlock(let language): return "code:\(language ?? "")"
        case .thematicBreak: return "hr"
        case .rawBlock: return "raw"
        }
    }

    static func fromAttrToken(_ token: String?) -> MarkdownBlockKind {
        guard let token else { return .paragraph }
        if token == "p" { return .paragraph }
        if token == "h1" { return .heading(level: 1) }
        if token == "h2" { return .heading(level: 2) }
        if token == "h3" { return .heading(level: 3) }
        if token == "quote" { return .blockquote }
        if token == "hr" { return .thematicBreak }
        if token == "raw" { return .rawBlock }
        if token.hasPrefix("code:") {
            let lang = String(token.dropFirst(5))
            return .codeBlock(language: lang.isEmpty ? nil : lang)
        }
        if token.hasPrefix("ul:") {
            let depth = Int(token.dropFirst(3)) ?? 0
            return .bulletItem(depth: max(0, depth))
        }
        if token.hasPrefix("ol:") {
            let parts = token.dropFirst(3).split(separator: ":", omittingEmptySubsequences: false)
            let number = parts.first.flatMap { Int($0) } ?? 1
            let depth = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            return .orderedItem(number: max(1, number), depth: max(0, depth))
        }
        if token.hasPrefix("todo:") {
            let parts = token.dropFirst(5).split(separator: ":", omittingEmptySubsequences: false)
            let checked = parts.first == "1"
            let depth = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            return .taskItem(checked: checked, depth: max(0, depth))
        }
        return .paragraph
    }
}

// MARK: - Styling Palette

private struct MarkdownEditorPalette {
    let compact: Bool

    var baseFont: UIFont {
        compact ? UIFont.ripul(.subheadline) : UIFont.ripul(.body)
    }

    var codeFont: UIFont {
        compact ? UIFont.ripul(.footnote, family: .code) : UIFont.ripul(.callout, family: .code)
    }

    var markdownSourceFont: UIFont {
        compact ? UIFont.ripul(.footnote, family: .code) : UIFont.ripul(.subheadline, family: .code)
    }

    func headingFont(level: Int) -> UIFont {
        switch level {
        case 1: return compact ? UIFont.ripul(.title3, weight: .bold) : UIFont.ripul(.title2, weight: .bold)
        case 2: return compact ? UIFont.ripul(.headline, weight: .bold) : UIFont.ripul(.title3, weight: .bold)
        default: return UIFont.ripul(.headline, weight: .semibold)
        }
    }

    func font(for blockKind: MarkdownBlockKind, traits: MarkdownInlineTraits) -> UIFont {
        if blockKind.isCodeLike {
            return codeFont
        }
        if traits.contains(.code) {
            return applyTraits(traits.subtracting(.code), to: codeFont)
        }
        if case .heading(let level) = blockKind {
            return applyTraits(traits.union(.bold), to: headingFont(level: level))
        }
        var effectiveTraits = traits
        if blockKind == .blockquote {
            effectiveTraits.insert(.italic)
        }
        return applyTraits(effectiveTraits, to: baseFont)
    }

    private func applyTraits(_ traits: MarkdownInlineTraits, to font: UIFont) -> UIFont {
        var symbolic: UIFontDescriptor.SymbolicTraits = []
        if traits.contains(.bold) { symbolic.insert(.traitBold) }
        if traits.contains(.italic) { symbolic.insert(.traitItalic) }
        guard !symbolic.isEmpty else { return font }
        let combined = font.fontDescriptor.symbolicTraits.union(symbolic)
        guard let desc = font.fontDescriptor.withSymbolicTraits(combined) else { return font }
        return UIFont(descriptor: desc, size: font.pointSize)
    }

    func paragraphStyle(for blockKind: MarkdownBlockKind) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = compact ? 2.5 : 3.5

        switch blockKind {
        case .paragraph:
            style.paragraphSpacing = compact ? 6 : 8
        case .heading(let level):
            style.paragraphSpacingBefore = level == 1 ? 10 : 8
            style.paragraphSpacing = 5
        case .bulletItem(let depth), .orderedItem(_, let depth), .taskItem(_, let depth):
            let indent = CGFloat(min(max(depth, 0), 3)) * 18
            let markerWidth: CGFloat = 22
            style.firstLineHeadIndent = indent
            style.headIndent = indent + markerWidth
            style.paragraphSpacing = 4
        case .blockquote:
            style.firstLineHeadIndent = 14
            style.headIndent = 14
            style.paragraphSpacing = 6
        case .codeBlock, .rawBlock:
            style.firstLineHeadIndent = 10
            style.headIndent = 10
            style.tailIndent = -10
            style.lineSpacing = 2.5
            style.paragraphSpacing = 1
        case .thematicBreak:
            style.paragraphSpacingBefore = 6
            style.paragraphSpacing = 6
            style.minimumLineHeight = 14
            style.maximumLineHeight = 14
        }
        return style
    }

    func attributes(
        for blockKind: MarkdownBlockKind,
        traits: MarkdownInlineTraits,
        link: String?
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .ripulBlockKind: blockKind.attrToken,
            .ripulInlineTraits: NSNumber(value: traits.rawValue),
            .font: font(for: blockKind, traits: traits),
            .paragraphStyle: paragraphStyle(for: blockKind),
        ]

        if blockKind == .thematicBreak {
            attrs[.foregroundColor] = UIColor.clear // theme-exempt: hidden glyph behind drawn hairline
            return attrs
        }

        if let link, !link.isEmpty {
            attrs[.ripulLinkURL] = link
            attrs[.foregroundColor] = UIColor.ripul(.accent)
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        } else if case .taskItem(let checked, _) = blockKind, checked {
            attrs[.foregroundColor] = UIColor.ripul(.textSecondary)
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = UIColor.ripul(.textTertiary)
        } else if blockKind == .blockquote {
            attrs[.foregroundColor] = UIColor.ripul(.textSecondary)
        } else {
            attrs[.foregroundColor] = UIColor.ripul(.text)
        }

        if traits.contains(.strikethrough) {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = UIColor.ripul(.textSecondary)
        }

        return attrs
    }

    func prefixString(for blockKind: MarkdownBlockKind) -> String? {
        switch blockKind {
        case .bulletItem(let depth):
            switch depth % 3 {
            case 1: return "◦ "
            case 2: return "▪ "
            default: return "• "
            }
        case .orderedItem(let number, _):
            return "\(max(1, number)). "
        case .taskItem(let checked, _):
            return checked ? "☑ " : "☐ "
        default:
            return nil
        }
    }

    func prefixAttributes(for blockKind: MarkdownBlockKind) -> [NSAttributedString.Key: Any] {
        var color = UIColor.ripul(.textSecondary)
        if case .taskItem(let checked, _) = blockKind {
            color = checked ? UIColor.ripul(.accent) : UIColor.ripul(.textTertiary)
        }
        return [
            .ripulBlockKind: blockKind.attrToken,
            .ripulInlineTraits: NSNumber(value: UInt8(0)),
            .ripulPrefixMarker: NSNumber(value: true),
            .font: UIFont.ripul(compact ? .subheadline : .body, weight: .semibold),
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle(for: blockKind),
        ]
    }
}

// MARK: - Custom Layout Manager for WYSIWYG Block Chrome

private final class RipulMarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)

        guard let storage = textStorage,
              let container = textContainers.first,
              let ctx = UIGraphicsGetCurrentContext()
        else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let nsText = storage.string as NSString
        guard charRange.location < nsText.length else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }

        let fullWidth = container.size.width - container.lineFragmentPadding * 2

        // 1. Draw paragraph-level chrome (code block cards, blockquote bars, horizontal rules).
        var blockRanges: [(kind: MarkdownBlockKind, range: NSRange)] = []
        var pos = charRange.location
        let end = NSMaxRange(charRange)
        while pos < end {
            let paraRange = nsText.paragraphRange(for: NSRange(location: pos, length: 0))
            let token = storage.attribute(.ripulBlockKind, at: paraRange.location, effectiveRange: nil) as? String
            let kind = MarkdownBlockKind.fromAttrToken(token)
            blockRanges.append((kind, paraRange))
            let next = NSMaxRange(paraRange)
            if next <= pos { break }
            pos = next
        }

        // Coalesce consecutive code / raw blocks so they draw as one clean rounded card.
        var idx = 0
        while idx < blockRanges.count {
            let entry = blockRanges[idx]
            if entry.kind.isCodeLike {
                var groupEnd = NSMaxRange(entry.range)
                var cursor = idx + 1
                while cursor < blockRanges.count && blockRanges[cursor].kind.isCodeLike == entry.kind.isCodeLike {
                    let sameFamily: Bool
                    switch (entry.kind, blockRanges[cursor].kind) {
                    case (.codeBlock, .codeBlock), (.rawBlock, .rawBlock): sameFamily = true
                    default: sameFamily = false
                    }
                    if !sameFamily { break }
                    groupEnd = NSMaxRange(blockRanges[cursor].range)
                    cursor += 1
                }
                let combinedCharRange = NSRange(location: entry.range.location, length: max(0, groupEnd - entry.range.location))
                let glyphRange = self.glyphRange(forCharacterRange: combinedCharRange, actualCharacterRange: nil)
                var rect = boundingRect(forGlyphRange: glyphRange, in: container)
                rect.origin.x = origin.x + container.lineFragmentPadding
                rect.origin.y += origin.y - 4
                rect.size.width = max(rect.size.width, fullWidth)
                rect.size.height += 8

                let fillColor = UIColor.ripul(.text).withAlphaComponent(0.05)
                let strokeColor = UIColor.ripul(.separator).withAlphaComponent(0.6)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 8)
                fillColor.setFill()
                path.fill()
                strokeColor.setStroke()
                path.lineWidth = 0.75
                path.stroke()
                idx = cursor
                continue
            }

            if entry.kind == .blockquote {
                let glyphRange = self.glyphRange(forCharacterRange: entry.range, actualCharacterRange: nil)
                var rect = boundingRect(forGlyphRange: glyphRange, in: container)
                let bar = CGRect(
                    x: origin.x + container.lineFragmentPadding + 2,
                    y: origin.y + rect.minY + 1,
                    width: 3,
                    height: max(12, rect.height - 6)
                )
                UIColor.ripul(.accent).withAlphaComponent(0.55).setFill()
                UIBezierPath(roundedRect: bar, cornerRadius: 1.5).fill()
            } else if entry.kind == .thematicBreak {
                let glyphRange = self.glyphRange(forCharacterRange: entry.range, actualCharacterRange: nil)
                let rect = boundingRect(forGlyphRange: glyphRange, in: container)
                let lineRect = CGRect(
                    x: origin.x + container.lineFragmentPadding,
                    y: origin.y + rect.midY,
                    width: fullWidth,
                    height: 1
                )
                UIColor.ripul(.separator).setFill()
                ctx.fill(lineRect)
            }

            idx += 1
        }

        // 2. Draw inline code pills outside code blocks.
        storage.enumerateAttribute(.ripulInlineTraits, in: charRange, options: []) { value, range, _ in
            guard let raw = (value as? NSNumber)?.uint8Value else { return }
            let traits = MarkdownInlineTraits(rawValue: raw)
            guard traits.contains(.code) else { return }
            let token = storage.attribute(.ripulBlockKind, at: range.location, effectiveRange: nil) as? String
            if MarkdownBlockKind.fromAttrToken(token).isCodeLike { return }

            let glyphRange = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphRange, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                var pill = rect.offsetBy(dx: origin.x, dy: origin.y)
                pill = pill.insetBy(dx: -2.5, dy: -0.5)
                UIColor.ripul(.text).withAlphaComponent(0.08).setFill()
                UIBezierPath(roundedRect: pill, cornerRadius: 4).fill()
            }
        }
    }
}

// MARK: - Rich UITextView Subclass with Keyboard Shortcuts & Smart Paste

private final class RipulRichTextView: UITextView {
    weak var editorCoordinator: RipulMarkdownEditorView.Coordinator?

    override var keyCommands: [UIKeyCommand]? {
        let base = super.keyCommands ?? []
        let custom: [UIKeyCommand] = [
            makeCommand("b", .command, #selector(cmdBold), "Bold"),
            makeCommand("i", .command, #selector(cmdItalic), "Italic"),
            makeCommand("e", .command, #selector(cmdCode), "Inline Code"),
            makeCommand("x", [.command, .shift], #selector(cmdStrike), "Strikethrough"),
            makeCommand("k", .command, #selector(cmdLink), "Insert Link"),
            makeCommand("7", [.command, .shift], #selector(cmdOrderedList), "Numbered List"),
            makeCommand("8", [.command, .shift], #selector(cmdBulletList), "Bullet List"),
            makeCommand("9", [.command, .shift], #selector(cmdTaskList), "Checklist"),
            makeCommand("1", .command, #selector(cmdHeading1), "Heading 1"),
            makeCommand("2", .command, #selector(cmdHeading2), "Heading 2"),
            makeCommand("3", .command, #selector(cmdHeading3), "Heading 3"),
            makeCommand("0", .command, #selector(cmdParagraph), "Body Text"),
        ]
        return custom + base
    }

    private func makeCommand(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector, _ title: String) -> UIKeyCommand {
        let cmd = UIKeyCommand(input: input, modifierFlags: flags, action: action)
        cmd.discoverabilityTitle = title
        cmd.wantsPriorityOverSystemBehavior = true
        return cmd
    }

    override func toggleBoldface(_ sender: Any?) {
        editorCoordinator?.applyAction(.bold)
    }

    override func toggleItalics(_ sender: Any?) {
        editorCoordinator?.applyAction(.italic)
    }

    override func paste(_ sender: Any?) {
        if let coordinator = editorCoordinator, coordinator.handleCustomPaste() {
            return
        }
        super.paste(sender)
    }

    @objc private func cmdBold() { editorCoordinator?.applyAction(.bold) }
    @objc private func cmdItalic() { editorCoordinator?.applyAction(.italic) }
    @objc private func cmdCode() { editorCoordinator?.applyAction(.inlineCode) }
    @objc private func cmdStrike() { editorCoordinator?.applyAction(.strikethrough) }
    @objc private func cmdLink() { editorCoordinator?.requestLinkDialog() }
    @objc private func cmdOrderedList() { editorCoordinator?.applyAction(.orderedList) }
    @objc private func cmdBulletList() { editorCoordinator?.applyAction(.bulletList) }
    @objc private func cmdTaskList() { editorCoordinator?.applyAction(.taskList) }
    @objc private func cmdHeading1() { editorCoordinator?.applyAction(.heading(1)) }
    @objc private func cmdHeading2() { editorCoordinator?.applyAction(.heading(2)) }
    @objc private func cmdHeading3() { editorCoordinator?.applyAction(.heading(3)) }
    @objc private func cmdParagraph() { editorCoordinator?.applyAction(.heading(0)) }
}

// MARK: - Controller Bridge

@MainActor
final class RipulMarkdownEditorController: ObservableObject {
    @Published var activeFormat = RipulMarkdownActiveFormat()
    @Published var isFocused = false
    fileprivate weak var coordinator: RipulMarkdownEditorView.Coordinator?

    func apply(_ action: MarkdownFormatAction) {
        coordinator?.applyAction(action)
    }

    func insertTemplate(_ template: BugDescriptionTemplate) {
        coordinator?.insertTemplate(template)
    }

    func undo() {
        coordinator?.performUndo()
    }

    func redo() {
        coordinator?.performRedo()
    }

    func dismissKeyboard() {
        coordinator?.resignFocus()
    }

    func selectedPlainText() -> String {
        coordinator?.selectedPlainText() ?? ""
    }
}

// MARK: - UIViewRepresentable Bridge

private struct RipulMarkdownEditorView: UIViewRepresentable {
    @Binding var markdown: String
    @Binding var mode: RipulMarkdownEditorMode
    @Binding var measuredHeight: CGFloat
    let controller: RipulMarkdownEditorController
    let placeholder: String
    let compact: Bool
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let isDisabled: Bool
    let accessibilityIdentifier: String
    let onRequestLink: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextStorage()
        let layoutManager = RipulMarkdownLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let tv = RipulRichTextView(frame: .zero, textContainer: container)
        tv.editorCoordinator = context.coordinator
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.isEditable = !isDisabled
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.allowsEditingTextAttributes = false
        tv.autocorrectionType = .default
        tv.autocapitalizationType = .sentences
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        tv.textContainer.lineFragmentPadding = 2
        tv.adjustsFontForContentSizeCategory = true
        tv.accessibilityIdentifier = accessibilityIdentifier
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        tv.addGestureRecognizer(tap)

        context.coordinator.textView = tv
        controller.coordinator = context.coordinator
        context.coordinator.loadInitialContent()
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        controller.coordinator = coord

        if tv.isEditable == isDisabled {
            tv.isEditable = !isDisabled
        }

        if coord.currentMode != mode {
            coord.switchMode(to: mode)
        } else if markdown != coord.lastEmittedMarkdown {
            coord.reloadFromExternalMarkdown(markdown)
        }

        coord.updateHeightIfNeeded()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: RipulMarkdownEditorView
        weak var textView: UITextView?
        var currentMode: RipulMarkdownEditorMode
        var lastEmittedMarkdown: String = ""
        private var isProgrammaticUpdate = false
        private var lastMeasuredHeight: CGFloat = 0

        init(parent: RipulMarkdownEditorView) {
            self.parent = parent
            self.currentMode = parent.mode
            self.lastEmittedMarkdown = parent.markdown
        }

        private var palette: MarkdownEditorPalette {
            MarkdownEditorPalette(compact: parent.compact)
        }

        func loadInitialContent() {
            reloadFromExternalMarkdown(parent.markdown)
        }

        func reloadFromExternalMarkdown(_ md: String) {
            guard let tv = textView else { return }
            isProgrammaticUpdate = true
            defer {
                isProgrammaticUpdate = false
                refreshActiveFormat()
                updateHeightIfNeeded()
            }
            lastEmittedMarkdown = md
            if currentMode == .rich {
                tv.attributedText = buildAttributedString(from: md)
                tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
            } else {
                tv.attributedText = buildMarkdownSourceAttributed(md)
                tv.typingAttributes = markdownSourceAttributes()
            }
        }

        func switchMode(to nextMode: RipulMarkdownEditorMode) {
            guard let tv = textView else { return }
            // Flush current edits into markdown before flipping mode.
            let latest = extractMarkdownFromTextView()
            lastEmittedMarkdown = latest
            if parent.markdown != latest {
                parent.markdown = latest
            }

            currentMode = nextMode
            isProgrammaticUpdate = true
            defer {
                isProgrammaticUpdate = false
                refreshActiveFormat()
                updateHeightIfNeeded()
            }

            if nextMode == .rich {
                tv.attributedText = buildAttributedString(from: latest)
                tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
            } else {
                tv.attributedText = buildMarkdownSourceAttributed(latest)
                tv.typingAttributes = markdownSourceAttributes()
            }
            tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
        }

        // MARK: - AttributedString <-> Markdown conversion

        private func markdownSourceAttributes() -> [NSAttributedString.Key: Any] {
            let ps = NSMutableParagraphStyle()
            ps.lineSpacing = 3
            return [
                .font: palette.markdownSourceFont,
                .foregroundColor: UIColor.ripul(.text),
                .paragraphStyle: ps,
            ]
        }

        private func buildMarkdownSourceAttributed(_ text: String) -> NSAttributedString {
            NSAttributedString(string: text, attributes: markdownSourceAttributes())
        }

        private func buildAttributedString(from markdown: String) -> NSAttributedString {
            let blocks = MarkdownRichDocument.parse(markdown)
            guard !blocks.isEmpty else {
                return NSAttributedString(string: "", attributes: palette.attributes(for: .paragraph, traits: [], link: nil))
            }
            return buildAttributedString(from: blocks)
        }

        private func buildAttributedString(from blocks: [MarkdownRichBlock]) -> NSAttributedString {
            let out = NSMutableAttributedString()
            for (idx, block) in blocks.enumerated() {
                if idx > 0 {
                    out.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: blocks[idx - 1].kind, traits: [], link: nil)))
                }
                if let prefix = palette.prefixString(for: block.kind) {
                    out.append(NSAttributedString(string: prefix, attributes: palette.prefixAttributes(for: block.kind)))
                }
                if block.kind == .thematicBreak {
                    out.append(NSAttributedString(string: "\u{00A0}", attributes: palette.attributes(for: .thematicBreak, traits: [], link: nil)))
                } else if block.runs.isEmpty {
                    // Preserve empty line attributes on the trailing newline or zero-width cursor.
                } else {
                    for run in block.runs {
                        let attrs = palette.attributes(for: block.kind, traits: run.traits, link: run.link)
                        out.append(NSAttributedString(string: run.text, attributes: attrs))
                    }
                }
            }
            return out
        }

        private func extractMarkdownFromTextView() -> String {
            guard let tv = textView else { return lastEmittedMarkdown }
            if currentMode == .markdown {
                return tv.text ?? ""
            }
            let storage = tv.textStorage
            let full = storage.string as NSString
            guard full.length > 0 else { return "" }

            var blocks: [MarkdownRichBlock] = []
            var pos = 0
            while pos <= full.length {
                let isAtEnd = pos == full.length
                if isAtEnd {
                    break
                }
                let paraRange = full.paragraphRange(for: NSRange(location: pos, length: 0))
                let contentLen: Int
                if paraRange.length > 0 && full.character(at: NSMaxRange(paraRange) - 1) == 10 {
                    contentLen = paraRange.length - 1
                } else {
                    contentLen = paraRange.length
                }
                let lineRange = NSRange(location: paraRange.location, length: contentLen)

                let token: String?
                if paraRange.length > 0 {
                    token = storage.attribute(.ripulBlockKind, at: paraRange.location, effectiveRange: nil) as? String
                } else {
                    token = nil
                }
                let kind = MarkdownBlockKind.fromAttrToken(token)

                if kind == .thematicBreak {
                    blocks.append(MarkdownRichBlock(kind: .thematicBreak, runs: []))
                } else {
                    var runs: [MarkdownRichRun] = []
                    if lineRange.length > 0 {
                        storage.enumerateAttributes(in: lineRange, options: []) { attrs, subRange, _ in
                            if (attrs[.ripulPrefixMarker] as? NSNumber)?.boolValue == true {
                                return
                            }
                            let piece = full.substring(with: subRange)
                            guard !piece.isEmpty else { return }
                            let rawTraits = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                            let traits = MarkdownInlineTraits(rawValue: rawTraits)
                            let link = attrs[.ripulLinkURL] as? String
                            runs.append(MarkdownRichRun(text: piece, traits: traits, link: link))
                        }
                    }
                    blocks.append(MarkdownRichBlock(kind: kind, runs: runs))
                }

                let next = NSMaxRange(paraRange)
                if next <= pos { break }
                pos = next
            }

            return MarkdownRichDocument.serialize(blocks)
        }

        private func syncMarkdownBinding() {
            let md = extractMarkdownFromTextView()
            if md != lastEmittedMarkdown {
                lastEmittedMarkdown = md
                parent.markdown = md
            }
            updateHeightIfNeeded()
            refreshActiveFormat()
        }

        // MARK: - Sizing

        func updateHeightIfNeeded() {
            guard let tv = textView else { return }
            let width = tv.bounds.width
            guard width > 40 else { return }
            let fitting = tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let clamped = min(max(ceil(fitting), parent.minHeight), parent.maxHeight)
            let shouldScroll = fitting > parent.maxHeight + 1
            if tv.isScrollEnabled != shouldScroll {
                tv.isScrollEnabled = shouldScroll
            }
            if abs(clamped - lastMeasuredHeight) > 0.5 {
                lastMeasuredHeight = clamped
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - clamped) > 0.5 {
                        self.parent.measuredHeight = clamped
                    }
                }
            }
        }

        // MARK: - Formatting Actions

        func requestLinkDialog() {
            parent.onRequestLink()
        }

        func selectedPlainText() -> String {
            guard let tv = textView else { return "" }
            let range = tv.selectedRange
            let ns = tv.textStorage.string as NSString
            guard range.length > 0, NSMaxRange(range) <= ns.length else { return "" }
            return ns.substring(with: range)
        }

        func performUndo() {
            textView?.undoManager?.undo()
            syncMarkdownBinding()
        }

        func performRedo() {
            textView?.undoManager?.redo()
            syncMarkdownBinding()
        }

        func resignFocus() {
            textView?.resignFirstResponder()
        }

        func applyAction(_ action: MarkdownFormatAction) {
            guard let tv = textView, tv.isEditable else { return }
            if currentMode == .markdown {
                applyMarkdownSourceAction(action, in: tv)
                return
            }
            applyRichAction(action, in: tv)
        }

        private func applyMarkdownSourceAction(_ action: MarkdownFormatAction, in tv: UITextView) {
            let result = MarkdownSourceFormatting.apply(action, to: tv.text ?? "", selection: tv.selectedRange)
            isProgrammaticUpdate = true
            tv.attributedText = buildMarkdownSourceAttributed(result.text)
            tv.typingAttributes = markdownSourceAttributes()
            tv.selectedRange = result.selection
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        private func applyRichAction(_ action: MarkdownFormatAction, in tv: UITextView) {
            switch action {
            case .bold:
                toggleInlineTrait(.bold, in: tv)
            case .italic:
                toggleInlineTrait(.italic, in: tv)
            case .strikethrough:
                toggleInlineTrait(.strikethrough, in: tv)
            case .inlineCode:
                toggleInlineTrait(.code, in: tv)
            case .heading(let level):
                let target: MarkdownBlockKind = level == 0 ? .paragraph : .heading(level: level)
                toggleBlockKind(target, in: tv)
            case .bulletList:
                toggleBlockKind(.bulletItem(depth: 0), in: tv)
            case .orderedList:
                toggleBlockKind(.orderedItem(number: 1, depth: 0), in: tv)
            case .taskList:
                toggleBlockKind(.taskItem(checked: false, depth: 0), in: tv)
            case .blockquote:
                toggleBlockKind(.blockquote, in: tv)
            case .codeBlock:
                toggleBlockKind(.codeBlock(language: nil), in: tv)
            case .link(let title, let url):
                insertOrUpdateLink(title: title, url: url, in: tv)
            case .divider:
                insertThematicBreak(in: tv)
            }
        }

        private func toggleInlineTrait(_ trait: MarkdownInlineTraits, in tv: UITextView) {
            let sel = tv.selectedRange
            let storage = tv.textStorage

            if sel.length == 0 {
                var typing = tv.typingAttributes
                let currentRaw = (typing[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                var next = MarkdownInlineTraits(rawValue: currentRaw)
                if next.contains(trait) { next.remove(trait) } else { next.insert(trait) }
                let kind = currentBlockKind(in: tv, at: sel.location)
                let link = typing[.ripulLinkURL] as? String
                tv.typingAttributes = palette.attributes(for: kind, traits: next, link: link)
                refreshActiveFormat()
                return
            }

            let allHaveTrait = rangeHasTrait(trait, in: storage, range: sel)
            isProgrammaticUpdate = true
            storage.beginEditing()
            storage.enumerateAttributes(in: sel, options: []) { attrs, subRange, _ in
                if (attrs[.ripulPrefixMarker] as? NSNumber)?.boolValue == true { return }
                let kind = MarkdownBlockKind.fromAttrToken(attrs[.ripulBlockKind] as? String)
                if kind.isCodeLike || kind == .thematicBreak { return }
                let raw = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                var traits = MarkdownInlineTraits(rawValue: raw)
                if allHaveTrait { traits.remove(trait) } else { traits.insert(trait) }
                let link = attrs[.ripulLinkURL] as? String
                storage.setAttributes(palette.attributes(for: kind, traits: traits, link: link), range: subRange)
            }
            storage.endEditing()
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        private func rangeHasTrait(_ trait: MarkdownInlineTraits, in storage: NSTextStorage, range: NSRange) -> Bool {
            var foundContent = false
            var allHave = true
            storage.enumerateAttributes(in: range, options: []) { attrs, _, stop in
                if (attrs[.ripulPrefixMarker] as? NSNumber)?.boolValue == true { return }
                foundContent = true
                let raw = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                if !MarkdownInlineTraits(rawValue: raw).contains(trait) {
                    allHave = false
                    stop.pointee = true
                }
            }
            return foundContent && allHave
        }

        private func toggleBlockKind(_ target: MarkdownBlockKind, in tv: UITextView) {
            let storage = tv.textStorage
            let ns = storage.string as NSString

            // Empty document: set typingAttributes (and prefix for list items).
            if ns.length == 0 {
                let effective: MarkdownBlockKind = (currentBlockKind(in: tv, at: 0) == target) ? .paragraph : target
                isProgrammaticUpdate = true
                if let prefix = palette.prefixString(for: effective) {
                    storage.beginEditing()
                    storage.insert(NSAttributedString(string: prefix, attributes: palette.prefixAttributes(for: effective)), at: 0)
                    storage.endEditing()
                    tv.selectedRange = NSRange(location: (prefix as NSString).length, length: 0)
                }
                tv.typingAttributes = palette.attributes(for: effective, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return
            }

            let sel = tv.selectedRange
            let safeRange = NSRange(location: min(sel.location, ns.length), length: min(sel.length, max(0, ns.length - min(sel.location, ns.length))))
            let touchedRange = ns.paragraphRange(for: safeRange)

            // Collect all paragraph start locations in selection.
            var paraRanges: [NSRange] = []
            var pos = touchedRange.location
            let limit = max(NSMaxRange(touchedRange), pos)
            if pos == ns.length {
                // Cursor on trailing empty line after `\n`
                let current = currentBlockKind(in: tv, at: pos)
                let nextKind: MarkdownBlockKind = blockKindsMatchFamily(current, target) ? .paragraph : target
                isProgrammaticUpdate = true
                if let prefix = palette.prefixString(for: nextKind) {
                    storage.beginEditing()
                    storage.insert(NSAttributedString(string: prefix, attributes: palette.prefixAttributes(for: nextKind)), at: pos)
                    storage.endEditing()
                    tv.selectedRange = NSRange(location: pos + (prefix as NSString).length, length: 0)
                }
                tv.typingAttributes = palette.attributes(for: nextKind, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return
            }

            while pos < limit {
                let pr = ns.paragraphRange(for: NSRange(location: pos, length: 0))
                paraRanges.append(pr)
                let next = NSMaxRange(pr)
                if next <= pos { break }
                pos = next
            }

            let allMatch = !paraRanges.isEmpty && paraRanges.allSatisfy { pr in
                let existing = MarkdownBlockKind.fromAttrToken(storage.attribute(.ripulBlockKind, at: pr.location, effectiveRange: nil) as? String)
                return blockKindsMatchFamily(existing, target)
            }
            let effectiveTarget: MarkdownBlockKind = allMatch ? .paragraph : target

            isProgrammaticUpdate = true
            storage.beginEditing()
            var deltaBeforeCursor = 0
            let originalCursor = sel.location

            // Iterate backwards so range shifts don't invalidate earlier indices.
            for (idx, pr) in paraRanges.enumerated().reversed() {
                let kindForLine: MarkdownBlockKind
                if case .orderedItem(_, let depth) = effectiveTarget {
                    kindForLine = .orderedItem(number: idx + 1, depth: depth)
                } else {
                    kindForLine = effectiveTarget
                }

                let oldPrefixLen = prefixLength(in: storage, atParagraphStart: pr.location, paragraphLength: pr.length)
                let newPrefix = palette.prefixString(for: kindForLine) ?? ""
                let newPrefixLen = (newPrefix as NSString).length

                if oldPrefixLen > 0 {
                    storage.deleteCharacters(in: NSRange(location: pr.location, length: oldPrefixLen))
                }
                if newPrefixLen > 0 {
                    storage.insert(NSAttributedString(string: newPrefix, attributes: palette.prefixAttributes(for: kindForLine)), at: pr.location)
                }

                let shift = newPrefixLen - oldPrefixLen
                if pr.location <= originalCursor {
                    deltaBeforeCursor += shift
                }

                let updatedBodyStart = pr.location + newPrefixLen
                let updatedBodyLen = max(0, pr.length - oldPrefixLen)
                let updatedBodyRange = NSRange(location: updatedBodyStart, length: updatedBodyLen)
                if updatedBodyRange.length > 0 {
                    restyleBody(in: storage, range: updatedBodyRange, as: kindForLine)
                }
            }

            storage.endEditing()
            renumberOrderedLists(in: storage)
            let nextLoc = min(max(0, originalCursor + deltaBeforeCursor), storage.length)
            tv.selectedRange = NSRange(location: nextLoc, length: 0)
            tv.typingAttributes = palette.attributes(for: effectiveTarget, traits: [], link: nil)
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        private func blockKindsMatchFamily(_ a: MarkdownBlockKind, _ b: MarkdownBlockKind) -> Bool {
            switch (a, b) {
            case (.paragraph, .paragraph): return true
            case (.heading(let l1), .heading(let l2)): return l1 == l2
            case (.bulletItem, .bulletItem): return true
            case (.orderedItem, .orderedItem): return true
            case (.taskItem, .taskItem): return true
            case (.blockquote, .blockquote): return true
            case (.codeBlock, .codeBlock): return true
            default: return false
            }
        }

        private func restyleBody(in storage: NSTextStorage, range: NSRange, as kind: MarkdownBlockKind) {
            storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
                let raw = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                let traits = kind.isCodeLike ? [] : MarkdownInlineTraits(rawValue: raw)
                let link = kind.isCodeLike ? nil : (attrs[.ripulLinkURL] as? String)
                storage.setAttributes(palette.attributes(for: kind, traits: traits, link: link), range: subRange)
            }
        }

        private func insertOrUpdateLink(title: String, url: String, in tv: UITextView) {
            let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            let storage = tv.textStorage
            let sel = tv.selectedRange
            let kind = currentBlockKind(in: tv, at: sel.location)

            isProgrammaticUpdate = true
            storage.beginEditing()
            if cleanURL.isEmpty {
                // Remove link from selected range (or caret word/link run).
                if sel.length > 0 {
                    storage.enumerateAttributes(in: sel, options: []) { attrs, subRange, _ in
                        let raw = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                        storage.setAttributes(palette.attributes(for: kind, traits: MarkdownInlineTraits(rawValue: raw), link: nil), range: subRange)
                    }
                }
            } else {
                let display = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanURL : title.trimmingCharacters(in: .whitespacesAndNewlines)
                let attrs = palette.attributes(for: kind, traits: [], link: cleanURL)
                storage.replaceCharacters(in: sel, with: NSAttributedString(string: display, attributes: attrs))
                let after = sel.location + (display as NSString).length
                storage.endEditing()
                tv.selectedRange = NSRange(location: after, length: 0)
                tv.typingAttributes = palette.attributes(for: kind, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return
            }
            storage.endEditing()
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        private func insertThematicBreak(in tv: UITextView) {
            let storage = tv.textStorage
            let sel = tv.selectedRange
            let ns = storage.string as NSString
            let needsLeadingNewline = sel.location > 0 && ns.character(at: sel.location - 1) != 10

            let insert = NSMutableAttributedString()
            if needsLeadingNewline {
                insert.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: .paragraph, traits: [], link: nil)))
            }
            insert.append(NSAttributedString(string: "\u{00A0}", attributes: palette.attributes(for: .thematicBreak, traits: [], link: nil)))
            insert.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: .thematicBreak, traits: [], link: nil)))

            isProgrammaticUpdate = true
            storage.beginEditing()
            storage.replaceCharacters(in: sel, with: insert)
            storage.endEditing()
            tv.selectedRange = NSRange(location: sel.location + insert.length, length: 0)
            tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        func insertTemplate(_ template: BugDescriptionTemplate) {
            let current = extractMarkdownFromTextView().trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = current.isEmpty ? template.markdown : "\(current)\n\n\(template.markdown)"
            reloadFromExternalMarkdown(combined)
            if parent.markdown != combined {
                parent.markdown = combined
            }
            if let tv = textView {
                tv.becomeFirstResponder()
                tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
            }
        }

        // MARK: - Smart Paste

        func handleCustomPaste() -> Bool {
            guard currentMode == .rich, let tv = textView, let pasted = UIPasteboard.general.string, !pasted.isEmpty else {
                return false
            }
            // Only rich-parse pasted text if it contains clear Markdown block or inline structure.
            let looksMarkdown = pasted.contains("\n# ") || pasted.hasPrefix("# ")
                || pasted.contains("## ") || pasted.contains("**")
                || pasted.contains("```") || pasted.contains("\n- ") || pasted.hasPrefix("- ")
                || pasted.contains("- [ ] ") || pasted.contains("- [x] ")
                || pasted.contains("](")
            guard looksMarkdown else { return false }

            let blocks = MarkdownRichDocument.parse(pasted)
            guard !blocks.isEmpty else { return false }
            let rich = buildAttributedString(from: blocks)
            let sel = tv.selectedRange
            isProgrammaticUpdate = true
            tv.textStorage.beginEditing()
            tv.textStorage.replaceCharacters(in: sel, with: rich)
            tv.textStorage.endEditing()
            tv.selectedRange = NSRange(location: sel.location + rich.length, length: 0)
            isProgrammaticUpdate = false
            syncMarkdownBinding()
            return true
        }

        // MARK: - Interactive Checkbox Tap

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard currentMode == .rich, let tv = textView, tv.isEditable else { return }
            let location = recognizer.location(in: tv)
            let containerPoint = CGPoint(
                x: location.x - tv.textContainerInset.left,
                y: location.y - tv.textContainerInset.top
            )
            var fraction: CGFloat = 0
            let charIdx = tv.layoutManager.characterIndex(
                for: containerPoint,
                in: tv.textContainer,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            let storage = tv.textStorage
            guard charIdx < storage.length else { return }
            guard (storage.attribute(.ripulPrefixMarker, at: charIdx, effectiveRange: nil) as? NSNumber)?.boolValue == true else {
                return
            }
            let ns = storage.string as NSString
            let paraRange = ns.paragraphRange(for: NSRange(location: charIdx, length: 0))
            let token = storage.attribute(.ripulBlockKind, at: paraRange.location, effectiveRange: nil) as? String
            guard case .taskItem(let checked, let depth) = MarkdownBlockKind.fromAttrToken(token) else { return }

            let nextKind = MarkdownBlockKind.taskItem(checked: !checked, depth: depth)
            let oldPrefixLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
            let newPrefix = palette.prefixString(for: nextKind) ?? "☐ "
            let newPrefixLen = (newPrefix as NSString).length

            isProgrammaticUpdate = true
            storage.beginEditing()
            storage.replaceCharacters(
                in: NSRange(location: paraRange.location, length: oldPrefixLen),
                with: NSAttributedString(string: newPrefix, attributes: palette.prefixAttributes(for: nextKind))
            )
            let bodyStart = paraRange.location + newPrefixLen
            let bodyLen = max(0, paraRange.length - oldPrefixLen)
            if bodyLen > 0 {
                restyleBody(in: storage, range: NSRange(location: bodyStart, length: bodyLen), as: nextKind)
            }
            storage.endEditing()
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        // MARK: - UITextViewDelegate

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.controller.isFocused = true
            refreshActiveFormat()
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.controller.isFocused = false
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isProgrammaticUpdate else { return }
            if currentMode == .rich {
                nudgeCaretPastPrefixIfNeeded(in: textView)
            }
            refreshActiveFormat()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard currentMode == .rich, !isProgrammaticUpdate else { return true }

            let storage = textView.textStorage
            let ns = storage.string as NSString

            // 1. Smart Enter / Return handling.
            if text == "\n" && range.length == 0 {
                return handleReturn(in: textView, at: range.location)
            }

            // 2. Smart Backspace at start of a formatted block (exits list/heading/quote cleanly).
            if text.isEmpty && range.length == 1 {
                if handleBackspace(in: textView, deletingRange: range, ns: ns) {
                    return false
                }
            }

            // 3. Smart Tab to indent a list item.
            if text == "\t" && range.length == 0 {
                if handleTabIndent(in: textView, at: range.location) {
                    return false
                }
            }

            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isProgrammaticUpdate else { return }
            if currentMode == .rich {
                applyLiveMarkdownShortcutsIfMatched(in: textView)
            }
            syncMarkdownBinding()
        }

        // MARK: - Smart Editing Handlers

        private func handleReturn(in tv: UITextView, at location: Int) -> Bool {
            let storage = tv.textStorage
            let ns = storage.string as NSString
            guard location <= ns.length else { return true }

            let paraRange: NSRange
            if ns.length == 0 || location == ns.length && (ns.length == 0 || ns.character(at: ns.length - 1) == 10) {
                paraRange = NSRange(location: location, length: 0)
            } else {
                paraRange = ns.paragraphRange(for: NSRange(location: min(location, ns.length - 1), length: 0))
            }

            let kind = currentBlockKind(in: tv, at: paraRange.location)
            let prefLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
            let rawLine = paraRange.length > 0 ? ns.substring(with: paraRange) : ""
            let lineWithoutNewline = rawLine.hasSuffix("\n") ? String(rawLine.dropLast()) : rawLine
            let bodyText = prefLen <= (lineWithoutNewline as NSString).length
                ? (lineWithoutNewline as NSString).substring(from: prefLen)
                : ""

            // Block shortcut triggers on Return: `---` -> divider, ```` ```lang ```` -> code block.
            if kind == .paragraph {
                let trimmed = bodyText.trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "***" {
                    let replaceRange = NSRange(location: paraRange.location, length: (lineWithoutNewline as NSString).length)
                    let insert = NSMutableAttributedString()
                    insert.append(NSAttributedString(string: "\u{00A0}", attributes: palette.attributes(for: .thematicBreak, traits: [], link: nil)))
                    insert.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: .thematicBreak, traits: [], link: nil)))
                    isProgrammaticUpdate = true
                    storage.beginEditing()
                    storage.replaceCharacters(in: replaceRange, with: insert)
                    storage.endEditing()
                    tv.selectedRange = NSRange(location: paraRange.location + insert.length, length: 0)
                    tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
                    isProgrammaticUpdate = false
                    syncMarkdownBinding()
                    return false
                }
                if trimmed.hasPrefix("```") {
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    let codeKind = MarkdownBlockKind.codeBlock(language: lang.isEmpty ? nil : lang)
                    let replaceRange = NSRange(location: paraRange.location, length: (lineWithoutNewline as NSString).length)
                    isProgrammaticUpdate = true
                    storage.beginEditing()
                    storage.replaceCharacters(in: replaceRange, with: "")
                    storage.endEditing()
                    tv.selectedRange = NSRange(location: paraRange.location, length: 0)
                    tv.typingAttributes = palette.attributes(for: codeKind, traits: [], link: nil)
                    isProgrammaticUpdate = false
                    syncMarkdownBinding()
                    return false
                }
            }

            // Return on heading -> start a normal paragraph next.
            if case .heading = kind {
                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.insert(NSAttributedString(string: "\n", attributes: palette.attributes(for: kind, traits: [], link: nil)), at: location)
                storage.endEditing()
                tv.selectedRange = NSRange(location: location + 1, length: 0)
                tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return false
            }

            // Return on code block: empty line exits code block; non-empty stays inside code block.
            if case .codeBlock = kind {
                if bodyText.trimmingCharacters(in: .whitespaces).isEmpty && paraRange.location > 0 {
                    isProgrammaticUpdate = true
                    tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
                    if paraRange.length > 0 {
                        storage.beginEditing()
                        restyleBody(in: storage, range: paraRange, as: .paragraph)
                        storage.endEditing()
                    }
                    isProgrammaticUpdate = false
                    syncMarkdownBinding()
                    return false
                }
                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.insert(NSAttributedString(string: "\n", attributes: palette.attributes(for: kind, traits: [], link: nil)), at: location)
                storage.endEditing()
                tv.selectedRange = NSRange(location: location + 1, length: 0)
                tv.typingAttributes = palette.attributes(for: kind, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return false
            }

            // Return on blockquote: empty quote exits to paragraph.
            if kind == .blockquote {
                if bodyText.trimmingCharacters(in: .whitespaces).isEmpty {
                    convertParagraphToPlain(in: tv, paraRange: paraRange, oldPrefixLen: 0)
                    return false
                }
                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.insert(NSAttributedString(string: "\n", attributes: palette.attributes(for: .blockquote, traits: [], link: nil)), at: location)
                storage.endEditing()
                tv.selectedRange = NSRange(location: location + 1, length: 0)
                tv.typingAttributes = palette.attributes(for: .blockquote, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return false
            }

            // Return on list item: empty exits list; non-empty continues list!
            if kind.isListItem {
                if bodyText.trimmingCharacters(in: .whitespaces).isEmpty {
                    convertParagraphToPlain(in: tv, paraRange: paraRange, oldPrefixLen: prefLen)
                    return false
                }
                let nextKind: MarkdownBlockKind
                switch kind {
                case .bulletItem(let depth): nextKind = .bulletItem(depth: depth)
                case .orderedItem(let number, let depth): nextKind = .orderedItem(number: number + 1, depth: depth)
                case .taskItem(_, let depth): nextKind = .taskItem(checked: false, depth: depth)
                default: nextKind = .paragraph
                }
                let nextPrefix = palette.prefixString(for: nextKind) ?? ""
                let insert = NSMutableAttributedString()
                insert.append(NSAttributedString(string: "\n", attributes: palette.attributes(for: kind, traits: [], link: nil)))
                insert.append(NSAttributedString(string: nextPrefix, attributes: palette.prefixAttributes(for: nextKind)))

                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.insert(insert, at: location)
                storage.endEditing()
                renumberOrderedLists(in: storage)
                tv.selectedRange = NSRange(location: location + insert.length, length: 0)
                tv.typingAttributes = palette.attributes(for: nextKind, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return false
            }

            return true
        }

        private func handleBackspace(in tv: UITextView, deletingRange range: NSRange, ns: NSString) -> Bool {
            let storage = tv.textStorage
            guard range.location < ns.length else { return false }

            // If deleting into a prefix marker, exit the list item to plain paragraph!
            if (storage.attribute(.ripulPrefixMarker, at: range.location, effectiveRange: nil) as? NSNumber)?.boolValue == true {
                let paraRange = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
                let prefLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
                convertParagraphToPlain(in: tv, paraRange: paraRange, oldPrefixLen: prefLen)
                return true
            }

            // If deleting a thematic break placeholder, delete the entire HR line cleanly.
            let token = storage.attribute(.ripulBlockKind, at: range.location, effectiveRange: nil) as? String
            if MarkdownBlockKind.fromAttrToken(token) == .thematicBreak {
                let paraRange = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.deleteCharacters(in: paraRange)
                storage.endEditing()
                tv.selectedRange = NSRange(location: paraRange.location, length: 0)
                tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
                isProgrammaticUpdate = false
                syncMarkdownBinding()
                return true
            }

            return false
        }

        private func handleTabIndent(in tv: UITextView, at location: Int) -> Bool {
            let storage = tv.textStorage
            let ns = storage.string as NSString
            guard location <= ns.length, ns.length > 0 else { return false }
            let lookup = min(location, ns.length - 1)
            let paraRange = ns.paragraphRange(for: NSRange(location: lookup, length: 0))
            let kind = currentBlockKind(in: tv, at: paraRange.location)
            let nextKind: MarkdownBlockKind
            switch kind {
            case .bulletItem(let d): nextKind = .bulletItem(depth: min(d + 1, 3))
            case .orderedItem(let n, let d): nextKind = .orderedItem(number: n, depth: min(d + 1, 3))
            case .taskItem(let c, let d): nextKind = .taskItem(checked: c, depth: min(d + 1, 3))
            default: return false
            }
            let prefLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
            let newPrefix = palette.prefixString(for: nextKind) ?? ""
            let newPrefixLen = (newPrefix as NSString).length

            isProgrammaticUpdate = true
            storage.beginEditing()
            storage.replaceCharacters(
                in: NSRange(location: paraRange.location, length: prefLen),
                with: NSAttributedString(string: newPrefix, attributes: palette.prefixAttributes(for: nextKind))
            )
            let bodyStart = paraRange.location + newPrefixLen
            let bodyLen = max(0, paraRange.length - prefLen)
            if bodyLen > 0 {
                restyleBody(in: storage, range: NSRange(location: bodyStart, length: bodyLen), as: nextKind)
            }
            storage.endEditing()
            renumberOrderedLists(in: storage)
            tv.selectedRange = NSRange(location: min(location + (newPrefixLen - prefLen), storage.length), length: 0)
            isProgrammaticUpdate = false
            syncMarkdownBinding()
            return true
        }

        private func convertParagraphToPlain(in tv: UITextView, paraRange: NSRange, oldPrefixLen: Int) {
            let storage = tv.textStorage
            isProgrammaticUpdate = true
            storage.beginEditing()
            if oldPrefixLen > 0 {
                storage.deleteCharacters(in: NSRange(location: paraRange.location, length: oldPrefixLen))
            }
            let remainingLen = max(0, paraRange.length - oldPrefixLen)
            if remainingLen > 0 {
                restyleBody(in: storage, range: NSRange(location: paraRange.location, length: remainingLen), as: .paragraph)
            }
            storage.endEditing()
            renumberOrderedLists(in: storage)
            tv.selectedRange = NSRange(location: paraRange.location, length: 0)
            tv.typingAttributes = palette.attributes(for: .paragraph, traits: [], link: nil)
            isProgrammaticUpdate = false
            syncMarkdownBinding()
        }

        private func applyLiveMarkdownShortcutsIfMatched(in tv: UITextView) {
            let sel = tv.selectedRange
            guard sel.length == 0, sel.location > 0 else { return }
            let storage = tv.textStorage
            let ns = storage.string as NSString
            guard sel.location <= ns.length else { return }

            let paraRange = ns.paragraphRange(for: NSRange(location: sel.location - 1, length: 0))
            let kind = currentBlockKind(in: tv, at: paraRange.location)
            guard !kind.isCodeLike && kind != .thematicBreak else { return }

            let offsetInPara = sel.location - paraRange.location
            let typedPrefix = ns.substring(with: NSRange(location: paraRange.location, length: offsetInPara))

            // 1. Block-start shortcuts (triggered on trailing space when current block is plain paragraph).
            if kind == .paragraph {
                let blockShortcut: MarkdownBlockKind?
                switch typedPrefix {
                case "# ": blockShortcut = .heading(level: 1)
                case "## ": blockShortcut = .heading(level: 2)
                case "### ": blockShortcut = .heading(level: 3)
                case "- ", "* ": blockShortcut = .bulletItem(depth: 0)
                case "1. ": blockShortcut = .orderedItem(number: 1, depth: 0)
                case "[] ", "[ ] ", "- [ ] ": blockShortcut = .taskItem(checked: false, depth: 0)
                case "[x] ", "[X] ", "- [x] ": blockShortcut = .taskItem(checked: true, depth: 0)
                case "> ": blockShortcut = .blockquote
                default: blockShortcut = nil
                }

                if let targetKind = blockShortcut {
                    let triggerLen = (typedPrefix as NSString).length
                    let newPrefix = palette.prefixString(for: targetKind) ?? ""
                    let newPrefixLen = (newPrefix as NSString).length

                    isProgrammaticUpdate = true
                    storage.beginEditing()
                    storage.deleteCharacters(in: NSRange(location: paraRange.location, length: triggerLen))
                    if newPrefixLen > 0 {
                        storage.insert(NSAttributedString(string: newPrefix, attributes: palette.prefixAttributes(for: targetKind)), at: paraRange.location)
                    }
                    let restLen = max(0, paraRange.length - triggerLen)
                    if restLen > 0 {
                        restyleBody(in: storage, range: NSRange(location: paraRange.location + newPrefixLen, length: restLen), as: targetKind)
                    }
                    storage.endEditing()
                    renumberOrderedLists(in: storage)
                    tv.selectedRange = NSRange(location: paraRange.location + newPrefixLen, length: 0)
                    tv.typingAttributes = palette.attributes(for: targetKind, traits: [], link: nil)
                    isProgrammaticUpdate = false
                    return
                }
            }

            // 2. Inline shortcuts triggered on trailing space (`**bold** `, `*italic* `, `~~strike~~ `, `` `code` ``).
            guard typedPrefix.hasSuffix(" ") else { return }
            let withoutSpace = String(typedPrefix.dropLast())
            let patterns: [(delim: String, trait: MarkdownInlineTraits)] = [
                ("**", .bold),
                ("~~", .strikethrough),
                ("`", .code),
                ("*", .italic),
            ]

            for (delim, trait) in patterns {
                guard withoutSpace.hasSuffix(delim) else { continue }
                let beforeClose = String(withoutSpace.dropLast(delim.count))
                guard !beforeClose.isEmpty else { continue }
                guard let openRange = beforeClose.range(of: delim, options: .backwards) else { continue }
                let inner = String(beforeClose[openRange.upperBound...])
                guard !inner.isEmpty,
                      !inner.hasPrefix(" "),
                      !inner.hasSuffix(" "),
                      !inner.contains("\n") else { continue }
                // Avoid matching single `*` inside `**`
                if delim == "*", openRange.lowerBound > beforeClose.startIndex {
                    let prevChar = beforeClose[beforeClose.index(before: openRange.lowerBound)]
                    if prevChar == "*" { continue }
                }

                let fullToken = delim + inner + delim + " "
                let fullTokenLen = (fullToken as NSString).length
                let startLoc = sel.location - fullTokenLen
                guard startLoc >= paraRange.location else { continue }

                let replaceRange = NSRange(location: startLoc, length: fullTokenLen)
                let styled = NSMutableAttributedString(string: inner, attributes: palette.attributes(for: kind, traits: [trait], link: nil))
                styled.append(NSAttributedString(string: " ", attributes: palette.attributes(for: kind, traits: [], link: nil)))

                isProgrammaticUpdate = true
                storage.beginEditing()
                storage.replaceCharacters(in: replaceRange, with: styled)
                storage.endEditing()
                tv.selectedRange = NSRange(location: startLoc + styled.length, length: 0)
                tv.typingAttributes = palette.attributes(for: kind, traits: [], link: nil)
                isProgrammaticUpdate = false
                return
            }
        }

        // MARK: - Helpers

        private func nudgeCaretPastPrefixIfNeeded(in tv: UITextView) {
            let sel = tv.selectedRange
            guard sel.length == 0 else { return }
            let storage = tv.textStorage
            guard sel.location < storage.length else { return }
            guard (storage.attribute(.ripulPrefixMarker, at: sel.location, effectiveRange: nil) as? NSNumber)?.boolValue == true else {
                return
            }
            let ns = storage.string as NSString
            let paraRange = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
            let prefLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
            let target = min(paraRange.location + prefLen, storage.length)
            if target != sel.location {
                isProgrammaticUpdate = true
                tv.selectedRange = NSRange(location: target, length: 0)
                isProgrammaticUpdate = false
            }
        }

        private func prefixLength(in storage: NSTextStorage, atParagraphStart start: Int, paragraphLength: Int) -> Int {
            guard start < storage.length, paragraphLength > 0 else { return 0 }
            var effective = NSRange(location: 0, length: 0)
            guard (storage.attribute(.ripulPrefixMarker, at: start, effectiveRange: &effective) as? NSNumber)?.boolValue == true else {
                return 0
            }
            return min(NSMaxRange(effective) - start, paragraphLength)
        }

        private func currentBlockKind(in tv: UITextView, at location: Int) -> MarkdownBlockKind {
            let storage = tv.textStorage
            if storage.length == 0 {
                return MarkdownBlockKind.fromAttrToken(tv.typingAttributes[.ripulBlockKind] as? String)
            }
            let ns = storage.string as NSString
            if location == storage.length && ns.character(at: storage.length - 1) == 10 {
                return MarkdownBlockKind.fromAttrToken(tv.typingAttributes[.ripulBlockKind] as? String)
            }
            let safeLoc = min(max(0, location), storage.length - 1)
            let paraRange = ns.paragraphRange(for: NSRange(location: safeLoc, length: 0))
            let token = storage.attribute(.ripulBlockKind, at: paraRange.location, effectiveRange: nil) as? String
            return MarkdownBlockKind.fromAttrToken(token)
        }

        private func renumberOrderedLists(in storage: NSTextStorage) {
            let ns = storage.string as NSString
            guard ns.length > 0 else { return }

            var counters: [Int: Int] = [:]
            var replacements: [(range: NSRange, text: String, kind: MarkdownBlockKind)] = []
            var pos = 0

            while pos < ns.length {
                let paraRange = ns.paragraphRange(for: NSRange(location: pos, length: 0))
                let token = storage.attribute(.ripulBlockKind, at: paraRange.location, effectiveRange: nil) as? String
                let kind = MarkdownBlockKind.fromAttrToken(token)
                switch kind {
                case .orderedItem(_, let depth):
                    counters = counters.filter { $0.key <= depth }
                    let nextNum = (counters[depth] ?? 0) + 1
                    counters[depth] = nextNum
                    let updatedKind = MarkdownBlockKind.orderedItem(number: nextNum, depth: depth)
                    let prefLen = prefixLength(in: storage, atParagraphStart: paraRange.location, paragraphLength: paraRange.length)
                    let expected = palette.prefixString(for: updatedKind) ?? "\(nextNum). "
                    let existing = prefLen > 0 ? ns.substring(with: NSRange(location: paraRange.location, length: prefLen)) : ""
                    if existing != expected || updatedKind != kind {
                        replacements.append((NSRange(location: paraRange.location, length: prefLen), expected, updatedKind))
                    }
                case .bulletItem(let depth), .taskItem(_, let depth):
                    counters = counters.filter { $0.key < depth }
                default:
                    counters.removeAll()
                }
                let next = NSMaxRange(paraRange)
                if next <= pos { break }
                pos = next
            }

            guard !replacements.isEmpty else { return }
            storage.beginEditing()
            for rep in replacements.reversed() {
                storage.replaceCharacters(
                    in: rep.range,
                    with: NSAttributedString(string: rep.text, attributes: palette.prefixAttributes(for: rep.kind))
                )
            }
            storage.endEditing()
        }

        private func refreshActiveFormat() {
            guard let tv = textView else { return }
            var format = RipulMarkdownActiveFormat()
            format.canUndo = tv.undoManager?.canUndo ?? false
            format.canRedo = tv.undoManager?.canRedo ?? false

            if currentMode == .rich {
                let sel = tv.selectedRange
                format.blockKind = currentBlockKind(in: tv, at: sel.location)
                if sel.length == 0 {
                    let raw = (tv.typingAttributes[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                    format.traits = MarkdownInlineTraits(rawValue: raw)
                    format.linkURL = tv.typingAttributes[.ripulLinkURL] as? String
                } else if sel.location < tv.textStorage.length {
                    let attrs = tv.textStorage.attributes(at: sel.location, effectiveRange: nil)
                    let raw = (attrs[.ripulInlineTraits] as? NSNumber)?.uint8Value ?? 0
                    format.traits = MarkdownInlineTraits(rawValue: raw)
                    format.linkURL = attrs[.ripulLinkURL] as? String
                }
            }

            if parent.controller.activeFormat != format {
                parent.controller.activeFormat = format
            }
        }
    }
}

// MARK: - Public SwiftUI WYSIWYG Markdown Editor

/// Native WYSIWYG Markdown editor for iPhone, iPad, and Mac Catalyst with a docked formatting
/// toolbar, active-style indicators, live Markdown shortcuts, clickable checklists, quick templates,
/// hardware keyboard shortcuts (`⌘B`/`⌘I`/`⌘E`/`⌘K`), and seamless `Rich` / `MD` mode switching.
@available(iOS 26.0, *)
public struct RipulMarkdownEditor: View {
    @Binding public var text: String
    public var placeholder: String
    public var minHeight: CGFloat
    public var maxHeight: CGFloat
    public var maxCharacters: Int?
    public var compact: Bool
    public var showTemplates: Bool
    public var isDisabled: Bool
    public var identifier: String

    @StateObject private var controller = RipulMarkdownEditorController()
    @State private var mode: RipulMarkdownEditorMode = .rich
    @State private var measuredHeight: CGFloat
    @State private var showingLinkAlert = false
    @State private var linkTitleDraft = ""
    @State private var linkURLDraft = ""

    public init(
        text: Binding<String>,
        placeholder: String = "Write details, steps to reproduce, or expected vs actual…",
        minHeight: CGFloat = 180,
        maxHeight: CGFloat = 420,
        maxCharacters: Int? = 8000,
        compact: Bool = false,
        showTemplates: Bool = true,
        isDisabled: Bool = false,
        identifier: String = "RipulMarkdownEditor"
    ) {
        self._text = text
        self.placeholder = placeholder
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.maxCharacters = maxCharacters
        self.compact = compact
        self.showTemplates = showTemplates
        self.isDisabled = isDisabled
        self.identifier = identifier
        self._measuredHeight = State(initialValue: minHeight)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbarRow
            Divider()

            ZStack(alignment: .topLeading) {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !controller.isFocused {
                    Text(placeholder)
                        .font(.ripul(compact ? .subheadline : .body))
                        .foregroundStyle(.ripul(.textTertiary))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .allowsHitTesting(false)
                }

                RipulMarkdownEditorView(
                    markdown: $text,
                    mode: $mode,
                    measuredHeight: $measuredHeight,
                    controller: controller,
                    placeholder: placeholder,
                    compact: compact,
                    minHeight: minHeight,
                    maxHeight: maxHeight,
                    isDisabled: isDisabled,
                    accessibilityIdentifier: "\(identifier).textView",
                    onRequestLink: openLinkPrompt
                )
                .frame(height: max(minHeight, measuredHeight))
            }

            if showFooter {
                Divider()
                footerRow
            }
        }
        .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    controller.isFocused ? Color.accentColor.opacity(0.6) : Color.ripul(.separator).opacity(0.75),
                    lineWidth: controller.isFocused ? 1.5 : 1
                )
        }
        .keyboardDoneButton(when: controller.isFocused) {
            controller.dismissKeyboard()
        }
        .alert("Insert Link", isPresented: $showingLinkAlert) {
            TextField("Link text (optional)", text: $linkTitleDraft)
            TextField("https://example.com", text: $linkURLDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Apply") {
                controller.apply(.link(title: linkTitleDraft, url: linkURLDraft))
            }
            if controller.activeFormat.linkURL != nil {
                Button("Remove Link", role: .destructive) {
                    controller.apply(.link(title: "", url: ""))
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Add a clickable link to your description.")
        }
        .uiKitIdentifier(identifier)
    }

    private var toolbarRow: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    headingMenu
                    toolbarDivider
                    formatButton(
                        icon: "bold",
                        label: "Bold",
                        active: mode == .rich && controller.activeFormat.traits.contains(.bold)
                    ) { controller.apply(.bold) }
                    formatButton(
                        icon: "italic",
                        label: "Italic",
                        active: mode == .rich && controller.activeFormat.traits.contains(.italic)
                    ) { controller.apply(.italic) }
                    formatButton(
                        icon: "strikethrough",
                        label: "Strikethrough",
                        active: mode == .rich && controller.activeFormat.traits.contains(.strikethrough)
                    ) { controller.apply(.strikethrough) }
                    formatButton(
                        icon: "chevron.left.forwardslash.chevron.right",
                        label: "Inline Code",
                        active: mode == .rich && controller.activeFormat.traits.contains(.code)
                    ) { controller.apply(.inlineCode) }

                    toolbarDivider

                    formatButton(
                        icon: "list.bullet",
                        label: "Bullet List",
                        active: mode == .rich && {
                            if case .bulletItem = controller.activeFormat.blockKind { return true }
                            return false
                        }()
                    ) { controller.apply(.bulletList) }
                    formatButton(
                        icon: "list.number",
                        label: "Numbered List",
                        active: mode == .rich && {
                            if case .orderedItem = controller.activeFormat.blockKind { return true }
                            return false
                        }()
                    ) { controller.apply(.orderedList) }
                    formatButton(
                        icon: "checklist",
                        label: "Checklist",
                        active: mode == .rich && {
                            if case .taskItem = controller.activeFormat.blockKind { return true }
                            return false
                        }()
                    ) { controller.apply(.taskList) }

                    toolbarDivider

                    formatButton(
                        icon: "text.quote",
                        label: "Quote",
                        active: mode == .rich && controller.activeFormat.blockKind == .blockquote
                    ) { controller.apply(.blockquote) }
                    formatButton(
                        icon: "curlybraces.square",
                        label: "Code Block",
                        active: mode == .rich && {
                            if case .codeBlock = controller.activeFormat.blockKind { return true }
                            return false
                        }()
                    ) { controller.apply(.codeBlock) }
                    formatButton(
                        icon: "link",
                        label: "Link",
                        active: mode == .rich && controller.activeFormat.linkURL != nil
                    ) { openLinkPrompt() }
                    formatButton(
                        icon: "minus",
                        label: "Divider",
                        active: false
                    ) { controller.apply(.divider) }

                    if showTemplates {
                        toolbarDivider
                        templateMenu
                    }
                }
                .padding(.vertical, 5)
            }
            .disabled(isDisabled)

            modeToggle
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    private var headingMenu: some View {
        let activeLevel = mode == .rich ? controller.activeFormat.blockKind.headingLevel : nil
        return RipulMenu {
            Button("Body Text") { controller.apply(.heading(0)) }
            Button("Heading 1") { controller.apply(.heading(1)) }
            Button("Heading 2") { controller.apply(.heading(2)) }
            Button("Heading 3") { controller.apply(.heading(3)) }
        } label: {
            HStack(spacing: 2) {
                Text(activeLevel.map { "H\($0)" } ?? "H")
                    .font(.ripul(.caption, weight: .bold))
                Image(systemName: "chevron.down")
                    .font(.ripulIcon(size: 8, weight: .semibold))
            }
            .foregroundStyle(activeLevel != nil ? Color.accentColor : Color.ripul(.textSecondary))
            .padding(.horizontal, 7)
            .frame(height: 28)
            .background(
                activeLevel != nil ? Color.accentColor.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .accessibilityLabel("Heading Style")
        .uiKitIdentifier("\(identifier).heading")
    }

    private var templateMenu: some View {
        RipulMenu {
            ForEach(BugDescriptionTemplate.allCases) { tmpl in
                Button {
                    controller.insertTemplate(tmpl)
                } label: {
                    Label(tmpl.label, systemImage: tmpl.icon)
                }
            }
        } label: {
            Label("Template", systemImage: "doc.badge.plus")
                .font(.ripul(.caption, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 7)
                .frame(height: 28)
        }
        .accessibilityLabel("Insert Template")
        .uiKitIdentifier("\(identifier).template")
    }

    private var modeToggle: some View {
        HStack(spacing: 1) {
            ForEach(RipulMarkdownEditorMode.allCases, id: \.self) { m in
                let selected = mode == m
                Button {
                    guard mode != m else { return }
                    mode = m
                } label: {
                    Text(m.label)
                        .font(.ripul(.caption2, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.ripul(.text) : Color.ripul(.textSecondary))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            selected ? Color.ripul(.surface) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("\(identifier).mode.\(m.rawValue)")
            }
        }
        .padding(2)
        .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func formatButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.ripulIcon(size: 13, weight: active ? .bold : .medium))
                .foregroundStyle(active ? Color.accentColor : Color.ripul(.textSecondary))
                .frame(width: 28, height: 28)
                .background(
                    active ? Color.accentColor.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .uiKitIdentifier("\(identifier).btn.\(label)")
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.ripul(.separator).opacity(0.7))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private var showFooter: Bool {
        !compact || (maxCharacters != nil && text.count > Int(Double(maxCharacters!) * 0.75))
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            Text(mode == .rich ? "WYSIWYG · supports Markdown shortcuts (#, -, [], **)" : "Raw GitHub-Flavored Markdown")
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textTertiary))
                .lineLimit(1)
            Spacer()
            if let limit = maxCharacters {
                let over = text.count > limit
                Text("\(text.count.formatted()) / \(limit.formatted())")
                    .font(.ripul(.caption2, weight: over ? .semibold : .regular, family: .code))
                    .foregroundStyle(over ? Color.ripul(.danger) : Color.ripul(.textTertiary))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func openLinkPrompt() {
        linkTitleDraft = controller.selectedPlainText()
        linkURLDraft = controller.activeFormat.linkURL ?? "https://"
        showingLinkAlert = true
    }
}
#endif
