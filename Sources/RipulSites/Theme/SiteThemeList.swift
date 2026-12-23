#if os(iOS)
import SwiftUI
import RipulAgent

/// Every colour the site has, and under each what follows it. Point at one to see where it is on the phones.
struct SiteThemeList: View {
    let studio: SiteThemeStudio
    /// Something was picked: on an iPhone this list is a sheet, and what was picked is in the next one.
    let picked: () -> Void
    @State private var words = ""
    @State private var raisesPanel = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shelves = SiteThemeShelf.shelves(of: studio.listed, finding: words)
        VStack(spacing: 0) {
            SiteThemeFind(words: $words).padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 6)
            rows(shelves)
        }
        .onDisappear { if raisesPanel { picked() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.theme.list")
    }

    private func rows(_ shelves: [SiteThemeShelf]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if shelves.isEmpty {
                        Text(words.isEmpty ? "This site has no colours of its own yet." : "No colour or thing by that name.")
                            .font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary)).padding(16)
                    }
                    ForEach(shelves) { shelf in
                        Text(verbatim: shelf.title)
                            .font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary))
                            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(shelf.rows) { row in SiteThemeRow(row: row, studio: studio) { take(row) }.id(row.id) }
                    }
                }
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            // Picked on a phone, or in another family once a slider is let go.
            .onChange(of: studio.pickedRow) { show(reader) }
            .onChange(of: shelves.map(\.title)) { show(reader) }
        }
    }

    private func show(_ reader: ScrollViewProxy) {
        guard let id = studio.pickedRow.map(Self.row), words.isEmpty else { return }
        withAnimation(.snappy) { reader.scrollTo(id) }
    }

    private static func row(_ pick: SiteThemeStudio.Pick) -> String {
        switch pick {
        case .item(let id): return "item." + id
        case .colour(let id): return "colour." + id
        }
    }

    private func take(_ row: SiteThemeShelf.Row) {
        switch row.what {
        case .colour(let colour): studio.take(.colour(colour.id))
        case .item(let item): studio.take(.item(item.id))
        }
        #if !targetEnvironment(macCatalyst)
        raisesPanel = true
        dismiss()
        #endif
    }
}

private struct SiteThemeFind: View {
    @Binding var words: String
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary))
            TextField("Find a colour, or what uses it", text: $words).textInputAutocapitalization(.never).focused($isTyping)
            if !words.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { words = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.ripul(.textTertiary))
            }
        }
        .modifier(SiteThemeBox(isTyping: $isTyping))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.theme.find")
    }
}

/// A colour with its value, or something that follows one with how often the site names it.
private struct SiteThemeRow: View {
    let row: SiteThemeShelf.Row
    let studio: SiteThemeStudio
    let take: () -> Void

    private var pick: SiteThemeStudio.Pick {
        switch row.what {
        case .colour(let colour): return .colour(colour.id)
        case .item(let item): return .item(item.id)
        }
    }

    private var isPicked: Bool { studio.pickedRow == pick }
    /// As it is now, whatever the list has it as.
    private var css: String? {
        switch row.what {
        case .item(let item): return studio.map.css(of: item.id)
        case .colour(let colour): return studio.map.colour(colour.id)?.css ?? colour.followers.first.flatMap { studio.map.css(of: $0.item.id) } ?? colour.css
        }
    }
    /// Room for a fingertip, where there is one.
    private var tall: CGFloat {
        #if targetEnvironment(macCatalyst)
        return 5
        #else
        return 11
        #endif
    }
    private var isUnder: Bool { if case .item(let item) = row.what { return studio.under == item.id }; return false }

    var body: some View {
        Button(action: take) {
            HStack(spacing: 8) {
                switch row.what {
                case .colour(let colour):
                    SiteThemeSwatch(css: css, size: 20)
                    Text(verbatim: colour.name ?? css ?? colour.css).font(.ripul(SiteText.row, weight: .medium)).foregroundStyle(.ripul(.text)).monospaced(colour.name == nil).lineLimit(1)
                    Spacer(minLength: 4)
                    changedDot(colour.id)
                    if colour.name != nil { Text(verbatim: css ?? colour.css).font(.ripul(SiteText.tiny)).monospaced().foregroundStyle(.ripul(.textTertiary)) }
                case .item(let item):
                    Text(verbatim: item.title).font(.ripul(SiteText.row)).foregroundStyle(item.isSet ? .ripul(.text) : .ripul(.textSecondary)).lineLimit(1)
                    Spacer(minLength: 4)
                    changedDot(item.id)
                    if let count = studio.uses?.count([item.id]), count > 0 { Text(verbatim: "\(count)").font(.ripul(SiteText.tiny)).monospacedDigit().foregroundStyle(.ripul(.textTertiary)) }
                }
            }
            .padding(.leading, row.depth == 0 ? 0 : 10)
            .padding(.trailing, 8)
            .padding(.vertical, tall)
            .padding(.leading, 6)
            .background(isPicked ? Color.ripul(.accent).opacity(0.18) : isUnder ? Color.ripul(system: .tertiarySystemFill) : .clear, in: .rect(cornerRadius: 7))
            .padding(.leading, CGFloat(row.depth) * 14)
            // The colour runs down beside everything that follows it.
            .background(alignment: .leading) {
                HStack(spacing: 12) {
                    ForEach(0..<row.depth, id: \.self) { _ in Rectangle().fill(css.flatMap { CmsCss.color($0) } ?? .clear).frame(width: 2) }
                }
                .padding(.leading, 15)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .onHover { inside in studio.light(inside ? pick : studio.lit == pick ? nil : studio.lit) }
        .accessibilityIdentifier("Sites.theme.row.\(row.id)")
    }

    @ViewBuilder
    private func changedDot(_ id: String) -> some View {
        if studio.changed.contains(id) { Circle().fill(Color.ripul(.accent)).frame(width: 6, height: 6).accessibilityLabel("Changed in this draft") }
    }
}

/// A colour of the site's, as it is.
struct SiteThemeSwatch: View {
    let css: String?
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(css.flatMap { CmsCss.color($0) } ?? .clear)
            .overlay { RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.ripul(.separator)) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
#endif
