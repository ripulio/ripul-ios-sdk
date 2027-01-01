#if os(iOS)
import RipulThemeKit
import SwiftUI

/// Wrapping horizontal chip layout with cached subview measurements so `placeSubviews`
/// never re-invokes `sizeThatFits` during scroll or animation ticks.
struct BugChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let sizes = cache.sizes.count == subviews.count ? cache.sizes : subviews.map { $0.sizeThatFits(.unspecified) }
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widest: CGFloat = 0

        for size in sizes {
            let clampedWidth = min(size.width, maxWidth)
            let needed = rowWidth == 0 ? clampedWidth : rowWidth + spacing + clampedWidth
            if rowWidth > 0 && needed > maxWidth {
                widest = max(widest, rowWidth)
                totalHeight += rowHeight + lineSpacing
                rowWidth = clampedWidth
                rowHeight = size.height
            } else {
                rowWidth = needed
                rowHeight = max(rowHeight, size.height)
            }
        }
        if rowWidth > 0 {
            widest = max(widest, rowWidth)
            totalHeight += rowHeight
        }
        return CGSize(width: proposal.width ?? widest, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let sizes = cache.sizes.count == subviews.count ? cache.sizes : subviews.map { $0.sizeThatFits(.unspecified) }
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            let clampedWidth = min(size.width, bounds.width)
            if x > bounds.minX && x + clampedWidth > bounds.maxX + 0.5 {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: clampedWidth, height: size.height)
            )
            x += clampedWidth + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 1-tap tinted selector for `BugKind` (Bug / Feature / Improvement), avoiding a buried dropdown for 3 items.
