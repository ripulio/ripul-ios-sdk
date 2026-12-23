import SwiftUI

public extension Notification.Name {
    /// Scoped to the originating bridge so another embedded console cannot
    /// present or sign out the wrong account.
    static let ripulShowProfile = Notification.Name("ripulShowProfile")
    /// Asks the host to present `RipulSolutionsScreen`. Scoped to the
    /// originating bridge, same as the above. `SolutionsSheet` is the SDK's
    /// own listener; a host that wants its own presentation can observe this
    /// instead.
    static let ripulShowSolutions = Notification.Name("ripulShowSolutions")
}

/// The session list's overflow menu: new CLI sessions on the default machine,
/// new API chats pinned to a backend model, refresh, console logs.
///
/// A public component so a host that renders its own root chrome (the
/// first-party Agents|Plans shell) can offer the SAME menu the standalone
/// agent screen offers in its bar — one implementation, two chromes.
/// Extracted verbatim from RipulAgentScreen.sessionListMenuItems.
@available(iOS 26.0, macOS 26.0, *)
public struct SessionListMenu: View {
    /// Plain refs, NOT @ObservedObject: this view renders INSIDE an open
    /// Menu, where a direct invalidation re-resolves — and visibly flashes —
    /// the presented menu on every bridge/model publish (constant during a
    /// streaming turn). Body reads still see live values whenever the menu
    /// host legitimately re-resolves; the agent screen keys that via
    /// GlassTopBar.menuKey, which includes the machines roster this menu
    /// renders from.
    let bridge: AgentBridge
    let model: RipulSessionListModel
    let cache: RipulSessionCache
    /// Collapses the list when a new session opens, matching the list's own
    /// behavior. Write-only: the menu never reads the mode.
    let setShowingSessionList: (Bool) -> Void
    /// Raises the host's `NewSessionModelPicker`. Menu content can't present a
    /// sheet of its own, so the host owns the presentation and this only asks
    /// for it. Nil ⇒ the entry is omitted.
    let onShowModelPicker: (() -> Void)?
    let usesUnifiedCreation: Bool
    /// Offers the "Solutions" row, which asks the host to present
    /// `RipulSolutionsScreen` (see `SolutionsSheet`).
    ///
    /// Opt-in, and off by default, because the two menu hosts want opposite
    /// answers. The first-party app reaches Solutions from its sidebar, so a
    /// menu row there would be a second door to a screen that already has one.
    /// An SDK host has no sidebar and — since `f291beca3` moved Solutions out
    /// of the sessions list — no route at all; this is it. The agent screen
    /// turns it on exactly when the host supplied a
    /// `RipulSessionsConfiguration.solutionManagement`.
    let showsSolutions: Bool

    public init(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        cache: RipulSessionCache,
        showingSessionList: Binding<Bool>,
        onShowModelPicker: (() -> Void)? = nil,
        usesUnifiedCreation: Bool = false,
        showsSolutions: Bool = false
    ) {
        self.bridge = bridge
        self.model = model
        self.cache = cache
        self.setShowingSessionList = { showingSessionList.wrappedValue = $0 }
        self.onShowModelPicker = onShowModelPicker
        self.usesUnifiedCreation = usesUnifiedCreation
        self.showsSolutions = showsSolutions
    }

    /// For a large host view: no `Binding` is made in the host's body, so the
    /// host doesn't observe the mode (see `RipulListMode`).
    public init(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        cache: RipulSessionCache,
        listMode: RipulListMode,
        onShowModelPicker: (() -> Void)? = nil,
        usesUnifiedCreation: Bool = false,
        showsSolutions: Bool = false
    ) {
        self.bridge = bridge
        self.model = model
        self.cache = cache
        self.setShowingSessionList = { listMode.showingSessionList = $0 }
        self.onShowModelPicker = onShowModelPicker
        self.usesUnifiedCreation = usesUnifiedCreation
        self.showsSolutions = showsSolutions
    }

