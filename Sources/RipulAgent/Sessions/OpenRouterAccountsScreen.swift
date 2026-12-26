import SwiftUI
import AuthenticationServices
import RipulCmsCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Wire Models

public struct OpenRouterModelEntry: Codable, Equatable, Identifiable, Sendable {
    public let slug: String
    public let name: String?
    public let displayName: String?
    public let description: String?
    public let contextLength: Int?
    public let perMInput: Double?
    public let perMOutput: Double?
    public let perMCacheRead: Double?
    public let perMCacheWrite: Double?
    public let supportsTools: Bool?
    public let toolUse: Bool?
    public let supportsReasoning: Bool?
    public let supportsVision: Bool?

    public var id: String { slug }
    public var title: String {
        let trimmed = (displayName ?? name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (slug.split(separator: "/").last.map(String.init) ?? slug) : trimmed
    }

    public var toDictionary: [String: Any] {
        var d: [String: Any] = [
            "slug": slug,
            "name": title,
            "supportsTools": supportsTools ?? toolUse ?? true,
            "supportsReasoning": supportsReasoning ?? false,
        ]
        if let contextLength, contextLength > 0 { d["contextLength"] = contextLength }
        if let perMInput { d["perMInput"] = perMInput }
        if let perMOutput { d["perMOutput"] = perMOutput }
        if let perMCacheRead { d["perMCacheRead"] = perMCacheRead }
        if let perMCacheWrite { d["perMCacheWrite"] = perMCacheWrite }
        if let supportsVision { d["supportsVision"] = supportsVision }
        return d
    }

    public var modalityBadge: String? {
        supportsVision == false ? "Text only" : nil
    }

    public var formattedContext: String? {
        guard let ctx = contextLength, ctx > 0 else { return nil }
        if ctx >= 1_000_000 { return "1M ctx" }
        return "\(ctx / 1000)k ctx"
    }

    public var formattedPrice: String? {
        guard let i = perMInput, let o = perMOutput, (i > 0 || o > 0) else { return nil }
        func f(_ v: Double) -> String {
            if v < 0.1 { return String(format: "$%.2f", v) }
            if v.truncatingRemainder(dividingBy: 1) == 0 { return String(format: "$%.0f", v) }
            return String(format: "$%.2f", v)
        }
        return "\(f(i))/\(f(o))"
    }
}

public struct OpenRouterSpend: Codable, Equatable, Sendable {
    public let daily: Double?
    public let weekly: Double?
    public let monthly: Double?
    public let total: Double?
    public let limit: Double?
    public let limitRemaining: Double?
    public let limitReset: String?
    public let isFreeTier: Bool?
}

public struct OpenRouterAccountsResponse: Decodable, Sendable {
    public let ok: Bool
    public let configured: Bool?
    public let source: String?
    public let label: String?
    public let claudeInstalled: Bool?
    public let usage: CodingAccountUsage?
    public let spend: OpenRouterSpend?
    public let keyError: String?
    public let pinnedModels: [OpenRouterModelEntry]?
    public let models: [OpenRouterModelEntry]?
    public let sessionId: String?
    public let authUrl: String?
    public let error: String?
}

// MARK: - AgentBridge RPCs

private struct OpenRouterJSONBox: @unchecked Sendable {
    let value: Any
}

extension AgentBridge {
    public func openRouterAccounts(
        machineId: String,
        direct: Bool = false,
        params: [String: Any]
    ) async throws -> OpenRouterAccountsResponse {
        var payload = params
        if payload["requestId"] == nil {
            payload["requestId"] = UUID().uuidString
        }
        let result: Any?
        if direct {
            result = try await capabilityRouter.invoke(capability: "directMac", method: "request", args: [[
                "op": "machine",
                "action": "openrouter.accounts",
                "directHostId": machineId,
                "params": payload,
            ]])
        } else {
            result = try await callPageFunction(
                """
                if (!window.__ripulRemoteOpenRouterAccounts) {
                  if (!window.__ripulRemoteClaudeAccountsList) return { ok: false, error: 'not ready' };
                  return { ok: false, error: 'Update Ripul to use OpenRouter accounts.' };
                }
                return await window.__ripulRemoteOpenRouterAccounts(machineId, params);
                """,
                arguments: ["machineId": machineId, "params": payload]
            )
        }
        guard let result else {
            throw NSError(
                domain: "OpenRouterAccounts",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The Mac did not respond."]
            )
        }
        let boxed = OpenRouterJSONBox(value: result)
        return try await Task.detached(priority: .userInitiated) {
            let data = try JSONSerialization.data(withJSONObject: boxed.value)
            return try JSONDecoder().decode(OpenRouterAccountsResponse.self, from: data)
        }.value
    }

