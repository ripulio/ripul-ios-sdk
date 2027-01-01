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
    /// The heading over several fields: the site's own (`form.heading`), else what it calls a field's name in, else `usual`.
    func formHeading(_ usual: Color) -> Color { part(.formHeading) ?? part(.formLabel) ?? usual }
    /// The name of a section that folds, on the chip that folds it: the site's own (`form.section`), else as its headings are.
    func formSection(_ usual: Color) -> Color { part(.formSection) ?? formHeading(usual) }
    /// The round behind a numbered card's number: the site's own (`form.number`), else `usual`.
    func formNumber(_ usual: Color) -> Color { part(.formNumber) ?? usual }
    /// A line of a sum, what it is for and how much: the site's own (`form.sum`), else `usual`.
    func formSum(_ usual: Color) -> Color { part(.formSum) ?? usual }
    /// A field's name: the site's own (`form.label`), else `usual`.
    func formLabel(_ usual: Color) -> Color { part(.formLabel) ?? usual }
    /// What a field's name is lettered in where it stands beside its answer. On a form's cards of their own names are small, to stand over what
    /// was answered, and one beside its answer is as the name of an amount in a sum is.
    var nameBeside: CmsThemePart { isRaised && !isInSteps && part(.formSum) != nil ? .formSum : .formLabel }
    /// What a switch, a tick box or a choice says: the site's own (`form.choice`), else `usual`.
    func formChoice(_ usual: Color) -> Color { part(.formChoice) ?? usual }
    /// Words on a form that do something when they are tapped: the site's own (`form.action`), else `usual`.
    func formAction(_ usual: Color) -> Color { part(.formAction) ?? usual }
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
    // MARK: Lettering

    /// Words in one of a form's parts, lettered as the theme has it, else in `usual`, which is what each place always had.
    func lettered(_ part: CmsThemePart, _ usual: Font) -> Font { partFont(part) ?? usual }

    /// Nil where the theme says nothing of how the part is lettered.
    func partFont(_ part: CmsThemePart) -> Font? {
        if let own = raisedPart(part).flatMap({ partLettering[$0] }) { return font(own) }
        return partLettering[part].map { font($0) }
    }

    /// How a text of a layout is lettered by the name of its colour, or by the name it gives for that. Nil where that says nothing, or the
    /// text asks for its own.
    func lettering(of node: CmsPrimitive) -> CmsLettering? {
        if let name = node.letteredAs { return isHostTheme ? nil : ownLettering[name] }
        guard !isHostTheme, !node.ownLettering, case .role(let role)? = node.color else { return nil }
        return ownLettering[role.rawValue]
    }

    /// What a colour's name says of how its words are lettered.
    func lettering(of colour: CmsPrimitive.ColorSpec) -> CmsLettering? {
        guard !isHostTheme, case .role(let role) = colour else { return nil }
        return ownLettering[role.rawValue]
    }

    /// The font of the theme's that words are to be in by what their name says. Nil where it says none.
    func face(of lettering: CmsLettering?) -> CmsFontFace? { isHostTheme ? nil : lettering?.font.flatMap(picker.face(named:)) }

    /// It grows with the phone's text size as the nearest of the system's own sizes does.
    func font(_ lettering: CmsLettering) -> Font {
        let size = lettering.size ?? 17, style = CmsPrimitiveDrawnBody.textStyle(CmsLettering.style(near: size)), weight = CmsLettering.weight(lettering.weight) ?? .regular
        // The font its name says, else the site's.
        if let face = face(of: lettering) { return .custom(face.name(weight), size: size * face.scale, relativeTo: style) }
        guard fontFamily == nil else { return font(size: size, weight: weight, relativeTo: style) }
        return CmsPrimitives.textStyles.values.contains(size) && size < 40 ? .system(style, weight: weight) : .system(size: size, weight: weight)
    }

    /// The words on a form's Save, readable on the site's own fill for it (`form.save`), else white.
    var formSaveInk: Color { partRGBA[.formSave]?.contrastText.color ?? .white } // theme-exempt: ink on the brand colour, as it always was
}

/// The site's own colours and lettering for a field's name, its answer and an empty one's words, for the rows in a form that have
/// no theme to ask.
struct CmsFormInk: Equatable {
    var label: Color?
    var hint: Color?
    var choice: Color?
    var value: Color?
    var labelFont: Font?
    var choiceFont: Font?
    var valueFont: Font?
}

extension CmsLettering {
    static func weight(_ name: String?) -> Font.Weight? {
        switch name {
        case "regular": .regular
        case "medium": .medium
        case "semibold": .semibold
        case "bold": .bold
        default: nil
        }
    }
}

extension EnvironmentValues {
    @Entry var cmsFormInk = CmsFormInk()
}

/// A field's name on a row of the system's own: as the site has one (`form.label`), else the row's. A switch says something, and
/// is what a person chooses (`form.choice`).
struct CmsFieldName: View {
    let words: String
    var isChoice = false
    @Environment(\.cmsFormInk) private var ink
    @Environment(\.font) private var font

