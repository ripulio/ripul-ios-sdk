import SwiftUI

/// Everything the screen needs from its host, bundled so the agent screen
/// stays ignorant of tokens and registries. Built by the host app and handed
/// to `RipulSolutionsScreen`.
public struct RipulSolutionManagement {
    public let registry: RipulToolRegistry
    public let baseURL: URL
    public let tokenProvider: () -> String?
    /// Whether to offer site-key ↔ context assignment. Off for an ordinary SDK
    /// host: a developer curates contexts and collections, but binding them to
    /// keys is a platform-admin act performed from the first-party Ripul app.
    /// (The API gates it too — this only decides whether the row is offered.)
    public let showsSiteKeyAdmin: Bool
    /// Registered app slug for Ripul-hosted OTA builds ("ripul", "wac"). nil
    /// omits the Builds row — a host that doesn't publish builds to Ripul has
    /// nothing to list.
    public let buildsApp: String?

    public init(
        registry: RipulToolRegistry,
        baseURL: URL,
        tokenProvider: @escaping () -> String?,
        showsSiteKeyAdmin: Bool = false,
        buildsApp: String? = nil
    ) {
        self.registry = registry
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.showsSiteKeyAdmin = showsSiteKeyAdmin
        self.buildsApp = buildsApp
    }
}

#if os(iOS)

// ---------------------------------------------------------------------------
// "Solutions" — the developer's solution-shaping controls (collections,
// contexts, testing mode, …), as a screen of their own.
//
// These started in the console DevTools Tools tab, then moved to a disclosure
// panel on the agent screen. Both were the wrong home: every row opens a
// full-screen editor anyway, so the panel was a menu wearing a section's
// clothes, and it grew until it crowded the list whose job is sessions. It is
// a sidebar destination now, reached the same way Files or Plans are.
// ---------------------------------------------------------------------------

public struct RipulSolutionsScreen: View {
    let management: RipulSolutionManagement
    var bridge: AgentBridge
    /// nil when the host's sidebar is a pinned rail — there is nothing to slide
    /// open, so the bar drops its leading button. Same convention as
    /// `RipulAgentScreenSlots.showingSidebar`.
    var showingSidebar: Binding<Bool>?
    var screenTip: ((String) -> AnyView)?
    /// Set when the screen is PRESENTED rather than navigated to — the SDK
    /// sessions menu's route, where there is no sidebar behind it to go back
    /// to. The bar's leading button becomes a dismiss, and the screen opts out
    /// of the swipe-down switcher: it is a modal detail, not a destination the
    /// overview can return to.
    var onClose: (() -> Void)?

    public init(
        management: RipulSolutionManagement,
        bridge: AgentBridge,
        showingSidebar: Binding<Bool>? = nil,
        screenTip: ((String) -> AnyView)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.management = management
        self.bridge = bridge
        self.showingSidebar = showingSidebar
        self.screenTip = screenTip
        self.onClose = onClose
    }

    /// What the SERVER says this account may do, from `GET /v1/me`.
    ///
    /// The rows below are not uniform: Tool Collections and Macros sit on
    /// ordinary `/v1/` routes any signed-in developer may call, while Solution
    /// Contexts, View Contexts, Site Keys, Models, Voice Profiles and Users sit
    /// on `/admin/` routes that demand a permission only the admin roles hold.
    /// While Solutions was reachable only from the first-party app's
    /// admin-gated sidebar, one gate on the whole screen covered that. It is
    /// reachable from the SDK sessions menu now, on the developer audience, so
    /// each row carries the gate its own API enforces.
    ///
    /// `/v1/me` rather than the token's `role` claim or the subscription tier:
    /// it returns the very `AuthContext` the router built, so the row is
    /// offered exactly when the request behind it would succeed. nil — still
    /// loading, or offline — hides the admin rows. A gate that fails closed
    /// costs an admin one late-appearing row; failing open offers every other
    /// developer a screen of 403s.
    @State private var me: RipulMe?

    private func can(_ permission: String) -> Bool {
        me?.permissions.contains(permission) ?? false
    }

