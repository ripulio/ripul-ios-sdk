#if canImport(UIKit)
import CoreText
import SwiftUI
import UIKit

/// A code block's text laid out with Core Text and drawn by a view of its own, instead of one
/// SwiftUI `Text` of up to 80 highlighted lines (`textDrawnOffMain`, stage 3a of
/// `docs/plans/chat-text-measured-off-main.md`). The block's toolbar, horizontal scroll, Copy and
/// Show more stay `NativeToolCodeBlock`'s. On a Mac a 30-line block's text took 0.75 ms of the block's
/// 1.62 ms first layout, and the same lines as Core Text 0.13 ms (23 November 2026).
///
/// Each source line is one `CTLine`, or, when the block wraps, as many as its width needs. Lines are
/// as tall as SwiftUI makes them (`NativeChatDrawnText.lineHeight(of:)`) with no spacing between, as
/// the `Text` has none. Highlighted spans carry their fixed colour; the rest takes the text colour
/// when drawn, so one layout serves light and dark until the highlight for the other arrives.
enum NativeDrawnCode {
    final class Layout: @unchecked Sendable {
        struct Line {
            let line: CTLine
            let baseline: CGFloat
            let top: CGFloat
            let bottom: CGFloat
        }

        let lines: [Line]
        let height: CGFloat
        /// The widest source line unwrapped, for the scroll's width and the Wrap switch, whether or
        /// not this layout wraps.
        let unwrappedWidth: CGFloat
        let wrapWidth: CGFloat?

        init(lines: [Line], height: CGFloat, unwrappedWidth: CGFloat, wrapWidth: CGFloat?) {
            self.lines = lines
            self.height = height
            self.unwrappedWidth = unwrappedWidth
            self.wrapWidth = wrapWidth
        }

        var cost: Int { lines.count * 400 }
    }

    /// Wider or larger than a layer's backing store can hold safely (16,384 px at 3x is 5,461 pt, and
    /// area costs memory): such a block stays a `Text`.
    static func fits(_ layout: Layout) -> Bool {
        layout.unwrappedWidth <= 4_096 && layout.unwrappedWidth * layout.height <= 1_500_000
    }

    /// The code face at callout size for a Dynamic Type size, as `.ripul(.callout, family: .code)`.
    /// With the system's code face that is SwiftUI's `.system(.callout, design: .monospaced)`, a
    /// text-style font, which carries its style's leading: lines 21 pt apart at 16 pt, where a
    /// fixed-size font's are 19 (measured on Mac Catalyst, 23 November 2026). So it is made from the
    /// style's descriptor, not at a fixed size; a theme's own code face goes through `UIFont.ripul`.
    static func font(for size: DynamicTypeSize) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        if RipulTheme.face(.code) == "system-monospaced",
           let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .callout, compatibleWith: traits)
            .withDesign(.monospaced) {
            return UIFont(descriptor: descriptor, size: 0)
        }
        var font = UIFont.ripul(.callout, family: .code)
        traits.performAsCurrent { font = UIFont.ripul(.callout, family: .code) }
        return font
    }

    nonisolated(unsafe) private static let layouts: NSCache<NSString, Layout> = {
        let cache = NSCache<NSString, Layout>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    /// The text's layout, from the cache or made now. `wrapWidth` nil lays each source line on one
    /// line. The spans' version is their count and first and last, enough to tell plain from
    /// highlighted and one highlight from another of the same text.
    static func layout(_ text: String, spans: [NativeCodeColourSpan], font: UIFont, wrapWidth: CGFloat?) -> Layout {
        let width = wrapWidth.map { (max(1, $0) * 2).rounded() / 2 }
        let spanKey = "\(spans.count)|\(spans.first?.range.location ?? -1)|\(spans.last.map { $0.range.location + $0.range.length } ?? -1)"
        let key = "\(font.fontName)\u{0}\(font.pointSize)\u{0}\(width.map { "\($0)" } ?? "-")\u{0}\(spanKey)\u{0}\(text)" as NSString
        if let hit = layouts.object(forKey: key) { return hit }
        let made = make(text, spans: spans, font: font, wrapWidth: width)
        layouts.setObject(made, forKey: key, cost: made.cost)
        return made
    }

    static func purgeCache() {
        layouts.removeAllObjects()
    }

    private static func make(_ text: String, spans: [NativeCodeColourSpan], font: UIFont, wrapWidth: CGFloat?) -> Layout {
        let string = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
        let length = string.length
        for span in spans where span.range.location >= 0 && span.range.location + span.range.length <= length {
            string.removeAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), range: span.range)
            string.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String), value: span.color, range: span.range)
        }
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let nsText = text as NSString
        var lines: [Layout.Line] = []
        var y: CGFloat = 0
        var widest: CGFloat = 0
        var start = 0
        let gap = lineGap(font)
        repeat {
            // One source line: up to its newline, which isn't drawn.
            let lineRange = nsText.lineRange(for: NSRange(location: start, length: 0))
            var contentLength = lineRange.length
            while contentLength > 0, let scalar = UnicodeScalar(nsText.character(at: lineRange.location + contentLength - 1)),
                  scalar == "\n" || scalar == "\r" { contentLength -= 1 }
            let whole = CTTypesetterCreateLine(typesetter, CFRange(location: lineRange.location, length: contentLength))
            widest = max(widest, CGFloat(CTLineGetTypographicBounds(whole, nil, nil, nil)))
            var pieces: [CTLine] = []
            if let wrapWidth, contentLength > 0 {
                var at = lineRange.location
                let end = lineRange.location + contentLength
                while at < end {
                    let count = max(1, CTTypesetterSuggestLineBreak(typesetter, at, Double(wrapWidth)))
                    let take = min(count, end - at)
                    pieces.append(CTTypesetterCreateLine(typesetter, CFRange(location: at, length: take)))
                    at += take
                }
            } else {
                pieces = [whole]
            }
            for piece in pieces {
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                CTLineGetTypographicBounds(piece, &ascent, &descent, &leading)
                // An empty line has no runs: it is as tall as the code face's own line.
                let height = NativeChatDrawnText.lineHeight(of: piece, fallback: 0) > 0
                    ? NativeChatDrawnText.lineHeight(of: piece, fallback: 0)
                    : Self.emptyLineHeight(font)
                let lineAscent = ascent > 0 ? ascent : font.ascender
                if !lines.isEmpty { y += gap }
                lines.append(Layout.Line(line: piece, baseline: y + lineAscent, top: y, bottom: y + height))
                y += height
            }
            start = lineRange.location + lineRange.length
            // A text ending in a newline has an empty last line, as `Text` shows it.
            if start == length, length > 0, nsText.character(at: length - 1) == 10 {
                let empty = CTTypesetterCreateLine(typesetter, CFRange(location: length, length: 0))
                y += gap
                let height = emptyLineHeight(font)
                lines.append(Layout.Line(line: empty, baseline: y + font.ascender, top: y, bottom: y + height))
                y += height
            }
        } while start < length
        return Layout(lines: lines, height: y, unwrappedWidth: widest.rounded(.up), wrapWidth: wrapWidth)
    }

    private static let gapLock = NSLock()
    nonisolated(unsafe) private static var gaps: [String: CGFloat] = [:]

    /// What UIKit's string drawing (and so SwiftUI's `Text`) puts between two lines in this face: its
    /// leading. 2 pt for the code face at callout size, none for the system face (measured on Mac
    /// Catalyst, 23 November 2026: a 30-line block's lines were 21 pt apart, not 19).
    static func lineGap(_ font: UIFont) -> CGFloat {
        let key = "\(font.fontName)\u{0}\(font.pointSize)"
        gapLock.lock()
        if let known = gaps[key] { gapLock.unlock(); return known }
        gapLock.unlock()
        func height(_ text: String) -> CGFloat {
            (text as NSString).boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin],
                                            attributes: [.font: font], context: nil).height
        }
        let gap = max(0, height("Hg\nHg") - 2 * height("Hg"))
        gapLock.lock()
        if gaps.count > 64 { gaps.removeAll() }
        gaps[key] = gap
        gapLock.unlock()
        return gap
    }

    private static func emptyLineHeight(_ font: UIFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: " ", attributes: [.font: font]))
        return NativeChatDrawnText.lineHeight(of: line, fallback: font.lineHeight)
    }
}

