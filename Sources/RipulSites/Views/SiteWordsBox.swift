import Foundation

/// How a value among the words of a text is shown there: what it is called, and whether it is the one being looked at or is
/// nowhere in its list. The page hands these on to the box, one to a line.
struct SiteTagLook: Equatable {
    enum State: Character { case usual = " ", open = "*", missing = "!" }
    var label: String
    var state = State.usual

    static func written(_ looks: [SiteTagLook]) -> String { looks.map { "\($0.state.rawValue)\($0.label)" }.joined(separator: "\n") }

    static func read(_ text: String) -> [SiteTagLook] {
        text.isEmpty ? [] : text.components(separatedBy: "\n").map { SiteTagLook(label: String($0.dropFirst()), state: $0.first.flatMap(State.init) ?? .usual) }
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsUI
import RipulThemeKit
import RipulUI

/// A text to type over, with a tag for each value in it: `settings.words` on Ripul's `site_settings` page. A tag is one
/// character of it, so it is stepped over, taken out and copied whole.
struct SiteWordsBox: View {
    let text: String
    let tags: [SiteTagLook]
    /// Several lines: return begins another. In one that says a line, it ends typing.
    let isTall: Bool
    /// To be typed in now.
    let isAsked: Bool
    /// "Body".
    let label: String
    /// Where somebody was typing, among its characters. Read when its words are changed from elsewhere, to go on from there.
    let place: Binding<Range<Int>?>
    let act: (_ what: String, _ to: String) -> Void

    @State private var isTyping = false
    /// How many times Done was pressed over the keyboard.
    @State private var ends = 0

    var body: some View {
        SiteWordsField(box: self, ends: ends, isTyping: $isTyping)
            #if !targetEnvironment(macCatalyst)
            // The key that would end it begins a line instead.
            .keyboardDoneButton(when: isTyping && isTall) { ends += 1 }
            #endif
    }
}

private struct SiteWordsField: UIViewRepresentable {
    let box: SiteWordsBox
    let ends: Int
    @Binding var isTyping: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SiteWordsView {
        let view = SiteWordsView()
        view.delegate = context.coordinator
        view.addGestureRecognizer(context.coordinator.tap)
        return view
    }

    func updateUIView(_ view: SiteWordsView, context: Context) { context.coordinator.show(self, in: view) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SiteWordsView, context: Context) -> CGSize? {
        // Asked how narrow and how wide it could be, too.
        let width = min(max(proposal.width ?? 240, 40), 2000)
        return CGSize(width: width, height: uiView.height(for: width))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        private var field: SiteWordsField
        private var box: SiteWordsBox { field.box }
        /// What it was last given to show.
        private var given: String?
        private var echo = CmsEcho()
        private var wasAsked = false, ended = 0
        private(set) lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

        init(_ field: SiteWordsField) {
            self.field = field
            super.init()
            tap.delegate = self
        }

        func show(_ field: SiteWordsField, in view: SiteWordsView) {
            self.field = field
            view.restyle()
            view.accessibilityLabel = box.label
            view.accessibilityIdentifier = "Sites.phrase.\(box.label)"
            view.onTag = { [weak self] index in self?.box.act("tag", "\(index)") }
            view.onUndo = { [weak self] again in self?.box.act(again ? "redo" : "undo", "") }
            if view.returnKeyType != (box.isTall ? .default : .done) { view.returnKeyType = box.isTall ? .default : .done }
            if given != box.text {
                let isFirst = given == nil
                given = box.text
                // A letter of a moment ago, coming back, must not take back the one typed since.
                if echo.isNews(box.text) || isFirst { view.write(SiteTemplate(box.text), typingAt: isFirst ? nil : box.place.wrappedValue) }
            }
            view.dress(box.tags)
            if box.isAsked != wasAsked {
                wasAsked = box.isAsked
                if box.isAsked { ask(view) }
            }
            if ended != field.ends {
                ended = field.ends
                DispatchQueue.main.async { view.resignFirstResponder() }
            }
        }

        private func ask(_ view: SiteWordsView) {
            // It may have only just come up, and be in no window yet.
            Task { @MainActor in
                for _ in 0..<20 where view.window == nil { try? await Task.sleep(for: .milliseconds(25)) }
                if view.isFirstResponder { box.act("typing", "true") } else { view.becomeFirstResponder() }
            }
        }

        // MARK: Typing

        func textViewDidBeginEditing(_ view: UITextView) {
            field.isTyping = true
            box.act("typing", "true")
        }

        func textViewDidEndEditing(_ view: UITextView) {
            field.isTyping = false
            box.act("typing", "false")
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard !box.isTall, text.contains(where: \.isNewline) else { return true }
            if text == "\n" { view.resignFirstResponder(); return false }
            // Several lines, pasted where there is one.
            view.insertText(text.split(whereSeparator: \.isNewline).joined(separator: " "))
            return false
        }

        func textViewDidChange(_ view: UITextView) {
            // Letters still being put together, as Japanese is typed, are not words yet.
            guard view.markedTextRange == nil, let view = view as? SiteWordsView else { return }
            view.tagWhatWasTyped()
            let text = view.template.text
            guard text != echo.said.last ?? box.text else { return }
            echo.say(text)
            box.act("set", text)
            view.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard view.isFirstResponder, view.markedTextRange == nil, let range = Range(view.selectedRange) else { return }
            box.place.wrappedValue = range
        }

        // MARK: A tag that is tapped

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view as? SiteWordsView, let index = view.tag(at: tap.location(in: view)) else { return }
            view.onTag?(index)
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (gesture.view as? SiteWordsView)?.tag(at: gesture.location(in: gesture.view)) != nil
        }

        /// On a tag, the box's own taps, which would bring up the keyboard, wait to hear that this was none.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UITapGestureRecognizer && other.view.map { $0 === gesture.view || $0.isDescendant(of: gesture.view!) } == true
        }
    }
}

