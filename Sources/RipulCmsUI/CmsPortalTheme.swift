import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif
import os

/// Where a native CMS view draws its palette and typography from.
/// - `site`: the CMS site's own `PortalThemeConfig` (default — standalone portals like WAC).
/// - `host`: inherit live colours and font families from the embedding app's `RipulTheme`
///   (updating automatically on `.ripulThemeDidChange`), while keeping structural layout
///   settings (`listStyles`, `shape`, `buttons`) from the CMS site definition.
public enum CmsThemeSource: Equatable, Sendable {
    case site
    case host
}

/// Swift twin of the portal theme: `PortalThemeConfig` (stored on the CMS
/// definition, cmsDefinitionsService.ts) + `buildPortalTheme` / `deriveBrand`
/// (portalTheme.ts) + the `color.*` / `radius.*` token tables
/// (colorTokens.ts, radiusTokens.ts), with MUI's light/dark palette defaults
/// filling unset fields — so a page authored against theme tokens renders in
/// the portal's brand natively.
///
/// Decoding is LENIENT: the theme rides inside the definition / visitor
/// config, so one mistyped field (a weight stored as "800") must degrade to
/// "unset", never fail the whole page load.
public struct CmsPortalThemeConfig: Codable, Equatable {
    /// Each a colour, or the name of one of the theme's `primitives` or meanings (`tokens` follows it).
    public struct Palette: Codable, Equatable {
        public var primary: String?
        public var secondary: String?
        public var background: String?
        public var paper: String?
        public var text: String?
        public var mutedText: String?
        public var divider: String?
        /// Deeper partner to `primary` — gradient start stop. Derived when unset.
        public var accent: String?
        /// Faint brand wash (`color.tint`). Derived when unset.
        public var tint: String?
        /// Recessed surface (`color.surfaceMuted`). Derived when unset.
        public var surfaceMuted: String?
        public var success: String?
        public var warning: String?
        public var error: String?

        public init(
            primary: String? = nil, secondary: String? = nil, background: String? = nil,
            paper: String? = nil, text: String? = nil, mutedText: String? = nil,
            divider: String? = nil, accent: String? = nil, tint: String? = nil,
            surfaceMuted: String? = nil, success: String? = nil, warning: String? = nil,
            error: String? = nil
        ) {
            self.primary = primary; self.secondary = secondary; self.background = background
            self.paper = paper; self.text = text; self.mutedText = mutedText
            self.divider = divider; self.accent = accent; self.tint = tint
            self.surfaceMuted = surfaceMuted; self.success = success; self.warning = warning
            self.error = error
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            primary = c.lossyString(.primary)
            secondary = c.lossyString(.secondary)
            background = c.lossyString(.background)
            paper = c.lossyString(.paper)
            text = c.lossyString(.text)
            mutedText = c.lossyString(.mutedText)
            divider = c.lossyString(.divider)
            accent = c.lossyString(.accent)
            tint = c.lossyString(.tint)
            surfaceMuted = c.lossyString(.surfaceMuted)
            success = c.lossyString(.success)
            warning = c.lossyString(.warning)
            error = c.lossyString(.error)
        }

        /// What each role it sets is written as.
        var links: [CmsPaletteRole: String] {
            let all: [CmsPaletteRole: String?] = [
                .primary: primary, .secondary: secondary, .accent: accent, .tint: tint,
                .background: background, .paper: paper, .surfaceMuted: surfaceMuted, .divider: divider,
                .text: text, .mutedText: mutedText,
                .success: success, .warning: warning, .error: error,
            ]
            return all.compactMapValues { $0 }
        }
    }

    /// The site's brand gradient (`gradient` in PortalThemeConfig): what
    /// `color.gradient` paints. Unset stops: accent → primary.
    public struct Gradient: Codable, Equatable {
        /// Two or more colours or names of them, first to last along the sweep, evenly spaced.
        public var stops: [String]?
        /// The sweep's direction in CSS degrees. Unset: `buttons.gradientAngle`, else 135.
        public var angle: Double?
        /// The stops when the site renders dark. Unset: `stops`.
        public var darkStops: [String]?
        /// From the corner the angle starts nearest to the one across from it, whatever the shape: its other two corners are halfway
        /// (CSS's `to top right`). A band is far wider than it is tall, and at an angle alone it runs from side to side.
        public var corners: Bool?

        public init(stops: [String]? = nil, angle: Double? = nil, darkStops: [String]? = nil, corners: Bool? = nil) {
            self.stops = stops; self.angle = angle; self.darkStops = darkStops; self.corners = corners
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            stops = c.lossyStrings(.stops)
            angle = c.lossyDouble(.angle)
            darkStops = c.lossyStrings(.darkStops)
            corners = (try? c.decodeIfPresent(Bool.self, forKey: .corners)) ?? nil
        }
    }

    public struct Typography: Codable, Equatable {
        public var fontFamily: String?
        public var baseFontSize: Double?
        public var scale: Double?
        /// Headings only; falls back to `fontFamily`.
        public var headingFontFamily: String?
        /// h1–h6 weight, e.g. 800.
        public var headingWeight: Double?
        /// h1–h6 tracking in em, e.g. -0.02.
        public var headingLetterSpacing: Double?
        /// The site's own text styles by name (h1–h6, subtitle1, body1, …): CmsSiteText.
        public var styles: [String: CmsSiteTextStyleConfig]?
        /// Curly quotes in text blocks.
        public var smartQuotes: Bool?
        /// The gap after a paragraph in text and markdown blocks (CSS: `0.87em`, `14px`).
        public var paragraphSpacing: String?

        public init(
            fontFamily: String? = nil, baseFontSize: Double? = nil, scale: Double? = nil,
            headingFontFamily: String? = nil, headingWeight: Double? = nil,
            headingLetterSpacing: Double? = nil
        ) {
            self.fontFamily = fontFamily; self.baseFontSize = baseFontSize; self.scale = scale
            self.headingFontFamily = headingFontFamily; self.headingWeight = headingWeight
            self.headingLetterSpacing = headingLetterSpacing
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fontFamily = c.lossyString(.fontFamily)
            baseFontSize = c.lossyDouble(.baseFontSize)
            scale = c.lossyDouble(.scale)
            headingFontFamily = c.lossyString(.headingFontFamily)
            headingWeight = c.lossyDouble(.headingWeight)
            headingLetterSpacing = c.lossyDouble(.headingLetterSpacing)
            styles = try? c.decode([String: CmsSiteTextStyleConfig].self, forKey: .styles)
            smartQuotes = try? c.decode(Bool.self, forKey: .smartQuotes)
            paragraphSpacing = c.lossyString(.paragraphSpacing)
        }
    }

    public struct Shape: Codable, Equatable {
        /// Base radius — `radius.sm|md|lg` multiply it. MUI default 4.
        public var borderRadius: Double?
        /// `radius.card`; falls back to borderRadius × 2.
        public var cardRadius: Double?
        /// `radius.input`; falls back to borderRadius.
        public var inputRadius: Double?
        /// `radius.button`; 999 = pill. Falls back to borderRadius.
        public var buttonRadius: Double?

        public init(borderRadius: Double? = nil, cardRadius: Double? = nil,
                    inputRadius: Double? = nil, buttonRadius: Double? = nil) {
            self.borderRadius = borderRadius; self.cardRadius = cardRadius
            self.inputRadius = inputRadius; self.buttonRadius = buttonRadius
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            borderRadius = c.lossyDouble(.borderRadius)
            cardRadius = c.lossyDouble(.cardRadius)
            inputRadius = c.lossyDouble(.inputRadius)
            buttonRadius = c.lossyDouble(.buttonRadius)
        }
    }

    public struct Buttons: Codable, Equatable {
        /// `solid` | `gradient` (contained primary buttons take the brand gradient).
        public var style: String?
        /// Gradient direction in CSS degrees (default 135).
        public var gradientAngle: Double?
        public var fontWeight: Double?
        /// `none` | `uppercase`.
        public var textTransform: String?

