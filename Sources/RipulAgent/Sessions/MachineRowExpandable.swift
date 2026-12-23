import SwiftUI

// MARK: - Machine Vitals

public enum MachineVitalsPreferences {
    public static let defaultsKey = "ripul.showMachineVitals"
}

public struct MachineVitals: Equatable {
    public let cpuPercent: Int
    public let memUsedGB: Double
    public let memTotalGB: Double
    public let swapUsedGB: Double
    public let swapTotalGB: Double
    public let pressure: String

    public init?(from dict: [String: Any]) {
        guard (dict["status"] as? String) == "ok",
              let cpu = (dict["cpuPct"] as? NSNumber)?.intValue,
              let memUsed = (dict["memUsedGB"] as? NSNumber)?.doubleValue,
              let memTotal = (dict["memTotalGB"] as? NSNumber)?.doubleValue,
              memTotal > 0 else {
            return nil
        }
        self.cpuPercent = max(0, min(100, cpu))
        self.memUsedGB = memUsed
        self.memTotalGB = memTotal
        self.swapUsedGB = (dict["swapUsedGB"] as? NSNumber)?.doubleValue ?? 0
        self.swapTotalGB = (dict["swapTotalGB"] as? NSNumber)?.doubleValue ?? 0
        self.pressure = (dict["pressure"] as? String) ?? "normal"
    }

    public var isCritical: Bool {
        cpuPercent >= 90 || pressure == "critical"
    }

    public var isWarning: Bool {
        !isCritical && (cpuPercent >= 75 || pressure == "warn" || swapUsedGB >= 4.0)
    }

    public var summaryText: String {
        let used = Int(memUsedGB.rounded())
        let total = Int(memTotalGB.rounded())
        var text = "CPU \(cpuPercent)% · Mem \(used)/\(total)G"
        if pressure == "critical" {
            text += " (Crit)"
        } else if swapUsedGB >= 1.0 && (isWarning || isCritical) {
            text += " (Swap \(Int(swapUsedGB.rounded()))G)"
        }
        return text
    }

    public var tint: Color {
        if isCritical { return Color.ripul(.danger) } // theme-mapping: a new control, nothing is replaced
        if isWarning { return Color.ripul(.warning) } // theme-mapping: a new control, nothing is replaced
        return Color.ripul(.textSecondary) // theme-mapping: a new control, nothing is replaced
    }
}

// MARK: - Machine Row (Expandable)

/// Expandable machine row: header (name, online status, active-session count,
/// default star, folded quick-launch CLI buttons) with a disclosure body
/// offering New-Agent / new-CLI-session tiles and machine settings (restart,
/// set default, set icon, enable/disable).
///
/// Everything in the body is a `MachinePanelEntry`, and the user's per-machine
/// `MachinePanelLayout` decides its order, whether it draws as a tile or a
/// row, and whether it shows at all (Customise Panel). Host scripts — the
/// primary remote actions — are editable from here too (Edit Scripts).
///
/// Cache-derived values (`allowRipulAgents`, `machineIcon`, `isMachineDisabled`,
/// `defaultMachineId`) are resolved by the parent — which owns the
/// `RipulSessionCache` — and passed in, with `onSetDefault` / `onSetIcon`
/// callbacks writing back through the same cache.
public struct MachineRowExpandable: View {
    @Environment(\.newChatAction) private var newChatAction
    private var createNewChat: ((String?) -> Void)? { newChatAction.map { action in { action($0) } } }
    let machine: RemoteMachine
    let activeSessions: [ChatSession]
    let isConnecting: Bool
    @Binding var isExpanded: Bool
    let onConnect: () -> Void
    var onFocusSession: ((ChatSession) -> Void)? = nil
    /// (machine, providerKey, modelId). A nil `modelId` means "this harness's
    /// default" — what the expanded body's provider tiles ask for. The folded
    /// quick-start strip always names a model.
    var onNewCliSession: ((RemoteMachine, String, String?) -> Void)? = nil
    /// Start an API chat pinned to a catalog model id, on this row's machine.
    /// The machine is nil only where the strip has no row to belong to (the
    /// collapsed panel header), which means "let the web app choose".
    var onNewApiSession: ((RemoteMachine?, String) -> Void)? = nil
    /// User-configured quick-start shortcuts for the folded strip. Resolved by
    /// the parent (which owns the cache and the model catalog); empty = no strip.
    var quickLaunchTargets: [QuickLaunchTarget] = []
    /// Full offerable catalog for the strip's trailing "more models" picker,
    /// resolved by the same parent. Empty (with `quickLaunchCache` nil) = no
    /// picker, which is the default for hosts that don't wire it up.
    var quickLaunchAllTargets: [QuickLaunchTarget] = []
    /// Cache the picker writes pin/unpin through. Nil = no picker.
    var quickLaunchCache: RipulSessionCache? = nil
    /// Whether the strip draws the pinned-model circles. Resolved by the parent
    /// from `QuickLaunchPreferences.showCircles`; default true keeps hosts that
    /// never thread it on the circles they render today. False = the strip is a
    /// single "New Session" button opening the same picker.
    var quickLaunchShowCircles: Bool = true
    /// Keep the shortcut row visible even while this row is expanded. Set when
    /// the row IS the panel (the single-machine case), where there's no
    /// collapsed panel header left to carry the shortcuts — so expanding to
    /// reach restart/set-icon would otherwise hide them entirely.
    var alwaysShowQuickLaunch: Bool = false
    var onRestart: ((RemoteMachine) -> Void)? = nil
    var onToggleDisabled: ((RemoteMachine) -> Void)? = nil
    var isRestarting: Bool = false
    var isRestartSucceeded: Bool = false
    /// Ceiling for the expanded body, in points. Past it the body scrolls its
    /// own contents instead of growing. Resolved by the parent, which is the
    /// only view that knows how much room the panel stack actually has. Nil =
    /// no ceiling: the body renders at its natural height, which is correct
    /// wherever the surrounding layout can absorb it (the macOS panel).
    var maxExpandedHeight: CGFloat? = nil

