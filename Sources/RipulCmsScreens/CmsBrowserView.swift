import SwiftUI
import RipulAgentCore
import RipulCmsUI

/// PoC harness: browse the signed-in owner's CMS definitions and pages, then
/// render any page natively via CmsPageView. Host apps embed this with one
/// line — no cmsId plumbing needed to prove the renderer against real data.
///
/// Each definition carries a test-identity picker: **Owner** (your Clerk
/// identity + the linked site key's RLS — sees every page) or **Visitor via
/// a site key** (anonymous: site-key session token, embedded config, public
/// pages only) — the perspective a real portal visitor gets.
public struct CmsBrowserView: View {
    private let clientConfig: CmsClientConfig
    @StateObject private var loader: CmsDefinitionListLoader
    /// Per-definition test identity: nil/absent = owner; else the site key's
    /// publishable key for visitor mode.
    @State private var visitorKeyByCms: [String: String] = [:]
    /// Portal presentation — FULL SCREEN, not a navigation push. A portal
    /// is a self-contained app experience: pushing it hands the left screen
    /// edge to the host back-swipe, which fights the portal's own sidebar
    /// swipe. Full screen lets the portal own both edges; the unclaimed
    /// left-edge swipe (and the close button) exits.
    @State private var presented: PortalPresentation?

    private struct PortalPresentation: Identifiable {
        let cmsId: String
        let pageSlug: String
        let visitorKey: String?
        /// Open the site as a whole app (`CmsAppView`, its tab bar).
        var asApp = false
        var id: String { "\(cmsId)|\(pageSlug)|\(visitorKey ?? "owner")|\(asApp)" }
    }

    /// A host that shows sites itself, as the Mac app does in a phone preview; nil opens them full screen.
    private let onOpen: ((CmsPreviewTarget) -> Void)?

    public init(clientConfig: CmsClientConfig, onOpen: ((CmsPreviewTarget) -> Void)? = nil) {
        self.clientConfig = clientConfig
        self.onOpen = onOpen
        _loader = StateObject(wrappedValue: CmsDefinitionListLoader(clientConfig: clientConfig))
    }

