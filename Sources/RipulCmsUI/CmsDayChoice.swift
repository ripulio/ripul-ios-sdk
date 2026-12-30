import SwiftUI

/// A calendar form can offer one query-backed choice before its time wheel.
/// Resolve defaults against the available options, never a raw report value.
struct CmsDayChoice {
    let name: String
    private let preferred: String?
    private let matchColumn: String?
    private let subtitleColumn: String?
    private let trailingColumn: String?
    private let trailingFormat: String?

    init?(_ config: [String: CmsJSON], summary: [String: CmsJSON]?) {
        guard let name = config.string("input"), !name.isEmpty else { return nil }
        self.name = name
        preferred = config.string("preferredColumn").map { CmsCards.text(summary?[$0]) }
        matchColumn = config.string("matchColumn")
        subtitleColumn = config.words("subtitle")
        trailingColumn = config.words("trailing")
        trailingFormat = config.string("trailingFormat")
    }

    enum Prompt: Equatable {
        case time(String, String?)
        case menu(String, [CmsFormChoice])
    }

    func prompt(time: String, options: [CmsFormChoice]) -> Prompt {
        guard !options.isEmpty else { return .time(time, nil) }
        if let preferred, !preferred.isEmpty {
            let matches = options.filter { option in
                let key = matchColumn.map { CmsCards.text(option.row[$0]) } ?? option.value
                return key == preferred
            }
            if matches.count == 1 { return .time(time, matches[0].value) }
        }
        return .menu(time, options)
    }

    func subtitle(_ option: CmsFormChoice) -> String? {
        CmsRowWords.said(subtitleColumn, option.row) ?? option.description
    }

    func trailing(_ option: CmsFormChoice) -> String? {
        guard let key = trailingColumn else { return nil }
        if key.hasPrefix("=") { return CmsRowWords.said(key, option.row) }
        guard let value = option.row[key], value != .null else { return nil }
        return trailingFormat.map { CmsActionOptionsQuery.formatted(value, $0) } ?? CmsCards.text(value)
    }
}

struct CmsDayChoiceMenu: View {
    @EnvironmentObject private var runtime: CmsRuntime
    #if os(iOS)
    @Environment(\.cmsCalendarPanel) private var panelHost
    @Environment(\.cmsBadgeImages) private var badgeImages
    @State private var owner = UUID()
    #endif
    let choice: CmsDayChoice
    let options: [CmsFormChoice]
    let onPage: Bool
    let select: (CmsFormChoice?) -> Void

    var body: some View {
        #if os(iOS)
        // The page's own overlay starts below the system navigation bar.
        // Use the same window-level host as a day panel so Back and the
        // underlying form cannot receive a tap aimed at the menu.
        if onPage, let panelHost {
            Color.clear
                .allowsHitTesting(false)
                .onChange(of: options, initial: true) { _, _ in
                    let panel = menu.environmentObject(runtime).environment(\.cmsBadgeImages, badgeImages)
                    panelHost.wrappedValue = CmsCalendarPanelRequest(owner: owner, view: AnyView(panel),
                                                                     respectsSafeArea: true)
                }
                .onDisappear {
                    if panelHost.wrappedValue?.owner == owner { panelHost.wrappedValue = nil }
                }
        } else {
            menu
        }
        #else
        menu
        #endif
    }

    private var menu: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).ignoresSafeArea()
                .onTapGesture { select(nil) }
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(maxWidth: 360)
            .modifier(MenuSurface())
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        // Scope the modal trait to the menu. Applying it to each child
        // leaves only the last button in the accessibility tree.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { select(nil) }
        .cmsInspectorID("Cms.recordForm.initialChoice")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(options) { option in
                Button { select(option) } label: {
                    HStack(spacing: 14) {
                        if let icon = option.rowIcon {
                            CmsMarkerView(candidates: [], color: runtime.color(option.color) ?? runtime.theme.textSecondary,
                                          size: 30, request: 0, cache: nil, fallback: .icon(icon), rounded: true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label).font(runtime.theme.font(.body, weight: .semibold)).foregroundStyle(.primary)
                            HStack(alignment: .firstTextBaseline) {
                                if let subtitle = choice.subtitle(option) { Text(subtitle) }
                                Spacer(minLength: 8)
                                if let trailing = choice.trailing(option) { Text(trailing).monospacedDigit() }
                            }
                            .font(runtime.theme.font(.subheadline))
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }

    private struct MenuSurface: ViewModifier {
        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
            if #available(iOS 26.0, macOS 26.0, *) {
                content.clipShape(shape).glassEffect(.regular, in: shape)
            } else {
                content.clipShape(shape).background(.regularMaterial, in: shape)
            }
        }
    }
}
