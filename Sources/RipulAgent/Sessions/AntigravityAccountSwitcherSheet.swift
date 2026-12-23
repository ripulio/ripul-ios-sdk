import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Antigravity Account Models & Bridge

public struct AntigravityAccountProfile: Codable, Identifiable, Equatable, Sendable {
    public let slug: String
    public let name: String
    public let email: String?
    public let plan: String?
    public let loggedIn: Bool
    public let usage: CodingAccountUsage?

    public var id: String { slug }
    public var isDefault: Bool { slug == "default" }
    /// Antigravity's own folder on the Mac with nothing signed in: not an
    /// account, so no list shows it (`CodingAccountDefaultFolder`).
    public var isEmptyDefault: Bool { CodingAccountDefaultFolder.isEmpty(slug: slug, loggedIn: loggedIn, email: email) }
    /// The name to show: the default folder goes by its account's email.
    public var displayName: String { CodingAccountDefaultFolder.title(slug: slug, name: name, email: email, agent: "Antigravity") }

    public init(
        slug: String,
        name: String,
        email: String? = nil,
        plan: String? = nil,
        loggedIn: Bool = false,
        usage: CodingAccountUsage? = nil
    ) {
        self.slug = slug
        self.name = name
        self.email = email
        self.plan = plan
        self.loggedIn = loggedIn
        self.usage = usage
    }
}

public struct AntigravityAccountsResponse: Decodable {
    public let ok: Bool
    public let accounts: [AntigravityAccountProfile]?
    public let active: String?
    public let chatAccount: String?
    public let chatPinned: Bool?
    public let slug: String?
    public let name: String?
    public let loggedIn: Bool?
    public let email: String?
    public let authMethod: String?
    public let subscriptionType: String?
    public let cliAvailable: Bool?
    public let profile: String?
    public let sessionId: String?
    public let authUrl: String?
    public let expiresAt: String?
    public let pendingSessionId: String?
    public let pendingAuthUrl: String?
    public let pendingExpiresAt: String?
    public let error: String?
}

extension AgentBridge {
    public func antigravityAccounts(
        machineId: String,
        direct: Bool = false,
        params: [String: Any]
    ) async throws -> AntigravityAccountsResponse {
        var payload = params
        if payload["requestId"] == nil {
            payload["requestId"] = UUID().uuidString
        }
        let result: Any?
        if direct {
            result = try await capabilityRouter.invoke(capability: "directMac", method: "request", args: [[
                "op": "machine",
                "action": "antigravity.accounts",
                "directHostId": machineId,
                "params": payload,
            ]])
        } else {
            let data = try JSONSerialization.data(
                withJSONObject: ["machineId": machineId, "params": payload],
                options: [.sortedKeys]
            )
            let literal = String(decoding: data, as: UTF8.self)
            result = try await callAsyncJavaScript("""
                const request = \(literal);
                if (!window.__ripulRemoteAntigravityAccounts) return { ok: false, error: 'Update Ripul to use Antigravity accounts.' };
                return await window.__ripulRemoteAntigravityAccounts(request.machineId, request.params);
                """)
        }
        guard let result else {
            throw NSError(
                domain: "AntigravityAccounts",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The Mac did not respond."]
            )
        }
        return try JSONDecoder().decode(
            AntigravityAccountsResponse.self,
            from: JSONSerialization.data(withJSONObject: result)
        )
    }

    public func fetchAntigravityAccounts(
        machineId: String,
        direct: Bool = false,
        chatId: String? = nil
    ) async -> (accounts: [AntigravityAccountProfile], active: String, chatAccount: String, chatPinned: Bool, cliAvailable: Bool, error: String?) {
        var params: [String: Any] = ["action": "list"]
        if let chatId, !chatId.isEmpty { params["chatId"] = chatId }
        do {
            let res = try await antigravityAccounts(machineId: machineId, direct: direct, params: params)
            let active = res.active ?? "default"
            let chatAccount = res.chatAccount ?? active
            let chatPinned = res.chatPinned ?? false
            return (res.accounts ?? [], active, chatAccount, chatPinned, res.cliAvailable ?? true, res.ok ? nil : (res.error ?? "Could not load Antigravity accounts."))
        } catch {
            return ([], "default", "default", false, true, error.localizedDescription)
        }
    }

