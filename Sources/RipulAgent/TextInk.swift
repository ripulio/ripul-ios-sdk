import CoreText
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Where a line of text's drawing starts and ends.
///
/// A line's letters draw with blank either side of what they draw. In the
/// caption2 system font with even-width digits: 1.53 points before a "1",
/// 0.61 to 1.03 before the other digits, 0.64 to 0.99 after "s", "m", "h" and
/// "d"; in Archivo, the default theme's face, 0.44 to 1.03 before and 0.69 to
/// 0.75 after (CoreText, 17 November 2026). A time centred over an icon by its
/// box stood up to a third of a point off it, and one set against an edge
/// stopped short of it. `SymbolInk` is the same for symbols.
enum TextInk {
    /// What a line draws, from where the line starts, in points.
    struct Ink: Equatable {
        /// The blank before the first letter.
        var before: CGFloat = 0
        /// From the first letter's drawing to the last's.
        var width: CGFloat = 0
    }

    /// What `text` draws in `role`'s font at the current text size. Measured
    /// once for each text and font.
    @MainActor
    static func measure(_ text: String, role: RipulTextRole, monospacedDigits: Bool = false) -> Ink {
        let (font, prefix) = cachedFont(role, monospacedDigits: monospacedDigits)
        let key = prefix + text
        if let known = measured[key] { return known }
        let ink = measure(text, in: font)
        measured[key] = ink
        return ink
    }

    @MainActor private static var measured: [String: Ink] = [:]

    private struct FontKey: Hashable {
        let role: RipulTextRole
        let monospacedDigits: Bool
        let sizeCategory: String
        let themeVersion: Int
    }

    /// The role's font and the start of its measurements' keys, made once per role, digit
    /// spacing, text size and theme: an age label measures its text every second and in every row
    /// layout, and building the font each time (the role's font, a descriptor with the digit
    /// feature, a font from it, its name for the key) was 9.4 s of the Duo's stall time on 22
    /// November 2026. A new text size or theme is a new key, so the font follows either change.
    @MainActor private static func cachedFont(_ role: RipulTextRole, monospacedDigits: Bool) -> (CTFont, String) {
        #if os(iOS)
        let sizeCategory = UITraitCollection.current.preferredContentSizeCategory.rawValue
        #else
        let sizeCategory = ""
        #endif
        let key = FontKey(role: role, monospacedDigits: monospacedDigits, sizeCategory: sizeCategory,
                          themeVersion: RipulTheme.version)
        if let known = fonts[key] { return known }
        let font = font(role, monospacedDigits: monospacedDigits)
        let made = (font, "\(CTFontCopyPostScriptName(font))\u{1F}\(CTFontGetSize(font))\u{1F}\(monospacedDigits)\u{1F}")
        if fonts.count > 64 { fonts.removeAll() }
        fonts[key] = made
        return made
    }

    @MainActor private static var fonts: [FontKey: (CTFont, String)] = [:]

    /// What `text` draws in `font`: its glyphs' outlines where the line sets
    /// them. From the glyphs themselves, which need no context to measure.
    static func measure(_ text: String, in font: CTFont) -> Ink {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var minX = CGFloat.infinity, maxX = -CGFloat.infinity
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var outlines = [CGRect](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            // A letter the font lacks is set in another font, named on its run.
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String]
                .map { $0 as! CTFont } ?? font
            CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, glyphs, &outlines, count)
            for index in 0..<count where !outlines[index].isEmpty {
                minX = min(minX, positions[index].x + outlines[index].minX)
                maxX = max(maxX, positions[index].x + outlines[index].maxX)
            }
        }
        guard minX < maxX else { return Ink() }
        return Ink(before: minX, width: maxX - minX)
    }

    /// The font `Font.ripul(role)` sets text in, with even-width digits for
    /// `.monospacedDigit()`.
    private static func font(_ role: RipulTextRole, monospacedDigits: Bool) -> CTFont {
        #if os(iOS)
        let base = UIFont.ripul(role) as CTFont
        #else
        let base = NSFont.preferredFont(forTextStyle: textStyle(role)) as CTFont
        #endif
        guard monospacedDigits else { return base }
        let descriptor = CTFontDescriptorCreateCopyWithFeature(
            CTFontCopyFontDescriptor(base),
            NSNumber(value: kNumberSpacingType) as CFNumber,
            NSNumber(value: kMonospacedNumbersSelector) as CFNumber
        )
        return CTFontCreateCopyWithAttributes(base, 0, nil, descriptor)
    }

    #if !os(iOS)
    private static func textStyle(_ role: RipulTextRole) -> NSFont.TextStyle {
        switch role.defaultRelativeTo {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
    #endif
}