    public func fetchOpenRouterAccount(
        machineId: String,
        direct: Bool = false,
        refresh: Bool = false
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "list", "refresh": refresh]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func setOpenRouterKey(
        machineId: String,
        direct: Bool = false,
        apiKey: String
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "setKey", "apiKey": apiKey]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func removeOpenRouterKey(
        machineId: String,
        direct: Bool = false
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "removeKey"]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func beginOpenRouterOAuth(
        machineId: String,
        direct: Bool = false,
        callbackUrl: String
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "beginOAuth", "callbackUrl": callbackUrl]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func completeOpenRouterOAuth(
        machineId: String,
        direct: Bool = false,
        sessionId: String,
        code: String
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "completeOAuth", "sessionId": sessionId, "code": code]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func listOpenRouterCatalog(
        machineId: String,
        direct: Bool = false,
        refresh: Bool = false
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "listCatalog", "refresh": refresh]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }

    public func setOpenRouterPinnedModels(
        machineId: String,
        direct: Bool = false,
        models: [OpenRouterModelEntry]
    ) async -> OpenRouterAccountsResponse {
        do {
            return try await openRouterAccounts(
                machineId: machineId,
                direct: direct,
                params: ["action": "setPinnedModels", "models": models.map(\.toDictionary)]
            )
        } catch {
            return OpenRouterAccountsResponse(
                ok: false, configured: nil, source: nil, label: nil, claudeInstalled: nil,
                usage: nil, spend: nil, keyError: nil, pinnedModels: nil, models: nil,
                sessionId: nil, authUrl: nil, error: error.localizedDescription
            )
        }
    }
}

// MARK: - ASWebAuthenticationSession helper (OAuth PKCE)

@MainActor
private final class OpenRouterWebAuthRunner: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    static func appURLScheme() -> String {
        if let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] {
            for entry in types {
                if let schemes = entry["CFBundleURLSchemes"] as? [String],
                   let first = schemes.first(where: { $0.lowercased().hasPrefix("ripul") }) {
                    return first
                }
            }
        }
        return "ripul"
    }

    func authenticate(url: URL, callbackScheme: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { [weak self] callbackURL, error in
                self?.session = nil
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let callbackURL,
                      let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
                      let code = comps.queryItems?.first(where: { $0.name == "code" })?.value,
                      !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continuation.resume(throwing: NSError(
                        domain: "OpenRouterAccounts",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "OpenRouter did not return an authorization code."]
                    ))
                    return
                }
                continuation.resume(returning: code)
            }
            auth.presentationContextProvider = self
            auth.prefersEphemeralWebBrowserSession = false
            self.session = auth
            if !auth.start() {
                self.session = nil
                continuation.resume(throwing: NSError(
                    domain: "OpenRouterAccounts",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Could not open the OpenRouter sign-in sheet."]
                ))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let key = scenes.flatMap(\.windows).first(where: \.isKeyWindow) { return key }
        if let first = scenes.flatMap(\.windows).first { return first }
        if let scene = scenes.first { return UIWindow(windowScene: scene) }
        return UIWindow()
        #elseif canImport(AppKit)
        return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? NSWindow()
        #endif
    }
}