        public init(style: String? = nil, gradientAngle: Double? = nil,
                    fontWeight: Double? = nil, textTransform: String? = nil) {
            self.style = style; self.gradientAngle = gradientAngle
            self.fontWeight = fontWeight; self.textTransform = textTransform
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            style = c.lossyString(.style)
            gradientAngle = c.lossyDouble(.gradientAngle)
            fontWeight = c.lossyDouble(.fontWeight)
            textTransform = c.lossyString(.textTransform)
        }
    }

    /// What the site starts in: `light`, `dark` or `system` (as the phone is). Unset is as the phone is.
    public var mode: String?
    /// People may choose light or dark for themselves, on their own phone (`CmsColorMode`).
    public var modeViewerChoice: Bool?
    /// Raw colours by name (`plum`: `#4C2258`), as JSON: what the palette and `semantic` link to (CmsThemeTokens).
    public var primitives: [String: CmsJSON]?
    public var palette: Palette?
    /// Layered over `palette` when the portal renders dark.
    public var darkPalette: Palette?
    /// The site's own meanings, as JSON: a page names one as `color.<name>`.
    public var semantic: [String: CmsJSON]?
    /// What the CMS draws by itself (`tabBar.selected`), as JSON: the names are `CmsThemePart`'s.
    public var components: [String: CmsJSON]?
    public var gradient: Gradient?
    public var typography: Typography?
    public var spacing: Double?
    public var shape: Shape?
    public var buttons: Buttons?
    /// The site's own list styles, by name (CmsListStyle.swift). A key that
    /// names a built-in (`system`, `plain`, `cards`) is ignored.
    public var listStyles: [String: CmsListStyle]?
    /// `system` | `plain` | `cards` | a key of `listStyles`; unset = `system`.
    public var defaultListStyle: String?
    /// The site's own card styles, by name, as JSON (CmsCardStyle.swift).
    public var cardStyles: [String: CmsJSON]?
    /// `plain` | `elevated` | `outlined` | a key of `cardStyles`; unset = `elevated`.
    public var defaultCardStyle: String?
    /// The site's own control styles, by name, as JSON: how its buttons and fields are drawn (CmsControlStyle.swift).
    public var controlStyles: [String: CmsJSON]?
    /// `material` | `ios` | a key of `controlStyles`. The iPhone draws `ios` by itself, and reads only a site's own.
    public var defaultControlStyle: String?
    /// The site's masthead styles, by name, as JSON (CmsMasthead.swift).
    public var mastheads: [String: CmsJSON]?
    /// `standard` | a key of `mastheads`; unset = `standard`.
    public var defaultPageMasthead: CmsJSON?
    public var defaultMasthead: String?
    /// How record forms open: `{ default: sheet|page, viewerChoice }`, as JSON.
    public var formPresentation: CmsJSON?
    /// The Back button of a pushed page: `{ default: native|arrow, viewerChoice }`, as JSON. `arrow` is the app's own (`cmsBackArrow`).
    public var backButton: CmsJSON?
    /// The site's input settings, as JSON: `choiceStyle` is read (the style choice inputs take when they name none).
    public var inputs: CmsJSON?
    /// The site's fonts by name, as JSON: what each is on every platform (CmsThemePlatforms.swift).
    public var fonts: CmsJSON?
    /// The platform the site is designed on, whose values are the usual ones: the iPhone unless it says.
    public var designedFor: String?
    /// What else is different on each other platform, as JSON. `on` lays one over the rest.
    public var platforms: CmsJSON?
    /// The files of the site's own fonts, as JSON: by family, then by weight.
    public var fontFiles: CmsJSON?

    public init(mode: String? = nil, palette: Palette? = nil, darkPalette: Palette? = nil,
                gradient: Gradient? = nil, typography: Typography? = nil, spacing: Double? = nil,
                shape: Shape? = nil, buttons: Buttons? = nil,
                listStyles: [String: CmsListStyle]? = nil, defaultListStyle: String? = nil) {
        self.mode = mode; self.palette = palette; self.darkPalette = darkPalette
        self.gradient = gradient; self.typography = typography; self.spacing = spacing
        self.shape = shape; self.buttons = buttons
        self.listStyles = listStyles; self.defaultListStyle = defaultListStyle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.lossyString(.mode)
        modeViewerChoice = try? c.decodeIfPresent(Bool.self, forKey: .modeViewerChoice)
        primitives = try? c.decodeIfPresent([String: CmsJSON].self, forKey: .primitives)
        palette = try? c.decodeIfPresent(Palette.self, forKey: .palette)
        darkPalette = try? c.decodeIfPresent(Palette.self, forKey: .darkPalette)
        semantic = try? c.decodeIfPresent([String: CmsJSON].self, forKey: .semantic)
        components = try? c.decodeIfPresent([String: CmsJSON].self, forKey: .components)
        gradient = try? c.decodeIfPresent(Gradient.self, forKey: .gradient)
        typography = try? c.decodeIfPresent(Typography.self, forKey: .typography)
        spacing = c.lossyDouble(.spacing)
        shape = try? c.decodeIfPresent(Shape.self, forKey: .shape)
        buttons = try? c.decodeIfPresent(Buttons.self, forKey: .buttons)
        // A style that names a colour the site doesn't have keeps its built-in one. A name that says how its words are lettered
        // says it here too.
        let tokens = tokens
        func styles(_ key: CodingKeys) -> [String: CmsJSON]? {
            (try? c.decodeIfPresent([String: CmsJSON].self, forKey: key))?.mapValues { tokens.lettered(tokens.withoutUnknownColours($0)) }
        }
        listStyles = styles(.listStyles)?.compactMapValues(CmsListStyle.init(json:))
        defaultListStyle = c.lossyString(.defaultListStyle)
        cardStyles = styles(.cardStyles)
        defaultCardStyle = c.lossyString(.defaultCardStyle)
        controlStyles = (try? c.decodeIfPresent([String: CmsJSON].self, forKey: .controlStyles))?.mapValues(tokens.withoutUnknownColours)
        defaultControlStyle = c.lossyString(.defaultControlStyle)
        mastheads = styles(.mastheads)
        defaultPageMasthead = try? c.decode(CmsJSON.self, forKey: .defaultPageMasthead)
        defaultMasthead = c.lossyString(.defaultMasthead)
        formPresentation = try? c.decodeIfPresent(CmsJSON.self, forKey: .formPresentation)
        backButton = try? c.decodeIfPresent(CmsJSON.self, forKey: .backButton)
        inputs = try? c.decodeIfPresent(CmsJSON.self, forKey: .inputs)
        fonts = try? c.decodeIfPresent(CmsJSON.self, forKey: .fonts)
        designedFor = c.lossyString(.designedFor)
        platforms = try? c.decodeIfPresent(CmsJSON.self, forKey: .platforms)
        fontFiles = try? c.decodeIfPresent(CmsJSON.self, forKey: .fontFiles)
    }

    /// Its fonts by name, and what each is on every platform.
    public var themeFonts: CmsThemeFonts {
        CmsThemeFonts(designedFor: designedFor, fonts: fonts, fontFiles: fontFiles, body: typography?.fontFamily,
                      heading: typography?.headingFontFamily, styles: (typography?.styles ?? [:]).compactMapValues(\.fontFamily))
    }