    public func createAntigravityAccount(
        machineId: String,
        direct: Bool = false,
        name: String
    ) async -> (ok: Bool, slug: String?, name: String?, error: String?) {
        do {
            let res = try await antigravityAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "create", "name": name]
            )
            return (res.ok, res.slug, res.name, res.error)
        } catch {
            return (false, nil, nil, error.localizedDescription)
        }
    }

    public func switchAntigravityAccount(
        machineId: String,
        direct: Bool = false,
        slug: String,
        chatId: String? = nil
    ) async -> (ok: Bool, active: String?, error: String?) {
        var params: [String: Any] = ["action": "switch", "slug": slug]
        if let chatId, !chatId.isEmpty { params["chatId"] = chatId }
        do {
            let res = try await antigravityAccounts(machineId: machineId, direct: direct, params: params)
            return (res.ok, res.chatAccount ?? res.active ?? slug, res.error)
        } catch {
            return (false, nil, error.localizedDescription)
        }
    }

    public func deleteAntigravityAccount(
        machineId: String,
        direct: Bool = false,
        slug: String
    ) async -> (ok: Bool, active: String?, error: String?) {
        do {
            let res = try await antigravityAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "delete", "slug": slug]
            )
            return (res.ok, res.active, res.error)
        } catch {
            return (false, nil, error.localizedDescription)
        }
    }

    public func fetchAntigravityAuthStatus(
        machineId: String,
        direct: Bool = false,
        profile: String? = nil
    ) async -> HostAuthStatusInfo {
        var params: [String: Any] = ["action": "authStatus"]
        if let profile, !profile.isEmpty { params["profile"] = profile }
        do {
            let res = try await antigravityAccounts(machineId: machineId, direct: direct, params: params)
            return HostAuthStatusInfo(
                loggedIn: res.loggedIn ?? false,
                authMethod: res.authMethod,
                apiProvider: nil,
                email: res.email,
                orgName: nil,
                subscriptionType: res.subscriptionType,
                pendingSessionId: res.pendingSessionId,
                pendingAuthUrl: res.pendingAuthUrl,
                error: res.error,
                toolsNotice: nil
            )
        } catch {
            return HostAuthStatusInfo(
                loggedIn: false,
                authMethod: nil,
                apiProvider: nil,
                email: nil,
                orgName: nil,
                subscriptionType: nil,
                pendingSessionId: nil,
                error: error.localizedDescription,
                toolsNotice: nil
            )
        }
    }

    public func beginAntigravityAuth(
        machineId: String,
        direct: Bool = false,
        profile: String? = nil
    ) async -> (sessionId: String?, authUrl: String?, error: String?) {
        var params: [String: Any] = ["action": "loginBegin"]
        if let profile, !profile.isEmpty { params["profile"] = profile }
        do {
            let res = try await antigravityAccounts(machineId: machineId, direct: direct, params: params)
            return (res.sessionId, res.authUrl, res.error)
        } catch {
            return (nil, nil, error.localizedDescription)
        }
    }

    public func submitAntigravityAuthCode(
        machineId: String,
        direct: Bool = false,
        sessionId: String,
        code: String,
        profile: String? = nil
    ) async -> (ok: Bool, error: String?) {
        var params: [String: Any] = [
            "action": "loginCode",
            "sessionId": sessionId,
            "code": code,
        ]
        if let profile, !profile.isEmpty { params["profile"] = profile }
        do {
            let res = try await antigravityAccounts(machineId: machineId, direct: direct, params: params)
            return (res.ok, res.error)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public func cancelAntigravityAuth(machineId: String, direct: Bool = false) async -> Bool {
        do {
            let res = try await antigravityAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "loginCancel"]
            )
            return res.ok
        } catch {
            return false
        }
    }
}

// MARK: - Antigravity Accounts Settings Screen

public struct AntigravityAccountsSettingsScreen: View {
    let bridge: AgentBridge
    let suppliedMachines: [RemoteMachine]?

    public init(bridge: AgentBridge, machines: [RemoteMachine]? = nil) {
        self.bridge = bridge
        self.suppliedMachines = machines
    }

    public var body: some View {
        CodingAccountsSettingsList(provider: .antigravity, bridge: bridge, machines: suppliedMachines)
    }
}

// MARK: - Antigravity Account Switcher Sheet

