import SwiftUI

/// Two to five choices as equal segments on a grey track, the chosen one raised: a form's `choiceStyle:
/// "segmented"` with `look: "track"`, and a `segmented` node with the same look.
struct CmsSegmentedTrack: View {
    struct Option: Identifiable {
        let value: String
        let label: String
        var symbol: String? = nil
        var disabled = false
        var id: String { value }
    }

    let theme: CmsPortalTheme
    let options: [Option]
    @Binding var selection: String
    var disabled = false
    /// The chosen label's colour and the others'. Unset = the theme's text and muted text.
    var chosen: Color? = nil
    var other: Color? = nil
    /// How tall all of it is. Unset, each choice is as tall as a finger needs.
    var height: CGFloat? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(options) { option in
                let selected = selection == option.value
                Button { selection = option.value } label: {
                    CmsSegmentFace(label: option.label, symbol: option.symbol)
                        .font(theme.font(size: 13, weight: .semibold, relativeTo: .footnote))
                        .foregroundStyle(selected ? chosen ?? theme.textPrimary : other ?? theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: height.map { max(0, $0 - 6) } ?? 44)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.paper).opacity(selected ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(option.disabled)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .disabled(disabled)
        .accessibilityElement(children: .contain)
    }
}

/// A choice's words, or a symbol that VoiceOver says them for.
struct CmsSegmentFace: View {
    let label: String
    let symbol: String?

    var body: some View {
        if let symbol { Image(systemName: symbol).accessibilityLabel(Text(verbatim: label)) } else { Text(verbatim: label) }
    }
}