    /// The theme as one platform has it: what the site says is different there of shapes and controls, over the rest. Its fonts stay
    /// as they are written, and are read there by `CmsThemeFonts`.
    public func on(_ platform: CmsThemePlatform) -> CmsPortalThemeConfig {
        guard let over = platforms?.objectValue?[platform.rawValue]?.objectValue, (designedFor.flatMap(CmsThemePlatform.init(rawValue:)) ?? .ios) != platform else { return self }
        func laid<Part: Codable>(_ part: Part?, _ key: String) -> Part? {
            guard let own = over[key]?.objectValue, !own.isEmpty else { return part }
            // main-thread-ok: a few settings, and only where the site says they are different on this platform
            let usual = part.flatMap { try? JSONDecoder().decode(CmsJSON.self, from: JSONEncoder().encode($0)) }?.objectValue ?? [:]
            // main-thread-ok: as above
            return (try? JSONDecoder().decode(Part.self, from: JSONEncoder().encode(CmsJSON.object(usual.merging(own) { $1 })))) ?? part
        }
        var config = self
        config.shape = laid(shape, "shape")
        config.buttons = laid(buttons, "buttons")
        config.inputs = laid(inputs, "inputs")
        config.defaultControlStyle = over["defaultControlStyle"]?.stringValue ?? defaultControlStyle
        return config
    }

    /// The theme as a screen this wide has it: a name with smaller sizes for narrower ones (`sizeBelow`) is that large, and so are the
    /// styles in it. Before anything else is read from the theme, and always from the site's own, never from one already settled.
    package func at(width: Double) -> CmsPortalThemeConfig {
        let meanings = CmsLettering.at(width: width, semantic), parts = CmsLettering.at(width: width, components)
        guard meanings != nil || parts != nil else { return self }
        var config = self
        config.semantic = meanings ?? semantic
        config.components = parts ?? components
        let tokens = config.tokens
        config.cardStyles = cardStyles?.mapValues(tokens.lettered)
        config.mastheads = mastheads?.mapValues(tokens.lettered)
        config.listStyles = listStyles?.mapValues { style in
            // main-thread-ok: a few settings, and only where the site has sizes for narrower screens
            guard let json = try? JSONDecoder().decode(CmsJSON.self, from: JSONEncoder().encode(style)) else { return style }
            return CmsListStyle(json: tokens.lettered(json)) ?? style
        }
        return config
    }

    /// The theme's colours as names linked to names, and the way through them.
    public var tokens: CmsThemeTokens {
        CmsThemeTokens(primitives: primitives, palette: palette?.links ?? [:], darkPalette: darkPalette?.links ?? [:],
                       semantic: semantic, components: components)
    }
}

private extension KeyedDecodingContainer {
    /// String, or nil for absent / null / wrong-typed / empty (the web's
    /// truthiness checks treat "" as unset).
    func lossyString(_ key: Key) -> String? {
        guard let s = try? decodeIfPresent(String.self, forKey: key), !s.isEmpty else { return nil }
        return s
    }

    /// The strings of a list, skipping anything that is not one; nil when the
    /// key is absent or not a list.
    func lossyStrings(_ key: Key) -> [String]? {
        guard var list = try? nestedUnkeyedContainer(forKey: key) else { return nil }
        var out: [String] = []
        while !list.isAtEnd {
            if let s = try? list.decode(String.self) { out.append(s) }
            else { _ = try? list.decode(CmsSkippedValue.self) }
        }
        return out
    }

    /// Number, accepting a numeric string; nil otherwise.
    func lossyDouble(_ key: Key) -> Double? {
        if let n = try? decodeIfPresent(Double.self, forKey: key) { return n }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}

private extension CmsListStyle {
    /// From a theme's JSON; nil for anything but an object.
    init?(json: CmsJSON) {
        guard json.objectValue != nil, let data = try? JSONEncoder().encode(json),
              let style = try? JSONDecoder().decode(CmsListStyle.self, from: data) else { return nil }
        self = style
    }
}

/// Decodes and discards one value of any type, so a list can step past an
/// entry of the wrong type.
private struct CmsSkippedValue: Decodable {
    init(from decoder: Decoder) throws {}
}

// MARK: - RGBA maths (twins of MUI's colorManipulator)

/// sRGB components 0…1. The maths the web runs on CSS strings (darken,
/// alpha, getContrastText) runs here on parsed components.
package struct CmsRGBA: Equatable, Sendable {
    package var r: Double, g: Double, b: Double, a: Double

    package init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// Hex `#rgb|#rrggbb|#rrggbbaa` or `rgb()/rgba()`.
    package init?(css: String?) {
        guard let c = CmsCss.rgba(css) else { return nil }
        self = c
    }

    package var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    /// MUI `darken`: each channel × (1 − coefficient); alpha kept.
    func darkened(_ coefficient: Double) -> CmsRGBA {
        let k = 1 - min(max(coefficient, 0), 1)
        return CmsRGBA(r: r * k, g: g * k, b: b * k, a: a)
    }

    /// MUI `alpha`: REPLACES the alpha channel.
    func withAlpha(_ value: Double) -> CmsRGBA {
        CmsRGBA(r: r, g: g, b: b, a: min(max(value, 0), 1))
    }

    /// MUI `getContrastText` (contrastThreshold 3): white when it reaches
    /// 3:1 against this fill, else rgba(0,0,0,0.87).
    package var contrastText: CmsRGBA { variant(.contrast) }

    /// The colour's `.soft` wash or `.contrast` ink.
    func variant(_ variant: CmsColourName.Variant) -> CmsRGBA {
        let c = variant.of(r: r, g: g, b: b)
        return CmsRGBA(r: c.r, g: c.g, b: c.b, a: c.a)
    }
}

// MARK: - Resolved theme

public struct CmsPortalTheme {
    /// No other one made has this number, on this page or another: what was drawn in other colours is known by it, and drawn again.
    package let version: Int
    private static let made = OSAllocatedUnfairLock(initialState: 0)
    package let isDark: Bool
    package let primary: Color
    package let primaryContrast: Color
    let secondary: Color
    let secondaryContrast: Color
    let background: Color
    let paper: Color
    package let textPrimary: Color
    package let textSecondary: Color
    let divider: Color
    let success: Color
    package let warning: Color
    package let error: Color
    let info: Color
    /// `color.*.soft`: a status colour at 14%, the wash behind a status pill.
    let primarySoft: Color
    let successSoft: Color
    let warningSoft: Color
    let errorSoft: Color

    // Brand tokens (CmsBrandTokens in portalTheme.ts).
    package let accent: Color
    let tint: Color
    let surfaceMuted: Color
    /// Component values behind primary / accent / tint / surfaceMuted (for
    /// exact parity checks against the web's derivation).
    let primaryRGBA: CmsRGBA
    let accentRGBA: CmsRGBA
    let tintRGBA: CmsRGBA
    let surfaceMutedRGBA: CmsRGBA
    private let infoRGBA: CmsRGBA
    /// Every palette role's colour, for list styles (which name roles).
    let roleRGBA: [CmsPaletteRole: CmsRGBA]
    /// The site's own meanings, by the name a page gives them: `color.recordPending`.
    let ownRGBA: [String: CmsRGBA]
    /// What a fill of one of those runs to (`{ light, to }`), for the ones that do.
    let runsRGBA: [String: CmsRGBA]
    /// The same of the parts the CMS draws by itself.
    let partRuns: [CmsThemePart: CmsRGBA]
    /// The parts the site gives a colour of its own.
    let partRGBA: [CmsThemePart: CmsRGBA]
    /// How much of its round a badge's symbol takes (`badge.icon`'s `scale`, from 0.3 to 0.9).
    let badgeScale: CGFloat
    /// How words in the site's own meanings and in its parts are lettered, where its theme says: by `color.jobName`, and by part.
    package let ownLettering: [String: CmsLettering]
    let partLettering: [CmsThemePart: CmsLettering]
    /// See `onRaisedCards` and `onRaisedSteps`.
    private(set) var isRaised = false, isInSteps = false
    /// Brand gradient: the theme's stops (its dark ones when dark), or
    /// accent → primary, at `gradientAngle` CSS degrees.
    package let gradient: LinearGradient
    let gradientStops: [CmsRGBA]
    let gradientAngle: Double
    /// It runs from corner to corner of what it fills (`gradient(across:)`).
    let gradientCorners: Bool
    /// Base radius (`shape.borderRadius`, MUI default 4).
    let baseRadius: CGFloat
    let cardRadius: CGFloat
    let inputRadius: CGFloat
    let buttonRadius: CGFloat
    /// The site set its own button corners (shape.buttonRadius, or the borderRadius
    /// they fall back to). Unset, native buttons keep the system's shape: the web's
    /// 4 px is MUI's default, not the site's design.
    let setsButtonRadius: Bool
    /// The site set its own card corners (shape.cardRadius, or borderRadius).
    let setsCardRadius: Bool
    /// The site set its own field corners (shape.inputRadius, or borderRadius).
    let setsInputRadius: Bool
    /// `solid` | `gradient`.
    let buttonStyle: String
    let buttonFontWeight: Font.Weight?
    let buttonUppercase: Bool
    /// What the site's own control style says of the parts an iPhone reads it for. Empty for a site that has none.
    let controls: CmsControlStyle
    /// See `cardShadow`.
    let cardShadowSpec: [String: CmsJSON]?