/// A code block's text, drawn. Unwrapped, it is as wide as its widest line, as the `Text` inside the
/// block's horizontal scroll is with `fixedSize`; wrapped, as wide as it is offered.
struct NativeDrawnCodeText: UIViewRepresentable {
    let text: String
    let spans: [NativeCodeColourSpan]
    let wraps: Bool
    let identifier: String

    func makeUIView(context: Context) -> NativeDrawnCodeView { NativeDrawnCodeView() }

    func updateUIView(_ view: NativeDrawnCodeView, context: Context) {
        view.configure(text: text, spans: spans, wraps: wraps, font: NativeDrawnCode.font(for: context.environment.dynamicTypeSize),
                       identifier: identifier)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NativeDrawnCodeView, context: Context) -> CGSize? {
        let font = NativeDrawnCode.font(for: context.environment.dynamicTypeSize)
        if wraps, let width = proposal.width, width.isFinite, width > 0 {
            let layout = NativeDrawnCode.layout(text, spans: spans, font: font, wrapWidth: width)
            return CGSize(width: width, height: layout.height.rounded(.up))
        }
        // Unwrapped (or offered no width): the scroll's own sizing, its common path.
        let layout = NativeDrawnCode.layout(text, spans: spans, font: font, wrapWidth: nil)
        return CGSize(width: layout.unwrappedWidth, height: layout.height.rounded(.up))
    }
}

/// Draws a code block's finished lines. It takes no touches, so the block's scroll and the row's
/// gestures behave as over the `Text`; its text is one accessibility element, as the `Text` was.
final class NativeDrawnCodeView: UIView {
    private var text = ""
    private var spans: [NativeCodeColourSpan] = []
    private var wraps = false
    private var font: UIFont?
    private var layout: NativeDrawnCode.Layout?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: NativeDrawnCodeView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(text: String, spans: [NativeCodeColourSpan], wraps: Bool, font: UIFont, identifier: String) {
        accessibilityIdentifier = identifier
        guard text != self.text || spans != self.spans || wraps != self.wraps || font != self.font else { return }
        self.text = text
        self.spans = spans
        self.wraps = wraps
        self.font = font
        accessibilityLabel = text
        layout = nil
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let font, bounds.width > 0 else { return }
        let wanted: CGFloat? = wraps ? bounds.width : nil
        if layout == nil || layout?.wrapWidth.map({ abs($0 - (wanted ?? -1)) > 0.5 }) ?? (wanted != nil) {
            layout = NativeDrawnCode.layout(text, spans: spans, font: font, wrapWidth: wanted)
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let layout, let context = UIGraphicsGetCurrentContext() else { return }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(UIColor.ripul(.text).resolvedColor(with: traitCollection).cgColor)
        for line in layout.lines where line.bottom >= rect.minY && line.top <= rect.maxY {
            context.textPosition = CGPoint(x: 0, y: bounds.height - line.baseline)
            CTLineDraw(line.line, context)
        }
    }
}
#endif
