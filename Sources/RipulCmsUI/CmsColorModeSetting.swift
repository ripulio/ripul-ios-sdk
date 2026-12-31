import RipulCmsCore
import SwiftUI

public extension CmsPortalThemeConfig {
    /// Whether a person may choose light or dark for themselves.
    var letsPeopleChooseMode: Bool { CmsColorMode.mayChoose(mode: mode, viewerChoice: modeViewerChoice) }

    /// The theme as somebody chose to see it, where it lets them. It still says that they may.
    func drawn(in chosen: CmsColorMode?) -> CmsPortalThemeConfig {
        guard let chosen, letsPeopleChooseMode else { return self }
        var config = self
        config.mode = chosen.rawValue
        config.modeViewerChoice = true
        return config
    }
}

public extension CmsColorMode {
    /// Light or dark whatever the phone is, or nil: as the phone is.
    var forcedColorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

/// A phone that isn't this one: an editor's, on a desk of several. Each is a device of its own, so what is chosen on
/// it stays on it, and what a site is held to is worn by its screen alone: the window is the editor's.
package struct CmsPhoneColorMode {
    package let chosen: CmsColorMode?
    package let choose: @MainActor (CmsColorMode) -> Void
    /// Told light or dark as the site is held to it, or nil: as the device is.
    package let wear: @MainActor (ColorScheme?) -> Void

    package init(chosen: CmsColorMode?, choose: @escaping @MainActor (CmsColorMode) -> Void, wear: @escaping @MainActor (ColorScheme?) -> Void) {
        (self.chosen, self.choose, self.wear) = (chosen, choose, wear)
    }
}

private struct CmsPhoneColorModeKey: EnvironmentKey { static let defaultValue: CmsPhoneColorMode? = nil }

package extension EnvironmentValues {
    package var cmsPhoneColorMode: CmsPhoneColorMode? {
        get { self[CmsPhoneColorModeKey.self] }
        set { self[CmsPhoneColorModeKey.self] = newValue }
    }
}

/// The `deviceSetting` block with `setting: "colorMode"`: Light, Dark or Automatic, over what the site starts in.
struct CmsColorModeBlock: View {
    let label: String
    let description: String?
    @ObservedObject var runtime: CmsRuntime
    @StoredDefault private var stored: String
    @Environment(\.cmsPhoneColorMode) private var phone

    init(label: String?, description: String?, runtime: CmsRuntime) {
        self.label = label ?? "Appearance"
        self.description = description
        self.runtime = runtime
        _stored = StoredDefault(wrappedValue: "", CmsColorMode.key(runtime.cmsId))
    }

    var body: some View {
        if runtime.themeSource != .host, runtime.themeConfig?.letsPeopleChooseMode == true {
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(runtime.theme.words(.body, weight: .semibold)).foregroundStyle(runtime.theme.ink).accessibilityHidden(true)
                CmsColorModePicker(theme: runtime.theme, label: label, mode: Binding(
                    get: { runtime.drawnTheme?.mode.flatMap(CmsColorMode.init(rawValue:)) ?? .system },
                    set: { if let phone { phone.choose($0) } else { stored = $0.rawValue } }
                ))
                if let description, !description.isEmpty {
                    Text(description).font(runtime.theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cmsSettingCard(runtime.theme)
            .cmsInspectorID("Cms.deviceSetting.colorMode")
        } else if runtime.canDesign {
            Text("People can’t choose light or dark here: turn on modeViewerChoice in the theme.")
                .font(runtime.theme.words(.caption))
                .foregroundStyle(.ripul(.textSecondary))
        }
    }
}

private struct CmsColorModePicker: View {
    let theme: CmsPortalTheme
    let label: String
    @Binding var mode: CmsColorMode

    var body: some View {
        CmsSystemSegments(theme: theme, label: label, options: CmsColorMode.allCases.map { CmsFormChoice(value: $0.rawValue, label: $0.label, row: [:]) },
                          selection: Binding(get: { mode.rawValue }, set: { mode = CmsColorMode(rawValue: $0) ?? mode }))
            .cmsInspectorID("Cms.deviceSetting.colorMode.picker")
    }
}

/// The same choice as one row for a settings screen of an app's own, kept where the site's `deviceSetting` block
/// keeps it. Offer it only where the site's theme lets people choose; elsewhere the choice isn't heard.
public struct CmsColorModeSetting: View {
    let title: String
    let systemImage: String
    let start: CmsColorMode
    @StoredDefault private var stored: String

    /// - Parameter startsIn: what the site starts in, shown until somebody chooses.
    public init(cmsId: String, startsIn: CmsColorMode, title: String = "Appearance", systemImage: String = "circle.lefthalf.filled") {
        self.title = title
        self.systemImage = systemImage
        start = startsIn
        _stored = StoredDefault(wrappedValue: "", CmsColorMode.key(cmsId))
    }

    public var body: some View {
        RipulPicker(selection: Binding(
            get: { CmsColorMode(rawValue: stored) ?? start },
            set: { stored = $0.rawValue }
        )) {
            ForEach(CmsColorMode.allCases, id: \.self) { Text($0.label).tag($0) }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .pickerStyle(.menu)
        .cmsInspectorID("Cms.colorModeSetting")
    }
}

public extension View {
    /// Light or dark for an app's own screens (its splash, its sign-in), as this person chose for the site, or as the
    /// site starts until they do. Put it around everything the app draws: the status bar and what opens over it follow.
    func cmsColorMode(cmsId: String, startsIn: CmsColorMode) -> some View {
        modifier(CmsHostColorMode(cmsId: cmsId, start: startsIn))
    }
}

private struct CmsHostColorMode: ViewModifier {
    let start: CmsColorMode
    @StoredDefault private var stored: String

    init(cmsId: String, start: CmsColorMode) {
        self.start = start
        _stored = StoredDefault(wrappedValue: "", CmsColorMode.key(cmsId))
    }

    func body(content: Content) -> some View {
        content.modifier(CmsHeldColorScheme(scheme: (CmsColorMode(rawValue: stored) ?? start).forcedColorScheme, ownsWindow: true))
    }
}

/// Everything under it light or dark, or as what is around it when `scheme` is nil. One shape whichever it is: a
/// person can change it with the page open, and a branch here would build the page again from its start.
struct CmsHeldColorScheme: ViewModifier {
    let scheme: ColorScheme?
    /// Also the window's own, which reaches the status bar, the tab bar and what opens over the page. Never changes.
    let ownsWindow: Bool
    @Environment(\.colorScheme) private var around

    func body(content: Content) -> some View {
        let held = content.environment(\.colorScheme, scheme ?? around)
        if ownsWindow { held.preferredColorScheme(scheme) } else { held }
    }
}