    /// Gates the `/admin/` routes behind site keys, contexts, models and voice
    /// profiles. Held by `admin:standard` and `admin:super` only.
    private var canManageSiteKeys: Bool { can("admin:manage_site_keys") }
    /// `GET /admin/users` — the Ripul account directory.
    private var canManageUsers: Bool { can("admin:manage_users") }
    /// Row Billing reaches `/admin/cms-definitions`, whose `canManageCms`
    /// accepts either permission.
    private var canManageCms: Bool { canManageSiteKeys || can("cms:manage") }

    @State private var showingCollections = false
    @State private var showingContexts = false
    @State private var showingViewContexts = false
    @State private var showingSiteKeys = false
    @State private var showingModels = false
    @State private var showingUsers = false
    @State private var showingMessages = false
    @State private var showingVoiceProfiles = false
    @State private var showingMacros = false
    @State private var showingBuilds = false
    @State private var showingBilling = false
    @State private var showingTheme = false
    /// Phase-2 absorption confirmation + collision alert (moved here from the
    /// console DevTools Tools tab).
    @State private var confirmAbsorption = false
    @State private var absorptionCollisions: [String]?
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    @State private var cachedHostData: [String: [[String: CmsJSON]]] = [:]

    private var cmsClientConfig: CmsClientConfig {
        var cfg = cmsConfig.isConfigured
            ? cmsConfig.clientConfig()
            : CmsClientConfig(
                getToken: management.tokenProvider,
                baseUrl: management.baseURL.absoluteString,
                origin: RipulDomain.siteURL,
                preferClerkToken: true
            )
        // Solutions is already gated by the host (admin tab in Ripul app,
        // developer audience in SDK hosts where `/v1/me` gates admin rows);
        // always load the `solutions` CMS layout with Clerk auth + admin role
        // so `CmsPageLoader` never falls back to anonymous visitor mode.
        cfg.preferClerkToken = true
        cfg.userRole = "admin"
        if cfg.origin == nil { cfg.origin = RipulDomain.siteURL }
        return cfg
    }

    private var hostInputs: RipulSolutionsCmsHostDataBuilder.Inputs {
        RipulSolutionsCmsHostDataBuilder.Inputs(
            showsTheme: !RipulThemeEngine.styleKinds.isEmpty || RipulThemeEngine.remoteTheme != nil,
            canManageSiteKeys: canManageSiteKeys,
            showsBuilds: management.buildsApp != nil,
            showsSiteKeyAdmin: management.showsSiteKeyAdmin,
            canManageUsers: canManageUsers,
            canManageCms: canManageCms,
            showsEndUserTesting: bridge.audience == .developer,
            isEndUserTestingEnabled: bridge.isEndUserTestingEnabled
        )
    }