/// The text view, and what is particular to one with tags in it.
final class SiteWordsView: UITextView {
    init() {
        // The older way of laying text out says exactly where a tag is.
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        super.init(frame: .zero, textContainer: container)
        (backgroundColor, textContainerInset, isScrollEnabled, allowsEditingTextAttributes) = (.clear, .zero, false, false)
        (autocapitalizationType, focusEffect) = (.sentences, nil)
        // A tag dragged out of it would be a picture.
        textDragInteraction?.isEnabled = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: SiteWordsView, _) in view.restyle() }
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    /// A letter typed here is a change to the site, and it is the site's changes that are undone, with the keys that undo
    /// them anywhere else.
    override var undoManager: UndoManager? { nil }
    var onUndo: ((_ again: Bool) -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let undo = UIKeyCommand(title: "Undo", action: #selector(undoChange), input: "z", modifierFlags: .command)
        let redo = UIKeyCommand(title: "Redo", action: #selector(redoChange), input: "z", modifierFlags: [.command, .shift])
        for key in [undo, redo] { key.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + [undo, redo]
    }

    @objc private func undoChange() { onUndo?(false) }
    @objc private func redoChange() { onUndo?(true) }

    // MARK: Its look

    private var words = UIFont.ripul(SiteText.setting), theme = RipulTheme.version, isDark = false
    private static let mostLines: CGFloat = 10

    private var style: [NSAttributedString.Key: Any] {
        let lines = NSMutableParagraphStyle()
        lines.lineSpacing = 3
        return [.font: words, .foregroundColor: UIColor.ripul(.text), .paragraphStyle: lines]
    }

    /// The theme's words and colours, and the size of text and the look this device is set to.
    func restyle() {
        let next = UIFont.ripul(SiteText.setting), nowDark = traitCollection.userInterfaceStyle == .dark
        let isNew = next != words || theme != RipulTheme.version || nowDark != isDark || typingAttributes[.font] as? UIFont != next
        (words, theme, isDark, tintColor) = (next, RipulTheme.version, nowDark, .ripul(.accent))
        guard isNew else { return }
        textStorage.addAttributes(style, range: whole)
        typingAttributes = style
        eachTag { tag, _, _ in (tag.words, tag.isDark) = (next, nowDark) }
        relayout()
    }

    private func relayout() {
        layoutManager.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        layoutManager.invalidateDisplay(forCharacterRange: whole)
        invalidateIntrinsicContentSize()
    }

    /// As tall as its words, up to a number of lines, and then it scrolls.
    func height(for width: CGFloat) -> CGFloat {
        let all = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height, most = ceil((words.lineHeight + 3) * Self.mostLines)
        if abs(width - bounds.width) < 1, isScrollEnabled != (all > most) { DispatchQueue.main.async { [weak self] in self?.isScrollEnabled = all > most } }
        return min(max(all, ceil(words.lineHeight)), most)
    }

    // MARK: Its words and tags

    private var whole: NSRange { NSRange(location: 0, length: textStorage.length) }

    private func eachTag(_ use: (SiteTag, _ index: Int, NSRange) -> Void) {
        var index = 0
        textStorage.enumerateAttribute(.attachment, in: whole) { found, range, _ in
            guard let tag = found as? SiteTag else { return }
            for place in range.location..<NSMaxRange(range) { use(tag, index, NSRange(location: place, length: 1)); index += 1 }
        }
    }

    /// What it says now.
    var template: SiteTemplate { template(in: whole) }

    private func template(in range: NSRange) -> SiteTemplate {
        var values: [SiteTemplate.Value] = [], shown = ""
        let text = textStorage.string as NSString
        textStorage.enumerateAttribute(.attachment, in: range) { found, part, _ in
            // A picture's place with no tag in it, pasted from somewhere, says nothing.
            guard let tag = found as? SiteTag else { return shown += text.substring(with: part).replacing(SiteTemplate.mark, with: "") }
            for _ in 0..<part.length { values.append(tag.value); shown += SiteTemplate.mark }
        }
        return SiteTemplate(shown: shown, values: values)
    }

    private func tagged(_ value: SiteTemplate.Value, _ look: SiteTagLook? = nil) -> NSAttributedString {
        let tag = SiteTag(value, look ?? SiteTagLook(label: SiteValues.builtIn.first { $0.name == value.name }?.label ?? SiteValue.label(value.name, among: [])), words, isDark: isDark)
        let one = NSMutableAttributedString(attachment: tag)
        one.addAttributes(style, range: NSRange(location: 0, length: 1))
        return one
    }

    /// Say this instead.
    func write(_ template: SiteTemplate, typingAt place: Range<Int>?) {
        let next = NSMutableAttributedString()
        for piece in template.pieces {
            switch piece {
            case .words(let words): next.append(NSAttributedString(string: words, attributes: style))
            case .value(let value): next.append(tagged(value))
            }
        }
        attributedText = next
        typingAttributes = style
        let length = textStorage.length, from = min(place?.lowerBound ?? length, length)
        selectedRange = NSRange(location: from, length: min(place?.upperBound ?? length, length) - from)
        invalidateIntrinsicContentSize()
    }

    /// What was typed out in braces, or pasted, is a value like the rest.
    func tagWhatWasTyped() {
        let template = SiteTemplate(textStorage.string)
        if !template.values.isEmpty {
            var caret = selectedRange.location, at = 0
            textStorage.beginEditing()
            for piece in template.pieces {
                switch piece {
                case .words(let words): at += words.utf16.count
                case .value(let value):
                    let length = value.written.utf16.count
                    textStorage.replaceCharacters(in: NSRange(location: at, length: length), with: tagged(value))
                    if caret >= at + length { caret -= length - 1 } else if caret > at { caret = at + 1 }
                    at += 1
                }
            }
            textStorage.endEditing()
            selectedRange = NSRange(location: min(caret, textStorage.length), length: 0)
        }
        // After a tag, letters are letters again.
        typingAttributes = style
    }

    /// Each tag as it is to look now, in the order they stand.
    func dress(_ looks: [SiteTagLook]) {
        var isNew = false
        eachTag { tag, index, _ in
            guard looks.indices.contains(index), tag.look != looks[index] else { return }
            tag.look = looks[index]
            isNew = true
        }
        if isNew { relayout() }
    }

    /// The tag at a point of the box, by its place among them.
    func tag(at point: CGPoint) -> Int? {
        let point = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        var found: Int?
        eachTag { _, index, place in
            let glyphs = layoutManager.glyphRange(forCharacterRange: place, actualCharacterRange: nil)
            if layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).insetBy(dx: -1, dy: -6).contains(point) { found = index }
        }
        return found
    }

    // MARK: Copied, and read aloud

    /// What VoiceOver does with a tag, which a finger does by tapping it.
    var onTag: ((Int) -> Void)?

    /// As the site writes it, so that a value copied from one text is a value in the next.
    override func copy(_ sender: Any?) { if selectedRange.length > 0 { UIPasteboard.general.string = written(in: selectedRange) } }

    func written(in range: NSRange) -> String { template(in: range).text }

    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        copy(sender)
        insertText("")
    }

    /// "Role, value · Shifts, value shifts" is no way to hear it: the values by their names, among the words.
    override var accessibilityValue: String? {
        get {
            var labels: [String] = []
            eachTag { tag, _, _ in labels.append(tag.look.label) }
            return template.pieces.reduce(into: "") { said, piece in
                switch piece {
                case .words(let words): said += words
                case .value: said += labels.isEmpty ? "" : labels.removeFirst()
                }
            }
        }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            var actions: [UIAccessibilityCustomAction] = []
            eachTag { tag, index, _ in
                actions.append(UIAccessibilityCustomAction(name: "How \(tag.look.label) is written") { [weak self] _ in
                    self?.onTag?(index)
                    return true
                })
            }
            return actions
        }
        set {}
    }
}