    /// True when the site's palette (its dark one when dark) names a page
    /// background. Only then does a native page paint `background`; a site
    /// that sets none keeps iOS's own system background.
    let setsPageBackground: Bool
    /// Words on a page that no part of the theme speaks for: the site's own `text` where its palette names one. A site that
    /// names none keeps the app's, which is iOS's.
    let ink: Color
    /// True when this theme follows the embedding host app's live `RipulTheme`
    /// rather than the CMS site's standalone palette & typography.
    public let isHostTheme: Bool
    /// Which font each of the site's lists of them is drawn in here.
    let picker: CmsFontPicker
    /// The site's body font: the first in `typography.fontFamily` that is here. Nil = the system font.
    let bodyFace: CmsFontFace?
    var fontFamily: String? { bodyFace?.family }

    // Heading typography (h1–h6).
    let headingFace: CmsFontFace?
    /// A page header's title is a heading, in a theme that names the font for those (`fonts.heading`). In one from before fonts had
    /// names it is in the site's own, as it always was.
    let titleFace: CmsFontFace?
    let headingWeight: Font.Weight?
    /// Tracking in em — multiply by the font size for points.
    let headingLetterSpacing: Double?

    /// `isRaised`: in the app's colours, as iOS draws them on something that stands over a page (`cmsIsRaised`).
    /// `platform`: whose version of the theme this is, in an editor that shows another's.
    public init(config: CmsPortalThemeConfig?, effectiveDark: Bool = false, source: CmsThemeSource = .site, isRaised: Bool = false, platform: CmsThemePlatform = .ios) {
        let config = config?.on(platform)
        let dark: Bool
        if source == .host {
            dark = effectiveDark
        } else {
            switch config?.mode {
            case "dark": dark = true
            case "light": dark = false
            default: dark = effectiveDark
            }
        }
        version = Self.made.withLock { $0 += 1; return $0 }
        isDark = dark
        isHostTheme = (source == .host)
        // Every link followed to its colour, in this mode. A role the site leaves unset, or links to
        // nothing, isn't here, and takes the default below.
        let tokens = config?.tokens ?? CmsThemeTokens()
        let palette = tokens.colours(dark: dark)

        func rgba(_ raw: String?, _ fallback: String) -> CmsRGBA {
            CmsRGBA(css: raw) ?? CmsRGBA(css: fallback)!
        }
        // MUI createTheme defaults per mode (light / dark).
        let sitePrimaryRGBA = rgba(palette[.primary], dark ? "#90caf9" : "#1976d2")
        let siteSecondaryRGBA = rgba(palette[.secondary], dark ? "#ce93d8" : "#9c27b0")
        let siteTextRGBA = rgba(palette[.text], dark ? "#ffffff" : "rgba(0,0,0,0.87)")
        let siteMutedTextRGBA = rgba(palette[.mutedText], dark ? "rgba(255,255,255,0.7)" : "rgba(0,0,0,0.6)")
        let siteBgRGBA = rgba(palette[.background], dark ? "#121212" : "#ffffff")
        let sitePaperRGBA = rgba(palette[.paper], dark ? "#121212" : "#ffffff")
        let siteDividerRGBA = rgba(palette[.divider], dark ? "rgba(255,255,255,0.12)" : "rgba(0,0,0,0.12)")
        let siteSuccessRGBA = rgba(palette[.success], dark ? "#66bb6a" : "#2e7d32")
        let siteWarningRGBA = rgba(palette[.warning], dark ? "#ffa726" : "#ed6c02")
        let siteErrorRGBA = rgba(palette[.error], dark ? "#f44336" : "#d32f2f")
        let siteInfoRGBA = (dark ? CmsRGBA(css: "#29b6f6") : CmsRGBA(css: "#0288d1"))!

        let primaryRGBA: CmsRGBA
        let primaryContrastRGBA: CmsRGBA
        let secondaryRGBA = siteSecondaryRGBA
        let textRGBA: CmsRGBA
        let mutedTextRGBA: CmsRGBA
        let bgRGBA: CmsRGBA
        let paperRGBA: CmsRGBA
        let dividerRGBA: CmsRGBA
        let successRGBA: CmsRGBA
        let warningRGBA: CmsRGBA
        let errorRGBA: CmsRGBA
        let infoRGBA: CmsRGBA
        let accentRGBA: CmsRGBA
        let tintRGBA: CmsRGBA
        let surfaceMutedRGBA: CmsRGBA

        if source == .host {
            primaryRGBA = Self.hostRGBA(.accent, dark: dark, isRaised: isRaised, fallback: sitePrimaryRGBA)
            primaryContrastRGBA = Self.hostRGBA(.onAccent, dark: dark, isRaised: isRaised, fallback: primaryRGBA.contrastText)
            bgRGBA = Self.hostRGBA(.surfaceSunken, dark: dark, isRaised: isRaised, fallback: siteBgRGBA)
            paperRGBA = Self.hostRGBA(.surface, dark: dark, isRaised: isRaised, fallback: sitePaperRGBA)
            textRGBA = Self.hostRGBA(.text, dark: dark, isRaised: isRaised, fallback: siteTextRGBA)
            mutedTextRGBA = Self.hostRGBA(.textSecondary, dark: dark, isRaised: isRaised, fallback: siteMutedTextRGBA)
            dividerRGBA = Self.hostRGBA(.separator, dark: dark, isRaised: isRaised, fallback: siteDividerRGBA)
            successRGBA = Self.hostRGBA(.success, dark: dark, isRaised: isRaised, fallback: siteSuccessRGBA)
            warningRGBA = Self.hostRGBA(.warning, dark: dark, isRaised: isRaised, fallback: siteWarningRGBA)
            errorRGBA = Self.hostRGBA(.danger, dark: dark, isRaised: isRaised, fallback: siteErrorRGBA)
            infoRGBA = Self.hostRGBA(.info, dark: dark, isRaised: isRaised, fallback: siteInfoRGBA)
            accentRGBA = primaryRGBA.darkened(0.18)
            tintRGBA = primaryRGBA.withAlpha(dark ? 0.18 : 0.10)
            // Recessed fill inside `paper` cards matches Ripul's native `surfaceSunken` wells.
            surfaceMutedRGBA = bgRGBA
        } else {
            primaryRGBA = sitePrimaryRGBA
            primaryContrastRGBA = sitePrimaryRGBA.contrastText
            bgRGBA = siteBgRGBA
            paperRGBA = sitePaperRGBA
            textRGBA = siteTextRGBA
            mutedTextRGBA = siteMutedTextRGBA
            dividerRGBA = siteDividerRGBA
            successRGBA = siteSuccessRGBA
            warningRGBA = siteWarningRGBA
            errorRGBA = siteErrorRGBA
            infoRGBA = siteInfoRGBA
            // deriveBrand — mirror exactly.
            accentRGBA = CmsRGBA(css: palette[.accent]) ?? primaryRGBA.darkened(0.35)
            tintRGBA = CmsRGBA(css: palette[.tint]) ?? primaryRGBA.withAlpha(dark ? 0.18 : 0.08)
            surfaceMutedRGBA = CmsRGBA(css: palette[.surfaceMuted]) ?? textRGBA.withAlpha(dark ? 0.06 : 0.035)
        }

        primary = primaryRGBA.color
        primaryContrast = primaryContrastRGBA.color
        secondary = secondaryRGBA.color
        secondaryContrast = secondaryRGBA.contrastText.color
        background = bgRGBA.color
        paper = paperRGBA.color
        textPrimary = textRGBA.color
        textSecondary = mutedTextRGBA.color
        divider = dividerRGBA.color
        success = successRGBA.color
        warning = warningRGBA.color
        error = errorRGBA.color
        primarySoft = primaryRGBA.withAlpha(0.14).color
        successSoft = successRGBA.withAlpha(0.14).color
        warningSoft = warningRGBA.withAlpha(0.14).color
        errorSoft = errorRGBA.withAlpha(0.14).color
        info = infoRGBA.color
        self.infoRGBA = infoRGBA

        self.primaryRGBA = primaryRGBA
        self.accentRGBA = accentRGBA
        self.tintRGBA = tintRGBA
        self.surfaceMutedRGBA = surfaceMutedRGBA
        accent = accentRGBA.color
        tint = tintRGBA.color
        surfaceMuted = surfaceMutedRGBA.color
        let roles: [CmsPaletteRole: CmsRGBA] = [
            .primary: primaryRGBA, .secondary: secondaryRGBA, .accent: accentRGBA, .tint: tintRGBA,
            .background: bgRGBA,
            .paper: paperRGBA,
            .surfaceMuted: surfaceMutedRGBA,
            .divider: dividerRGBA,
            .text: textRGBA,
            .mutedText: mutedTextRGBA,
            .success: successRGBA, .warning: warningRGBA, .error: errorRGBA,
        ]
        roleRGBA = roles
        /// Where a link leads, as a colour. In a host's colours, one that goes through a role is the
        /// host's: `recordPending` → `warning` is its warning, not the site's orange.
        func colour(_ trace: CmsThemeTokens.Trace) -> CmsRGBA? {
            if source == .host, let role = trace.role { return roles[role] }
            switch trace.end {
            case .colour(let css): return CmsRGBA(css: css)
            case .role(let role): return roles[role]
            case .broken: return nil
            }
        }
        var own: [String: CmsRGBA] = [:]
        for name in tokens.semantic.keys {
            let named = "color.\(name)"
            guard CmsColourName(named)?.isRole == false else { continue }
            own[named] = colour(tokens.meaning(name, dark: dark))
        }
        ownRGBA = own
        // In a host's own colours a fill is plain.
        let runs = source == .host ? [:] : own.keys.reduce(into: [String: CmsRGBA]()) { found, named in
            found[named] = tokens.run(of: String(named.dropFirst("color.".count)), dark: dark).flatMap(colour)
        }
        runsRGBA = runs
        partRuns = source == .host ? [:] : CmsThemePart.allCases.reduce(into: [CmsThemePart: CmsRGBA]()) { found, part in
            found[part] = tokens.run(of: part, dark: dark).flatMap(colour)
        }
        var parts: [CmsThemePart: CmsRGBA] = [:]
        for part in CmsThemePart.allCases { parts[part] = tokens.part(part, dark: dark).flatMap(colour) }
        partRGBA = parts
        let scale = config?.components?[CmsThemePart.badgeIcon.rawValue]?.objectValue?["scale"]?.doubleValue
        badgeScale = scale.flatMap { (0.3...0.9).contains($0) ? CGFloat($0) : nil } ?? 0.6
        ownLettering = Dictionary(uniqueKeysWithValues: tokens.semantic.keys.compactMap { name in tokens.lettering(of: name).map { ("color.\(name)", $0) } })
        partLettering = Dictionary(uniqueKeysWithValues: CmsThemePart.allCases.compactMap { part in tokens.lettering(of: part).map { (part, $0) } })
        // brandGradient (portalTheme.ts): own stops, dark ones when dark, else
        // accent → primary; fewer than two readable stops is no gradient of its own.
        func readable(_ stops: [String]?) -> [CmsRGBA]? {
            let parsed = (stops ?? []).compactMap { colour(tokens.follow($0, dark: dark)) }
            return parsed.count >= 2 ? parsed : nil
        }
        let ownGradient = config?.gradient
        let stops = (source == .host ? nil : (dark ? readable(ownGradient?.darkStops) : nil) ?? readable(ownGradient?.stops))
            ?? [accentRGBA, primaryRGBA]
        gradientStops = stops
        let angle = ownGradient?.angle ?? config?.buttons?.gradientAngle ?? 135
        gradientAngle = angle
        let points = Self.gradientPoints(angle: angle)
        gradient = LinearGradient(colors: stops.map(\.color),
                                  startPoint: points.start, endPoint: points.end)
        gradientCorners = source != .host && ownGradient?.corners == true

        let shape = config?.shape
        let radius = shape?.borderRadius ?? 4
        baseRadius = CGFloat(radius)
        cardRadius = CGFloat(shape?.cardRadius ?? radius * 2)
        inputRadius = CGFloat(shape?.inputRadius ?? radius)
        buttonRadius = CGFloat(shape?.buttonRadius ?? radius)
        setsButtonRadius = shape?.buttonRadius != nil || shape?.borderRadius != nil
        setsInputRadius = shape?.inputRadius != nil || shape?.borderRadius != nil
        setsCardRadius = shape?.cardRadius != nil || shape?.borderRadius != nil
        buttonStyle = config?.buttons?.style ?? "solid"
        buttonFontWeight = config?.buttons?.fontWeight.map(CmsTypography.weight(css:))
        buttonUppercase = config?.buttons?.textTransform == "uppercase"
        controls = source == .host ? CmsControlStyle() : CmsControlStyle(config)
        cardShadowSpec = source == .host ? nil
            : CmsCardStyles.get(CmsCardStyles.resolve(config: config, name: CmsCardStyles.name(config: config, block: nil)).json, ["surface", "shadow"])?.objectValue

        // In host mode, let the embedding Ripul screen's own background shine through edge-to-edge.
        setsPageBackground = source == .host ? false : (palette[.background] != nil)
        ink = source == .host || palette[.text] == nil ? Color.ripul(.text) : textRGBA.color
        let typography = config?.typography
        picker = CmsFontPicker(config?.themeFonts ?? CmsThemeFonts(), on: platform)
        if source == .host {
            let hostFace = RipulTheme.face(.text)
            bodyFace = hostFace.hasPrefix("system") ? nil : CmsSiteText.installedFamily(stack: hostFace).map { CmsFontFace(family: $0) }
            (headingFace, titleFace) = (bodyFace, bodyFace)
        } else {
            // The first of its fonts this device has, or can fetch: a site's list names its
            // web font first (freight-sans-pro), then the one an app bundles (Source Sans 3).
            bodyFace = picker.body
            // Headings resolving to nothing fall back to the body family, as the web's inherit.
            headingFace = picker.heading ?? bodyFace
            titleFace = picker.fonts.font(CmsThemeFonts.heading)?.isWritten == true ? headingFace : bodyFace
        }
        headingWeight = typography?.headingWeight.map(CmsTypography.weight(css:))
        headingLetterSpacing = typography?.headingLetterSpacing
    }