// MARK: - Settings Screen (Multi-Mac Coding Accounts > OpenRouter)

public struct OpenRouterAccountsSettingsScreen: View {
    let bridge: AgentBridge
    let suppliedMachines: [RemoteMachine]?

    @Environment(\.openURL) private var openURL
    @State private var machines: [RemoteMachine] = []
    @State private var statuses: [String: OpenRouterAccountsResponse] = [:]
    @State private var loading = true
    @State private var busyMachineIds: Set<String> = []
    @State private var oauthBusy = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var showingKeySheet = false
    @State private var keySheetPreselectedIds: Set<String> = []
    @State private var showingCatalogSheet = false
    @State private var machineIcons: [String: String] = [:]
    @State private var webAuth = OpenRouterWebAuthRunner()

    public init(bridge: AgentBridge, machines: [RemoteMachine]? = nil) {
        self.bridge = bridge
        self.suppliedMachines = machines
    }

    private var onlineMachines: [RemoteMachine] {
        machines.filter(\.isOnline)
    }

    private var connectedMachines: [RemoteMachine] {
        machines.filter { statuses[$0.id]?.configured == true }
    }

    private var unconnectedOnlineMachines: [RemoteMachine] {
        onlineMachines.filter { statuses[$0.id]?.configured != true }
    }

    private var primaryStatus: OpenRouterAccountsResponse? {
        connectedMachines.compactMap { statuses[$0.id] }.first { $0.usage?.error == nil }
            ?? connectedMachines.compactMap { statuses[$0.id] }.first
    }

    private var pinnedModels: [OpenRouterModelEntry] {
        if let first = connectedMachines.compactMap({ statuses[$0.id]?.pinnedModels }).first, !first.isEmpty {
            return first
        }
        return statuses.values.compactMap(\.pinnedModels).first ?? []
    }

    private var catalogMachine: RemoteMachine? {
        connectedMachines.first(where: \.isOnline) ?? onlineMachines.first
    }

    public var body: some View {
        List {
            if loading && machines.isEmpty {
                ProgressView("Loading OpenRouter…")
            } else if machines.isEmpty {
                NoPairedMacView("Connect OpenRouter to run open-weight and third-party coding models through Claude Code on your Mac.")
            } else {
                accountOverviewSection
                connectActionsSection
                pinnedModelsSection
                machinesSection
                billingSection
            }
        }
        .ripulThemedList()
        #if os(iOS)
        .listSectionSpacing(16)
        #endif
        .ripulBottomBarScrollClearance(gap: 16)
        .modifier(CodingAccountsListWidth())
        .navigationTitle("OpenRouter")
        .toolbar { ScreenHelpToolbar(key: "openRouter") }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            updateIcons()
            await refreshAll(forceRefresh: false)
        }
        .refreshable {
            await refreshAll(forceRefresh: true)
        }
        .ripulSheet(isPresented: $showingKeySheet, size: .form) {
            OpenRouterKeyEntrySheet(
                machines: onlineMachines,
                preselectedIds: keySheetPreselectedIds,
                bridge: bridge,
                onSaved: { message in
                    statusBanner = message
                    Task { await refreshAll(forceRefresh: true) }
                }
            )
        }
        .ripulSheet(isPresented: $showingCatalogSheet, size: .page) {
            if let machine = catalogMachine {
                OpenRouterCatalogPickerSheet(
                    primaryMachine: machine,
                    targetMachines: connectedMachines.filter(\.isOnline).isEmpty ? [machine] : connectedMachines.filter(\.isOnline),
                    initialPinned: pinnedModels,
                    bridge: bridge,
                    onSaved: {
                        statusBanner = "Updated pinned OpenRouter models."
                        Task { await refreshAll(forceRefresh: false) }
                    }
                )
            }
        }
        .ripulAlert("OpenRouter", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Sections

    @ViewBuilder private var accountOverviewSection: some View {
        if let status = primaryStatus, !connectedMachines.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(status.label ?? "OpenRouter")
                            .font(.ripul(.body, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        CodingAccountPlanBadge(usage: status.usage, plan: status.usage?.plan)
                        Spacer()
                        Button {
                            Task { await refreshAll(forceRefresh: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Refresh OpenRouter spend")
                    }

                    if let keyErr = status.keyError, !keyErr.isEmpty {
                        Text(keyErr)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.warning))
                    } else {
                        CodingAccountUsageView(usage: status.usage, plan: status.usage?.plan, showsPlan: false)
                    }

                    if let spend = status.spend {
                        spendBreakdownRow(spend)
                    }

                    if connectedMachines.contains(where: { statuses[$0.id]?.claudeInstalled == false }) {
                        Label("Install Claude Code CLI on your Mac to run OpenRouter coding agents.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.warning))
                    }
                }
                .padding(.vertical, 6)
            } header: {
                RipulSectionHeader { Text("Connected account") }
            } footer: {
                RipulSectionFooter {
                    Text(statusBanner ?? "Runs via Claude Code CLI using OpenRouter's Anthropic-compatible API. Keys stay in each Mac's Keychain.")
                }
            }
            .ripulThemedListRows()
        } else {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Not connected")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Sign in with OpenRouter or paste an API key to run Amazon Ergo, DeepSeek, Qwen, and other coding models through Claude Code on your Mac.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                .padding(.vertical, 4)
            }
            .ripulThemedListRows()
        }
    }