    // Cache-derived, resolved by the parent.
    var allowRipulAgents: Bool = false
    var machineIcon: String? = nil
    var isMachineDisabled: Bool = false
    var defaultMachineId: String = ""
    var onSetDefault: ((String) -> Void)? = nil
    var onSetIcon: ((String?) -> Void)? = nil

    // Quick actions (host-defined, discovered over the relay). nil/empty = absent.
    var onDiscoverActions: ((RemoteMachine) -> Void)? = nil
    var remoteActions: [RemoteActionDescriptor] = []
    var onExecuteAction: ((RemoteActionDescriptor, [String: Any]) async -> [String: Any])? = nil

    /// Bridge for the phone-driven Claude sign-in row. Nil = feature absent,
    /// which is the default for embedded SDK hosts that don't wire it up.
    /// Held as a plain reference, not observed — this row only calls methods.
    var hostAuthBridge: AgentBridge? = nil

    public init(
        machine: RemoteMachine,
        activeSessions: [ChatSession],
        isConnecting: Bool,
        isExpanded: Binding<Bool>,
        onConnect: @escaping () -> Void,
        onFocusSession: ((ChatSession) -> Void)? = nil,
        onNewCliSession: ((RemoteMachine, String, String?) -> Void)? = nil,
        onNewApiSession: ((RemoteMachine?, String) -> Void)? = nil,
        quickLaunchTargets: [QuickLaunchTarget] = [],
        quickLaunchAllTargets: [QuickLaunchTarget] = [],
        quickLaunchCache: RipulSessionCache? = nil,
        quickLaunchShowCircles: Bool = true,
        alwaysShowQuickLaunch: Bool = false,
        onRestart: ((RemoteMachine) -> Void)? = nil,
        onToggleDisabled: ((RemoteMachine) -> Void)? = nil,
        isRestarting: Bool = false,
        isRestartSucceeded: Bool = false,
        maxExpandedHeight: CGFloat? = nil,
        allowRipulAgents: Bool = false,
        machineIcon: String? = nil,
        isMachineDisabled: Bool = false,
        defaultMachineId: String = "",
        onSetDefault: ((String) -> Void)? = nil,
        onSetIcon: ((String?) -> Void)? = nil,
        onDiscoverActions: ((RemoteMachine) -> Void)? = nil,
        remoteActions: [RemoteActionDescriptor] = [],
        onExecuteAction: ((RemoteActionDescriptor, [String: Any]) async -> [String: Any])? = nil,
        hostAuthBridge: AgentBridge? = nil
    ) {
        self.machine = machine
        self.activeSessions = activeSessions
        self.isConnecting = isConnecting
        self._isExpanded = isExpanded
        self.onConnect = onConnect
        self.onFocusSession = onFocusSession
        self.onNewCliSession = onNewCliSession
        self.onNewApiSession = onNewApiSession
        self.quickLaunchTargets = quickLaunchTargets
        self.quickLaunchAllTargets = quickLaunchAllTargets
        self.quickLaunchCache = quickLaunchCache
        self.quickLaunchShowCircles = quickLaunchShowCircles
        self.alwaysShowQuickLaunch = alwaysShowQuickLaunch
        self.onRestart = onRestart
        self.onToggleDisabled = onToggleDisabled
        self.isRestarting = isRestarting
        self.isRestartSucceeded = isRestartSucceeded
        self.maxExpandedHeight = maxExpandedHeight
        self.allowRipulAgents = allowRipulAgents
        self.machineIcon = machineIcon
        self.isMachineDisabled = isMachineDisabled
        self.defaultMachineId = defaultMachineId
        self.onSetDefault = onSetDefault
        self.onSetIcon = onSetIcon
        self.onDiscoverActions = onDiscoverActions
        self.remoteActions = remoteActions
        self.onExecuteAction = onExecuteAction
        self.hostAuthBridge = hostAuthBridge
    }

    @State private var loadingTile: String?
    @State private var showIconPicker = false
    @State private var showCustomiser = false
    @State private var showScripts = false
    @ObservedObject private var layoutStore = MachinePanelLayoutStore.shared
    @State private var showActionSheet: RemoteActionDescriptor?
    @State private var showDestructiveConfirm: RemoteActionDescriptor?
    @State private var showResultSheet: (action: RemoteActionDescriptor, result: [String: Any])?
    @State private var showSignInSheet = false
    @State private var showRentedMacsClaude = false
    @State private var hostAuthStatus: HostAuthStatusInfo?
    /// The machine-global active profile shown in the expanded Claude row.
    @State private var activeAccount: ClaudeAccountProfile?
    /// Natural height of the expanded body, reported back by the body itself.
    /// Survives collapse/expand cycles, so only the first expansion of a given
    /// row ever renders against an unmeasured value.
    @State private var expandedContentHeight: CGFloat = 0

    private var isDefault: Bool { machine.machineId == defaultMachineId }

    // Claude-account row state. Nil status = not fetched yet; keep the row
    // neutral rather than implying anything about the host's sign-in.
    private var claudeAccountIcon: String {
        guard let status = hostAuthStatus else { return "person.badge.key" }
        return status.loggedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.exclamationmark"
    }