@available(iOS 26.0, *)
package struct BugKindSegmentedPicker: View {
    @Binding package var selection: BugKind
    package var disabled: Bool = false

    package var body: some View {
        HStack(spacing: 6) {
            ForEach(BugKind.allCases, id: \.self) { kind in
                let selected = selection == kind
                Button {
                    selection = kind
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: kind.icon)
                            .font(.ripulIcon(.caption, weight: .semibold))
                            .ripulEvenIcon()
                        Text(kind.shortLabel)
                            .font(.ripul(.caption, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(
                        selected ? kind.color.opacity(0.16) : Color.ripul(.surfaceSunken),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(kind.color.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .foregroundStyle(selected ? kind.color : Color.ripul(.textSecondary))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .uiKitIdentifier("BugEditor.kind.\(kind.rawValue)")
            }
        }
    }

    package init(selection: Binding<BugKind>, disabled: Bool = false) {
        self._selection = selection
        self.disabled = disabled
    }
}

/// Labeled visual property tile for pickers (Status, Severity, Priority, Project, Area)
/// showing explicit field title, colored icon/dot, selected value, and menu chevron.
@available(iOS 26.0, *)
struct BugPropertyTileLabel: View {
    let title: String
    let value: String
    var icon: String? = nil
    var dotColor: Color? = nil
    var tint: Color = .ripul(.text)
    var isPlaceholder: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.ripul(.caption2, weight: .semibold))
                .foregroundStyle(.ripul(.textTertiary))
                .lineLimit(1)

            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.ripulIcon(.caption, weight: .semibold))
                        .foregroundStyle(isPlaceholder ? Color.ripul(.textTertiary) : tint)
                }
                Text(value)
                    .font(.ripul(.subheadline, weight: isPlaceholder ? .regular : .semibold))
                    .foregroundStyle(isPlaceholder ? Color.ripul(.textSecondary) : tint)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.ripulIcon(size: 10, weight: .semibold))
                    .foregroundStyle(.ripul(.textTertiary))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// Always-labeled text input with a clear (`×`) button and optional quick-pick suggestion chips.
@available(iOS 26.0, *)
package struct BugLabeledTextField: View {
    package let label: String
    package let placeholder: String
    @Binding package var text: String
    package var icon: String? = nil
    package var monospace: Bool = false
    package var autocapitalization: TextInputAutocapitalization = .sentences
    package var disableAutocorrection: Bool = false
    package var disabled: Bool = false
    package var suggestions: [String] = []
    package var suggestionTint: Color = .accentColor
    package var identifier: String = ""

    package var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.ripul(.caption, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))

            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textTertiary))
                }
                TextField(placeholder, text: $text)
                    .font(.ripul(monospace ? .subheadline : .body, family: monospace ? .code : .text))
                    .textInputAutocapitalization(autocapitalization)
                    .autocorrectionDisabled(disableAutocorrection)
                    .disabled(disabled)
                    .uiKitIdentifier(identifier)

                if !text.isEmpty && !disabled {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.ripulIcon(.subheadline))
                            .foregroundStyle(.ripul(.textTertiary))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear \(label)")
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if !suggestions.isEmpty && !disabled {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(suggestions.prefix(10)), id: \.self) { item in
                            let isSelected = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                .caseInsensitiveCompare(item) == .orderedSame
                            Button {
                                text = isSelected ? "" : item
                            } label: {
                                Text(item)
                                    .font(.ripul(.caption, weight: isSelected ? .semibold : .regular))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        isSelected ? suggestionTint.opacity(0.16) : Color.ripul(.surfaceSunken),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(isSelected ? suggestionTint : Color.ripul(.textSecondary))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    package init(
        label: String,
        placeholder: String,
        text: Binding<String>,
        icon: String? = nil,
        monospace: Bool = false,
        autocapitalization: TextInputAutocapitalization = .sentences,
        disableAutocorrection: Bool = false,
        disabled: Bool = false,
        suggestions: [String] = [],
        suggestionTint: Color = .accentColor,
        identifier: String = ""
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.icon = icon
        self.monospace = monospace
        self.autocapitalization = autocapitalization
        self.disableAutocorrection = disableAutocorrection
        self.disabled = disabled
        self.suggestions = suggestions
        self.suggestionTint = suggestionTint
        self.identifier = identifier
    }
}

/// Interactive chip token editor for bug Labels and Linked Files.
/// Supports adding tokens on Return/comma/button, one-tap removal (`×`), max-count guard,
/// and quick-add suggestions from existing project items.
@available(iOS 26.0, *)
package struct BugTagChipEditor: View {
    package let label: String
    package let placeholder: String
    @Binding package var items: [String]
    package var suggestions: [String] = []
    package var maxItems: Int = 10
    package var maxLength: Int = 40
    package var lowercase: Bool = true
    package var monospace: Bool = false
    package var icon: String = "tag"
    package var disabled: Bool = false
    package var identifier: String = ""

    @State private var draft = ""

    private var availableSuggestions: [String] {
        suggestions.filter { candidate in
            !items.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame })
        }
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count)/\(maxItems)")
                        .font(.ripul(.caption2, family: .code))
                        .foregroundStyle(.ripul(.textTertiary))
                }
            }

            if !items.isEmpty {
                BugChipFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(items, id: \.self) { item in
                        HStack(spacing: 5) {
                            Text(item)
                                .font(.ripul(.caption, weight: .medium, family: monospace ? .code : .text))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            if !disabled {
                                Button {
                                    items.removeAll { $0 == item }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.ripulIcon(size: 9, weight: .bold))
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(item)")
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }

            if !disabled && items.count < maxItems {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textTertiary))
                    TextField(placeholder, text: $draft)
                        .font(.ripul(monospace ? .subheadline : .body, family: monospace ? .code : .text))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { commitDraft() }
                        .onChange(of: draft) { _, newValue in
                            if newValue.contains(",") {
                                commitDraft()
                            }
                        }
                        .uiKitIdentifier(identifier)

                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Add") { commitDraft() }
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !availableSuggestions.isEmpty && !disabled && items.count < maxItems {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(availableSuggestions.prefix(10)), id: \.self) { suggestion in
                            Button {
                                addItem(suggestion)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.ripulIcon(size: 9, weight: .bold))
                                    Text(suggestion)
                                        .font(.ripul(.caption))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ripul(.surfaceSunken), in: Capsule())
                                .foregroundStyle(.ripul(.textSecondary))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func commitDraft() {
        let parts = draft.split(separator: ",").map(String.init)
        for part in parts {
            addItem(part)
        }
        draft = ""
    }

    private func addItem(_ raw: String) {
        guard items.count < maxItems else { return }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if lowercase { cleaned = cleaned.lowercased() }
        guard !cleaned.isEmpty else { return }
        if cleaned.count > maxLength {
            cleaned = String(cleaned.prefix(maxLength))
        }
        guard !items.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) else { return }
        items.append(cleaned)
    }

    package init(
        label: String,
        placeholder: String,
        items: Binding<[String]>,
        suggestions: [String] = [],
        maxItems: Int = 10,
        maxLength: Int = 40,
        lowercase: Bool = true,
        monospace: Bool = false,
        icon: String = "tag",
        disabled: Bool = false,
        identifier: String = ""
    ) {
        self.label = label
        self.placeholder = placeholder
        self._items = items
        self.suggestions = suggestions
        self.maxItems = maxItems
        self.maxLength = maxLength
        self.lowercase = lowercase
        self.monospace = monospace
        self.icon = icon
        self.disabled = disabled
        self.identifier = identifier
    }
}
#endif