public struct AntigravityAccountSwitcherSheet: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    var chatId: String? = nil
    var startsAddingAccount = false
    var suggestedAccountName: String?
    var suggestedAccountEmail: String?
    var onAccountAdded: ((AntigravityAccountProfile) -> Void)?
    var onSwitched: ((AntigravityAccountProfile?) -> Void)? = nil

    private enum Mode: Equatable {
        case manage
        case addName
        case signIn(AntigravityAccountProfile, startImmediately: Bool)

        static func == (lhs: Mode, rhs: Mode) -> Bool {
            switch (lhs, rhs) {
            case (.manage, .manage), (.addName, .addName):
                return true
            case (.signIn(let a, let aStart), .signIn(let b, let bStart)):
                return a.slug == b.slug && aStart == bStart
            default:
                return false
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var mode: Mode
    @State private var accounts: [AntigravityAccountProfile] = []
    @State private var active: String = "default"
    @State private var followsDefault = true
    @State private var loaded = false
    @State private var loading = false
    @State private var cliAvailable = true
    @State private var error: String?
    @State private var switchingTo: String?
    @State private var newName: String
    @State private var deleteCandidate: AntigravityAccountProfile?
    @State private var isSignInInFlight = false
    @State private var didAutoBeginSuggested = false

    private var isDirect: Bool { machine.meta?["connection"] == "direct" }

    public init(
        machine: RemoteMachine,
        bridge: AgentBridge,
        chatId: String? = nil,
        onSwitched: ((AntigravityAccountProfile?) -> Void)? = nil,
        startsAddingAccount: Bool = false,
        suggestedAccountName: String? = nil,
        suggestedAccountEmail: String? = nil,
        onAccountAdded: ((AntigravityAccountProfile) -> Void)? = nil
    ) {
        self.machine = machine
        self.bridge = bridge
        self.chatId = chatId
        self.onSwitched = onSwitched
        self.startsAddingAccount = startsAddingAccount
        self.suggestedAccountName = suggestedAccountName
        self.suggestedAccountEmail = suggestedAccountEmail
        self.onAccountAdded = onAccountAdded
        _mode = State(initialValue: startsAddingAccount ? .addName : .manage)
        _newName = State(initialValue: suggestedAccountName ?? (startsAddingAccount ? "Personal" : ""))
    }

    private var navigationTitle: String {
        switch mode {
        case .manage:
            return chatId == nil ? "Antigravity accounts" : "Chat account"
        case .addName:
            return suggestedAccountName != nil ? "Add Computer" : "Add Antigravity Account"
        case .signIn(let profile, _):
            return profile.isDefault ? "Antigravity on \(machine.displayName)" : "\(profile.displayName) on \(machine.displayName)"
        }
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .manage:
                    manageContent
                case .addName:
                    addNameContent
                case .signIn(let profile, let startImmediately):
                    AntigravitySignInFlowView(
                        machine: machine,
                        bridge: bridge,
                        profile: profile.slug,
                        profileName: profile.displayName,
                        startSignInImmediately: startImmediately,
                        embedded: true,
                        onBack: {
                            mode = .manage
                            Task { await refresh() }
                        },
                        onCompleted: {
                            Task { await refresh() }
                        },
                        onDone: {
                            dismiss()
                        },
                        onInFlightChanged: { isSignInInFlight = $0 }
                    )
                }
            }
            .navigationTitle(navigationTitle)
            .toolbar { ScreenHelpToolbar(key: "codingAccounts") }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    switch mode {
                    case .addName where !startsAddingAccount:
                        Button("Back") {
                            error = nil
                            mode = .manage
                        }
                        .uiKitIdentifier("AntigravityAccountSwitcherSheet.cancelCreateAccount")
                    case .signIn where !startsAddingAccount:
                        Button("Accounts") {
                            isSignInInFlight = false
                            mode = .manage
                            Task { await refresh() }
                        }
                        .uiKitIdentifier("AntigravityAccountSwitcherSheet.backToAccounts")
                    default:
                        Button("Done") { dismiss() }
                            .uiKitIdentifier("AntigravityAccountSwitcherSheet.done")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .ripulSheet(.page, detents: [.large])
        .interactiveDismissDisabled(isSignInInFlight)
        .dismissesKeyboardOnTapAway()
        .ripulConfirmationDialog(
            "Remove \(deleteCandidate?.displayName ?? "account")?",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Account", role: .destructive) {
                if let candidate = deleteCandidate {
                    Task { await deleteAccount(candidate) }
                }
            }
            Button("Cancel", role: .cancel) { deleteCandidate = nil }
        } message: {
            Text("This deletes the profile and its sign-in on \(machine.displayName). Conversations are shared across accounts and are kept.")
        }
        .task {
            if !loaded {
                await refresh()
            }
            if startsAddingAccount && suggestedAccountName != nil && !didAutoBeginSuggested {
                didAutoBeginSuggested = true
                if error == nil && cliAvailable && !machine.isTailscaleOffOnClient && machine.isOnline {
                    await createAndSignIn(name: newName.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            // perf-ok: pauses cleanly while modal is open and stops on disappear
            while !Task.isCancelled {
                if case .manage = mode {
                    await refresh()
                }
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { break }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, case .manage = mode {
                Task { await refresh() }
            }
        }
    }

    // MARK: - Manage Content

    private var manageContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                CodingAccountMachineHeader(
                    machineName: machine.displayName,
                    subtitle: chatId == nil
                        ? "Manage Antigravity Google accounts on this Mac."
                        : "Choose which Antigravity account this chat uses.",
                    statusText: machine.isOnline ? "Online" : machine.offlineStatusLabel,
                    statusColor: machine.isOnline ? .success : (machine.isTailscaleOffOnClient ? .warning : .textSecondary)
                )

                if let suggestedAccountName {
                    CodingAccountAddComputerHint(
                        name: suggestedAccountName,
                        email: suggestedAccountEmail,
                        machineName: machine.displayName
                    )
                }

                if machine.isTailscaleOffOnClient {
                    CodingAccountTailscaleBanner(machineName: machine.displayName)
                } else if !machine.isOnline {
                    CodingAccountBanner(
                        kind: .warning,
                        icon: "moon.zzz",
                        title: "\(machine.displayName) is offline",
                        message: "Bring this Mac online to add or switch Antigravity accounts."
                    )
                } else {
                    if loading && accounts.isEmpty {
                        CodingAccountCard {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Loading accounts…")
                                    .font(.ripul(.subheadline))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        .uiKitIdentifier("AntigravityAccountSwitcherSheet.loading")
                    }

                    if chatId != nil && !accounts.isEmpty {
                        CodingAccountCard {
                            Button {
                                Task { await selectAccount("__machine_default__") }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "desktopcomputer")
                                        .foregroundStyle(.ripul(.accent))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Same as this Mac")
                                            .font(.ripul(.body, weight: .medium))
                                            .foregroundStyle(.ripul(.text))
                                        if followsDefault, let using = accounts.first(where: { $0.slug == active }), !using.isEmptyDefault {
                                            Text(using.displayName)
                                                .font(.ripul(.caption))
                                                .foregroundStyle(.ripul(.textSecondary))
                                        }
                                    }
                                    Spacer()
                                    if followsDefault {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.ripul(.accent))
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                            .disabled(loading || switchingTo != nil)
                            .uiKitIdentifier("AntigravityAccountSwitcherSheet.useDefault")
                        }
                    }

                    if chatId == nil, loaded, error == nil,
                       let notice = CodingAccountDefaultFolder.macNotice(
                           listed: listedAccounts.map { ($0.slug, $0.loggedIn) },
                           active: active,
                           agent: "Antigravity"
                       ) {
                        CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: notice)
                            .uiKitIdentifier("AntigravityAccountSwitcherSheet.notice")
                    }

                    if let error, !error.isEmpty {
                        CodingAccountCard {
                            CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: error)
                            Button {
                                Task { await refresh() }
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(loading || switchingTo != nil)
                            .uiKitIdentifier("AntigravityAccountSwitcherSheet.retry")
                        }
                    }

                    ForEach(listedAccounts) { account in
                        accountCard(account)
                    }

                    if loaded && error == nil && !cliAvailable {
                        CodingAccountBanner(
                            kind: .warning,
                            icon: "terminal",
                            title: "Antigravity CLI (agy) not installed",
                            message: "Install `agy` on \(machine.displayName) first to add Antigravity accounts."
                        )
                    } else {
                        Button {
                            if newName.isEmpty && listedAccounts.isEmpty {
                                newName = "Personal"
                            }
                            error = nil
                            mode = .addName
                        } label: {
                            Label("Add Antigravity Account", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .ripulProminentButtonStyle()
                        .controlSize(.large)
                        .disabled(loading || switchingTo != nil)
                        .uiKitIdentifier("AntigravityAccountSwitcherSheet.addAccount")
                    }

                    Text(chatId == nil
                        ? "Chats on this Mac use the Active account from their next reply. Conversation history is shared across accounts."
                        : "Applies only to this chat on its next reply. Conversation history is kept.")
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 4)
                }

                // Separate quiet billing card — never mixed inside add/sign-in forms
                CodingAccountCard {
                    Button {
                        let singleEmail = listedAccounts.count == 1 ? listedAccounts.first?.email : nil
                        openURL(CodingAccountProvider.antigravity.billingAndAccountURL(email: singleEmail))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "creditcard")
                                .foregroundStyle(.ripul(.textSecondary))
                            Text(CodingAccountProvider.antigravity.billingAndAccountTitle)
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    .buttonStyle(.borderless)
                    .uiKitIdentifier("AntigravityAccountSwitcherSheet.billing")
                }
            }
            .padding(20)
        }
        .background(Color.ripul(.surfaceSunken))
        .ripulHideScrollEdgeEffects()
    }

    @ViewBuilder
    private func accountCard(_ account: AntigravityAccountProfile) -> some View {
        let isActive = account.slug == active && (chatId == nil || !followsDefault)
        let action: CodingAccountRowAction =
            switchingTo == account.slug ? .busy
            : !account.loggedIn ? .signIn("Sign in", { startSignIn(for: account) })
            : account.usage?.error != nil ? .signIn("Sign in again", { startSignIn(for: account) })
            : isActive ? .active
            : .switchTo({ Task { await selectAccount(account.slug) } })
        let detail = CodingAccountDefaultFolder.detail(title: account.displayName, email: account.email, loggedIn: account.loggedIn)

        CodingAccountCard {
            CodingAccountRow(
                name: account.displayName,
                detail: detail,
                isActive: isActive,
                usage: account.usage,
                plan: account.plan,
                showsUsage: account.loggedIn,
                action: action,
                disabled: loading || switchingTo != nil,
                identifier: "AntigravityAccountSwitcherSheet.accountRow.\(account.slug)"
            )
            .uiKitIdentifier("AntigravityAccountSwitcherSheet.accountRow.\(account.slug)")
            .contextMenu {
                MenuIcons {
                    if account.loggedIn {
                        Button("Sign in again", systemImage: "arrow.clockwise") { startSignIn(for: account) }
                    }
                    Button(CodingAccountProvider.antigravity.billingAndAccountTitle, systemImage: "arrow.up.right.square") {
                        openURL(CodingAccountProvider.antigravity.billingAndAccountURL(email: account.email))
                    }
                    if !account.isDefault {
                        Button("Remove", systemImage: "trash", role: .destructive) { deleteCandidate = account }
                            .disabled(loading || switchingTo != nil)
                    }
                }
            }

            if !account.isDefault {
                Divider()
                HStack(spacing: 16) {
                    if account.loggedIn {
                        Button {
                            startSignIn(for: account)
                        } label: {
                            Label("Re-authenticate", systemImage: "arrow.clockwise")
                                .font(.ripul(.caption))
                        }
                        .buttonStyle(.borderless)
                        .disabled(loading || switchingTo != nil)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        deleteCandidate = account
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.ripul(.caption))
                    }
                    .buttonStyle(.borderless)
                    .disabled(loading || switchingTo != nil)
                    .uiKitIdentifier("AntigravityAccountSwitcherSheet.accountRow.\(account.slug).delete")
                }
            }
        }
    }

    // MARK: - Step 1: Add Name View

    private var addNameContent: some View {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CodingAccountStepBar(
                    steps: ["Account", "Sign In", "Connected"],
                    currentStep: 1
                )

                CodingAccountMachineHeader(
                    machineName: machine.displayName,
                    subtitle: "Connect a Google account for Antigravity.",
                    statusText: machine.isOnline ? nil : machine.offlineStatusLabel,
                    statusColor: machine.isTailscaleOffOnClient ? .warning : .textSecondary
                )

                if let suggestedAccountName {
                    CodingAccountAddComputerHint(
                        name: suggestedAccountName,
                        email: suggestedAccountEmail,
                        machineName: machine.displayName
                    )
                }

                if machine.isTailscaleOffOnClient {
                    CodingAccountTailscaleBanner(machineName: machine.displayName)
                } else if !machine.isOnline {
                    CodingAccountBanner(
                        kind: .warning,
                        icon: "moon.zzz",
                        title: "\(machine.displayName) is offline",
                        message: "Bring this Mac online before starting Antigravity sign-in."
                    )
                } else if loaded && error == nil && !cliAvailable {
                    CodingAccountBanner(
                        kind: .warning,
                        icon: "terminal",
                        title: "Antigravity CLI (agy) not installed",
                        message: "Antigravity CLI (`agy`) isn't installed on \(machine.displayName) yet. Install it on that Mac first to sign in."
                    )
                } else {
                    CodingAccountCard {
                        Text("1. Name this account")
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        Text("Give this profile a short label so you can recognize it when switching accounts.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))

                        CodingAccountTextField(
                            title: "Account label",
                            placeholder: "e.g. Personal or Work",
                            text: $newName,
                            identifier: "AntigravityAccountSwitcherSheet.nameField",
                            monospace: false,
                            submitLabel: .continue,
                            onSubmit: {
                                if !trimmed.isEmpty && !loading {
                                    Task { await createAndSignIn(name: trimmed) }
                                }
                            }
                        )

                        if let error, !error.isEmpty {
                            CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: error)
                        }

                        Button {
                            Task { await createAndSignIn(name: trimmed) }
                        } label: {
                            Label(loading ? "Preparing…" : "Continue to Sign In", systemImage: "arrow.right.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .ripulProminentButtonStyle()
                        .controlSize(.large)
                        .disabled(loading || trimmed.isEmpty)
                        .uiKitIdentifier("AntigravityAccountSwitcherSheet.createAccount")
                    }
                }
            }
            .padding(20)
        }
        .background(Color.ripul(.surfaceSunken))
        .ripulHideScrollEdgeEffects()
    }

    // MARK: - Actions

    private func startSignIn(for account: AntigravityAccountProfile) {
        mode = .signIn(account, startImmediately: true)
    }

    private func selectAccount(_ slug: String) async {
        switchingTo = slug
        error = nil
        let result = await bridge.switchAntigravityAccount(
            machineId: machine.machineId,
            direct: isDirect,
            slug: slug,
            chatId: chatId
        )
        switchingTo = nil
        if result.ok {
            active = result.active ?? slug
            followsDefault = slug == "__machine_default__"
            onSwitched?(accounts.first { $0.slug == active })
        } else {
            error = result.error ?? "Switch failed"
        }
    }

    private func createAndSignIn(name: String) async {
        guard !name.isEmpty, !loading, switchingTo == nil else { return }
        if suggestedAccountName != nil,
           let existing = accounts.first(where: { !$0.loggedIn && $0.email == nil && $0.slug != "default" && $0.name == name }) {
            onAccountAdded?(existing)
            mode = .signIn(existing, startImmediately: true)
            return
        }
        loading = true
        error = nil
        let result = await bridge.createAntigravityAccount(
            machineId: machine.machineId,
            direct: isDirect,
            name: name
        )
        loading = false
        if result.ok, let slug = result.slug {
            newName = ""
            let profile = AntigravityAccountProfile(
                slug: slug,
                name: result.name ?? name,
                email: nil,
                plan: nil,
                loggedIn: false
            )
            accounts.append(profile)
            onAccountAdded?(profile)
            mode = .signIn(profile, startImmediately: true)
        } else {
            error = result.error ?? "Could not create the account"
        }
    }

    private func deleteAccount(_ account: AntigravityAccountProfile) async {
        deleteCandidate = nil
        loading = true
        error = nil
        let result = await bridge.deleteAntigravityAccount(
            machineId: machine.machineId,
            direct: isDirect,
            slug: account.slug
        )
        loading = false
        if result.ok {
            accounts.removeAll { $0.slug == account.slug }
            if let newActive = result.active {
                active = newActive
                onSwitched?(accounts.first { $0.slug == newActive })
            }
        } else {
            error = result.error ?? "Could not remove the account"
        }
    }

    private func refresh() async {
        guard machine.isOnline, !loading, switchingTo == nil else { return }
        loading = true
        error = nil
        let res = await bridge.fetchAntigravityAccounts(
            machineId: machine.machineId,
            direct: isDirect,
            chatId: chatId
        )
        loading = false
        accounts = res.accounts
        cliAvailable = res.cliAvailable
        active = chatId == nil ? res.active : res.chatAccount
        followsDefault = !res.chatPinned
        error = res.error
        if res.error == nil {
            loaded = true
        }
    }

    /// Every profile but Antigravity's own folder while nothing is signed in there.
    private var listedAccounts: [AntigravityAccountProfile] { accounts.filter { !$0.isEmptyDefault } }
}