    private var claudeAccountLabel: String {
        if let account = activeAccount {
            // An empty default folder said "Claude: signed in" here while nothing was.
            guard account.loggedIn else { return "Claude: not signed in" }
            let email = account.email ?? hostAuthStatus?.email
            if let email, !email.isEmpty {
                return account.displayName == email ? "Claude: \(email)" : "Claude: \(account.displayName) (\(email))"
            }
            return account.isDefault ? "Claude: signed in" : "Claude: \(account.displayName)"
        }
        guard let status = hostAuthStatus else { return "Claude Account" }
        if status.loggedIn {
            return status.email.map { "Claude: \($0)" } ?? "Claude: signed in"
        }
        return "Claude: not signed in"
    }

    private var claudeAccountTint: Color {
        guard let status = hostAuthStatus else { return Color.ripul(.textSecondary) }
        return status.loggedIn ? Color.ripul(.success) : Color.ripul(.warning)
    }

    @State private var showCodexAccounts = false
    @State private var showAntigravityAccounts = false
    @State private var showHostSettings = false
    @State private var showAlerts = false
    /// A sign-in alert's Sign in again: the profile, held until the alerts sheet has gone.
    @State private var alertSignInProfile: String?
    @State private var alertSignIn: AlertSignIn?
    private struct AlertSignIn: Identifiable { let profile: String; var id: String { profile } }
    @State private var vitals: MachineVitals?
    @StoredDefault(MachineVitalsPreferences.defaultsKey) private var showMachineVitals = false
    @Environment(\.ripulSessionListModel) private var listModel
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @Environment(\.scenePhase) private var scenePhase

    private struct VitalsPollKey: Equatable {
        let active: Bool
        let machineId: String
    }

    private var shouldPollVitals: Bool {
        showMachineVitals
            && listCanBeSeen
            && scenePhase == .active
            && machine.isOnline
            && !isMachineDisabled
            && (hostAuthBridge != nil || onExecuteAction != nil)
    }

    private func refreshVitals() async {
        let result: [String: Any]
        if let hostAuthBridge {
            result = await hostAuthBridge.executeRemoteAction(machineId: machine.machineId, actionId: "intrinsic:vitals")
        } else if let onExecuteAction {
            let desc = RemoteActionDescriptor(id: "intrinsic:vitals", displayName: "Vitals", description: "", category: "intrinsic")
            result = await onExecuteAction(desc, [:])
        } else {
            return
        }
        if let parsed = MachineVitals(from: result) {
            vitals = parsed
        }
    }

    /// What this Mac is warning about (low disk, a missing drive), from its
    /// registry meta. An offline Mac's last list is stale, so it shows none.
    private var hostAlerts: [HostAlert] { machine.isOnline ? machine.alerts : [] }

