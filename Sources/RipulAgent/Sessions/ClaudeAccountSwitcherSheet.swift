import SwiftUI

// MARK: - Claude Account Switcher Sheet

/// Machine-global Claude account switcher and unified single-sheet sign-in wizard.
///
/// Switching makes an account the host's ACTIVE account (or pins a single chat
/// when `chatId` is supplied). Adding or signing in transitions smoothly within
/// the same `.large` sheet so switching away to Safari/2FA apps never dismisses
/// a nested popover.
public struct ClaudeAccountSwitcherSheet: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    var chatId: String? = nil
    var startsAddingAccount = false
    var suggestedAccountName: String?
    var suggestedAccountEmail: String?
    var onAccountAdded: ((ClaudeAccountProfile) -> Void)?
    /// Fires after a successful switch so the caller can refresh its label.
    var onSwitched: ((ClaudeAccountProfile?) -> Void)? = nil

    private enum Mode: Equatable {
        case manage
        case addName
        case signIn(ClaudeAccountProfile, startImmediately: Bool)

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
    @State private var accounts: [ClaudeAccountProfile] = []
    @State private var active: String = "default"
    @State private var followsDefault = true
    @State private var loaded = false
    @State private var loading = false
    @State private var cliAvailable = true
    @State private var error: String?
    @State private var switchingTo: String?
    @State private var newName: String
    @State private var deleteCandidate: ClaudeAccountProfile?
    @State private var addedSlug: String?
    @State private var rateLimitFollowUp: ClaudeRateLimitFollowUpRequest?
    @State private var isSignInInFlight = false
    @State private var didAutoBeginSuggested = false

    private var isDirect: Bool { machine.meta?["connection"] == "direct" }

    public init(
        machine: RemoteMachine,
        bridge: AgentBridge,
        chatId: String? = nil,
        onSwitched: ((ClaudeAccountProfile?) -> Void)? = nil,
        startsAddingAccount: Bool = false,
        suggestedAccountName: String? = nil,
        suggestedAccountEmail: String? = nil,
        onAccountAdded: ((ClaudeAccountProfile) -> Void)? = nil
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
            return chatId == nil ? "Claude accounts" : "Chat account"
        case .addName:
            return suggestedAccountName != nil ? "Add Computer" : "Add Claude Account"
        case .signIn(let profile, _):
            return profile.isDefault ? "Claude on \(machine.displayName)" : "\(profile.displayName) on \(machine.displayName)"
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
                    ClaudeSignInFlowView(
                        machine: machine,
                        bridge: bridge,
                        profile: profile.slug,
                        profileName: profile.displayName,
                        startSignInImmediately: startImmediately,
                        expectedEmail: profile.slug == addedSlug ? suggestedAccountEmail : profile.email,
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
                        .uiKitIdentifier("ClaudeAccountSwitcherSheet.cancelCreateAccount")
                    case .signIn where !startsAddingAccount:
                        Button("Accounts") {
                            isSignInInFlight = false
                            mode = .manage
                            Task { await refresh() }
                        }
                        .uiKitIdentifier("ClaudeAccountSwitcherSheet.backToAccounts")
                    default:
                        Button("Done") { dismiss() }
                            .uiKitIdentifier("ClaudeAccountSwitcherSheet.done")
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
        .ripulSheet(item: $rateLimitFollowUp) { request in
            ClaudeRateLimitFollowUpSheet(request: request, bridge: bridge)
        }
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

    // MARK: - Manage Accounts View

    private var manageContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                CodingAccountMachineHeader(
                    machineName: machine.displayName,
                    subtitle: chatId == nil
                        ? "Manage Claude Code accounts on this Mac."
                        : "Choose which Claude account this chat uses.",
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
                        message: "Bring this Mac online to add or switch Claude accounts."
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
                        .uiKitIdentifier("ClaudeAccountSwitcherSheet.loading")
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
                            .uiKitIdentifier("ClaudeAccountSwitcherSheet.useDefault")
                        }
                    }

                    if chatId == nil, loaded, error == nil,
                       let notice = CodingAccountDefaultFolder.macNotice(
                           listed: listedAccounts.map { ($0.slug, $0.loggedIn) },
                           active: active,
                           agent: "Claude"
                       ) {
                        CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: notice)
                            .uiKitIdentifier("ClaudeAccountSwitcherSheet.notice")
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
                            .uiKitIdentifier("ClaudeAccountSwitcherSheet.retry")
                        }
                    }

                    ForEach(listedAccounts) { account in
                        accountCard(account)
                    }

                    if loaded && error == nil && !cliAvailable {
                        CodingAccountBanner(
                            kind: .warning,
                            icon: "terminal",
                            title: "Claude CLI not installed",
                            message: "Install the `claude` CLI on \(machine.displayName) first to sign in."
                        )
                    } else {
                        Button {
                            if newName.isEmpty && listedAccounts.isEmpty {
                                newName = "Personal"
                            }
                            error = nil
                            mode = .addName
                        } label: {
                            Label("Add Claude Account", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .ripulProminentButtonStyle()
                        .controlSize(.large)
                        .disabled(loading || switchingTo != nil)
                        .uiKitIdentifier("ClaudeAccountSwitcherSheet.addAccount")
                    }

                    Text(chatId == nil
                        ? "Chats on this Mac use the Active account, and switch after their current reply. Chats given their own account keep it."
                        : "Applies only to this chat after the current reply finishes. Conversation history is kept.")
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 4)
                }

                // Separate quiet billing card — never mixed inside the sign-in form
                CodingAccountCard {
                    Button {
                        openURL(CodingAccountProvider.claude.billingAndAccountURL())
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "creditcard")
                                .foregroundStyle(.ripul(.textSecondary))
                            Text(CodingAccountProvider.claude.billingAndAccountTitle)
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    .buttonStyle(.borderless)
                    .uiKitIdentifier("ClaudeAccountSwitcherSheet.billing")
                }
            }
            .padding(20)
        }
        .background(Color.ripul(.surfaceSunken))
        .ripulHideScrollEdgeEffects()
    }

    private var duplicateEmails: Set<String> {
        let emails = listedAccounts.compactMap { CodingAccountEmail.normalized($0.email) }
        let counts = Dictionary(grouping: emails, by: { $0 }).mapValues(\.count)
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    @ViewBuilder
    private func accountCard(_ account: ClaudeAccountProfile) -> some View {
        let isActive = account.slug == active && (chatId == nil || !followsDefault)
        let action: CodingAccountRowAction =
            switchingTo == account.slug ? .busy
            : account.signInEnded ? .signIn("Sign in again", { startSignIn(for: account) })
            : !account.loggedIn ? .signIn("Sign in", { startSignIn(for: account) })
            : isActive ? .active
            : .switchTo({ Task { await selectAccount(account.slug) } })
        let ends = ClaudeSignInEnd.text(endsAt: account.signInEndsAt, ended: account.signInEnded)
        let isDuplicateEmail = CodingAccountEmail.normalized(account.email).map { duplicateEmails.contains($0) } ?? false
        let detail = [
            CodingAccountDefaultFolder.detail(
                title: account.displayName,
                email: account.email,
                loggedIn: account.loggedIn,
                saysSignInEnd: ends != nil
            ),
            CodingAccountDefaultFolder.duplicateProfileTag(slug: account.slug, isDuplicate: isDuplicateEmail),
            ends?.text,
        ].compactMap { $0 }.joined(separator: " · ")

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
                identifier: "ClaudeAccountSwitcherSheet.accountRow.\(account.slug)"
            )
            .uiKitIdentifier("ClaudeAccountSwitcherSheet.accountRow.\(account.slug)")
            .contextMenu {
                MenuIcons {
                    if account.loggedIn {
                        Button("Sign in again", systemImage: "arrow.clockwise") { startSignIn(for: account) }
                    }
                    Button(CodingAccountProvider.claude.billingAndAccountTitle, systemImage: "arrow.up.right.square") {
                        openURL(CodingAccountProvider.claude.billingAndAccountURL(email: account.email))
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
                    .uiKitIdentifier("ClaudeAccountSwitcherSheet.accountRow.\(account.slug).delete")
                }
            }
        }
    }

    // MARK: - Step 1: Add Name View (no billing link, no broken List dividers)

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
                    subtitle: "Connect a Claude subscription or profile.",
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
                        message: "Bring this Mac online before starting Claude sign-in."
                    )
                } else if loaded && error == nil && !cliAvailable {
                    CodingAccountBanner(
                        kind: .warning,
                        icon: "terminal",
                        title: "Claude CLI not installed",
                        message: "Claude CLI isn't installed on \(machine.displayName) yet. Install it on that Mac first to sign in."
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
                            identifier: "ClaudeAccountSwitcherSheet.nameField",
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
                        .uiKitIdentifier("ClaudeAccountSwitcherSheet.createAccount")
                    }
                }
            }
            .padding(20)
        }
        .background(Color.ripul(.surfaceSunken))
        .ripulHideScrollEdgeEffects()
    }

    // MARK: - Actions

    private func startSignIn(for account: ClaudeAccountProfile) {
        let autoStart = suggestedAccountName != nil || account.loggedIn || account.signInEnded || !account.loggedIn
        mode = .signIn(account, startImmediately: autoStart)
    }

    private func selectAccount(_ slug: String) async {
        switchingTo = slug
        error = nil
        let result = await bridge.switchClaudeAccount(machineId: machine.machineId, slug: slug, chatId: chatId, direct: isDirect)
        switchingTo = nil
        if result.ok {
            active = result.active ?? slug
            followsDefault = slug == "__machine_default__"
            let switchedAccount = accounts.first { $0.slug == active }
            onSwitched?(switchedAccount)
            if chatId == nil {
                let check = await bridge.fetchRateLimitedClaudeChats(machineId: machine.machineId, sinceHours: 24, direct: isDirect)
                if check.ok, !check.chats.isEmpty {
                    let name = switchedAccount?.displayName ?? active
                    rateLimitFollowUp = ClaudeRateLimitFollowUpRequest(machine: machine, accountName: name, chats: check.chats)
                }
            }
        } else {
            error = result.error ?? "Switch failed"
        }
    }

    private func createAndSignIn(name: String) async {
        guard !name.isEmpty, !loading, switchingTo == nil else { return }
        if suggestedAccountName != nil,
           let existing = accounts.first(where: { profile in
               guard !profile.isDefault, profile.name == name else { return false }
               if profile.email == nil { return !profile.loggedIn }
               return CodingAccountEmail.isDifferentAccount(expected: suggestedAccountEmail, signedIn: profile.email)
           }) {
            addedSlug = existing.slug
            onAccountAdded?(existing)
            mode = .signIn(existing, startImmediately: true)
            return
        }
        loading = true
        error = nil
        let result = await bridge.createClaudeAccount(machineId: machine.machineId, name: name, direct: isDirect)
        loading = false
        if result.ok, let slug = result.slug {
            newName = ""
            let profile = ClaudeAccountProfile(
                slug: slug, name: result.name ?? name, email: nil, loggedIn: false, isDefault: false
            )
            accounts.append(profile)
            addedSlug = profile.slug
            onAccountAdded?(profile)
            mode = .signIn(profile, startImmediately: true)
        } else {
            error = result.error ?? "Could not create the account"
        }
    }

    private func deleteAccount(_ account: ClaudeAccountProfile) async {
        deleteCandidate = nil
        loading = true
        let result = await bridge.deleteClaudeAccount(machineId: machine.machineId, slug: account.slug, direct: isDirect)
        loading = false
        if result.ok {
            await refresh()
        } else {
            error = result.error ?? "Could not remove the account"
        }
    }

    private func refresh() async {
        guard machine.isOnline, !loading, switchingTo == nil else { return }
        loading = true
        error = nil
        defer { loading = false }
        let result = await bridge.fetchClaudeAccounts(machineId: machine.machineId, chatId: chatId, direct: isDirect)
        cliAvailable = result.cliAvailable
        if result.error == nil {
            accounts = result.accounts
            active = result.active
            followsDefault = result.followsDefault
            loaded = true
        }
        error = result.error
    }

    /// Every profile but Claude Code's own folder while nothing is signed in there.
    private var listedAccounts: [ClaudeAccountProfile] { accounts.filter { !$0.isEmptyDefault } }
}
