import SwiftUI

/// Twin of the authored half of `resolveTypography` (typographyTokens.ts):
/// reads a TypographyValue props object. CSS px and iOS points map 1:1
/// (both density-independent at the same nominal scale; rem = 16). Family is
/// an accepted degradation for now, and `lineHeight` and `letterSpacing` where
/// a caller doesn't read them; colour is resolved by callers through the theme.
enum CmsTypography {
    /// Authored `size` (CSS string or number) in points.
    static func size(_ typography: [String: CmsJSON]?) -> CGFloat? {
        guard let raw = typography?["size"] else { return nil }
        if let n = raw.doubleValue { return CGFloat(n) }
        return CmsCss.points(raw.stringValue)
    }

    /// Authored `lineHeight` in points: a length as it is, a bare number times the size, as in CSS.
    static func lineHeight(_ typography: [String: CmsJSON]?, size: CGFloat) -> CGFloat? {
        guard let raw = typography?["lineHeight"] else { return nil }
        if let times = raw.doubleValue ?? raw.stringValue.flatMap(Double.init) { return CGFloat(times) * size }
        return CmsCss.points(raw.stringValue)
    }

    /// Authored `letterSpacing` in points; `normal` is none.
    static func tracking(_ typography: [String: CmsJSON]?) -> CGFloat? {
        guard let raw = typography?["letterSpacing"] else { return nil }
        if let points = raw.doubleValue { return CGFloat(points) }
        return raw.stringValue == "normal" ? 0 : CmsCss.points(raw.stringValue)
    }

    /// Authored numeric CSS weight (100–900) → the nearest Font.Weight.
    static func weight(_ typography: [String: CmsJSON]?) -> Font.Weight? {
        guard let n = typography?["weight"]?.doubleValue else { return nil }
        return weight(css: n)
    }

    /// Numeric CSS weight (100–900) → the nearest Font.Weight.
    static func weight(css n: Double) -> Font.Weight {
        switch n {
        case ..<150: return .ultraLight
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }

    /// The CSS weight each of the system's is.
    static func css(_ weight: Font.Weight) -> Int {
        switch weight {
        case .ultraLight: return 100
        case .thin: return 200
        case .light: return 300
        case .medium: return 500
        case .semibold: return 600
        case .bold: return 700
        case .heavy: return 800
        case .black: return 900
        default: return 400
        }
    }
}