    private func refreshHostAuthStatus() {
        guard let hostAuthBridge, listCanBeSeen, machine.isOnline, !isMachineDisabled else { return }
        Task {
            if let listModel {
                let summary = await listModel.accountSummary(machineId: machine.machineId)
                hostAuthStatus = summary.status
                activeAccount = summary.active
                return
            }
            let direct = machine.meta?["connection"] == "direct"
            async let statusFetch = hostAuthBridge.fetchHostAuthStatus(machineId: machine.machineId, direct: direct)
            async let accountsFetch = hostAuthBridge.fetchClaudeAccounts(machineId: machine.machineId, direct: direct)
            let (status, accounts) = await (statusFetch, accountsFetch)
            hostAuthStatus = status
            activeAccount = accounts.accounts.first { $0.slug == accounts.active }
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                expandedBody
            }
        }
        .onChange(of: isExpanded) { expanded in
            if expanded && machine.isOnline && !isMachineDisabled {
                onDiscoverActions?(machine)
                refreshHostAuthStatus()
            }
            if !expanded { loadingTile = nil }
        }
        .onAppear { refreshHostAuthStatus() }
        .onChange(of: listCanBeSeen) { _, visible in
            if visible { refreshHostAuthStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulHostAccountsChanged)) { note in
            guard note.object as? AgentBridge === hostAuthBridge,
                  note.userInfo?["machineId"] as? String == machine.machineId
                    || note.userInfo?["roomId"] as? String == machine.roomId else { return }
            // The model invalidates first; defer the read until notifications drain.
            Task { @MainActor in
                await Task.yield()
                refreshHostAuthStatus()
            }
        }
        .task(id: VitalsPollKey(active: shouldPollVitals, machineId: machine.machineId)) {
            guard shouldPollVitals else { return }
            while !Task.isCancelled {
                await refreshVitals()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .onChange(of: machine.isOnline) { online in
            if !online { vitals = nil }
        }
        .onChange(of: activeSessions.count) { _ in
            loadingTile = nil
        }
        .onChange(of: isConnecting) { connecting in
            if !connecting { loadingTile = nil }
        }
        .ripulSheet(isPresented: $showIconPicker) {
            MachineIconPicker(
                machineName: machine.displayName,
                currentIcon: machineIcon
            ) { icon in
                onSetIcon?(icon)
            }
        }
        .ripulSheet(isPresented: $showCustomiser) {
            MachinePanelCustomiserSheet(
                machineId: machine.machineId,
                machineName: machine.displayName,
                entries: panelEntries
            )
        }
        .ripulSheet(isPresented: $showScripts) {
            if let hostAuthBridge {
                // A saved or deleted script changes the tiles, so re-read the
                // catalog now rather than on the next expand.
                HostScriptsSheet(machine: machine, bridge: hostAuthBridge) {
                    onDiscoverActions?(machine)
                }
            }
        }
        .ripulSheet(isPresented: $showCodexAccounts) {
            if let hostAuthBridge {
                CodexAccountSwitcherSheet(machineId: machine.machineId, machineName: machine.displayName,
                    direct: machine.meta?["connection"] == "direct", bridge: hostAuthBridge)
            }
        }
        .ripulSheet(isPresented: $showAntigravityAccounts) {
            if let hostAuthBridge {
                AntigravityAccountSwitcherSheet(machine: machine, bridge: hostAuthBridge)
            }
        }
        .ripulSheet(isPresented: $showRentedMacsClaude) { // theme-mapping: a new sheet, nothing is replaced
            if let hostAuthBridge {
                RentedMacsClaudeSheet(machine: machine, bridge: hostAuthBridge)
            }
        }
        .ripulSheet(isPresented: $showAlerts, onDismiss: {
            // One sheet at a time: sign-in opens once the alerts have gone.
            if let profile = alertSignInProfile {
                alertSignInProfile = nil
                alertSignIn = AlertSignIn(profile: profile)
            }
        }) { // theme-mapping: a new sheet, nothing is replaced
            HostAlertsSheet(machineName: machine.displayName, machineId: machine.machineId, alerts: hostAlerts,
                            onExecute: onExecuteAction.map { execute in { action in await execute(action, [:]) } },
                            onSignIn: hostAuthBridge == nil ? nil : { alertSignInProfile = $0 })
        }
        .ripulSheet(item: $alertSignIn, onDismiss: { refreshHostAuthStatus() }) { request in
            if let hostAuthBridge {
                HostSignInSheet(machine: machine, bridge: hostAuthBridge, profile: request.profile,
                                startSignInImmediately: true)
            }
        }
        .ripulSheet(isPresented: $showHostSettings) {
            if let hostAuthBridge {
                HostSettingsSheet(machineId: machine.machineId, machineName: machine.displayName, bridge: hostAuthBridge)
            }
        }
        .ripulSheet(isPresented: $showSignInSheet, onDismiss: { refreshHostAuthStatus() }) {
            if let hostAuthBridge {
                ClaudeAccountSwitcherSheet(machine: machine, bridge: hostAuthBridge) { _ in
                    refreshHostAuthStatus()
                }
            }
        }
        .ripulSheet(item: $showActionSheet) { action in
            RemoteActionSheet(action: action) { params in
                guard let onExecuteAction else {
                    return ["status": "error", "error": "Execute not available"]
                }
                return await onExecuteAction(action, params)
            }
        }
        .ripulSheet(isPresented: Binding(
            get: { showResultSheet != nil },
            set: { if !$0 { showResultSheet = nil } }
        )) {
            if let (action, result) = showResultSheet {
                RemoteActionSheet(action: action, initialResult: result) { params in
                    guard let onExecuteAction else {
                        return ["status": "error", "error": "Execute not available"]
                    }
                    return await onExecuteAction(action, params)
                }
            }
        }
        .ripulAlert("Confirm Action",
               isPresented: Binding(
                   get: { showDestructiveConfirm != nil },
                   set: { if !$0 { showDestructiveConfirm = nil } }
               )
        ) {
            Button("Cancel", role: .cancel) { showDestructiveConfirm = nil }
            Button("Execute", role: .destructive) {
                if let action = showDestructiveConfirm {
                    executeDirectAction(action)
                    showDestructiveConfirm = nil
                }
            }
        } message: {
            if let action = showDestructiveConfirm {
                Text("Are you sure you want to run \"\(action.displayName)\"?")
            }
        }
    }

    // MARK: - Header

    /// The row header — formerly the `DisclosureGroup` label.
    ///
    /// The disclosure is gone on purpose. It reported its content's ideal
    /// height as its own and never forwarded a reduced height proposal down, so
    /// wrapping its content in a scroller could not stop the body overflowing
    /// its band (and left a live scroller behind mid-collapse, so the contents
    /// lingered after the row folded). A plain header plus `if isExpanded` —
    /// the `GlassSectionPanel` idiom — makes the body a real, compressible
    /// stack child, and folding removes it from the tree outright.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: machineIcon ?? machine.defaultIconName)
                    .font(.ripulIcon(size: 16))
                    .foregroundStyle(.ripul(accentOr: .info)) // a machine's icon is in the app's colour, not a notice
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(machine.displayName).ripulText()
                            .font(.ripul(.body))
                            .lineLimit(1)
                            .uiKitIdentifier("MachineRowExpandable.name")
                        if machine.isOnline {
                            Circle()
                                .fill(Color.ripul(.success))
                                .frame(width: 8, height: 8)
                                .uiKitIdentifier("MachineRowExpandable.onlineDot")
                        }
                    }