    private var defaultMachine: RemoteMachine? {
        let defaultMachineId = (cache.object(forKey: "ripulDefaultMachineId") as? String) ?? ""
        return model.machines.first { $0.machineId == defaultMachineId && $0.isOnline && !$0.isDisabled(cache: cache) }
    }

    public var body: some View {
        if !usesUnifiedCreation, let machine = defaultMachine {
            ForEach(ProviderConstants.cliProviders, id: \.id) { provider in
                Button {
                    Task {
                        await model.connectWithProvider(provider.providerKey!, to: machine, onSelect: { session in
                            withAnimation(.easeInOut(duration: 0.28)) {
                                setShowingSessionList(false)
                            }
                            Task {
                                await bridge.focusSession(id: session.id)
                                bridge.scrollToBottom()
                            }
                        }, onDismiss: {
                            withAnimation(.easeInOut(duration: 0.28)) {
                                setShowingSessionList(false)
                            }
                        })
                    }
                } label: {
                    Label("New \(provider.label)", systemImage: provider.sfSymbol)
                }
                .uiKitIdentifier("AgentScreen.listMenu.new\(provider.id)Button")
            }

            Divider()
        }

        // Start from any model in the catalog. This used to be one button per
        // model in the hardcoded "Anthropic API" group, which silently excluded
        // every other backend group and could say nothing about what a model
        // cost or which sign-in paid for it. The picker answers all of that, and
        // it is the same picker the chat's model menu and the strip's "…" open.
        if let onShowModelPicker {
            Button(action: onShowModelPicker) {
                Label("New Chat…", systemImage: "square.stack.3d.up")
            }
            .uiKitIdentifier("AgentScreen.listMenu.newFromModelButton")

            Divider()
        }

        if bridge.audience == .developer && !model.usesDirectConnections {
            Button {
                NotificationCenter.default.post(name: .ripulShowProfile, object: bridge)
            } label: {
                Label("Profile", systemImage: "person.crop.circle")
            }
            .uiKitIdentifier("AgentScreen.listMenu.profile")

            Divider()
        }

        // Beside Profile: both are host-presented destinations rather than
        // session verbs. Gated on the developer audience like Profile is —
        // Solutions is the workbench behind a solution (collections, contexts,
        // the model catalog), and an end-user surface has no business in it.
        if showsSolutions && bridge.audience == .developer {
            Button {
                NotificationCenter.default.post(name: .ripulShowSolutions, object: bridge)
            } label: {
                Label("Solutions", systemImage: "slider.horizontal.3")
            }
            .uiKitIdentifier("AgentScreen.listMenu.solutions")

            Divider()
        }

        #if os(iOS) && (DEBUG || RIPUL_DEVELOPER_BUILD || RIPUL_DEVELOPER_TOOLS)
        // Which Ripul site the host app talks to (RipulSiteSwitch). Compiled
        // only into developer builds, and offered only once the host has
        // registered the site it compiled in.
        if bridge.audience == .developer && RipulSiteSwitch.isAvailable {
            Button {
                NotificationCenter.default.post(name: .ripulShowSiteSwitch, object: bridge)
            } label: {
                Label("Ripul Site…", systemImage: "arrow.triangle.swap")
            }
            .uiKitIdentifier("AgentScreen.listMenu.siteSwitch")
        }
        #endif

        if !model.usesDirectConnections {
        Button {
            NotificationCenter.default.post(name: .ripulShowAppWorkingDirectory, object: bridge)
        } label: {
            Label("App Working Directory…", systemImage: "folder.badge.gearshape")
        }
        .uiKitIdentifier("AgentScreen.listMenu.appWorkingDirectory")
        }

        Divider()

        Button {
            Task { await model.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .uiKitIdentifier("AgentScreen.listMenu.refreshButton")

        Button {
            NotificationCenter.default.post(name: .ripulShowDevTools, object: nil)
        } label: {
            Label("Console Logs", systemImage: "doc.text.magnifyingglass")
        }
        .uiKitIdentifier("AgentScreen.listMenu.consoleLogsButton")

        if RipulFirstPartyCms.shared.isConfigured {
            Divider()
            let cmsOn = RipulCmsAgents.isEnabled
            Button {
                RipulCmsAgents.setEnabled(!cmsOn)
            } label: {
                Label(
                    cmsOn ? "Switch to Native Agents List" : "Try CMS Agents List (PoC)",
                    systemImage: cmsOn ? "swift" : "sparkles"
                )
            }
            .uiKitIdentifier("AgentScreen.listMenu.cmsAgentsToggle")
        }
    }
}

// MARK: - New Session Picker

/// "Start a session with…" — `ModelPickerList` in `.launch` mode, wired to the
/// two ways a session actually begins.
///
/// Public and self-contained because both menu hosts (the standalone agent
/// screen and the first-party shell's root bar) need the identical sheet, and
/// the routing it encodes — a CLI model launches a harness session on the
/// default machine, anything else opens a chat pinned to that model — is
/// exactly what `SessionListMenu` used to hardcode one button at a time.
@available(iOS 26.0, macOS 26.0, *)
public struct NewSessionModelPicker: View {
    var bridge: AgentBridge
    var model: RipulSessionListModel
    let cache: RipulSessionCache
    /// Collapsed when the new session opens, matching the list's own behavior.
    let showingSessionList: Binding<Bool>
    let onDismiss: () -> Void

    @State private var loadingId: String?

    public init(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        cache: RipulSessionCache,
        showingSessionList: Binding<Bool>,
        onDismiss: @escaping () -> Void
    ) {
        self.bridge = bridge
        self.model = model
        self.cache = cache
        self.showingSessionList = showingSessionList
        self.onDismiss = onDismiss
    }

    /// The CLI destination. Same resolution the menu's per-harness entries use.
    private var defaultMachine: RemoteMachine? {
        let defaultMachineId = (cache.object(forKey: "ripulDefaultMachineId") as? String) ?? ""
        return model.machines.first { $0.machineId == defaultMachineId && $0.isOnline && !$0.isDisabled(cache: cache) }
    }

    public var body: some View {
        ModelPickerSheetContent(
            title: "New session",
            models: bridge.availableModels,
            cache: cache,
            purpose: .launch(machine: defaultMachine),
            identifierPrefix: "NewSessionModelPicker",
            isLoading: bridge.availableModels.isEmpty,
            loadFailure: bridge.lastModelsError,
            loadingId: $loadingId,
            onRetry: { Task { await bridge.fetchModels() } },
            onPick: { picked in
                guard let picked else { return }
                start(picked)
            },
            onDismiss: onDismiss
        )
        .task { if bridge.availableModels.isEmpty { await bridge.fetchModels() } }
    }

    private func start(_ picked: ModelInfo) {
        let target = QuickLaunchTarget.resolve(model: picked)
        loadingId = target.id
        if let providerKey = target.providerKey {
            guard let machine = defaultMachine else { return }
            Task {
                await model.connectWithProvider(
                    providerKey,
                    modelId: picked.id,
                    to: machine,
                    onSelect: { session in
                        collapseList()
                        Task {
                            await bridge.focusSession(id: session.id)
                            bridge.scrollToBottom()
                        }
                    },
                    onDismiss: { collapseList() }
                )
                onDismiss()
            }
        } else {
            Task {
                bridge.logSessionStartMarker("ios.tap", extra: "source=NewSessionModelPicker")
                if let chatId = await bridge.createNewChat(modelOverride: picked.id) {
                    await model.applyActiveTagFilterIfNeeded(to: chatId)
                    collapseList()
                    await bridge.focusSession(id: chatId)
                    bridge.scrollToBottom()
                }
                onDismiss()
            }
        }
    }

    private func collapseList() {
        withAnimation(.easeInOut(duration: 0.28)) {
            showingSessionList.wrappedValue = false
        }
    }
}
