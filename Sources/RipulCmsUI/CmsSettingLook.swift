import RipulCmsCore
import SwiftUI

// What every setting a person has on this phone is drawn with (`deviceSetting`): its card, its name and switch, and what is said under it.
// With a symbol (`icon`) a setting is drawn as the site's own controls are, its name in the accent colour after the symbol. Without one it is drawn
// as the phone's own Settings are.

private struct CmsSettingSymbolKey: EnvironmentKey { static let defaultValue: String? = nil }
private struct CmsSettingOnCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The symbol a block gives its setting.
    var cmsSettingSymbol: String? {
        get { self[CmsSettingSymbolKey.self] }
        set { self[CmsSettingSymbolKey.self] = newValue }
    }
    /// What the setting stands in is a card already, a form's or a section's: it draws none, and the room inside it is that card's.
    var cmsSettingOnCard: Bool {
        get { self[CmsSettingOnCardKey.self] }
        set { self[CmsSettingOnCardKey.self] = newValue }
    }
}

private struct CmsSettingCard: ViewModifier {
    let theme: CmsPortalTheme
    let isSites: Bool
    @Environment(\.cmsSettingOnCard) private var isOnCard

    func body(content: Content) -> some View {
        content
            .padding(.vertical, isOnCard ? 0 : isSites ? 20 : 12)
            .padding(.horizontal, isOnCard ? 0 : isSites ? 20 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if !isOnCard {
                    // The system's own colour for a group of rows, and the site's corners and shadow.
                    RoundedRectangle(cornerRadius: theme.cardShadow == nil ? 12 : theme.cardRadius, style: .continuous)
                        .fill(Color.ripul(system: .secondarySystemGroupedBackground)).cmsCardShadow(theme.cardShadow)
                }
            }
    }
}

extension View {
    /// A setting on its card. `isSites`: as the site's own controls are, with more room round it.
    func cmsSettingCard(_ theme: CmsPortalTheme, isSites: Bool = false) -> some View { modifier(CmsSettingCard(theme: theme, isSites: isSites)) }
}

/// In the colour of the symbols before the site's other rows: an SF Symbol, or a picture's address, drawn as its shape.
struct CmsSettingSymbol: View {
    let name: String
    let theme: CmsPortalTheme

    var body: some View {
        Group {
            if name.hasPrefix("https://") {
                CmsColumnPicture(candidates: [.url(name)], size: 24, cornerRadius: 0, template: theme.secondary)
            } else {
                Image(systemName: name).font(.system(size: 20)).foregroundStyle(theme.secondary) // theme-exempt: an SF Symbol's size, not text
            }
        }
        .frame(width: 26)
        .accessibilityHidden(true)
    }
}

/// A setting's name, after its symbol when it has one.
struct CmsSettingName: View {
    let text: String
    var symbol: String?
    let theme: CmsPortalTheme
    /// In the site's accent, as its other controls have it.
    let isSites: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if isSites {
            HStack(spacing: 14) {
                if let symbol, !symbol.isEmpty { CmsSettingSymbol(name: symbol, theme: theme) }
                // On one line beside its control on the narrowest iPhone too, a little smaller.
                Text(text).font(theme.font(size: 17, weight: .medium)).foregroundStyle(theme.accent)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
            }
        } else {
            Text(text).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
        }
    }
}

/// What is said under a setting, or beside its name.
struct CmsSettingNote: View {
    let text: String
    let theme: CmsPortalTheme

    init(_ text: String, theme: CmsPortalTheme) { (self.text, self.theme) = (text, theme) }

    var body: some View {
        Text(text).font(theme.words(.footnote)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A small line over settings, or over the choices of one.
struct CmsSettingHeading: View {
    let text: String
    let theme: CmsPortalTheme

    var body: some View {
        Text(text).font(theme.font(size: 14, weight: .regular)).foregroundStyle(theme.textPrimary).accessibilityAddTraits(.isHeader)
    }
}

/// A setting that is turned on and off, what it does, and whatever more it has to say.
struct CmsSwitchSetting<More: View>: View {
    /// Its name in the inspector: `Cms.deviceSetting.<id>`.
    let id: String
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    @Binding var isOn: Bool
    @ViewBuilder let more: More
    @Environment(\.cmsSettingSymbol) private var symbol

    var body: some View {
        VStack(alignment: .leading, spacing: symbol == nil ? 8 : 16) {
            Toggle(isOn: $isOn) { CmsSettingName(text: label, symbol: symbol, theme: theme, isSites: symbol != nil) }
                .tint(theme.accent)
                .cmsInspectorID("Cms.deviceSetting.\(id).toggle")
            if let description, !description.isEmpty { CmsSettingNote(description, theme: theme) }
            more
        }
        .cmsSettingCard(theme, isSites: symbol != nil)
        .cmsInspectorID("Cms.deviceSetting.\(id)")
    }
}

extension CmsSwitchSetting where More == EmptyView {
    init(id: String, label: String, description: String?, theme: CmsPortalTheme, isOn: Binding<Bool>) {
        self.init(id: id, label: label, description: description, theme: theme, isOn: isOn) { EmptyView() }
    }
}

/// One of a few, chosen under a setting.
struct CmsSettingChoice: View {
    let text: String
    let isChosen: Bool
    let theme: CmsPortalTheme
    let choose: () -> Void
    @Environment(\.cmsSettingSymbol) private var symbol

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: isChosen ? "largecircle.fill.circle" : "circle").font(.system(size: 21)) // theme-exempt: an SF Symbol's size, not text
                    .foregroundStyle(isChosen ? theme.accent : theme.textSecondary)
                    .accessibilityHidden(true)
                Text(text).font(theme.words(symbol == nil ? .body : .footnote)).foregroundStyle(symbol == nil ? theme.ink : theme.accent)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