    /// Resolve one `RipulTheme` semantic role to concrete sRGB components for the requested appearance.
    static func hostRGBA(_ role: RipulColorRole, dark: Bool, isRaised: Bool = false, fallback: CmsRGBA) -> CmsRGBA {
        let value = RipulTheme.color(role)
        let literal = (dark ? value.dark : nil) ?? value.light
        if case .rgba(let r, let g, let b, let a) = literal {
            return CmsRGBA(r: r, g: g, b: b, a: a)
        }
        #if canImport(UIKit)
        let uiColor = RipulTheme.platformColor(value)
            .resolvedColor(with: UITraitCollection { $0.userInterfaceStyle = dark ? .dark : .light; $0.userInterfaceLevel = isRaised ? .elevated : .base })
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return CmsRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
        }
        #elseif canImport(AppKit)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var resolved: CmsRGBA?
        appearance?.performAsCurrentDrawingAppearance {
            if let srgb = RipulTheme.platformColor(value).usingColorSpace(.sRGB) {
                resolved = CmsRGBA(
                    r: Double(srgb.redComponent),
                    g: Double(srgb.greenComponent),
                    b: Double(srgb.blueComponent),
                    a: Double(srgb.alphaComponent)
                )
            }
        }
        if let resolved { return resolved }
        #endif
        return fallback
    }