                    if isRestarting {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("Restarting…")
                                .font(.ripul(.caption))
                        }
                        .foregroundStyle(.ripul(.warning))
                    } else if isRestartSucceeded {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.ripulIcon(.caption2))
                            Text("Restarted")
                                .font(.ripul(.caption))
                        }
                        .foregroundStyle(.ripul(.success))
                    } else if isMachineDisabled {
                        Text("Disabled")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.warning))
                    } else if !machine.isOnline {
                        Text(machine.offlineStatusLabel)
                            .font(.ripul(.caption))
                            .foregroundStyle(machine.isTailscaleOffOnClient ? .ripul(.warning) : .ripul(.textSecondary))
                    } else if showMachineVitals, let vitals {
                        HStack(spacing: 4) {
                            Text(activeSessions.isEmpty
                                 ? "Online ·"
                                 : "\(activeSessions.count) active ·")
                                .font(.ripul(.caption)) // theme-mapping: a new control, nothing is replaced
                                .foregroundStyle(.ripul(.textSecondary)) // theme-mapping: a new control, nothing is replaced
                            Text(vitals.summaryText)
                                .font(.ripul(.caption, weight: vitals.isCritical ? .semibold : .regular).monospacedDigit()) // theme-mapping: a new control, nothing is replaced
                                .foregroundStyle(vitals.tint)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .uiKitIdentifier("MachineRowExpandable.vitals")
                    } else {
                        Text(activeSessions.isEmpty
                             ? "Online"
                             : "\(activeSessions.count) active \(activeSessions.count == 1 ? "session" : "sessions")")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }

                Spacer()

                // The bell: in the header, outside the expanded body, so a
                // full disk is seen without opening the row. Coloured by the
                // worst alert. A Button, so the tap opens the alerts rather
                // than folding the row.
                if let worst = hostAlerts.first {
                    Button { showAlerts = true } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bell.badge.fill")
                                .font(.ripulIcon(.caption)) // theme-mapping: a new control, nothing is replaced
                            if hostAlerts.count > 1 {
                                Text("\(hostAlerts.count)")
                                    .font(.ripul(.caption)) // theme-mapping: a new control, nothing is replaced
                            }
                        }
                        .foregroundStyle(worst.color)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hostAlerts.count == 1 ? "1 alert" : "\(hostAlerts.count) alerts")
                    .uiKitIdentifier("MachineRowExpandable.alerts")
                }

                if isDefault {
                    Image(systemName: "star.fill")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(Color.ripul(system: .systemYellow))
                }

                if isConnecting || isRestarting, !quickLaunchAsButton {
                    // Circle mode only. In pill mode this spinner sat directly
                    // beside the "New Session" pill and squeezed its label onto
                    // two lines — the pill now animates itself instead (see
                    // isLaunching below), and a restart already reports in the
                    // subtitle's "Restarting…" row.
                    ProgressView()
                        .controlSize(.small)
                }

                // The lone "New Session" button rides the header row: one pill
                // doesn't squeeze the machine name the way the user-sized
                // circle set did (which is why the circles keep their own row
                // below). It sits inside the header's tap target, but Button
                // hit-testing takes the tap over the row's onTapGesture, so
                // launching never toggles the row.
                if showsQuickLaunch && quickLaunchAsButton {
                    quickLaunchStrip
                }

                // Same chevron vocabulary as GlassSectionPanel's header rather
                // than the system disclosure's tinted one, so the solo panel
                // and the Sessions / Folders panels read as the same control.
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.easeInOut(duration: 0.2), value: isExpanded)
                    .uiKitIdentifier("MachineRowExpandable.chevron")
            }
            .contentShape(Rectangle())
            .onTapGesture {
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                #endif
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            }

            // The circles stay on their own row, indented to the text column:
            // the set is user-sized and would otherwise squeeze the machine
            // name to nothing. Outside the header's tap target, so launching
            // a shortcut never toggles the row.
            if showsQuickLaunch && !quickLaunchAsButton {
                quickLaunchStrip
                    .padding(.leading, 40)
            }
        }
        .padding(.vertical, 2)
        .opacity(machine.isOnline && !isMachineDisabled ? 1 : 0.5)
    }

    /// The quick-launch affordance, shared by the header-trailing pill and the
    /// circles' own row so the two placements can't drift. Same component and
    /// icon vocabulary as the collapsed panel header's strip in
    /// `GlassSessionsList`.
    private var quickLaunchStrip: some View {
        ModelLoadingReader(hostAuthBridge?.modelLoading ?? .idle) { modelsLoading in
        QuickLaunchStrip(
            targets: quickLaunchTargets,
            machine: machine,
            loadingId: $loadingTile,
            identifierPrefix: "MachineRowExpandable",
            onNewCliSession: onNewCliSession,
            onNewApiSession: onNewApiSession,
            allTargets: quickLaunchAllTargets,
            cache: quickLaunchCache,
            modelsLoading: modelsLoading,
            modelsError: hostAuthBridge?.lastModelsError,
            onRetryModels: hostAuthBridge.map { bridge in { Task { await bridge.fetchModels() } } },
            showCircles: quickLaunchShowCircles,
            // `loadingTile` covers a launch tapped on this row; `isConnecting`
            // covers the machine-level connect that follows (and any connect
            // started elsewhere), so the pill keeps pulsing until the session
            // actually exists.
            isLaunching: loadingTile != nil || isConnecting,
            // Long-press the New Session pill → the account switcher. Same
            // sheet as the expanded row's Claude account row.
            onSwitchAccount: hostAuthBridge != nil ? { showSignInSheet = true } : nil,
            onSwitchCodexAccount: hostAuthBridge != nil ? { showCodexAccounts = true } : nil,
            onSwitchAntigravityAccount: hostAuthBridge != nil ? { showAntigravityAccounts = true } : nil
        )
        }
    }

    /// When the strip shows at all: on folded rows (or always, when the row IS
    /// the solo machine panel), and only when the row is actionable — a dimmed
    /// row must not offer live launch buttons.
    private var showsQuickLaunch: Bool {
        (!isExpanded || alwaysShowQuickLaunch) && machine.isOnline && !isMachineDisabled
    }

    /// True when the strip is the single "New Session" button rather than the
    /// circle set: the circles are gated off AND the picker exists to replace
    /// them. Mirrors `QuickLaunchStrip.effectiveShowCircles`.
    private var quickLaunchAsButton: Bool {
        !quickLaunchShowCircles && quickLaunchCache != nil
    }

    // MARK: - Expanded body

    /// The expanded body, bounded above so it can never overflow its stack.
    ///
    /// The panel stack hosting this row has no scroll container: Sessions gets
    /// away with a greedy `List` and Folders caps its own scroller, but this
    /// body is ~600-700pt of tiles and rows, and it GROWS after it opens —
    /// remote actions and the host's Claude-account status both arrive async on
    /// expand. So the height is not knowable at expand time and a body that fit
    /// a moment ago may not fit now.
    ///
    /// Hence a `maxHeight` and not a `height`. An explicit `.frame(height:)`
    /// pins the ScrollView to exactly that size and makes it INFLEXIBLE: if the
    /// number turns out to be too big for the room actually available, the
    /// stack has no way to compress it and the whole stack overflows — which is
    /// exactly how this bled into the safe area on the previous attempt. As an
    /// upper bound the ScrollView keeps its natural minimum of 0, so the stack
    /// squeezes it as much as it needs to, while the ceiling stops it from
    /// claiming room it doesn't need.
    private var expandedBody: some View {
        ScrollView {
            expandedContent
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: MachineExpandedHeightKey.self,
                            value: geo.size.height
                        )
                    }
                )
        }
        .ripulHideScrollEdgeEffects()
        .frame(maxHeight: expandedHeightCeiling)
        // Scrolling stays ENABLED at all times. Gating it on the measured
        // height (`scrollDisabled(measured <= cap)`) deadlocks against dynamic
        // content: the body grows after the measurement that turned scrolling
        // off, and there is then no way to reach the part that no longer fits.
        // `.basedOnSize` gets the same "don't rubber-band when it fits" result
        // from the live layout instead of from a stale number.
        .scrollBounceBehavior(.basedOnSize)
        .onPreferenceChange(MachineExpandedHeightKey.self) { height in
            expandedContentHeight = height
        }
        .onChange(of: expandedContentHeight) { height in
            RipulLog.log("[SOLOPANEL] row=\(machine.displayName) content=\(Int(height)) "
                + "cap=\(maxExpandedHeight.map { String(Int($0)) } ?? "nil") "
                + "ceiling=\(expandedHeightCeiling.map { String(Int($0)) } ?? "nil")")
        }
    }

    /// Upper bound for the expanded body: its own natural height, further held
    /// to whatever ceiling the parent supplied.
    ///
    /// Nil means "don't constrain" — used while the body is still unmeasured,
    /// because binding `maxHeight` to a measurement of 0 would collapse the
    /// body to nothing and it could never measure itself back open.
    private var expandedHeightCeiling: CGFloat? {
        let natural: CGFloat? = expandedContentHeight > 0 ? expandedContentHeight : nil
        switch (natural, maxExpandedHeight) {
        case let (natural?, cap?): return min(natural, cap)
        case let (natural?, nil): return natural
        case let (nil, cap?): return cap
        case (nil, nil): return nil
        }
    }

    /// Tiles, then compact rows — whichever the layout put where, in its order.
    private var expandedContent: some View {
        let layout = layoutStore.layout(for: machine.machineId)
        let visible = panelEntries
            .filter { $0.available && !$0.isHidden(in: layout) }
            .ordered(by: layout)
        let tiles = visible.filter { $0.placement(in: layout) == .tile }
        let rows = visible.filter { $0.placement(in: layout) == .row }
        let tileRows = stride(from: 0, to: tiles.count, by: 2).map { start in
            Array(tiles[start..<min(start + 2, tiles.count)])
        }

        return VStack(spacing: 10) {
            // Laid out non-lazily on purpose. A LazyVGrid only materialises the
            // rows it believes are visible, so the height it reports back
            // through MachineExpandedHeightKey would depend on the clamp that is
            // derived FROM that height — a measurement loop. At most a handful
            // of tiles, so laziness buys nothing.
            if !tileRows.isEmpty {
                VStack(spacing: 10) {
                    ForEach(Array(tileRows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            ForEach(row) { entry in
                                MachineActionTile(
                                    icon: entry.icon,
                                    label: entry.label,
                                    subtitle: entry.subtitle,
                                    tint: entry.tint,
                                    isLoading: entry.isLoading,
                                    isSucceeded: entry.isSucceeded,
                                    loadingLabel: entry.loadingLabel,
                                    succeededLabel: entry.succeededLabel,
                                    action: entry.action
                                )
                            }
                            // Odd tile count: hold the empty half so the last
                            // tile keeps its column width instead of stretching
                            // across the whole row.
                            if row.count == 1 {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }

            if !rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(rows) { entry in
                        MachineActionRow(
                            icon: entry.icon,
                            label: entry.label,
                            tint: entry.tint,
                            isLoading: entry.isLoading,
                            isSucceeded: entry.isSucceeded,
                            loadingLabel: entry.loadingLabel,
                            succeededLabel: entry.succeededLabel,
                            action: entry.action
                        )
                    }
                }
                .modifier(GlassTileBackground())
            }
        }
        .padding(.top, 8)
    }

    /// Everything the body can draw, in shipped order and placement. The
    /// layout reorders, re-places and hides these; `available` is the gate the
    /// body used to express as scattered `if`s.
    private var panelEntries: [MachinePanelEntry] {
        let actionable = machine.isOnline && !isMachineDisabled
        var entries: [MachinePanelEntry] = []

        entries.append(MachinePanelEntry(
            id: "builtin:newAgent",
            icon: "plus.message.fill",
            label: "New Agent",
            subtitle: "Start a fresh Ripul agent",
            tint: Color.ripul(accentOr: .info), // the app's own action, in the app's colour
            defaultPlacement: .tile,
            available: actionable && createNewChat == nil && allowRipulAgents,
            isLoading: loadingTile == "newAgent",
            loadingLabel: "Connecting…"
        ) {
            loadingTile = "newAgent"
            onConnect()
        })

        // CLI provider tiles (driven by providers.json)
        for provider in ProviderConstants.cliProviders {
            guard let providerKey = provider.providerKey else { continue }
            entries.append(MachinePanelEntry(
                id: "cli:\(providerKey)",
                icon: provider.sfSymbol,
                label: provider.label,
                subtitle: "Start a new remote \(provider.label) session",
                tint: Color(hex: provider.color),  // theme-exempt: a provider's colour is data
                defaultPlacement: .tile,
                available: actionable && createNewChat == nil && onNewCliSession != nil,
                isLoading: loadingTile == provider.id,
                loadingLabel: "Connecting…"
            ) {
                loadingTile = provider.id
                // Harness tile: no model named, so the provider default
                // stands. The model-aligned shortcuts live in the folded strip.
                onNewCliSession?(machine, providerKey, nil)
            })
        }

        // The host's actions it lists as buttons: its scripts and System Info.
        // The rest are the calls behind the apps' own screens (Dock,
        // Processes, Trainyard, Devices) and stay off the panel. The host's
        // own emphasis is the default placement; a user override outranks it.
        for action in remoteActions where action.listed {
            entries.append(MachinePanelEntry(
                id: "action:\(action.id)",
                icon: action.icon ?? "bolt",
                label: action.displayName,
                subtitle: action.description,
                tint: action.destructive ? Color.ripul(.danger) : (action.isPrimary ? Color.ripul(system: .systemCyan) : Color.ripul(.textSecondary)),
                defaultPlacement: action.isPrimary ? .tile : .row,
                available: actionable,
                isLoading: loadingTile == action.id,
                loadingLabel: "Running…"
            ) {
                handleRemoteAction(action)
            })
        }

        // The host has no Node.js, so agents there have no Ripul tools. Said
        // here because nothing else tells the owner; the fix is on that Mac.
        if let notice = hostAuthStatus?.toolsNotice {
            entries.append(MachinePanelEntry(
                id: "builtin:toolsNotice",
                icon: "exclamationmark.triangle.fill",
                label: "Agents here have no Ripul tools",
                subtitle: notice,
                tint: Color.ripul(.warning),
                defaultPlacement: .row,
                available: true
            ) {})
        }

        // Claude account — phone-driven host sign-in. The label carries live
        // status so an unauthenticated host reads as needing attention.
        entries.append(MachinePanelEntry(
            id: "builtin:claudeAccount",
            icon: claudeAccountIcon,
            label: claudeAccountLabel,
            subtitle: "Sign the host in or switch account",
            tint: claudeAccountTint,
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
        ) {
            showSignInSheet = true
        })

        entries.append(MachinePanelEntry(
            id: "builtin:codexAccounts",
            icon: "person.2",
            label: "Codex accounts",
            subtitle: "Switch the host’s Codex account",
            tint: Color.ripul(.textSecondary),
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
        ) {
            showCodexAccounts = true
        })

        entries.append(MachinePanelEntry(
            id: "builtin:antigravityAccounts",
            icon: "person.2",
            label: "Antigravity accounts",
            subtitle: "Switch the host’s Antigravity account",
            tint: Color.ripul(.textSecondary),
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
        ) {
            showAntigravityAccounts = true
        })

        // The owner's one approval that signs Claude Code in on every Mac
        // rented from this one. The owner's alone: not on a Mac someone else
        // shares with this person (the owner of a team's Mac still has it),
        // and not over a direct pairing, which carries no account. The Mac
        // itself refuses anyone but its owner whatever is shown here.
        entries.append(MachinePanelEntry(
            id: "builtin:rentedMacsClaude",
            icon: "person.badge.key",
            label: "Claude for Rented Macs",
            subtitle: "Approve once, for every Mac rented from here",
            tint: Color.ripul(.textSecondary), // theme-mapping: a new entry, the tint its neighbours use
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
                && machine.meta?["connection"] != "direct" && machine.shared != true
        ) {
            showRentedMacsClaude = true
        })

        // The Mac's own settings. Relay only: direct pairing deliberately
        // carries no settings, and a team host's settings are its owner's.
        entries.append(MachinePanelEntry(
            id: "builtin:hostSettings",
            icon: "gearshape",
            label: "Host Settings",
            subtitle: "Working folder, CLI and power settings",
            tint: Color.ripul(.textSecondary),
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
                && machine.meta?["connection"] != "direct" && !machine.isSharedWithMe
        ) {
            showHostSettings = true
        })

        entries.append(MachinePanelEntry(
            id: "builtin:scripts",
            icon: "chevron.left.forwardslash.chevron.right",
            label: "Edit Scripts",
            subtitle: "Write and edit this host’s scripts",
            tint: Color.ripul(system: .systemCyan),
            defaultPlacement: .row,
            available: actionable && hostAuthBridge != nil
        ) {
            showScripts = true
        })

        entries.append(MachinePanelEntry(
            id: "builtin:restart",
            icon: "arrow.triangle.2.circlepath",
            label: "Restart Host",
            subtitle: "Relaunch the host app",
            tint: Color.ripul(.warning),
            defaultPlacement: .row,
            // Stays through a restart so progress and result stay visible even
            // once the machine has dropped offline.
            available: (actionable && onRestart != nil) || isRestarting || isRestartSucceeded,
            isLoading: isRestarting,
            isSucceeded: isRestartSucceeded,
            loadingLabel: "Restarting…",
            succeededLabel: "Restarted"
        ) {
            onRestart?(machine)
        })

        entries.append(MachinePanelEntry(
            id: "builtin:setDefault",
            icon: isDefault ? "star.fill" : "star",
            label: isDefault ? "Default Machine" : "Set as Default",
            subtitle: "Use this machine for new sessions",
            tint: Color.ripul(system: .systemYellow),
            defaultPlacement: .row
        ) {
            onSetDefault?(isDefault ? "" : machine.machineId)
        })

        entries.append(MachinePanelEntry(
            id: "builtin:setIcon",
            icon: machineIcon ?? "photo.on.rectangle",
            label: "Set Icon",
            subtitle: "Pick this machine’s icon",
            tint: Color.ripul(system: .systemPurple),
            defaultPlacement: .row
        ) {
            showIconPicker = true
        })

        entries.append(MachinePanelEntry(
            id: "builtin:customise",
            icon: "slider.horizontal.3",
            label: "Customise Panel",
            subtitle: "Reorder, resize and hide these",
            tint: Color.ripul(.textSecondary),
            defaultPlacement: .row,
            // Hiding the way back into the editor would strand the layout.
            essential: true,
            fixedPlacement: true
        ) {
            showCustomiser = true
        })

        if let onToggleDisabled {
            entries.append(MachinePanelEntry(
                id: "builtin:toggleDisabled",
                icon: isMachineDisabled ? "checkmark.circle" : "nosign",
                label: isMachineDisabled ? "Enable" : "Disable",
                subtitle: isMachineDisabled ? "Show this machine’s actions" : "Hide this machine’s actions",
                tint: isMachineDisabled ? Color.ripul(.success) : Color.ripul(.danger),
                defaultPlacement: .row,
                // A disabled machine shows almost nothing else, so this must
                // always be there to undo it.
                essential: true
            ) {
                onToggleDisabled(machine)
            })
        }

        return entries
    }

    private func handleRemoteAction(_ action: RemoteActionDescriptor) {
        let hasParams = {
            guard let props = action.inputSchema["properties"] as? [String: Any] else { return false }
            return !props.isEmpty
        }()

        if hasParams {
            // Open parameter sheet
            showActionSheet = action
        } else if action.destructive {
            // Show confirmation
            showDestructiveConfirm = action
        } else {
            // Execute immediately
            executeDirectAction(action)
        }
    }

    private func executeDirectAction(_ action: RemoteActionDescriptor) {
        guard let onExecuteAction else { return }
        loadingTile = action.id
        Task {
            let result = await onExecuteAction(action, [:])
            loadingTile = nil
            showResultSheet = (action: action, result: result)
        }
    }
}

// MARK: - Expanded body measurement

/// Natural height of the expanded machine body, reported up from inside the
/// scroller so the row can clamp itself to the ceiling its parent handed down.
private struct MachineExpandedHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Machine Action Tile

private struct MachineActionTile: View {
    let icon: String
    let label: String
    let subtitle: String
    var tint: Color = Color.ripul(accentOr: .info) // a tile with no colour of its own is in the app's colour
    var isLoading: Bool = false
    // Any entry can now be placed as a tile, so the tile carries the same
    // transient labels the row does: a Restart moved into the grid must still
    // say "Restarting…" and "Restarted".
    var isSucceeded: Bool = false
    var loadingLabel: String? = nil
    var succeededLabel: String? = nil
    let action: () -> Void

    private var displayLabel: String {
        if isLoading { return loadingLabel ?? label }
        if isSucceeded { return succeededLabel ?? label }
        return label
    }

    public var body: some View {
        Button {
            if !isLoading && !isSucceeded { action() }
        } label: {
            VStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(tint)
                        .frame(height: 22)
                } else if isSucceeded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.ripulIcon(size: 22, weight: .medium))
                        .foregroundStyle(.ripul(.success))
                } else {
                    Image(systemName: icon)
                        .font(.ripulIcon(size: 22, weight: .medium))
                        .foregroundStyle(tint)
                }
                VStack(spacing: 2) {
                    Text(displayLabel)
                        .font(.ripul(.caption))
                        .fontWeight(.semibold)
                        .foregroundStyle(isSucceeded ? Color.ripul(.success) : Color.ripul(.text))
                    Text(subtitle)
                        .font(.ripul(size: 10))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 90)
            .opacity(isLoading ? 0.7 : 1)
            .modifier(GlassTileBackground())
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isSucceeded)
    }
}

