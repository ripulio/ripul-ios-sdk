import SwiftUI

/// A few short words are drawn smaller before one of them is broken over two lines. At a large text size a column made for
/// "Projected" would otherwise show "Projecte" over "d", and an amount "£1,874." over "84".
enum CmsWholeWords {
    /// The most lines they can need: one each, and one for figures that follow one another ("56h 00m"). Held to that, with
    /// `minimumScaleFactor`, a word wider than its room shrinks. Nothing for a paragraph, for a long run with no space in it
    /// (an address, a code) or for a script whose words have none: those wrap as they always have.
    static func lines(_ text: String) -> Int? {
        guard text.count <= 60, text.unicodeScalars.allSatisfy({ $0.value < 0x0E00 || 0x2000..<0x2E80 ~= $0.value }),
              !text.contains(where: \.isNewline) else { return nil }
        let words = text.split { $0.isWhitespace || $0 == "-" || $0 == "/" }
        guard 1...4 ~= words.count, words.allSatisfy({ $0.count <= 14 }) else { return nil }
        let figures = words.map { $0.contains(where: \.isNumber) }
        return words.count - zip(figures, figures.dropFirst()).filter { $0 && $1 }.count
    }

    /// Whether it is a few short words, with a line for each in the ones a page gives it (`lines`; none, as many as it needs).
    static func fit(_ text: String, in limit: Int?) -> Bool { lines(text).map { $0 <= limit ?? $0 } ?? false }

    /// As small as they may be drawn when they are `growth` times their usual size: to 60%, or back to the usual size where that
    /// is further.
    static func scale(growth: CGFloat) -> CGFloat { min(0.6, 1 / max(growth, 1)) }
}

private struct CmsWholeWordsModifier: ViewModifier {
    let lines: Int?
    /// A hundred points of the words' own text style, at the size read now.
    @ScaledMetric private var hundred: CGFloat

    init(lines: Int?, relativeTo style: Font.TextStyle) {
        self.lines = lines
        _hundred = ScaledMetric(wrappedValue: 100, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content.lineLimit(lines).minimumScaleFactor(lines == nil ? 1 : CmsWholeWords.scale(growth: hundred / 100))
            .fixedSize(horizontal: false, vertical: lines != nil)
    }
}

extension View {
    /// `text`, drawn here, with its words whole (`CmsWholeWords`). It shrinks to the width it has and never to a height:
    /// SwiftUI would draw it smaller in a stack that is a point too short, at the usual size too.
    func cmsWholeWords(_ text: String, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(CmsWholeWordsModifier(lines: CmsWholeWords.lines(text), relativeTo: style))
    }
}

/// What a card draws side by side, or one under another for somebody reading at the largest sizes, where two don't fit.
/// Buttons (`wraps`) keep their words whole at every size: where a line hasn't room for all of them they stand a little closer, and
/// those that still don't fit go onto another. Three on the narrowest iPhone had "Previe" over "w" (31 December 2026).
struct CmsSideBySide<Content: View>: View {
    let spacing: CGFloat
    var alignment: VerticalAlignment = .center
    var centred = false
    /// Some things stay side by side at any size: icons.
    var stacks = true
    var wraps = false
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = stacks && typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: centred ? .center : .leading, spacing: max(10, spacing)))
            : wraps ? AnyLayout(CmsFlowLayout(spacing: spacing, lineSpacing: spacing, closest: min(8, spacing), centred: centred))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}
