import Foundation

/// Light or dark: what a site starts in, whether a person may choose for themselves, and what they chose on this
/// phone. The web's rule (`cmsColorMode.ts`), held to `cmsColorMode.cases.json`; see cmsColorMode.md.
public enum CmsColorMode: String, CaseIterable, Sendable {
    case light, dark
    /// As the phone is.
    case system

    /// What a person reads for it, as iOS's own Settings say it.
    public var label: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Automatic"
        }
    }

    /// Whether a person may choose: where the theme says so, and on a site that follows the phone unless it says not.
    public static func mayChoose(mode: String?, viewerChoice: Bool?) -> Bool {
        viewerChoice ?? (mode == CmsColorMode.system.rawValue)
    }

    /// What to draw in: the person's choice where they have one and may, else what the site starts in. Nil is as the phone is.
    public static func drawn(mode: String?, viewerChoice: Bool?, chosen: CmsColorMode?) -> CmsColorMode? {
        if let chosen, mayChoose(mode: mode, viewerChoice: viewerChoice) { return chosen }
        return mode.flatMap(CmsColorMode.init(rawValue:))
    }

    /// Where a person's choice for a site is kept on this phone.
    public static func key(_ cmsId: String) -> String { "ripul.cms.\(cmsId).colorMode" }
}