    public var body: some View {
        CmsPageView(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            pageSlug: "solutions",
            clientConfig: cmsClientConfig,
            visitorSiteKey: cmsConfig.siteKey,
            edgeSwipeEnabled: false,
            themeSource: .host,
            authReady: true,
            hostData: cachedHostData.isEmpty ? RipulSolutionsCmsHostDataBuilder.build(hostInputs) : cachedHostData,
            hostActionHandler: handleCmsAction,
            scrollPerfPath: "solutions",
            managesNavigationTitle: false,
            hidesTopEdgeEffect: true,
            bundledSnapshot: cmsConfig.bundledSnapshotData,
            enableOfflineSnapshotCache: true
        )
            .onChange(of: hostInputs, initial: true) { _, next in
                cachedHostData = RipulSolutionsCmsHostDataBuilder.build(next)
            }
            // Opaque, like every other sidebar destination (Files, Dock, CMS
            // Test Bed). Without it the screen is only its glass panel and the
            // app sidebar shows straight through the gaps.
            .background(Color.ripul(.canvas))
            .uiKitIdentifier("RipulSolutionsScreen")
            .ripulTopBarInset {
                GlassTopBar(
                    title: "Solutions",
                    leadingIcon: onClose != nil ? "chevron.down" : "line.3.horizontal",
                    showLeading: showingSidebar != nil || onClose != nil,
                    screenKey: "solutions",
                    screenTip: screenTip,
                    onLeading: {
                        if let onClose { onClose(); return }
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            showingSidebar?.wrappedValue = true
                        }
                    },
                    switcherEnabled: onClose == nil,
                    menu: { EmptyView() }
                )
            }
            .ripulSheet(isPresented: $showingTheme) {
                RipulThemeManagementScreen(baseURL: management.baseURL, tokenProvider: management.tokenProvider)
            }
            .ripulSheet(isPresented: $showingCollections) {
                NavigationStack {
                    RipulToolCollectionsScreen(
                        catalogs: management.registry.editorCatalogs()
                            + [.developer(bridge.registeredToolSummaries)],
                        tokenProvider: management.tokenProvider
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingCollections = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingMacros) {
                MacroLibraryScreen(
                    client: RipulMacroClient(baseURL: management.baseURL, tokenProvider: management.tokenProvider),
                    onChange: {
                        Task {
                            await MacroRegistrySync.refresh(
                                client: RipulMacroClient(baseURL: management.baseURL, tokenProvider: management.tokenProvider),
                                registry: management.registry
                            )
                        }
                    }
                )
            }
            .task(id: RipulAccountIdentity.subject(ofJWT: management.tokenProvider())) {
                // Keyed on the account, so a sign-out/sign-in inside the app
                // re-resolves instead of leaving the previous account's rows
                // on screen. A failure leaves `me` nil, which hides the admin
                // rows — see the note on the property.
                me = try? await RipulTeamsClient(
                    baseURL: management.baseURL,
                    tokenProvider: management.tokenProvider
                ).me()
            }
            .onAppear { consumeMacroDeepLink() }
            .onReceive(NotificationCenter.default.publisher(for: .ripulOpenMacroEditor)) { _ in
                consumeMacroDeepLink()
            }
            .ripulSheet(isPresented: $showingContexts) {
                NavigationStack {
                    RipulSolutionContextsScreen(
                        client: RipulSolutionContextsClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        ),
                        sources: RipulContextToolSources(
                            collections: { [management] in
                                let client = RipulToolCollectionsClient(
                                    baseURL: management.baseURL,
                                    tokenProvider: management.tokenProvider
                                )
                                return (try? await client.list().map(\.name)) ?? []
                            },
                            catalogs: { [management, bridge] in
                                management.registry.editorCatalogs()
                                    + [.developer(bridge.registeredToolSummaries)]
                            }
                        )
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingContexts = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingViewContexts) {
                NavigationStack {
                    RipulViewContextsScreen(client: RipulViewContextsClient(
                        baseURL: management.baseURL,
                        tokenProvider: management.tokenProvider
                    ))
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingViewContexts = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingBuilds) {
                if let app = management.buildsApp {
                    NavigationStack {
                        RipulBuildsScreen(
                            source: .ripulHosted(app: app),
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        )
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showingBuilds = false }
                            }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingSiteKeys) {
                NavigationStack {
                    RipulSiteKeysScreen(
                        siteKeysClient: RipulSiteKeysClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        ),
                        contextsClient: RipulSolutionContextsClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        )
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingSiteKeys = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingModels) {
                NavigationStack {
                    RipulModelCatalogScreen(
                        client: RipulModelCatalogClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        )
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingModels = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingUsers) {
                NavigationStack {
                    RipulUsersScreen(
                        client: RipulUsersClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        )
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingUsers = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingMessages) {
                NavigationStack {
                    RipulMessagesScreen(
                        baseURL: management.baseURL,
                        tokenProvider: management.tokenProvider
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingMessages = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingVoiceProfiles) {
                NavigationStack {
                    VoiceProfilesScreen(
                        baseURL: management.baseURL,
                        tokenProvider: management.tokenProvider
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingVoiceProfiles = false }
                        }
                    }
                }
            }
            .ripulSheet(isPresented: $showingBilling) {
                NavigationStack {
                    RipulBillingScreen(
                        billingClient: RipulBillingClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        ),
                        siteKeysClient: RipulSiteKeysClient(
                            baseURL: management.baseURL,
                            tokenProvider: management.tokenProvider
                        )
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingBilling = false }
                        }
                    }
                }
            }
            // ripul://billing lands here: notification when already mounted,
            // latch consumed at appear when the deep link beat the mount. The
            // host routes the tab; this only has to open the right sheet.
            .onReceive(NotificationCenter.default.publisher(for: RipulBillingDeepLink.notification)) { _ in
                RipulBillingDeepLink.pending = false
                showingBilling = true
            }
            .onAppear {
                if RipulBillingDeepLink.pending {
                    RipulBillingDeepLink.pending = false
                    showingBilling = true
                }
            }
            .ripulConfirmationDialog(
                "Include end-user tools?",
                isPresented: $confirmAbsorption,
                titleVisibility: .visible
            ) {
                Button("Include for this session", role: .destructive) {
                    if case .blocked(let names) = bridge.setEndUserTesting(true) {
                        absorptionCollisions = names
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                // Side-effect honesty (phase 2 §4): never masquerade as a sandbox.
                Text("These tools act on this device's real data — pickers present real UI, create/update tools write real records. The setting resets when this session ends.")
            }
            .ripulAlert(
                "Name collision",
                isPresented: Binding(
                    get: { absorptionCollisions != nil },
                    set: { if !$0 { absorptionCollisions = nil } }
                )
            ) {
                Button("OK", role: .cancel) { absorptionCollisions = nil }
            } message: {
                Text("A developer tool and an end-user tool share a name, so the sets cannot be merged: \((absorptionCollisions ?? []).joined(separator: ", "))")
            }
    }

    private func handleCmsAction(_ name: String, _ params: [String: CmsJSON]) {
        switch name {
        case "solutions.openRow":
            switch params["id"]?.displayString ?? "" {
            case "theme": showingTheme = true
            case "collections": showingCollections = true
            case "macros": showingMacros = true
            case "viewExplorer":
                // Collapse the console first, then present over the HOST
                // window (the explorer inspects the host app, never the
                // console's own overlay window).
                if #available(iOS 26.0, *) {
                    RipulDevAssistantOverlay.shared.collapse()
                    RipulViewExplorer.present(in: ScreenElementFinder.hostWindow(), bridge: bridge)
                }
            case "contexts": showingContexts = true
            case "viewContexts": showingViewContexts = true
            case "builds": showingBuilds = true
            case "siteKeys": showingSiteKeys = true
            case "models": showingModels = true
            case "users": showingUsers = true
            case "messages": showingMessages = true
            case "voiceProfiles": showingVoiceProfiles = true
            case "billing": showingBilling = true
            default: break
            }

        case "solutions.toggleRow":
            guard params["id"]?.displayString == "endUserTesting" else { return }
            let enabled = params["enabled"]?.displayString == "true"
            if enabled {
                confirmAbsorption = true
            } else {
                bridge.setEndUserTesting(false)
            }

        default:
            break
        }
    }

    /// The replay HUD's return ticket: a finished replay's strip tap deep-
    /// links here — open the library (which then opens the editor for that
    /// exact macro via the same pending value).
    private func consumeMacroDeepLink() {
        guard MacroDeepLink.pendingEditorMacro != nil else { return }
        showingMacros = true
    }
}

// MARK: - Presented route (SDK hosts)

/// Presents `RipulSolutionsScreen` when the sessions menu asks for it.
///
/// The first-party app reaches Solutions through its sidebar
/// (`SidebarTab.solutions`), so it does not use this. An SDK host has no such
/// sidebar: when `f291beca3` moved Solutions out of the sessions list and into
/// a sidebar destination, embedders were left with no route to it at all. The
/// menu row plus this modifier are that route.
///
/// A ViewModifier rather than a `.sheet` on the agent screen's body because
/// that body's modifier chain is already at the type checker's limit — one
/// more inline closure there fails the iOS build outright. Same shape as
/// `AppWorkingDirectorySheet`.
@available(iOS 26.0, *)
public struct SolutionsSheet: ViewModifier {
    let bridge: AgentBridge
    /// nil ⇒ the host offers no Solutions route, and this is inert.
    let management: RipulSolutionManagement?
    @State private var isPresented = false

    public init(bridge: AgentBridge, management: RipulSolutionManagement?) {
        self.bridge = bridge
        self.management = management
    }

    public func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .ripulShowSolutions)) { notification in
                // Scoped to the originating bridge, so a second embedded
                // console cannot raise this one's screen.
                guard let source = notification.object as? AgentBridge, source === bridge else { return }
                guard management != nil else { return }
                isPresented = true
            }
            .ripulSheet(isPresented: $isPresented) {
                if let management {
                    RipulSolutionsScreen(
                        management: management,
                        bridge: bridge,
                        // No sidebar behind a sheet — `onClose` turns the bar's
                        // leading button into the dismiss instead.
                        onClose: { isPresented = false }
                    )
                    .ripulSheet(.page)
                }
            }
    }
}
#endif