    /// `family` when this device has it, else nil (the system font draws).
    static func installedFamily(_ family: String?) -> String? {
        guard let family else { return nil }
        #if os(iOS)
        return UIFont.familyNames.contains(family) ? family : nil
        #elseif os(macOS)
        return NSFontManager.shared.availableFontFamilies.contains(family) ? family : nil
        #else
        return nil
        #endif
    }

    private static let faceCacheLock = NSLock()
    private static var faceCache: [String: String] = [:]

    /// Resolves the closest upright, non-condensed PostScript face for a multi-face
    /// installed font family (e.g. "Avenir Next" + `.heavy` -> "AvenirNext-Heavy").
    /// SwiftUI's `Font.custom(family, size:).weight(weight)` ignores `.weight` on
    /// many static multi-face families on iOS and falls back to Regular.
    public static func faceName(family: String, weight: Font.Weight) -> String {
        if let fetched = CmsFontLibrary.shared.face(family, CmsTypography.css(weight)) { return fetched }
        let key = "\(family)#\(weightKey(weight))"
        faceCacheLock.lock()
        if let cached = faceCache[key] {
            faceCacheLock.unlock()
            return cached
        }
        faceCacheLock.unlock()

        var bestName = family
        var bestDistance = CGFloat.greatestFiniteMagnitude
        #if os(iOS)
        let target = uiFontWeight(weight).rawValue
        for psName in UIFont.fontNames(forFamilyName: family) {
            guard let uiFont = UIFont(name: psName, size: 16) else { continue }
            let symbolic = uiFont.fontDescriptor.symbolicTraits
            if symbolic.contains(.traitItalic) || symbolic.contains(.traitCondensed) { continue }
            let traits = uiFont.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
            let faceWeight = (traits?[.weight] as? CGFloat) ?? UIFont.Weight.regular.rawValue
            let dist = abs(faceWeight - target)
            if dist < bestDistance {
                bestDistance = dist
                bestName = psName
            }
        }
        #elseif os(macOS)
        let target = nsFontWeight(weight).rawValue
        for member in NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [] {
            guard let psName = member.first as? String, let nsFont = NSFont(name: psName, size: 16) else { continue }
            let symbolic = nsFont.fontDescriptor.symbolicTraits
            if symbolic.contains(.italic) || symbolic.contains(.condensed) { continue }
            let traits = nsFont.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
            let faceWeight = (traits?[.weight] as? CGFloat) ?? NSFont.Weight.regular.rawValue
            let dist = abs(faceWeight - target)
            if dist < bestDistance {
                bestDistance = dist
                bestName = psName
            }
        }
        #endif

        faceCacheLock.lock()
        faceCache[key] = bestName
        faceCacheLock.unlock()
        return bestName
    }

    /// The family's own upright font called Book, where it has one: it weighs the same as its regular by the system's reckoning, and
    /// is drawn lighter. Nil otherwise.
    static func bookFaceName(family: String) -> String? {
        let key = "\(family)#book"
        faceCacheLock.lock()
        defer { faceCacheLock.unlock() }
        if let cached = faceCache[key] { return cached.isEmpty ? nil : cached }
        #if os(iOS)
        let names = UIFont.fontNames(forFamilyName: family)
        #elseif os(macOS)
        let names = (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { $0.first as? String }
        #else
        let names: [String] = []
        #endif
        let found = names.first { $0.lowercased().hasSuffix("-book") } ?? ""
        faceCache[key] = found
        return found.isEmpty ? nil : found
    }

    private static func weightKey(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight: return "ultraLight"
        case .thin: return "thin"
        case .light: return "light"
        case .medium: return "medium"
        case .semibold: return "semibold"
        case .bold: return "bold"
        case .heavy: return "heavy"
        case .black: return "black"
        default: return "regular"
        }
    }

    #if os(iOS)
    private static func uiFontWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #elseif os(macOS)
    private static func nsFontWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
    #endif

    /// A font at `size` and `weight` in the site's family, or the system font.
    public func font(size: CGFloat, weight: Font.Weight) -> Font {
        guard let bodyFace else { return .system(size: size, weight: weight) }
        return Font.custom(bodyFace.name(weight), size: size * bodyFace.scale)
    }

    /// The same at exactly `size`, for one that already follows the person's text size (`@ScaledMetric`):
    /// `Font.custom(_:size:)` grows by itself, so it would scale such a size a second time.
    func font(exactly size: CGFloat, weight: Font.Weight) -> Font {
        bodyFace?.font(exactly: size, weight: weight) ?? .system(size: size, weight: weight)
    }

    /// How much of a line's height over the letters' feet its capitals are, in the font a name asks for or the site's own (`CmsLettersOnly`).
    func capitals(of named: CmsLettering?, weight: Font.Weight) -> CGFloat {
        #if canImport(UIKit)
        let font = (face(of: named) ?? bodyFace).flatMap { UIFont(name: $0.name(weight), size: 100) } ?? .systemFont(ofSize: 100)
        if font.ascender > 0 { return font.capHeight / font.ascender }
        #endif
        return 0.73
    }

    #if os(iOS)
    /// The site's family for a UIKit control, or nil when the site names none.
    func uiFont(size: CGFloat, weight: Font.Weight) -> UIFont? {
        bodyFace.flatMap { UIFont(name: $0.name(weight), size: size * $0.scale) }
    }
    #endif

    /// A Dynamic-Type-scaling font at `size` and `weight` in the site's family, or the system font.
    public func font(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) -> Font {
        guard let bodyFace else { return .system(size: size, weight: weight) }
        return Font.custom(bodyFace.name(weight), size: size * bodyFace.scale, relativeTo: style)
    }

    /// A system text style in the site's family, growing with the person's text size. A site with no family
    /// keeps the system's own font and size; `size` is the family's at the default text size.
    public func font(_ style: Font.TextStyle, weight: Font.Weight = .regular, size: CGFloat? = nil) -> Font {
        guard let bodyFace else { return .system(style, weight: weight) }
        return .custom(bodyFace.name(weight), size: (size ?? Self.points(style)) * bodyFace.scale, relativeTo: style)
    }

    /// What its words are drawn in here, for a check: the font of its regular weight. Nil for the system's.
    package var drawnFont: String? { bodyFace?.name(.regular) }

    /// The font a list of them (CSS) is drawn in here, for a text that names its own. Nil: the system's.
    func face(_ stack: String?) -> CmsFontFace? { stack == nil ? nil : picker.face(stack) }

    /// A page header's title.
    func titleFont(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) -> Font {
        titleFace.map { .custom($0.name(weight), size: size * $0.scale, relativeTo: style) } ?? .system(size: size, weight: weight)
    }