// MARK: - Machine Action Row (compact, de-emphasized)

private struct MachineActionRow: View {
    let icon: String
    let label: String
    var tint: Color = Color.ripul(.textSecondary)
    var isLoading: Bool = false
    var isSucceeded: Bool = false
    var loadingLabel: String? = nil
    var succeededLabel: String? = nil
    let action: () -> Void

    private var displayLabel: String {
        if isLoading, let l = loadingLabel { return l }
        if isSucceeded, let l = succeededLabel { return l }
        return label
    }

    public var body: some View {
        Button {
            if !isLoading && !isSucceeded { action() }
        } label: {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint)
                        .frame(width: 18, height: 18)
                } else if isSucceeded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.ripulIcon(size: 14, weight: .medium))
                        .foregroundStyle(.ripul(.success))
                        .frame(width: 18)
                } else {
                    Image(systemName: icon)
                        .font(.ripulIcon(size: 14, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 18)
                }
                Text(displayLabel)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(isSucceeded ? Color.ripul(.success) : Color.ripul(.text))
                Spacer()
                if !isLoading && !isSucceeded {
                    Image(systemName: "chevron.right")
                        .font(.ripulIcon(.caption2))
                        .foregroundStyle(.ripul(.textQuaternary))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .opacity(isLoading ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isSucceeded)
    }
}

// MARK: - Glass Tile Background

private struct GlassTileBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.ultraThinMaterial)
                        .shadow(color: Color.ripul(system: .black).opacity(0.08), radius: 4, y: 2)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.ripul(system: .white).opacity(0.25), lineWidth: 0.5)
                }
        }
        #else
        if #available(macOS 26.0, *) {
            content
                .background(.clear)
                .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 14))
        } else {
            content
                .background {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.ultraThinMaterial)
                        .shadow(color: Color.ripul(system: .black).opacity(0.08), radius: 4, y: 2)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.ripul(system: .white).opacity(0.25), lineWidth: 0.5)
                }
        }
        #endif
    }
}