    public var body: some View {
        List {
            switch loader.state {
            case .idle, .loading:
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            case .error(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                Button("Retry") { loader.reload() }
            case .loaded(let definitions):
                if definitions.isEmpty {
                    Text("No CMS definitions")
                        .foregroundColor(.secondary)
                }
                ForEach(definitions, id: \.id) { definition in
                    Section {
                        // The site as a visitor arrives: its landing page,
                        // inside its shell and design.
                        Button {
                            open(definition, page: nil)
                        } label: {
                            Label("Open site", systemImage: "rectangle.portrait.and.arrow.forward")
                        }
                        .cmsInspectorID("CmsBrowser.openSite.\(definition.id)")
                        #if os(iOS)
                        // The site as an app: its tab bar as the system's. A phone preview
                        // always shows that, so it needs no second way in.
                        if onOpen == nil { Button {
                            presented = PortalPresentation(
                                cmsId: definition.id,
                                pageSlug: "",
                                visitorKey: visitorKeyByCms[definition.id],
                                asApp: true
                            )
                        } label: {
                            Label("Open as app", systemImage: "menubar.dock.rectangle")
                        }
                        .cmsInspectorID("CmsBrowser.openApp.\(definition.id)") }
                        #endif
                        NavigationLink {
                            SiteDomainsScreen(clientConfig: clientConfig, cmsId: definition.id)
                        } label: { Label("Domains", systemImage: "globe") }
                        ForEach(definition.pages ?? []) { page in
                            pageRow(definition: definition, page: page)
                        }
                    } header: {
                        sectionHeader(definition)
                    }
                }
            }
        }
        .navigationTitle("CMS Pages")
        .onAppear {
            loader.load()
            // Developer convenience for simulator runs: open a site at once.
            // `defaults write io.ripul.app io.ripul.cms.testBed.autoOpen "<cmsId>[|<pageSlug>[|<pk_…>]]"`;
            // an `app:` prefix opens the site as an app (CmsAppView), and a
            // publishable key opens it as that key's visitor (no sign-in needed).
            if presented == nil, var auto = UserDefaults.standard.string(forKey: "io.ripul.cms.testBed.autoOpen"), !auto.isEmpty {
                let asApp = auto.hasPrefix("app:")
                if asApp { auto.removeFirst(4) }
                let parts = auto.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                if let onOpen {
                    onOpen(CmsPreviewTarget(cmsId: parts[0], siteName: parts[0], pageSlug: parts.count > 1 ? parts[1] : "",
                                            visitorKey: parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil))
                    return
                }
                presented = PortalPresentation(
                    cmsId: parts[0],
                    pageSlug: parts.count > 1 ? parts[1] : "",
                    visitorKey: parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil,
                    asApp: asApp
                )
            }
        }
        .portalCover(item: $presented) { portal in
            #if os(iOS)
            if portal.asApp {
                CmsAppView(
                    cmsId: portal.cmsId,
                    clientConfig: clientConfig,
                    visitorSiteKey: portal.visitorKey,
                    hostTabs: [
                        // A host tab, as WAC Next's Account tab will be.
                        CmsAppHostTab(id: "testbed", title: "Test Bed", systemImage: "hammer") {
                            List {
                                Button("Close app") { presented = nil }
                                    .cmsInspectorID("CmsBrowser.closeApp")
                            }
                            .navigationTitle("Test Bed")
                        }
                    ],
                    initialPageSlug: portal.pageSlug,
                    showsDeveloperTools: true
                )
            } else {
                portalPage(portal)
            }
            #else
            portalPage(portal)
            #endif
        }
    }

    private func open(_ definition: CmsRenderDefinition, page: CmsPage?) {
        let visitorKey = visitorKeyByCms[definition.id]
        if let onOpen {
            onOpen(CmsPreviewTarget(cmsId: definition.id, siteName: definition.name ?? definition.id, pageSlug: page?.slug ?? "",
                                    pageTitle: page.map { $0.title.isEmpty ? $0.slug : $0.title }, visitorKey: visitorKey))
        } else {
            presented = PortalPresentation(cmsId: definition.id, pageSlug: page?.slug ?? "", visitorKey: visitorKey)
        }
    }

    private func portalPage(_ portal: PortalPresentation) -> some View {
        CmsPageView(
            cmsId: portal.cmsId,
            pageSlug: portal.pageSlug,
            clientConfig: clientConfig,
            visitorSiteKey: portal.visitorKey,
            onEdgeExit: { presented = nil }
        )
        .overlay(alignment: .bottomLeading) {
            Button {
                presented = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote)
                    .padding(8)
                    .background(Circle().fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .padding(12)
        }
    }

    @ViewBuilder
    private func pageRow(definition: CmsRenderDefinition, page: CmsPage) -> some View {
        let visitorKey = visitorKeyByCms[definition.id]
        let hiddenFromVisitor = visitorKey != nil && page.requiresAuth != false
        Button {
            open(definition, page: page)
        } label: {
            HStack {
                Text(page.title.isEmpty ? page.slug : page.title)
                    .foregroundColor(hiddenFromVisitor ? .secondary : .primary)
                if hiddenFromVisitor {
                    Image(systemName: "lock")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.forward.square")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ definition: CmsRenderDefinition) -> some View {
        let linked = loader.siteKeys.filter { $0.cmsDefinitionId == definition.id }
        let activeKey = visitorKeyByCms[definition.id]
        let activeLabel = activeKey.flatMap { key in
            linked.first { $0.publishableKey == key }.map { "Visitor · \($0.name ?? "site key")" }
        } ?? "Owner"
        return HStack {
            Text(definition.name ?? definition.id)
            Spacer()
            RipulMenu { MenuIcons {
                Button {
                    visitorKeyByCms[definition.id] = nil
                } label: {
                    if activeKey == nil {
                        Label("Owner (Clerk)", systemImage: "checkmark")
                    } else {
                        Text("Owner (Clerk)")
                    }
                }
                ForEach(linked, id: \.id) { key in
                    if let publishable = key.publishableKey {
                        Button {
                            visitorKeyByCms[definition.id] = publishable
                        } label: {
                            if activeKey == publishable {
                                Label("Visitor · \(key.name ?? key.id)", systemImage: "checkmark")
                            } else {
                                Text("Visitor · \(key.name ?? key.id)")
                            }
                        }
                    }
                }
            }} label: {
                HStack(spacing: 4) {
                    Image(systemName: activeKey == nil ? "person.badge.key" : "person")
                        .font(.caption2)
                    Text(activeLabel)
                        .font(.caption)
                }
            }
            .textCase(nil)
        }
    }
}

/// Full-screen presentation on iOS; a large sheet on macOS (no
/// fullScreenCover there).
private extension View {
    @ViewBuilder
    func portalCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        ripulSheet(item: item, content: content)
        #endif
    }
}

@MainActor
final class CmsDefinitionListLoader: ObservableObject {
    enum State {
        case idle
        case loading
        case loaded([CmsRenderDefinition])
        case error(String)
    }

    @Published var state: State = .idle
    @Published var siteKeys: [CmsSiteKeySummary] = []
    private let client: CmsClient

    init(clientConfig: CmsClientConfig) {
        self.client = CmsClient(config: clientConfig)
    }

    func load() {
        if case .idle = state {} else { return }
        reload()
    }

    func reload() {
        state = .loading
        Task {
            do {
                let summaries = try await client.listDefinitions()
                // The list endpoint returns summaries; fetch each definition
                // for its pages. Sequential is fine at PoC scale.
                var full: [CmsRenderDefinition] = []
                for summary in summaries {
                    if let detail = try? await client.fetchDefinition(cmsId: summary.id) {
                        full.append(detail)
                    } else {
                        full.append(summary)
                    }
                }
                self.siteKeys = (try? await client.listSiteKeys()) ?? []
                self.state = .loaded(full)
            } catch {
                self.state = .error(error.localizedDescription)
            }
        }
    }
}
