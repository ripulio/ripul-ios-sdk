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

/// Two to five choices side by side in one thin line, the chosen one filled: a form's `choiceStyle: "segmented"` with `look: "outline"`, and a
/// `segmented` node with no look of its own. It is as wide as its words, and a finger has more room than its line shows.
struct CmsSegmentedOutline: View {
    let theme: CmsPortalTheme
    let options: [CmsSegmentedTrack.Option]
    @Binding var selection: String
    var disabled = false
    let chosen: Color
    let other: Color
    var size: CGFloat = 13
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side, the largest words wouldn't fit a phone.
        let stands = typeSize.isAccessibilitySize
        let layout = stands ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(Array(options.enumerated()), id: \.element.id) { at, option in
                let selected = selection == option.value
                Button { selection = option.value } label: {
                    CmsSegmentFace(label: option.label, symbol: option.symbol)
                        .font(theme.font(size: size, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : other)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: stands ? .infinity : nil)
                        .frame(minWidth: 56, minHeight: 28)
                        .background(corners(first: at == 0, last: at == options.count - 1, stands: stands).fill(selected ? chosen : Color.clear))
                        .padding(.vertical, stands ? 0 : 8)
                        .contentShape(Rectangle())
                        .padding(.vertical, stands ? 0 : -8)
                }
                .buttonStyle(.plain)
                // Off fades a button, and the chosen one is not off.
                .disabled(disabled || option.disabled)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(chosen, lineWidth: 1.5)
        )
    }

    private func corners(first: Bool, last: Bool, stands: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: first ? 6 : 0, bottomLeadingRadius: (stands ? last : first) ? 6 : 0,
                               bottomTrailingRadius: last ? 6 : 0, topTrailingRadius: (stands ? first : last) ? 6 : 0, style: .continuous)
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