    init(_ words: String, isChoice: Bool = false) { (self.words, self.isChoice) = (words, isChoice) }

    var body: some View {
        let words = Text(words).font((isChoice ? ink.choiceFont : ink.labelFont) ?? font)
        if let colour = isChoice ? ink.choice : ink.label { words.foregroundStyle(colour) } else { words }
    }
}

/// A heading over a group of the system's own rows, lettered and coloured as the theme has one (`form.heading`), else the system's.
/// The first can lie on the page's header, where it keeps the ink that is read there.
struct CmsGroupHeading: ViewModifier {
    let theme: CmsPortalTheme
    let onBand: Color?

    func body(content: Content) -> some View {
        // Older phones draw such a heading in capitals, which is no way to have a large one.
        if let font = theme.partFont(.formHeading) { inked(content.font(font).textCase(nil)) } else { inked(content) }
    }

    @ViewBuilder
    private func inked(_ words: some View) -> some View { if let onBand { words.foregroundStyle(onBand) } else { words.cmsFormHeading(theme) } }
}

/// One of a few choices, from a menu opposite its name. The system draws what is chosen its own way, whatever font is around it, so
/// where the theme letters answers (`form.value`) the row is drawn here.
struct CmsMenuChoice<Choices: View>: View {
    let theme: CmsPortalTheme
    let label: String
    @Binding var selection: String
    /// What is chosen, or what stands there until something is.
    let shown: String
    var waits = false
    @ViewBuilder let choices: () -> Choices

    var body: some View {
        if let font = theme.partFont(.formValue) {
            RipulMenu {
                RipulMenuPicker(selection: $selection, content: choices) { Text(label) }
            } label: {
                LabeledContent {
                    HStack(spacing: 4) {
                        Text(shown).font(font).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .medium)).accessibilityHidden(true) // theme-exempt: an SF Symbol's size, not text
                    }
                    .foregroundStyle(waits ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent))
                } label: {
                    if theme.nameBeside == .formSum { CmsNameBeside(theme: theme, name: label, usual: theme.textPrimary) } else { CmsFieldName(label) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label).accessibilityValue(shown)
        } else {
            RipulPicker(label, selection: $selection, content: choices)
        }
    }
}

/// A field's name beside its answer, lettered as the theme has such names.
struct CmsNameBeside: View {
    let theme: CmsPortalTheme
    let name: String
    let usual: Color

    var body: some View {
        Text(name).cmsLettered(theme, theme.nameBeside).foregroundStyle(theme.part(theme.nameBeside) ?? usual)
    }
}

/// A form's line, in the site's colour for it (`form.line`), else the system's own.
struct CmsFormLine: View {
    let theme: CmsPortalTheme
    /// Over a total, or after the last of what is on the form: the site's divider, where the lines between its rows have a colour of their own.
    var isStrong = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        // Drawn, not laid over the system's: that is thinner than a point, and the two can fall on different pixels.
        if let line = theme.part(.formLine) {
            Rectangle().fill(isStrong ? theme.divider : line).frame(height: theme.controls.lineWidth ?? 1 / max(scale, 1)).accessibilityHidden(true)
        } else { Divider() }
    }
}

extension View {
    /// A field's name where nothing else colours it, in the site's colour for it (`form.label`).
    @ViewBuilder
    func cmsFormLabel(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formLabel) { foregroundStyle(ink) } else { self }
    }

    /// Words in one of a form's parts that take their font from around them, lettered as the theme has it.
    func cmsLettered(_ theme: CmsPortalTheme, _ part: CmsThemePart) -> some View {
        transformEnvironment(\.font) { font in if let own = theme.partFont(part) { font = own } }
    }

    /// A heading over fields where nothing else colours it, in the site's colour for it (`form.heading`).
    @ViewBuilder
    func cmsFormHeading(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formHeading) { foregroundStyle(ink) } else { self }
    }

    /// Words that do something, with what stands beside them, as the theme has such words (`form.action`).
    @ViewBuilder
    func cmsFormAction(_ theme: CmsPortalTheme) -> some View {
        if let ink = theme.part(.formAction) { cmsLettered(theme, .formAction).foregroundStyle(ink) } else { cmsLettered(theme, .formAction) }
    }

    /// A form's fields: what is ticked, chosen or switched on in the site's colour for it, else its
    /// primary. Put it on the fields, not on the whole form: a form's buttons have parts of their own.
    func cmsFormFields(_ theme: CmsPortalTheme) -> some View {
        tint(theme.formSelected(theme.primary)).environment(\.cmsFormInk, .init(label: theme.part(.formLabel), hint: theme.part(.formHint), choice: theme.part(.formChoice), value: theme.part(.formValue),
                                                                                                         labelFont: theme.partFont(.formLabel), choiceFont: theme.partFont(.formChoice), valueFont: theme.partFont(.formValue)))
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
        if let ink = theme.part(.formValue) { cmsLettered(theme, .formValue).foregroundStyle(ink) } else { cmsLettered(theme, .formValue) }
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
