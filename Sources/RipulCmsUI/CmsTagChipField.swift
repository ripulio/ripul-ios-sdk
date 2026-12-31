import SwiftUI

/// Cached wrapping flow layout for chip/tag lists (never re-invokes `sizeThatFits`
/// inside `placeSubviews`, keeping scrolling at 120Hz).
struct CmsChipFlowLayout: Layout {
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

/// Generic multi-value tag/chip input for CMS forms (`type: "tags"`), supporting
/// free-text comma/Enter entry, removable chips, optional monospace/code styling,
/// max-item/max-length caps, and tappable suggestions from `optionsQuery`,
/// `suggestionsQuery`, or static `suggestions`/`options`.
struct CmsTagChipField: View {
    let label: String
    let placeholder: String
    @Binding var tags: [String]
    var suggestions: [String] = []
    var accent: Color = .accentColor
    var icon: String = "tag"
    var monospace: Bool = false
    var maxItems: Int? = nil
    var maxLength: Int? = nil
    var surfaceMuted: Color? = nil
    var textPrimary: Color? = nil
    var textSecondary: Color? = nil
    /// The site's own colour for a field's name, and for an empty field's words.
    var labelInk: Color? = nil
    var hintInk: Color? = nil
    var face: CmsFontFace? = nil
    var disabled: Bool = false

    @State private var draft = ""

    private var wellBackground: Color { surfaceMuted ?? Color.secondary.opacity(0.1) }
    private var primaryInk: Color { textPrimary ?? .primary }
    private var secondaryInk: Color { textSecondary ?? .secondary }
    private var tertiaryInk: Color { (textSecondary ?? .secondary).opacity(0.75) }
    private var atLimit: Bool { maxItems.map { tags.count >= $0 } ?? false }

    private func uiFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard let face else { return .system(size: size, weight: weight) }
        return face.font(weight) { .custom($0, size: size * face.scale) }
    }

    private func valueFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if monospace {
            return .system(size: size, weight: weight, design: .monospaced)
        }
        return uiFont(size: size, weight: weight)
    }

    private var remainingSuggestions: [String] {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return suggestions.filter { candidate in
            let alreadyAdded = tags.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
            guard !alreadyAdded else { return false }
            if trimmed.isEmpty { return true }
            return candidate.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                    .font(uiFont(size: 12, weight: .semibold))
                    .foregroundStyle(labelInk ?? secondaryInk)
                Spacer()
                if !tags.isEmpty {
                    let countText = maxItems.map { "\(tags.count)/\($0)" } ?? "\(tags.count)"
                    Text(countText)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(tertiaryInk)
                }
            }

            if !tags.isEmpty {
                CmsChipFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 5) {
                            Text(tag)
                                .font(valueFont(size: 12, weight: .medium))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)
                            if !disabled {
                                Button {
                                    tags.removeAll { $0 == tag }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(secondaryInk)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(tag)")
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.12), in: Capsule())
                    }
                }
            }

            if !disabled && !atLimit {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 12))
                        .foregroundStyle(tertiaryInk)
                    TextField(placeholder, text: $draft, prompt: hintInk.map { Text(verbatim: placeholder).foregroundStyle($0) })
                        .font(valueFont(size: monospace ? 15 : 16, weight: .regular))
                        .foregroundStyle(primaryInk)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { commitDraft() }
                        .onChange(of: draft) { _, newValue in
                            if newValue.contains(",") {
                                commitDraft()
                            }
                        }
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Add") { commitDraft() }
                            .font(uiFont(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(wellBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !remainingSuggestions.isEmpty && !disabled && !atLimit {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(remainingSuggestions.prefix(10)), id: \.self) { suggestion in
                            Button {
                                addTag(suggestion)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 9, weight: .bold))
                                    Text(suggestion)
                                        .font(valueFont(size: 12, weight: .regular))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(wellBackground, in: Capsule())
                                .foregroundStyle(secondaryInk)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .cmsInspectorID("Cms.recordForm.tags")
    }

    private func commitDraft() {
        let parts = draft.split(separator: ",").map(String.init)
        for part in parts {
            addTag(part)
        }
        draft = ""
    }

    private func addTag(_ raw: String) {
        if let maxItems, tags.count >= maxItems { return }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if let maxLength, cleaned.count > maxLength {
            cleaned = String(cleaned.prefix(maxLength))
        }
        guard !tags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) else { return }
        tags.append(cleaned)
    }
}