// MARK: - Phone-Driven Antigravity Sign-In Sheet

public struct AntigravitySignInSheet: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    let profile: String?
    let profileName: String?
    let startSignInImmediately: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var isInFlight = false

    public init(
        machine: RemoteMachine,
        bridge: AgentBridge,
        profile: String? = nil,
        profileName: String? = nil,
        startSignInImmediately: Bool = false
    ) {
        self.machine = machine
        self.bridge = bridge
        self.profile = profile
        self.profileName = profileName
        self.startSignInImmediately = startSignInImmediately
    }

    private var title: String {
        profile.flatMap { $0 == CodingAccountDefaultFolder.slug ? nil : $0 }
            .map { "\(profileName ?? $0) on \(machine.displayName)" }
            ?? "Antigravity on \(machine.displayName)"
    }

    public var body: some View {
        NavigationStack {
            AntigravitySignInFlowView(
                machine: machine,
                bridge: bridge,
                profile: profile,
                profileName: profileName,
                startSignInImmediately: startSignInImmediately,
                embedded: false,
                onBack: nil,
                onCompleted: { dismiss() },
                onDone: { dismiss() },
                onInFlightChanged: { isInFlight = $0 }
            )
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .uiKitIdentifier("AntigravitySignInSheet.done")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .ripulSheet(.page, detents: [.large])
        .interactiveDismissDisabled(isInFlight)
        .dismissesKeyboardOnTapAway()
    }
}