    @ViewBuilder private func spendBreakdownRow(_ spend: OpenRouterSpend) -> some View {
        let items: [(String, Double)] = [
            ("Today", spend.daily),
            ("Week", spend.weekly),
            ("Month", spend.monthly),
        ].compactMap { label, value in value.map { (label, $0) } }
        if !items.isEmpty {
            HStack(spacing: 16) {
                ForEach(items, id: \.0) { label, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(Self.formatUSD(value))
                            .font(.ripul(.caption, weight: .medium))
                            .foregroundStyle(.ripul(.text))
                            .monospacedDigit()
                    }
                }
                if let rem = spend.limitRemaining {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remaining")
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(Self.formatUSD(rem))
                            .font(.ripul(.caption, weight: .medium))
                            .foregroundStyle(rem <= 0 ? .ripul(.danger) : .ripul(.text))
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder private var connectActionsSection: some View {
        Section {
            if onlineMachines.count == 1, let machine = onlineMachines.first {
                Button {
                    Task { await signInWithOAuth(on: machine) }
                } label: {
                    HStack {
                        Label("Sign in with OpenRouter", systemImage: "safari")
                        Spacer()
                        if oauthBusy { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(oauthBusy)
                .uiKitIdentifier("OpenRouterAccounts.oauthSignIn")
            } else if onlineMachines.count > 1 {
                RipulMenu {
                    ForEach(onlineMachines) { machine in
                        Button {
                            Task { await signInWithOAuth(on: machine) }
                        } label: {
                            Label(machine.displayName, systemImage: icon(machine))
                        }
                    }
                } label: {
                    HStack {
                        Label("Sign in with OpenRouter…", systemImage: "safari")
                        Spacer()
                        if oauthBusy { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(oauthBusy)
                .uiKitIdentifier("OpenRouterAccounts.oauthSignIn")
            }

            Button {
                keySheetPreselectedIds = Set((unconnectedOnlineMachines.isEmpty ? onlineMachines : unconnectedOnlineMachines).map(\.id))
                showingKeySheet = true
            } label: {
                Label(connectedMachines.isEmpty ? "Paste API key…" : "Set or sync API key across Macs…", systemImage: "key")
            }
            .disabled(onlineMachines.isEmpty)
            .uiKitIdentifier("OpenRouterAccounts.pasteKey")
        } footer: {
            RipulSectionFooter {
                Text("Sign in creates a user-owned OpenRouter key directly on your Mac via OAuth PKCE. Paste an API key to share one budgeted key across several Macs.")
            }
        }
        .ripulThemedListRows()
    }

    @ViewBuilder private var pinnedModelsSection: some View {
        Section {
            if pinnedModels.isEmpty {
                Text("No models pinned yet.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                ForEach(pinnedModels) { model in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.title)
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                            Text(modelSubtitle(model))
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(1)
                        }
                        Spacer()
                        if !connectedMachines.filter(\.isOnline).isEmpty {
                            Button(role: .destructive) {
                                Task { await unpin(model) }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Unpin \(model.title)")
                        }
                    }
                }
            }
            Button {
                showingCatalogSheet = true
            } label: {
                Label("Choose OpenRouter models…", systemImage: "plus.circle")
            }
            .disabled(catalogMachine == nil)
            .uiKitIdentifier("OpenRouterAccounts.chooseModels")
        } header: {
            RipulSectionHeader { Text("Pinned coding models") }
        } footer: {
            RipulSectionFooter {
                Text("Only models that support OpenRouter's Anthropic Messages API and tool use are listed. Pinned models appear in your Claude Code model picker once connected.")
            }
        }
        .ripulThemedListRows()
    }

    @ViewBuilder private var machinesSection: some View {
        Section {
            ForEach(machines) { machine in
                let st = statuses[machine.id]
                let configured = st?.configured == true
                let busy = busyMachineIds.contains(machine.id)
                HStack(spacing: 12) {
                    Image(systemName: icon(machine))
                        .foregroundStyle(configured && machine.isOnline ? Color.accentColor : Color.ripul(.textSecondary))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(machine.displayName)
                            .font(.ripul(.body))
                            .foregroundStyle(.ripul(.text))
                        Text(machineDetail(machine: machine, status: st))
                            .font(.ripul(.caption))
                            .foregroundStyle(st?.error != nil ? .ripul(.warning) : .ripul(.textSecondary))
                            .lineLimit(2)
                    }
                    Spacer()
                    if busy {
                        ProgressView().controlSize(.small)
                    } else if machine.isOnline && configured {
                        RipulMenu {
                            Button("Replace API key…", systemImage: "key") {
                                keySheetPreselectedIds = [machine.id]
                                showingKeySheet = true
                            }
                            Button("Sign in with OpenRouter…", systemImage: "safari") {
                                Task { await signInWithOAuth(on: machine) }
                            }
                            Button("Remove key", systemImage: "trash", role: .destructive) {
                                Task { await removeKey(on: machine) }
                            }
                        } label: {
                            Text("Connected")
                                .font(.ripul(.caption, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .menuStyle(.borderlessButton)
                        .buttonStyle(.borderless)
                    } else if machine.isOnline {
                        Button("Connect") {
                            keySheetPreselectedIds = [machine.id]
                            showingKeySheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            RipulSectionHeader { Text("Computers") }
        }
        .ripulThemedListRows()
    }

    private var billingSection: some View {
        Section {
            Button {
                openURL(CodingAccountProvider.openrouter.billingAndAccountURL())
            } label: {
                HStack {
                    Label(CodingAccountProvider.openrouter.billingAndAccountTitle, systemImage: "creditcard")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            .buttonStyle(.borderless)
            .uiKitIdentifier("OpenRouterAccounts.billing")
        }
        .ripulThemedListRows()
    }

    // MARK: - Actions

    private func isDirect(_ machine: RemoteMachine) -> Bool {
        machine.meta?["connection"] == "direct"
    }

    private func refreshAll(forceRefresh: Bool) async {
        loading = true
        defer { loading = false }
        let discovered: [RemoteMachine]
        if let suppliedMachines { discovered = suppliedMachines }
        else { discovered = await bridge.listMachines() }
        machines = discovered.filter { $0.can("cli") }.sorted {
            let order = $0.displayName.localizedStandardCompare($1.displayName)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        await withTaskGroup(of: (String, OpenRouterAccountsResponse).self) { group in
            for machine in machines where machine.isOnline {
                let direct = isDirect(machine)
                group.addTask {
                    let res = await bridge.fetchOpenRouterAccount(machineId: machine.id, direct: direct, refresh: forceRefresh)
                    return (machine.id, res)
                }
            }
            for await (id, res) in group {
                statuses[id] = res
            }
        }
    }

    private func signInWithOAuth(on machine: RemoteMachine) async {
        guard !oauthBusy else { return }
        oauthBusy = true
        busyMachineIds.insert(machine.id)
        defer {
            oauthBusy = false
            busyMachineIds.remove(machine.id)
        }
        let scheme = OpenRouterWebAuthRunner.appURLScheme()
        let callbackUrl = "\(RipulDomain.demoURL)/openrouter-callback?scheme=\(scheme)"
        let begin = await bridge.beginOpenRouterOAuth(machineId: machine.id, direct: isDirect(machine), callbackUrl: callbackUrl)
        guard begin.ok, let sessionId = begin.sessionId, let authStr = begin.authUrl, let authURL = URL(string: authStr) else {
            errorMessage = begin.error ?? "Could not start OpenRouter sign-in on \(machine.displayName)."
            return
        }
        do {
            let code = try await webAuth.authenticate(url: authURL, callbackScheme: scheme)
            let done = await bridge.completeOpenRouterOAuth(machineId: machine.id, direct: isDirect(machine), sessionId: sessionId, code: code)
            if done.ok {
                statuses[machine.id] = done
                statusBanner = "Connected OpenRouter on \(machine.displayName)."
            } else {
                errorMessage = done.error ?? "Could not finish OpenRouter sign-in."
            }
        } catch let err as ASWebAuthenticationSessionError where err.code == .canceledLogin {
            _ = try? await bridge.openRouterAccounts(machineId: machine.id, direct: isDirect(machine), params: ["action": "cancelOAuth"])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeKey(on machine: RemoteMachine) async {
        busyMachineIds.insert(machine.id)
        defer { busyMachineIds.remove(machine.id) }
        let res = await bridge.removeOpenRouterKey(machineId: machine.id, direct: isDirect(machine))
        if res.ok {
            statuses[machine.id] = res
            statusBanner = "Removed OpenRouter key from \(machine.displayName)."
        } else {
            errorMessage = res.error ?? "Could not remove OpenRouter key."
        }
    }

    private func unpin(_ model: OpenRouterModelEntry) async {
        let next = pinnedModels.filter { $0.slug.lowercased() != model.slug.lowercased() }
        let targets = connectedMachines.filter(\.isOnline)
        guard !targets.isEmpty else { return }
        for machine in targets {
            busyMachineIds.insert(machine.id)
            let res = await bridge.setOpenRouterPinnedModels(machineId: machine.id, direct: isDirect(machine), models: next)
            if res.ok { statuses[machine.id] = res }
            busyMachineIds.remove(machine.id)
        }
    }

    private func modelSubtitle(_ model: OpenRouterModelEntry) -> String {
        let parts = [model.slug, model.formattedContext, model.formattedPrice, model.modalityBadge].compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    private func machineDetail(machine: RemoteMachine, status: OpenRouterAccountsResponse?) -> String {
        if !machine.isOnline {
            return machine.isTailscaleOffOnClient ? "Tailscale off on this iPhone" : "Offline"
        }
        guard let status else { return "Checking…" }
        if let err = status.error, !err.isEmpty { return err }
        if status.configured == true {
            let source = status.source == "keychain" ? "Keychain" : (status.source == "env" ? "Environment" : "Settings")
            if let label = status.label, !label.isEmpty { return "\(label) · \(source)" }
            return "Stored in \(source)"
        }
        return "Not connected"
    }

    private func icon(_ machine: RemoteMachine) -> String {
        machineIcons[machine.id] ?? machine.defaultIconName
    }

    private func updateIcons() {
        machineIcons = bridge.sessionCache.map { RemoteMachine.machineIconMap(cache: $0) } ?? [:]
    }

    private static func formatUSD(_ value: Double) -> String {
        if value == 0 { return "$0" }
        if value < 0.01 { return String(format: "$%.4f", value) }
        if value < 10 { return String(format: "$%.2f", value) }
        if value.truncatingRemainder(dividingBy: 1) == 0 { return String(format: "$%.0f", value) }
        return String(format: "$%.2f", value)
    }
}

// MARK: - Connect Sheet (from Home "Add an Account" or single-Mac entry)

public struct OpenRouterConnectSheet: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    @Environment(\.dismiss) private var dismiss

    public init(machine: RemoteMachine, bridge: AgentBridge) {
        self.machine = machine
        self.bridge = bridge
    }

    public var body: some View {
        OpenRouterKeyEntrySheet(
            machines: [machine],
            preselectedIds: [machine.id],
            bridge: bridge,
            onSaved: { _ in dismiss() }
        )
    }
}

// MARK: - Paste API Key Sheet (supports applying to multiple Macs at once)

private struct OpenRouterKeyEntrySheet: View {
    let machines: [RemoteMachine]
    let preselectedIds: Set<String>
    let bridge: AgentBridge
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var selectedIds: Set<String> = []
    @State private var saving = false
    @State private var errorMessage: String?

    private var canSave: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selectedIds.isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("sk-or-v1-…", text: $apiKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .uiKitIdentifier("OpenRouterKeyEntry.apiKey")
                } header: {
                    RipulSectionHeader { Text("OpenRouter API Key") }
                } footer: {
                    RipulSectionFooter {
                        Text("Validated against OpenRouter and stored directly in each selected Mac's login Keychain.")
                    }
                }
                .ripulThemedListRows()

                if machines.count > 1 {
                    Section {
                        ForEach(machines) { machine in
                            Button {
                                if selectedIds.contains(machine.id) { selectedIds.remove(machine.id) }
                                else { selectedIds.insert(machine.id) }
                            } label: {
                                HStack {
                                    Text(machine.displayName).foregroundStyle(.ripul(.text))
                                    Spacer()
                                    if selectedIds.contains(machine.id) {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    } header: {
                        RipulSectionHeader { Text("Save to computers") }
                    }
                    .ripulThemedListRows()
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.danger))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .dismissesKeyboardOnTapAway()
            .navigationTitle("OpenRouter API Key")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ScreenHelpToolbar(key: "openRouter")
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!canSave)
                            .uiKitIdentifier("OpenRouterKeyEntry.save")
                    }
                }
            }
            .onAppear {
                selectedIds = preselectedIds.isEmpty ? Set(machines.map(\.id)) : preselectedIds
            }
        }
    }

    private func save() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        saving = true
        errorMessage = nil
        defer { saving = false }

        let targets = machines.filter { selectedIds.contains($0.id) }
        var succeeded: [String] = []
        var failures: [String] = []
        for machine in targets {
            let direct = machine.meta?["connection"] == "direct"
            let res = await bridge.setOpenRouterKey(machineId: machine.id, direct: direct, apiKey: key)
            if res.ok {
                succeeded.append(machine.displayName)
            } else {
                failures.append("\(machine.displayName): \(res.error ?? "failed")")
            }
        }
        if failures.isEmpty {
            onSaved("Saved OpenRouter key on \(ListFormatter.localizedString(byJoining: succeeded)).")
            dismiss()
        } else if succeeded.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        } else {
            onSaved("Saved on \(ListFormatter.localizedString(byJoining: succeeded)).")
            errorMessage = "Could not save on: \(failures.joined(separator: "; "))"
        }
    }
}

// MARK: - Searchable OpenRouter Model Catalog Picker

private struct OpenRouterCatalogPickerSheet: View {
    let primaryMachine: RemoteMachine
    let targetMachines: [RemoteMachine]
    let initialPinned: [OpenRouterModelEntry]
    let bridge: AgentBridge
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var catalog: [OpenRouterModelEntry] = []
    @State private var pinnedSlugs: Set<String> = []
    @State private var displayedModels: [OpenRouterModelEntry] = []
    @State private var query = ""
    @State private var loading = true
    @State private var saving = false
    @State private var errorMessage: String?

    private func recomputeDisplayedModels() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = catalog.sorted { a, b in
            let aPinned = pinnedSlugs.contains(a.slug.lowercased())
            let bPinned = pinnedSlugs.contains(b.slug.lowercased())
            if aPinned != bPinned { return aPinned }
            return false
        }
        if q.isEmpty {
            displayedModels = base
        } else {
            displayedModels = base.filter {
                $0.title.lowercased().contains(q) || $0.slug.lowercased().contains(q)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if loading && catalog.isEmpty {
                    Section {
                        ProgressView("Loading OpenRouter models…")
                    }.ripulThemedListRows()
                } else if let errorMessage, catalog.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errorMessage).font(.ripul(.subheadline)).foregroundStyle(.ripul(.warning))
                            Button("Retry") { Task { await load(refresh: true) } }
                        }
                    }.ripulThemedListRows()
                } else {
                    Section {
                        ForEach(displayedModels) { model in
                            let isPinned = pinnedSlugs.contains(model.slug.lowercased())
                            Button {
                                let key = model.slug.lowercased()
                                if pinnedSlugs.contains(key) { pinnedSlugs.remove(key) }
                                else { pinnedSlugs.insert(key) }
                                recomputeDisplayedModels()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.title)
                                            .font(.ripul(.body, weight: isPinned ? .semibold : .regular))
                                            .foregroundStyle(.ripul(.text))
                                        Text([model.slug, model.formattedContext, model.formattedPrice, model.modalityBadge].compactMap { $0 }.joined(separator: " · "))
                                            .font(.ripul(.caption))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: isPinned ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isPinned ? Color.accentColor : Color.ripul(.textTertiary))
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }.ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .searchable(text: $query, prompt: "Search Anthropic-compatible models")
            .onChange(of: query) { _, _ in recomputeDisplayedModels() }
            .dismissesKeyboardOnTapAway()
            .navigationTitle("OpenRouter Models")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ScreenHelpToolbar(key: "openRouter")
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(loading)
                    }
                }
            }
            .task {
                pinnedSlugs = Set(initialPinned.map { $0.slug.lowercased() })
                await load(refresh: false)
            }
        }
    }

    private func load(refresh: Bool) async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        let direct = primaryMachine.meta?["connection"] == "direct"
        let res = await bridge.listOpenRouterCatalog(machineId: primaryMachine.id, direct: direct, refresh: refresh)
        if res.ok, let models = res.models {
            catalog = models
            if let serverPinned = res.pinnedModels, pinnedSlugs.isEmpty {
                pinnedSlugs = Set(serverPinned.map { $0.slug.lowercased() })
            }
            recomputeDisplayedModels()
        } else {
            errorMessage = res.error ?? "Could not load OpenRouter models."
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var bySlug: [String: OpenRouterModelEntry] = [:]
        for m in initialPinned { bySlug[m.slug.lowercased()] = m }
        for m in catalog { bySlug[m.slug.lowercased()] = m }
        let selected = pinnedSlugs.compactMap { bySlug[$0] }.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        for machine in targetMachines {
            let direct = machine.meta?["connection"] == "direct"
            _ = await bridge.setOpenRouterPinnedModels(machineId: machine.id, direct: direct, models: selected)
        }
        onSaved()
        dismiss()
    }
}