    /// A heading in the site's font for them. Nil where it has none.
    func headingFont(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) -> Font? {
        headingFace.map { face in face.font(weight) { .custom($0, size: size * face.scale, relativeTo: style) } }
    }

    private static func points(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }

    /// CSS `linear-gradient(<angle>deg, …)` direction as SwiftUI unit points:
    /// 0deg runs bottom→top, 90deg left→right, 135deg top-left→bottom-right.
    /// The direction vector is scaled so its dominant axis spans the box
    /// edge-to-edge (exact for multiples of 45° on a square, which is what
    /// the web's corner-to-corner gradient line reduces to).
    static func gradientPoints(angle: Double) -> (start: UnitPoint, end: UnitPoint) {
        let rad = angle * .pi / 180
        var dx = sin(rad)
        var dy = -cos(rad) // SwiftUI y grows downward
        let scale = max(abs(dx), abs(dy))
        if scale > 0 { dx /= scale; dy /= scale }
        return (UnitPoint(x: 0.5 - dx / 2, y: 0.5 - dy / 2), UnitPoint(x: 0.5 + dx / 2, y: 0.5 + dy / 2))
    }

    /// First family of a CSS font stack, unquoted; generic families (which
    /// mean "the system font" natively) return nil.
    static func firstFamily(_ stack: String?) -> String? {
        guard let first = stack?.split(separator: ",").first else { return nil }
        let name = first.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        let generic: Set<String> = ["sans-serif", "serif", "monospace", "system-ui", "-apple-system", "inherit", "cursive", "fantasy"]
        return name.isEmpty || generic.contains(name.lowercased()) ? nil : name
    }

    /// Token table — mirror of COLOR_PATHS in colorTokens.ts. Non-token
    /// values fall through to the CSS parser; unknowns return nil.
    /// `color.gradient` is a FILL, not a colour — it resolves nil here (the
    /// web's CSS would reject it as a text colour too); use `fill(_:)`.
    /// MUI palette paths and the colour token each is.
    static let muiPaletteAliases: [String: String] = [
        "text.primary": "color.text.primary", "text.secondary": "color.text.secondary",
        "text.disabled": "color.text.disabled",
        "primary.main": "color.primary", "primary.contrastText": "color.primary.contrast",
        "secondary.main": "color.secondary", "secondary.contrastText": "color.secondary.contrast",
        "error.main": "color.error", "warning.main": "color.warning", "info.main": "color.info",
        "success.main": "color.success",
        "background.default": "color.background", "background.paper": "color.paper",
        "divider": "color.divider", "common.white": "color.common.white", "common.black": "color.common.black",
    ]

    /// Text's colour: the value resolved, else the site's text colour (the web's
    /// inherited `text.primary`), never the system's own black.
    public func textColor(_ value: String?) -> Color { resolve(value) ?? textPrimary }

    public func resolve(_ value: String?) -> Color? {
        guard let value, !value.isEmpty else { return nil }
        // MUI's own palette paths (`text.primary`, `primary.main`): the web hands
        // any value that isn't a token to MUI, which reads these from the palette.
        if let token = Self.muiPaletteAliases[value] { return resolve(token) }
        switch value {
        case "color.primary": return primary
        case "color.primary.contrast": return primaryContrast
        case "color.secondary": return secondary
        case "color.secondary.contrast": return secondaryContrast
        case "color.error": return error
        case "color.warning": return warning
        case "color.info": return info
        case "color.success": return success
        case "color.text.primary": return textPrimary
        case "color.text.secondary", "color.mutedText": return textSecondary
        case "color.text.disabled": return isDark ? Color(white: 1, opacity: 0.5) : Color(white: 0, opacity: 0.38)
        case "color.background": return background
        case "color.paper": return paper
        case "color.divider": return divider
        case "color.common.white": return .white
        case "color.common.black": return .black
        case "color.accent": return accent
        case "color.tint": return tint
        case "color.surfaceMuted": return surfaceMuted
        case "color.primary.soft": return primarySoft
        case "color.success.soft": return successSoft
        case "color.warning.soft": return warningSoft
        case "color.error.soft": return errorSoft
        case "color.gradient": return nil
        default: break
        }
        if let named = lookup(value) { return named.color }
        // One of the site's own that it doesn't have (check_site: colour-unknown) draws in the muted
        // text colour, as on the web: readable as words, and plain as a fill.
        return CmsColourName(value) == nil ? CmsCss.color(value) : textSecondary
    }

    /// The colour a `color.*` name has in this theme (the web's `lookupColor`); nil for a name it
    /// doesn't have, and for anything that isn't one.
    func lookup(_ value: String) -> CmsRGBA? {
        if let own = ownRGBA[value] { return own }
        switch value {
        case "color.info": return infoRGBA
        case "color.common.white": return CmsRGBA(r: 1, g: 1, b: 1)
        case "color.common.black": return CmsRGBA(r: 0, g: 0, b: 0)
        case "color.text.disabled": return isDark ? CmsRGBA(r: 1, g: 1, b: 1, a: 0.5) : CmsRGBA(r: 0, g: 0, b: 0, a: 0.38)
        default: break
        }
        guard let name = CmsColourName(value),
              let base = name.role.map({ roleRGBA[$0] }) ?? ownRGBA["color.\(name.name)"] else { return nil }
        return name.variant.map(base.variant) ?? base
    }

