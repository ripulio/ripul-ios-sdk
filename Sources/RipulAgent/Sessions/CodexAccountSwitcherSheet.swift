import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public struct CodexSavedAccount: Decodable, Identifiable {
    public let id: String
    public let name: String
    public let email: String
    public let plan: String?
    public let needsLogin: Bool
    public let usage: CodingAccountUsage?
}

public struct CodexAccountOperation: Decodable {
    public let id: String
    public let kind: String
    public let status: String
    public let accountId: String?
    public let userCode: String?
    public let verificationUrl: String?
    public let expiresAt: Double?
    public let error: String?
    public var isPending: Bool { ["waiting", "signingIn", "switching"].contains(status) }
}

public struct CodexAccountsState: Decodable {
    public let ok: Bool
    public let accounts: [CodexSavedAccount]?
    public let active: String?
    public let operation: CodexAccountOperation?
    public let error: String?
}

extension AgentBridge {
    public func codexAccounts(
        machineId: String,
        direct: Bool = false,
        action: String = "list",
        accountId: String? = nil,
        name: String? = nil
    ) async throws -> CodexAccountsState {
        var params: [String: Any] = ["action": action, "requestId": UUID().uuidString]
        if let accountId { params["accountId"] = accountId }
        if let name { params["name"] = name }
        let result: Any?
        if direct {
            result = try await capabilityRouter.invoke(capability: "directMac", method: "request", args: [[
                "op": "machine", "action": "codex.accounts", "directHostId": machineId, "params": params,
            ]])
        } else {
            let data = try JSONSerialization.data(withJSONObject: ["machineId": machineId, "params": params], options: [.sortedKeys])
            let literal = String(decoding: data, as: UTF8.self)
            result = try await callAsyncJavaScript("""
                const request = \(literal);
                if (!window.__ripulRemoteCodexAccounts) return { ok: false, error: 'Update Ripul to use Codex accounts.' };
                return await window.__ripulRemoteCodexAccounts(request.machineId, request.params);
                """)
        }
        guard let result else {
            throw NSError(
                domain: "CodexAccounts",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The Mac did not respond."]
            )
        }
        return try JSONDecoder().decode(CodexAccountsState.self, from: JSONSerialization.data(withJSONObject: result))
    }
}

public struct CodexAccountSwitcherSheet: View {
    let machineId: String
    let machineName: String
    let direct: Bool
    let bridge: AgentBridge
    let signInAccountId: String?
    let startsAddingAccount: Bool
    let suggestedAccountName: String?
    let suggestedAccountEmail: String?
    let isTailscaleOff: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var startedSignIn = false
    @State private var state: CodexAccountsState?
    @State private var error: String?
    @State private var requesting = false
    @State private var copied = false
    @State private var removal: CodexSavedAccount?
    @State private var renaming: CodexSavedAccount?
    @State private var newName = ""
    @State private var wasSigningIn = false
    @State private var connectedAccount: CodexSavedAccount?

    public init(
        machineId: String,
        machineName: String,
        direct: Bool = false,
        bridge: AgentBridge,
        signInAccountId: String? = nil,
        startsAddingAccount: Bool = false,
        suggestedAccountName: String? = nil,
        suggestedAccountEmail: String? = nil,
        isTailscaleOff: Bool = false
    ) {
        self.machineId = machineId
        self.machineName = machineName
        self.direct = direct
        self.bridge = bridge
        self.signInAccountId = signInAccountId
        self.startsAddingAccount = startsAddingAccount
        self.suggestedAccountName = suggestedAccountName
        self.suggestedAccountEmail = suggestedAccountEmail
        self.isTailscaleOff = isTailscaleOff
    }

    private var busy: Bool { requesting || state?.operation?.isPending == true }
    private var isSigningIn: Bool { state?.operation?.status == "signingIn" }

