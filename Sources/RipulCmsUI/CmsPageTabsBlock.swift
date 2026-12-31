import SwiftUI

/// Native twin of `pageTabs` (PageTabsBlock.tsx): tabs that show one set of
/// this page's own blocks at a time. The closed tabs' blocks stay mounted,
/// hidden (so they keep what they loaded and other blocks still reach them),
/// a tab may float a chat as the floating ask button, and a tab may show a
/// count of a query's rows (or those whose column equals a value).
///
/// A tab can show another page of the site under the tabs (`page`), in place
/// of blocks of this one: without its shell, reading the queries and the
/// selections of the page around it. One this visitor may not open has no tab.
///
/// Presentation: the system segmented control, the count in the label. The
/// open tab is remembered per site and block, as the web keeps it per browser.
///
/// Not yet native: another block opening the tab that holds a block
/// (`openTabHolding`, e.g. "View Activity" in a report).
struct CmsPageTabsBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @State private var active = 0
    @State private var restored = false
    /// The pages being drawn around this block: one that shows itself would never end.
    @Environment(\.cmsTabPages) private var around

    private struct Tab {
        var key: String
        var label: String
        var blocks: [String]
        var page: String?
        var floats: [String]
        var countQuery: String?
        var countValue: String?
        var countColumn: String?
        var countEquals: String?
    }

    private static func refs(_ value: String?) -> [String] {
        (value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var tabs: [Tab] {
        guard case .array(let raw) = block.props["tabs"] ?? .null else { return [] }
        return raw.compactMap { entry in
            guard let t = entry.objectValue, let label = t.string("label"), !label.isEmpty else { return nil }
            let key = t.string("key").flatMap { $0.isEmpty ? nil : $0 } ?? label
            let page = t.string("page").flatMap { $0.isEmpty ? nil : $0 }
            if let page, runtime.pagesOnOffer[page] == nil { return nil }
            return Tab(
                key: key,
                label: label,
                blocks: Self.refs(t.string("blocks")),
                page: page,
                floats: Self.refs(t.string("floatBlocks")),
                countQuery: t.string("countQuerySlug").flatMap { $0.isEmpty ? nil : $0 },
                countValue: t.string("countValue").flatMap { $0.isEmpty ? nil : $0 },
                countColumn: t.string("countColumn").flatMap { $0.isEmpty ? nil : $0 },
                countEquals: t.string("countEquals")
            )
        }
    }

    private var owner: String { block.slug ?? block.id }
    private var look: String { block.props.string("look") ?? "tabs" }
    private var rememberSelection: Bool { block.props.bool("rememberSelection") ?? true }
    private var onChangeHostAction: String? { block.props.string("onChangeHostAction").flatMap { $0.isEmpty ? nil : $0 } }

    private var resolvedStorageKey: String {
        let base = "ripul:pageTabs:\(runtime.cmsId):\(owner)"
        guard let raw = block.props.string("storageKeyValue"), !raw.isEmpty else { return base }
        let suffix = resolveTemplateValue(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty, !suffix.contains("@") else { return base }
        return "\(base):\(suffix)"
    }

    /// Resolves `@querySlug.column` (including `@host:slug.column`) from the runtime's
    /// first query row or selected row, mirroring web `resolveTemplate`.
    private func resolveTemplateValue(_ template: String) -> String {
        if template.hasPrefix("@") {
            let body = String(template.dropFirst())
            if let dot = body.lastIndex(of: ".") {
                let slug = String(body[..<dot])
                let col = String(body[body.index(after: dot)...])
                if !slug.isEmpty, !col.isEmpty {
                    let row: [String: CmsJSON]? = {
                        if case .ok(let res) = runtime.state(for: slug), let first = res.rows.first { return first }
                        return runtime.selectedRow(slug)
                    }()
                    if let val = row?[col], val != .null {
                        return val.displayString
                    }
                    return ""
                }
            }
        }
        return runtime.resolveString(block: block, propKey: template) ?? template
    }

    private func count(_ tab: Tab) -> Int? {
        if let rawVal = tab.countValue {
            let resolved = resolveTemplateValue(rawVal).trimmingCharacters(in: .whitespacesAndNewlines)
            if let num = Double(resolved), num.isFinite {
                return max(0, Int(num))
            }
            return nil
        }
        guard let slug = tab.countQuery, case .ok(let result) = runtime.state(for: slug) else { return nil }
        guard let column = tab.countColumn else { return result.rows.count }
        let want = (tab.countEquals ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return result.rows.filter {
            ($0[column]?.displayString ?? "").trimmingCharacters(in: .whitespaces).lowercased() == want
        }.count
    }

    private func label(_ tab: Tab) -> String {
        guard let n = count(tab), n > 0 else { return tab.label }
        return "\(tab.label) (\(n > 99 ? "99+" : "\(n)"))"
    }

    var body: some View {
        let tabs = self.tabs
        let storageKey = resolvedStorageKey
        if tabs.isEmpty {
            // Every tab's page is somebody else's: nothing to say to this visitor.
            if !CmsLevers.tabsShowPages(block) || runtime.isDesignMode {
                Text("Add tabs, each naming the blocks or the page it shows.")
                    .font(runtime.theme.font(exactly: 13, weight: .regular))
                    .foregroundColor(runtime.theme.textSecondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                bar(tabs, storageKey: storageKey)
                // Not until the tab remembered is known: the first one's page isn't loaded for nothing.
                if restored, let slug = tabs[min(active, tabs.count - 1)].page { tabPage(slug) }
            }
        }
    }

    @ViewBuilder
    private func tabPage(_ slug: String) -> some View {
        if around.contains(slug) {
            Text("“\(runtime.pageTitles[slug] ?? slug)” is already open around this, so it isn’t shown again.")
                .font(runtime.theme.font(exactly: 13, weight: .regular))
                .foregroundColor(runtime.theme.textSecondary)
        } else if let blocks = runtime.pagesOnOffer[slug]?.blocks {
            CmsBlockContainerView(container: blocks)
                .id(slug)
                .environment(\.cmsTabPages, around + [slug])
                .cmsInspectorID("Cms.pageTabs.page")
        }
    }

    private func bar(_ tabs: [Tab], storageKey: String) -> some View {
        Group {
            if look == "pills" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                            let selected = min(active, tabs.count - 1) == index
                            Button {
                                choose(index, tabs: tabs, storageKey: storageKey)
                            } label: {
                                Text(label(tab))
                                    .font(runtime.theme.isHostTheme
                                        ? .ripul(.subheadline, weight: selected ? .semibold : .regular)
                                        : runtime.theme.font(exactly: 15, weight: selected ? .semibold : .regular))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? runtime.theme.primary.opacity(0.16) : runtime.theme.paper,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selected ? runtime.theme.primary : runtime.theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .ripulHideScrollEdgeEffects()
                .cmsInspectorID("Cms.pageTabs.pills")
            } else {
                Picker("", selection: Binding(
                    get: { min(active, tabs.count - 1) },
                    set: { choose($0, tabs: tabs, storageKey: storageKey) }
                )) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                        Text(label(tab)).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .cmsInspectorID("Cms.pageTabs.picker")
            }
        }
        .onAppear {
            if !restored {
                restored = true
                active = rememberSelection ? UserDefaults.standard.integer(forKey: storageKey) : 0
            }
            for tab in tabs { if let q = tab.countQuery { runtime.ensureLoaded(q) } }
            publish(tabs, notifyHost: true)
        }
        .onChange(of: storageKey) { nextKey in
            active = rememberSelection ? UserDefaults.standard.integer(forKey: nextKey) : 0
            publish(tabs, notifyHost: true)
        }
        .onChange(of: active) { _ in publish(tabs, notifyHost: true) }
        .onDisappear {
            runtime.setTabsHidden(owner, [])
            runtime.setTabsFloating(owner, [])
        }
    }

    private func choose(_ index: Int, tabs: [Tab], storageKey: String) {
        active = index
        if rememberSelection {
            UserDefaults.standard.set(index, forKey: storageKey)
        }
    }

    /// Hide the other tabs' blocks (not those the open tab also shows) and
    /// float the open tab's chat.
    private func publish(_ tabs: [Tab], notifyHost: Bool = false) {
        guard !tabs.isEmpty else { return }
        let index = min(active, tabs.count - 1)
        let open = Set(tabs[index].blocks)
        let hidden = tabs.enumerated().flatMap { $0.offset == index ? [] : $0.element.blocks }.filter { !open.contains($0) }
        runtime.setTabsHidden(owner, Set(hidden))
        runtime.setTabsFloating(owner, runtime.isDesignMode ? [] : Set(tabs[index].floats))
        if notifyHost, let action = onChangeHostAction {
            runtime.invokeHostAction(action, params: [
                "tab": .string(tabs[index].key),
                "index": .number(Double(index)),
            ])
        }
    }
}

private struct CmsTabPagesKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

private extension EnvironmentValues {
    var cmsTabPages: [String] {
        get { self[CmsTabPagesKey.self] }
        set { self[CmsTabPagesKey.self] = newValue }
    }
}