// MARK: - Reusable Antigravity Sign-In Flow

struct AntigravitySignInFlowView: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    let profile: String?
    let profileName: String?
    let startSignInImmediately: Bool
    var embedded: Bool = false
    var onBack: (() -> Void)? = nil
    var onCompleted: (() -> Void)? = nil
    var onDone: (() -> Void)? = nil
    var onInFlightChanged: ((Bool) -> Void)? = nil

    private enum Phase {
        case loading
        case signedIn(HostAuthStatusInfo)
        case idle(error: String?)
        case pendingElsewhere(sessionId: String)
        case awaitingCode(sessionId: String, authUrl: String)
        case submitting
        case success(HostAuthStatusInfo?)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var code: String = ""
    @State private var didCopyLink = false

    private var isDirect: Bool { machine.meta?["connection"] == "direct" }

    private var isInFlight: Bool {
        switch phase {
        case .awaitingCode, .pendingElsewhere, .submitting:
            return true
        default:
            return false
        }
    }

    private var currentStep: Int {
        switch phase {
        case .success, .signedIn:
            return 3
        default:
            return 2
        }
    }

    private var accountLabel: String {
        profileName ?? profile ?? "Antigravity"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CodingAccountStepBar(
                    steps: ["Account", "Sign In", "Connected"],
                    currentStep: currentStep
                )

                CodingAccountMachineHeader(
                    machineName: machine.displayName,
                    subtitle: "Antigravity · \(accountLabel)",
                    statusText: machine.isOnline ? nil : machine.offlineStatusLabel,
                    statusColor: machine.isTailscaleOffOnClient ? .warning : .textSecondary
                )

                if machine.isTailscaleOffOnClient {
                    CodingAccountTailscaleBanner(machineName: machine.displayName)
                } else {
                    content
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.ripul(.surfaceSunken))
        .ripulHideScrollEdgeEffects()
        .onChange(of: isInFlight) { _, active in
            onInFlightChanged?(active)
        }
        .task {
            if startSignInImmediately {
                let status = await bridge.fetchAntigravityAuthStatus(
                    machineId: machine.machineId,
                    direct: isDirect,
                    profile: profile
                )
                if !status.loggedIn,
                   let pending = status.pendingSessionId,
                   let authUrl = status.pendingAuthUrl, !authUrl.isEmpty {
                    phase = .awaitingCode(sessionId: pending, authUrl: authUrl)
                } else {
                    await begin()
                }
            } else {
                await refreshStatus()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            CodingAccountCard {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Preparing Google sign-in…")
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        Text("Checking \(machine.displayName) and generating a Google sign-in link.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .uiKitIdentifier("AntigravitySignInSheet.loading")

        case .signedIn(let status):
            CodingAccountCard {
                Label("Signed in", systemImage: "checkmark.circle.fill")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.success))
                accountDetails(status)
                Button {
                    Task { await begin() }
                } label: {
                    Text("Sign in with a Different Google Account")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .uiKitIdentifier("AntigravitySignInSheet.signedIn.switchAccount")
            }
            .uiKitIdentifier("AntigravitySignInSheet.signedIn")

        case .idle(let error):
            CodingAccountCard {
                Label("Not signed in", systemImage: "person.crop.circle.badge.xmark")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                Text("Connect an Antigravity Google account on \(machine.displayName) directly from this device — the credential stays on that Mac.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                if let error, !error.isEmpty {
                    CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: error)
                }
                Button {
                    Task { await begin() }
                } label: {
                    Label("Start Google Sign-In", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .ripulProminentButtonStyle()
                .controlSize(.large)
                .uiKitIdentifier("AntigravitySignInSheet.idle.signIn")
            }
            .uiKitIdentifier("AntigravitySignInSheet.idle")

        case .pendingElsewhere(let sessionId):
            VStack(alignment: .leading, spacing: 14) {
                CodingAccountBanner(
                    kind: .info,
                    icon: "hourglass",
                    title: "Google sign-in waiting on \(machine.displayName)",
                    message: "If you already copied the authorization code from Safari, paste it below. Otherwise start a fresh sign-in."
                )

                CodingAccountPasteCodeCard(
                    providerName: "Google",
                    machineName: machine.displayName,
                    code: $code,
                    codeFieldId: "AntigravitySignInSheet.codeField",
                    submitButtonId: "AntigravitySignInSheet.submitCode",
                    onSubmit: { Task { await submit(sessionId: sessionId) } }
                )

                Button {
                    Task { await startOver() }
                } label: {
                    Text("Start Fresh Sign-In")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .uiKitIdentifier("AntigravitySignInSheet.pending.startOver")
            }
            .uiKitIdentifier("AntigravitySignInSheet.pending")

        case .awaitingCode(let sessionId, let authUrl):
            VStack(alignment: .leading, spacing: 16) {
                CodingAccountCard {
                    Text("1. Sign in with Google in Safari")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Safari stays open while you switch to an authenticator app or Gmail for 2FA. Approve access, copy the authorization code shown, and come back here.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))

                    Button {
                        openAuthUrl(authUrl)
                    } label: {
                        Label("Open Google Sign-In in Safari", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .ripulProminentButtonStyle()
                    .controlSize(.large)
                    .uiKitIdentifier("AntigravitySignInSheet.awaiting.openUrl")

                    Button {
                        copyLink(authUrl)
                    } label: {
                        Label(didCopyLink ? "Copied Link" : "Copy Link", systemImage: didCopyLink ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .uiKitIdentifier("AntigravitySignInSheet.awaiting.copyUrl")
                }

                CodingAccountPasteCodeCard(
                    providerName: "Google",
                    machineName: machine.displayName,
                    code: $code,
                    codeFieldId: "AntigravitySignInSheet.codeField",
                    submitButtonId: "AntigravitySignInSheet.submitCode",
                    onSubmit: { Task { await submit(sessionId: sessionId) } }
                )

                Button(role: .destructive) {
                    Task {
                        _ = await bridge.cancelAntigravityAuth(machineId: machine.machineId, direct: isDirect)
                        if embedded, let onBack {
                            onBack()
                        } else {
                            await refreshStatus()
                        }
                    }
                } label: {
                    Text("Cancel Sign-In")
                        .font(.ripul(.subheadline))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .padding(.top, 4)
                .uiKitIdentifier("AntigravitySignInSheet.awaiting.cancel")
            }
            .uiKitIdentifier("AntigravitySignInSheet.awaiting")

        case .submitting:
            CodingAccountCard {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connecting to \(machine.displayName)…")
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        Text("The Mac is redeeming your Google authorization code and saving the account.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .uiKitIdentifier("AntigravitySignInSheet.submitting")

        case .success(let status):
            CodingAccountConnectedCard(
                title: "\(accountLabel) connected",
                email: status?.email,
                plan: status?.subscriptionType?.capitalized,
                machineName: machine.displayName,
                summary: "Antigravity sessions on \(machine.displayName) can now use this account.",
                buttonTitle: "Done"
            ) {
                onCompleted?()
                onDone?()
            }
            .uiKitIdentifier("AntigravitySignInSheet.success")

        case .failed(let message):
            CodingAccountCard {
                Label("Sign-in didn't finish", systemImage: "exclamationmark.triangle.fill")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.warning))
                Text(message)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                Text("Authorization codes are single-use — start over to get a fresh Google sign-in link.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                Button {
                    Task { await startOver() }
                } label: {
                    Label("Start Over", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .ripulProminentButtonStyle()
                .controlSize(.large)
                .uiKitIdentifier("AntigravitySignInSheet.failed.startOver")
            }
            .uiKitIdentifier("AntigravitySignInSheet.failed")
        }
    }

    @ViewBuilder
    private func accountDetails(_ status: HostAuthStatusInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let email = status.email {
                HStack(spacing: 8) {
                    Image(systemName: "envelope")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 18)
                    Text(email)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.text))
                }
            }
            if let plan = status.subscriptionType {
                HStack(spacing: 8) {
                    Image(systemName: "creditcard")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 18)
                    Text(plan.capitalized)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.text))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.ripul(.surfaceSunken))
        )
    }

    private func refreshStatus() async {
        phase = .loading
        let status = await bridge.fetchAntigravityAuthStatus(
            machineId: machine.machineId,
            direct: isDirect,
            profile: profile
        )
        if status.loggedIn {
            phase = .signedIn(status)
        } else if let pending = status.pendingSessionId {
            if let authUrl = status.pendingAuthUrl, !authUrl.isEmpty {
                phase = .awaitingCode(sessionId: pending, authUrl: authUrl)
            } else {
                phase = .pendingElsewhere(sessionId: pending)
            }
        } else {
            phase = .idle(error: status.error)
        }
    }

    private func begin() async {
        phase = .loading
        code = ""
        didCopyLink = false
        let result = await bridge.beginAntigravityAuth(
            machineId: machine.machineId,
            direct: isDirect,
            profile: profile
        )
        if let sessionId = result.sessionId, let authUrl = result.authUrl {
            phase = .awaitingCode(sessionId: sessionId, authUrl: authUrl)
        } else {
            phase = .idle(error: result.error ?? "Could not start the sign-in")
        }
    }

    private func startOver() async {
        phase = .loading
        _ = await bridge.cancelAntigravityAuth(machineId: machine.machineId, direct: isDirect)
        await begin()
    }

    private func submit(sessionId: String) async {
        phase = .submitting
        let (ok, error) = await bridge.submitAntigravityAuthCode(
            machineId: machine.machineId,
            direct: isDirect,
            sessionId: sessionId,
            code: code,
            profile: profile
        )
        if ok {
            let status = await bridge.fetchAntigravityAuthStatus(
                machineId: machine.machineId,
                direct: isDirect,
                profile: profile
            )
            phase = .success(status.loggedIn ? status : nil)
        } else {
            phase = .failed(error ?? "The host could not verify the code.")
        }
    }

    private func openAuthUrl(_ authUrl: String) {
        guard let url = URL(string: authUrl) else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #elseif os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }

    private func copyLink(_ authUrl: String) {
        CodingAccountClipboard.copy(authUrl)
        didCopyLink = true
    }
}