    /// In the dark, a colour so near the card's that it can't be made out on it (under 1.8 to 1): a deep purple on
    /// black. What must keep its colour, as a key's dot must, has a thin line round it there.
    func isLostOnACard(_ value: String?) -> Bool {
        guard isDark, let value, let colour = lookup(value) ?? CmsRGBA(css: value) else { return false }
        func light(_ c: CmsRGBA) -> Double { CmsCalendarDecorations.luminance(r: c.r, g: c.g, b: c.b) }
        let (a, b) = (light(colour), light(rgba(role: .paper)))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05) < 1.8
    }

    /// A role's colour, or that of any other colour a style names: `text` is the text colour,
    /// `mutedText` the secondary text colour, the rest their `color.*` token.
    public func color(role: CmsPaletteRole) -> Color { rgba(role: role).color }

    package func rgba(role: CmsPaletteRole) -> CmsRGBA {
        roleRGBA[role] ?? lookup(role.rawValue) ?? roleRGBA[.mutedText] ?? CmsRGBA(r: 0, g: 0, b: 0)
    }

    /// A page is the colour of the cards on it, so a card there is seen by its shadow alone.
    var pageIsPaper: Bool { rgba(role: .background) == rgba(role: .paper) }

    /// Behind rows in groups, as the system's own forms have them: the page's colour, unless that is the groups' own. They have no shadow
    /// to be seen by, and then stand on the site's quiet colour.
    var groupedGround: Color { pageIsPaper ? surfaceMuted : background }

    /// The theme on a form's cards of their own (`sectionStyle: "raised"`), where `form.raised.label` comes before `form.label`, and so
    /// for its answers, its choices and its lines.
    package var onRaisedCards: CmsPortalTheme {
        var there = self
        there.isRaised = true
        return there
    }

    /// The same for a form in steps, which has the site's line for such cards (`form.raised.line`) and its names and answers as on any other form.
    package var onRaisedSteps: CmsPortalTheme {
        var there = onRaisedCards
        there.isInSteps = true
        return there
    }

    /// The part that stands before this one where the theme is for a form's cards of their own.
    func raisedPart(_ part: CmsThemePart) -> CmsThemePart? { isRaised && (!isInSteps || part == .formLine) ? part.onRaisedCards : nil }

    /// The colour the site gives one of the parts the CMS draws by itself (`theme.components`);
    /// nil keeps the CMS's own.
    public func part(_ part: CmsThemePart) -> Color? {
        if let own = raisedPart(part).flatMap({ partRGBA[$0] }) { return own.color }
        return partRGBA[part]?.color
    }

    /// What a fill of this colour runs to, from the leading side to the trailing one; nil for a plain one, and for anything drawn
    /// in it that isn't a fill.
    func run(_ value: String?) -> Color? { value.flatMap { runsRGBA[$0.trimmingCharacters(in: .whitespaces)] }?.color }

    /// A colour as a fill, with what it runs to.
    static func fill(_ colour: Color, to run: Color?) -> AnyShapeStyle {
        guard let run else { return AnyShapeStyle(colour) }
        return AnyShapeStyle(LinearGradient(colors: [colour, run], startPoint: .leading, endPoint: .trailing))
    }

    /// One of the CMS's parts as a fill. `usual` is the CMS's own colour for it.
    func fill(_ part: CmsThemePart, _ usual: Color) -> AnyShapeStyle { Self.fill(self.part(part) ?? usual, to: partRuns[part]?.color) }

    /// The names of the site's own colours, as a page writes them.
    package var ownColourNames: [String] { ownRGBA.keys.sorted() }

    /// Background fill: `color.gradient` → the brand LinearGradient; any
    /// other value resolves as a colour. nil = no paint.
    public func fill(_ value: String?) -> AnyShapeStyle? {
        if value == "color.gradient" { return AnyShapeStyle(gradient) }
        return resolve(value).map { Self.fill($0, to: run(value)) }
    }

    /// The brand gradient over something of this size.
    func gradient(across size: CGSize) -> LinearGradient { gradient(across: size, from: 0, height: size.height) }

    /// What shows of that gradient `height` tall from `top` down, for something that has only that part of the whole
    /// (`CmsJoinedBand`: a page's header, and the block that goes on from it).
    func gradient(across size: CGSize, from top: CGFloat, height: CGFloat) -> LinearGradient {
        let ends = gradientEnds(across: size, from: top, height: height)
        return LinearGradient(colors: gradientStops.map(\.color), startPoint: ends.start, endPoint: ends.end)
    }

    func gradientEnds(across size: CGSize, from top: CGFloat, height: CGFloat) -> (start: UnitPoint, end: UnitPoint) {
        let whole = gradientCorners ? Self.cornerPoints(angle: gradientAngle, size: size) : Self.gradientPoints(angle: gradientAngle)
        guard height > 0, top != 0 || height != size.height else { return whole }
        func part(_ point: UnitPoint) -> UnitPoint { UnitPoint(x: point.x, y: (point.y * size.height - top) / height) }
        return (part(whole.start), part(whole.end))
    }

    /// The ends of a sweep that starts at one corner, ends at the one across from it, and is halfway at the other two. SwiftUI
    /// draws a sweep's lines square to it in points, not in the shape's own proportions, so the ends lie off a shape that isn't square.
    static func cornerPoints(angle: Double, size: CGSize) -> (start: UnitPoint, end: UnitPoint) {
        let (w, h) = (size.width * size.width, size.height * size.height)
        guard w + h > 0 else { return gradientPoints(angle: angle) }
        let turn = angle * .pi / 180
        let (dx, dy) = ((sin(turn) < 0 ? -1 : 1) * h / (w + h), (cos(turn) < 0 ? 1 : -1) * w / (w + h))
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    /// Radius token table — mirror of radiusTokens.ts. Role tokens
    /// (`radius.card|input|button`) read the theme's role radii; scale
    /// tokens multiply the base; pills (≥ 999) become 9999 (SwiftUI clamps
    /// a RoundedRectangle's radius to a capsule). Non-tokens parse as CSS
    /// lengths; unknowns return nil.
    public func radius(_ value: String?) -> CGFloat? {
        guard let value, !value.isEmpty else { return nil }
        func pill(_ r: CGFloat) -> CGFloat { r >= 999 ? 9999 : r }
        switch value {
        case "radius.card": return pill(cardRadius)
        case "radius.input": return pill(inputRadius)
        case "radius.button": return pill(buttonRadius)
        case "radius.none": return 0
        case "radius.sm": return baseRadius * 0.5
        case "radius.md": return baseRadius
        case "radius.lg": return baseRadius * 2
        case "radius.full": return 9999
        default: return CmsCss.points(value)
        }
    }
}

// MARK: - The site's own mode

extension CmsPortalThemeConfig {
    /// The colour scheme the site forces (`mode: "light"` or `"dark"`), or nil
    /// when it follows the device (`system`, unset or anything else).
    public var forcedColorScheme: ColorScheme? {
        switch mode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

/// Applies a site's forced `mode` to everything under it, so the system's
/// own chrome (large titles, bars, list rows that read `\.colorScheme`) and
/// the CMS content agree. `ownsWindow` also sets it as the presentation's
/// preference, which reaches the status bar and the tab bar: only a view that
/// is the whole app (`CmsAppView`) does that, since the preference spreads to
/// the window around it. A site that follows the device changes nothing.
extension CmsPortalTheme {
    /// A native button's shape in the site's corners (shape.buttonRadius; 999 or
    /// more is a pill, 0 square), or the system's when the site sets none.
    /// A native panel's corners: the site's card radius when it sets one, else
    /// the panel's own (`fallback`), so a site that sets none looks as before.
    func cardCorner(_ fallback: CGFloat) -> CGFloat { setsCardRadius ? cardRadius : fallback }

    var buttonShape: ButtonBorderShape {
        !setsButtonRadius ? .automatic : buttonRadius >= 999 ? .capsule : .roundedRectangle(radius: buttonRadius)
    }
}

#if os(iOS)
/// A text field in the site's field corners (shape.inputRadius) with the
/// system's own field fill, as `.roundedBorder` draws it; the system's
/// rounded border when the site sets none.
struct CmsSiteFieldStyle: ViewModifier {
    let theme: CmsPortalTheme

    func body(content: Content) -> some View {
        if theme.setsInputRadius {
            let shape = RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
            content
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(shape.fill(Color.ripul(system: .systemBackground)))
                .overlay(shape.strokeBorder(Color.ripul(system: .separator)))
        } else {
            content.textFieldStyle(.roundedBorder)
        }
    }
}
#endif

struct CmsSiteColorScheme: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    var ownsWindow: Bool
    /// Set on an editor's phone, for as long as it is one: the window round it is the editor's.
    @Environment(\.cmsPhoneColorMode) private var phone

    func body(content: Content) -> some View {
        let held = runtime.themeSource == .host ? nil : runtime.drawnTheme?.forcedColorScheme
        // Without the window, the navigation bar belongs to the host's stack,
        // outside this view, and `toolbarColorScheme` from inside doesn't reach
        // a large title at rest (checked on iOS 26.4): a host embedding a page
        // puts `cmsColorMode` around its own stack.
        content.modifier(CmsHeldColorScheme(scheme: held, ownsWindow: ownsWindow && phone == nil))
            .environment(\.cmsBadgeInk, runtime.theme.part(.badgeIcon))
            .environment(\.cmsBadgeScale, runtime.theme.badgeScale)
            // A site asks in the system's own ink. Ripul's own screens ask as the rest of the app does.
            .environment(\.ripulAlertTint, runtime.themeSource == .host ? nil : .primary)
            .onChange(of: held, initial: true) { _, held in phone?.wear(held) }
    }
}

// MARK: - Page background

/// Paints the site palette's `background` behind a native page, under the
/// large title and the bars as a grouped background is, when the palette
/// names one. A site that names none keeps the system background.
struct CmsPageBackground: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    /// The page's own frame background, which wins over the palette's.
    var pageFill: String? = nil

    func body(content: Content) -> some View {
        // The choice is inside the background: a page is not made again when its site first names one.
        content.background {
            if let fill = runtime.fill(pageFill) {
                Rectangle().fill(fill).ignoresSafeArea()
            } else if runtime.theme.setsPageBackground {
                runtime.theme.background.ignoresSafeArea()
            }
        }
    }
}
