import SwiftUI

// The parts the CMS draws by itself, in the colours a site gives them (`theme.components`,
// docs/cms-theme-tokens.md): the selected tab, links in text, a form's ticks, values and
// buttons. A site that names none of them is drawn exactly as it was before there were any.

extension CmsPortalTheme {
    /// Words in one of the app's text roles: the site's own font at that role's size where the site names
    /// one, else the app's lettering for the role, as before.
    func words(_ role: RipulTextRole, weight: Font.Weight? = nil) -> Font {
        guard fontFamily != nil, !isHostTheme else { return .ripul(role, weight: weight) }
        return font(Self.textStyle(role), weight: weight ?? (role == .headline ? .semibold : .regular))
    }

    private static func textStyle(_ role: RipulTextRole) -> Font.TextStyle {
        switch role.defaultRelativeTo {
        case .largeTitle: .largeTitle
        case .title: .title
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption
        case .caption2: .caption2
        default: .body
        }
    }

    /// What a form shows as ticked, chosen or switched on: the site's own (`form.selected`), else `usual`.
    func formSelected(_ usual: Color) -> Color { part(.formSelected) ?? usual }
    /// What has been entered or chosen in a field: the site's own (`form.value`), else `usual`.
    func formValue(_ usual: Color) -> Color { part(.formValue) ?? usual }
    /// A field's name, and a heading over several: the site's own (`form.label`), else `usual`.
    func formLabel(_ usual: Color) -> Color { part(.formLabel) ?? usual }
    /// What an empty field says, and the line that explains one: the site's own (`form.hint`), else `usual`.
    func formHint(_ usual: Color) -> Color { part(.formHint) ?? usual }
    /// Words about the whole form, or a part of it: the site's own (`form.smallPrint`), else `usual`.
    func formSmallPrint(_ usual: Color) -> Color { part(.formSmallPrint) ?? usual }
    /// The line under a field, and between a form's parts: the site's own (`form.line`), else `usual`.
    func formLine(_ usual: Color) -> Color { part(.formLine) ?? usual }
    /// What is wrong with an answer, or with saving: the site's own (`form.error`), else `usual`.
    func formError(_ usual: Color) -> Color { part(.formError) ?? usual }
    /// An empty field's words in the site's colour for them. Nil where it names none, and the field shows its title as the system does.
    func formPrompt(_ words: String) -> Text? { part(.formHint).map { Text(verbatim: words).foregroundStyle($0) } }
    /// The words on a form's Save, readable on the site's own fill for it (`form.save`), else white.
    var formSaveInk: Color { partRGBA[.formSave]?.contrastText.color ?? .white } // theme-exempt: ink on the brand colour, as it always was
}

/// The site's own colours for a field's name and for an empty field's words, for the rows in a form that have no theme to ask.
struct CmsFormInk: Equatable {
    var label: Color?
    var hint: Color?
}

extension EnvironmentValues {
    @Entry var cmsFormInk = CmsFormInk()
}

/// A field's name on a row of the system's own, such as a switch: in the site's colour for it (`form.label`), else the row's.
struct CmsFieldName: View {
    let words: String
    @Environment(\.cmsFormInk) private var ink

    init(_ words: String) { self.words = words }

    var body: some View {
        if let label = ink.label { Text(words).foregroundStyle(label) } else { Text(words) }
    }
}

/// A form's line, in the site's colour for it (`form.line`), else the system's own.
struct CmsFormLine: View {
    let theme: CmsPortalTheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        // Drawn, not laid over the system's: that is thinner than a point, and the two can fall on different pixels.
        if let line = theme.part(.formLine) { Rectangle().fill(line).frame(height: 1 / max(scale, 1)).accessibilityHidden(true) } else { Divider() }
    }
}

extension View {
    /// A field's name where nothing else colours it, in the site's colour for it (`form.label`).
    @ViewBuilder
    func cmsFormLabel(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formLabel) { foregroundStyle(ink) } else { self }
    }

    /// A form's fields: what is ticked, chosen or switched on in the site's colour for it, else its
    /// primary. Put it on the fields, not on the whole form: a form's buttons have parts of their own.
    func cmsFormFields(_ theme: CmsPortalTheme) -> some View {
        tint(theme.formSelected(theme.primary)).environment(\.cmsFormInk, .init(label: theme.part(.formLabel), hint: theme.part(.formHint)))
    }

    /// A form's Save, filled with the site's colour for it (`form.save`).
    @ViewBuilder
    func cmsFormSave(_ theme: CmsPortalTheme) -> some View {
        if let fill = theme.part(.formSave) { tint(fill) } else { self }
    }

    /// A form's Cancel in the site's colour for it (`form.cancel`). The words are coloured too: a
    /// toolbar draws them in the text colour whatever the tint (iOS 26).
    @ViewBuilder
    func cmsFormCancel(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formCancel) { tint(ink).foregroundStyle(ink) } else { self }
    }

    /// The site's font for words in here that name none, at the size the system gives a row's words. A
    /// site that names no font is left alone. In a grouped `Form`, put it on the rows and not on the form:
    /// the system draws its headings smaller, and a font set around them would replace that.
    func cmsSiteLettering(_ theme: CmsPortalTheme) -> some View {
        transformEnvironment(\.font) { font in
            if theme.fontFamily != nil { font = theme.font(.body) }
        }
    }

    /// Words entered or chosen in a field, in the site's colour for them (`form.value`).
    @ViewBuilder
    func cmsFormValue(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formValue) { foregroundStyle(ink) } else { self }
    }
}

/// The tab bar's tint: the site's colour for the selected tab (`tabBar.selected`), else its primary,
/// when its theme names either. Nothing else about the bar is set: no appearance, no background, no
/// shadow.
struct CmsTabBarTint: ViewModifier {
    @ObservedObject var runtime: CmsRuntime

    func body(content: Content) -> some View {
        // One branch for either colour. A second would make every page again, and lose its place, when a
        // running site gives the tab a colour of its own, as someone editing its theme does.
        if let tint = runtime.theme.part(.tabBarSelected) ?? (runtime.themeConfig?.palette?.primary == nil ? nil : runtime.theme.primary) {
            content.tint(tint)
        } else {
            content
        }
    }
}

/// A tab's pages, which keep the site's primary when the bar is given a colour of its own: they
/// take their tint from the `TabView`, as the bar does.
struct CmsTabPageTint: ViewModifier {
    @ObservedObject var runtime: CmsRuntime

    func body(content: Content) -> some View {
        // Said even when the bar has the primary too, so giving the bar another colour changes nothing here.
        if runtime.theme.part(.tabBarSelected) != nil || runtime.themeConfig?.palette?.primary != nil {
            content.tint(runtime.theme.primary)
        } else {
            content
        }
    }
}

/// The system draws a bordered button as a capsule from iOS 26. Before that a site's ask for the same, so its forms and cards look
/// alike on every phone; one with a shape of its own keeps it.
struct CmsButtonShape: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) { content } else { content.buttonBorderShape(.capsule) }
    }
}