/// A value among the words: one character, drawn as a tag.
private final class SiteTag: NSTextAttachment {
    let value: SiteTemplate.Value
    var look: SiteTagLook { didSet { drawn = nil } }
    var words: UIFont { didSet { drawn = nil } }
    /// A picture stays in the colours it was made in, and is made again for the others.
    var isDark: Bool { didSet { drawn = nil } }
    private var drawn: UIImage?

    init(_ value: SiteTemplate.Value, _ look: SiteTagLook, _ words: UIFont, isDark: Bool) {
        (self.value, self.look, self.words, self.isDark) = (value, look, words, isDark)
        super.init(data: nil, ofType: nil)
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    private static let side: CGFloat = 6

    override func attachmentBounds(for container: NSTextContainer?, proposedLineFragment line: CGRect, glyphPosition position: CGPoint, characterIndex index: Int) -> CGRect {
        let wide = ceil((look.label as NSString).size(withAttributes: [.font: words]).width) + 2 * Self.side
        // As tall as a line of words, so that a line is as tall with one in it as without. One too long for its box is cut short.
        return CGRect(x: 0, y: floor(words.descender), width: min(wide, floor(max(line.width, 40))), height: ceil(words.lineHeight))
    }

    override func image(forBounds bounds: CGRect, textContainer: NSTextContainer?, characterIndex index: Int) -> UIImage? {
        if let drawn, drawn.size == bounds.size { return drawn }
        let picture = picture(bounds.size)
        drawn = picture
        return picture
    }

    private func picture(_ size: CGSize) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        func colour(_ role: RipulColorRole) -> UIColor { UIColor.ripul(role).resolvedColor(with: traits) }
        let (ground, ink) = switch look.state {
        case .usual: (colour(.accent).withAlphaComponent(0.24), colour(.text))
        case .open: (colour(.accent), colour(.onAccent))
        case .missing: (colour(.danger).withAlphaComponent(0.16), colour(.danger))
        }
        return UIGraphicsImageRenderer(size: size).image { _ in
            let shape = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5)
            ground.setFill()
            shape.fill()
            if look.state == .missing { ink.setStroke(); shape.stroke() }
            let one = NSMutableParagraphStyle()
            one.lineBreakMode = .byTruncatingTail
            // On the line the words beside it stand on.
            let top = size.height + floor(words.descender) - words.ascender
            (look.label as NSString).draw(in: CGRect(x: Self.side, y: top, width: size.width - 2 * Self.side + 1, height: size.height - top), withAttributes: [.font: words, .foregroundColor: ink, .paragraphStyle: one])
        }
    }
}
#endif