    private var navigationTitle: String {
        if connectedAccount != nil {
            return "Codex Connected"
        }
        if isSigningIn {
            return "Sign in to Codex"
        }
        return suggestedAccountName != nil ? "Add Computer" : "Codex accounts"
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let connected = connectedAccount {
                        CodingAccountStepBar(steps: ["Start", "Sign In", "Connected"], currentStep: 3)
                        CodingAccountMachineHeader(
                            machineName: machineName,
                            subtitle: "Codex · \(connected.name)"
                        )
                        CodingAccountConnectedCard(
                            title: "\(connected.name) connected",
                            email: connected.email.isEmpty ? nil : connected.email,
                            plan: connected.plan?.capitalized,
                            machineName: machineName,
                            summary: "Codex sessions on \(machineName) can now use this account.",
                            buttonTitle: "Done"
                        ) {
                            dismiss()
                        }
                    } else if let operation = state?.operation, operation.status == "signingIn", let code = operation.userCode {
                        CodingAccountStepBar(steps: ["Start", "Sign In", "Connected"], currentStep: 2)
                        CodingAccountMachineHeader(
                            machineName: machineName,
                            subtitle: "Codex · OpenAI Device Sign-In"
                        )
                        deviceSignInCards(operation: operation, code: code)
                    } else {
                        manageCards
                    }
                }
                .padding(20)
            }
            .background(Color.ripul(.surfaceSunken))
            .ripulHideScrollEdgeEffects()
            .navigationTitle(navigationTitle)
            .toolbar { ScreenHelpToolbar(key: "codingAccounts") }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .uiKitIdentifier("CodexAccounts.done")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
        .ripulSheet(.page, detents: [.large])
        .interactiveDismissDisabled(isSigningIn)
        .dismissesKeyboardOnTapAway()
        .task {
            if isTailscaleOff { return }
            if (signInAccountId != nil || startsAddingAccount) && !startedSignIn {
                startedSignIn = true
                await perform("login", accountId: signInAccountId)
            }
            // perf-ok: polls Codex device-login status while sheet is open
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(nanoseconds: state?.operation?.isPending == true ? 1_500_000_000 : 8_000_000_000) } catch { break }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !isTailscaleOff {
                Task { await refresh() }
            }
        }
        .ripulConfirmationDialog(
            "Remove \(removal?.name ?? "account")?",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove saved sign-in", role: .destructive) {
                if let account = removal {
                    Task { await perform("delete", accountId: account.id) }
                }
                removal = nil
            }
        } message: {
            Text("Your conversations will stay on the Mac.")
        }
        .ripulAlert(
            "Account name",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let account = renaming {
                    Task { await perform("rename", accountId: account.id, name: newName) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    // MARK: - Manage Cards

    @ViewBuilder
    private var manageCards: some View {
        CodingAccountMachineHeader(
            machineName: machineName,
            subtitle: "Manage OpenAI Codex accounts on this Mac.",
            statusText: isTailscaleOff ? "Tailscale off" : nil,
            statusColor: isTailscaleOff ? .warning : .textSecondary
        )

        if let suggestedAccountName {
            CodingAccountAddComputerHint(
                name: suggestedAccountName,
                email: suggestedAccountEmail,
                machineName: machineName
            )
        }

        if isTailscaleOff {
            CodingAccountTailscaleBanner(machineName: machineName)
        } else {
            if state == nil && error == nil {
                CodingAccountCard {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text((signInAccountId != nil || startsAddingAccount) ? "Preparing OpenAI sign-in…" : "Loading accounts…")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }

            if let operation = state?.operation, operation.isPending, operation.status != "signingIn" {
                CodingAccountCard {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(operation.status == "waiting" ? "Waiting for current replies to finish…" : "Switching account…")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.text))
                    }
                    if operation.status != "switching" {
                        Button("Cancel", role: .cancel) {
                            Task { await perform("cancel") }
                        }
                        .disabled(requesting)
                        .uiKitIdentifier("CodexAccounts.cancel")
                    }
                }
            }

            if let message = error ?? state?.operation?.error {
                CodingAccountCard {
                    CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: message)
                        .uiKitIdentifier("CodexAccounts.error")
                    if state == nil {
                        Button {
                            Task { await refresh() }
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            ForEach(orderedAccounts) { account in
                accountCard(account)
            }

            Button {
                connectedAccount = nil
                Task { await perform("login") }
            } label: {
                Label(requesting ? "Starting Sign-In…" : "Add Codex Account", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
            .disabled(busy)
            .uiKitIdentifier("CodexAccounts.add")

            Text("One account is used by all Codex chats on this Mac, including VS Code. Your conversations stay available when you switch.")
                .font(.ripul(.footnote))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 4)
        }

        // Separate quiet billing card — never shown during active device sign-in
        CodingAccountCard {
            Button {
                openURL(CodingAccountProvider.codex.billingAndAccountURL())
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "creditcard")
                        .foregroundStyle(.ripul(.textSecondary))
                    Text(CodingAccountProvider.codex.billingAndAccountTitle)
                        .font(.ripul(.body))
                        .foregroundStyle(.ripul(.text))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .buttonStyle(.borderless)
            .uiKitIdentifier("CodexAccounts.billing")
        }
    }

    @ViewBuilder
    private func accountCard(_ account: CodexSavedAccount) -> some View {
        let isActive = account.id == state?.active
        let pending = state?.operation?.isPending == true && state?.operation?.accountId == account.id
        let action: CodingAccountRowAction =
            pending ? .busy
            : account.needsLogin ? .signIn("Sign in", { Task { await perform("login", accountId: account.id) } })
            : isActive ? .active
            : .switchTo({ Task { await perform("switch", accountId: account.id) } })

        CodingAccountCard {
            CodingAccountRow(
                name: account.name,
                detail: account.email,
                isActive: isActive,
                usage: account.usage,
                plan: account.plan,
                action: action,
                disabled: busy,
                identifier: "CodexAccounts.account.\(account.id)"
            )
            .uiKitIdentifier("CodexAccounts.account.\(account.id)")
            .contextMenu {
                MenuIcons {
                    Button(CodingAccountProvider.codex.billingAndAccountTitle, systemImage: "arrow.up.right.square") {
                        openURL(CodingAccountProvider.codex.billingAndAccountURL(email: account.email))
                    }
                    Button("Rename") {
                        newName = account.name
                        renaming = account
                    }.disabled(busy)
                    Button("Remove", role: .destructive) { removal = account }.disabled(busy || isActive)
                }
            }

            Divider()
            HStack(spacing: 16) {
                Button {
                    newName = account.name
                    renaming = account
                } label: {
                    Label("Rename", systemImage: "pencil")
                        .font(.ripul(.caption))
                }
                .buttonStyle(.borderless)
                .disabled(busy)

                Spacer()

                if !isActive {
                    Button(role: .destructive) {
                        removal = account
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.ripul(.caption))
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                }
            }
        }
    }

    // MARK: - Step 2: OpenAI Device Code Sign-In

    @ViewBuilder
    private func deviceSignInCards(operation: CodexAccountOperation, code: String) -> some View {
        CodingAccountCard {
            Text("1. Open OpenAI with this code")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.text))
            Text("Copy the code and open OpenAI in Safari. Safari stays open if you switch to an authenticator app for 2FA.")
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))

            VStack(spacing: 6) {
                Text(code)
                    .font(.ripul(.title2, family: .code).weight(.semibold))
                    .foregroundStyle(.ripul(.text))
                    .textSelection(.enabled)
                    .uiKitIdentifier("CodexAccounts.code")
                if let expires = operation.expiresAt {
                    HStack(spacing: 4) {
                        Text("Expires in")
                        Text(Date(timeIntervalSince1970: expires / 1000), style: .timer)
                    }
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.ripul(.surfaceSunken))
            )

            Button {
                openSignIn(operation)
            } label: {
                Label(copied ? "Code Copied — Open OpenAI" : "Copy Code & Open OpenAI", systemImage: "safari")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
            .uiKitIdentifier("CodexAccounts.openSignIn")

            Button {
                CodingAccountClipboard.copy(code)
                copied = true
            } label: {
                Label(copied ? "Copied Code" : "Copy Code Only", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }

        CodingAccountCard {
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("2. Waiting for approval…")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Once you confirm in Safari, \(machineName) finishes connecting automatically.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }

            Button(role: .destructive) {
                Task { await perform("cancel") }
            } label: {
                Text("Cancel Sign-In")
                    .font(.ripul(.subheadline))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderless)
            .disabled(requesting)
            .uiKitIdentifier("CodexAccounts.cancel")
        }
    }

    // MARK: - Helpers

    private var orderedAccounts: [CodexSavedAccount] {
        let accounts = state?.accounts ?? []
        return accounts.filter { $0.id == state?.active } + accounts.filter { $0.id != state?.active }
    }

    private func openSignIn(_ operation: CodexAccountOperation) {
        guard let code = operation.userCode, let address = operation.verificationUrl,
              let url = URL(string: address), url.scheme == "https", url.host == "auth.openai.com" else { return }
        CodingAccountClipboard.copy(code)
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
        copied = true
    }

    private func refresh() async {
        guard !isTailscaleOff, !requesting else { return }
        do {
            let result = try await bridge.codexAccounts(machineId: machineId, direct: direct)
            guard !Task.isCancelled else { return }
            applyState(result)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func perform(_ action: String, accountId: String? = nil, name: String? = nil) async {
        requesting = true
        error = nil
        copied = false
        do {
            let result = try await bridge.codexAccounts(
                machineId: machineId,
                direct: direct,
                action: action,
                accountId: accountId,
                name: name
            )
            applyState(result, explicitAction: action)
        } catch {
            self.error = error.localizedDescription
        }
        requesting = false
    }

    private func applyState(_ result: CodexAccountsState, explicitAction: String? = nil) {
        if result.ok {
            let nowSigningIn = result.operation?.status == "signingIn"
            if explicitAction == "cancel" {
                wasSigningIn = false
                connectedAccount = nil
            } else if wasSigningIn && !nowSigningIn && result.operation?.error == nil {
                if let activeId = result.active,
                   let activeAcc = result.accounts?.first(where: { $0.id == activeId }),
                   !activeAcc.needsLogin {
                    connectedAccount = activeAcc
                } else if let firstReady = result.accounts?.first(where: { !$0.needsLogin }) {
                    connectedAccount = firstReady
                }
            }
            wasSigningIn = nowSigningIn
            state = result
            error = nil
        } else {
            error = result.error
        }
    }
}

public struct CodexAccountsSettingsScreen: View {
    let bridge: AgentBridge
    let suppliedMachines: [RemoteMachine]?

    public init(bridge: AgentBridge, machines: [RemoteMachine]? = nil) {
        self.bridge = bridge
        self.suppliedMachines = machines
    }

    public var body: some View {
        CodingAccountsSettingsList(provider: .codex, bridge: bridge, machines: suppliedMachines)
    }
}
