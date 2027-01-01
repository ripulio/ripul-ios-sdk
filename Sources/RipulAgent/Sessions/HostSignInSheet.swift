import SwiftUI
import AuthenticationServices
#if canImport(SafariServices) && os(iOS) && !targetEnvironment(macCatalyst)
import SafariServices
#endif

// MARK: - Host Claude Sign-In Sheet

/// Phone-driven Claude sign-in for a paired host machine.
///
/// Opens in real Safari by default so switching to an authenticator app,
/// email client, 1Password, or Passkeys for 2FA never dismisses the sign-in
/// flow or tears down a local listener. Optional `Quick In-App Sign-In` uses
/// `LoopbackSignInReturn` when the user wants single-tap return without 2FA.
public struct HostSignInSheet: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    let profile: String?
    let profileName: String?
    let startSignInImmediately: Bool
    let expectedEmail: String?

    @Environment(\.dismiss) private var dismiss
    @State private var isInFlight = false

    public init(
        machine: RemoteMachine,
        bridge: AgentBridge,
        profile: String? = nil,
        profileName: String? = nil,
        startSignInImmediately: Bool = false,
        expectedEmail: String? = nil
    ) {
        self.machine = machine
        self.bridge = bridge
        self.profile = profile
        self.profileName = profileName
        self.startSignInImmediately = startSignInImmediately
        self.expectedEmail = expectedEmail
    }

    private var title: String {
        profile.flatMap { $0 == CodingAccountDefaultFolder.slug ? nil : $0 }
            .map { "\(profileName ?? $0) on \(machine.displayName)" }
            ?? "Claude on \(machine.displayName)"
    }

    public var body: some View {
        NavigationStack {
            ClaudeSignInFlowView(
                machine: machine,
                bridge: bridge,
                profile: profile,
                profileName: profileName,
                startSignInImmediately: startSignInImmediately,
                expectedEmail: expectedEmail,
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
                        .uiKitIdentifier("HostSignInSheet.done")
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

// MARK: - Reusable Single-Sheet Sign-In Flow (Standalone + Embedded)

struct ClaudeSignInFlowView: View {
    let machine: RemoteMachine
    let bridge: AgentBridge
    let profile: String?
    let profileName: String?
    let startSignInImmediately: Bool
    let expectedEmail: String?
    var embedded: Bool = false
    var onBack: (() -> Void)? = nil
    var onCompleted: (() -> Void)? = nil
    var onDone: (() -> Void)? = nil
    var onInFlightChanged: ((Bool) -> Void)? = nil

    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.scenePhase) private var scenePhase

    private enum Phase {
        case loading
        case signedIn(HostAuthStatusInfo)
        case idle(error: String?)
        case pendingElsewhere(sessionId: String)
        case awaitingCode(sessionId: String, authUrl: String, returnUrl: String?)
        case submitting
        case success(HostAuthStatusInfo?)
        case wrongAccount(HostAuthStatusInfo)
        case failed(String)
    }

    private struct EmbeddedSafariSession: Identifiable {
        let id = UUID()
        let sessionId: String
        let url: URL
    }

    @State private var phase: Phase = .loading
    @State private var code: String = ""
    @State private var didCopyLink = false
    @State private var acceptsAnyAccount = false
    @State private var freshBrowser = false
    @State private var inAppClosedNotice = false
    @State private var inAppRunning = false
    @State private var embeddedSafari: EmbeddedSafariSession?
    @State private var activeCatcher: LoopbackSignInReturn?
    @State private var embeddedClosedNotice = false

    private var supportsEmbeddedSafari: Bool {
        #if canImport(SafariServices) && os(iOS) && !targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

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
        case .awaitingCode, .pendingElsewhere, .submitting, .wrongAccount, .failed:
            return 2
        case .loading, .idle:
            return 2
        }
    }

    private var accountLabel: String {
        profileName ?? profile ?? "Claude"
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
                    subtitle: "Claude · \(accountLabel)",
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
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, let catcher = activeCatcher {
                Task { _ = await catcher.ensureListening() }
            }
        }
        .onDisappear {
            activeCatcher?.stop()
            activeCatcher = nil
        }
        #if canImport(SafariServices) && os(iOS) && !targetEnvironment(macCatalyst)
        .fullScreenCover(item: $embeddedSafari, onDismiss: {
            handleEmbeddedSafariDismissed()
        }) { session in
            EmbeddedClaudeSafariView(url: session.url) {
                embeddedSafari = nil
            }
            .ignoresSafeArea()
        }
        #endif
        .task {
            if startSignInImmediately {
                let status = await bridge.fetchHostAuthStatus(machineId: machine.machineId, profile: profile, direct: isDirect)
                if !status.loggedIn,
                   let pending = status.pendingSessionId,
                   let authUrl = status.pendingAuthUrl, !authUrl.isEmpty {
                    phase = .awaitingCode(sessionId: pending, authUrl: authUrl, returnUrl: status.pendingReturnUrl)
                } else {
                    await begin()
                }
            } else {
                await refreshStatus()
            }
        }
    }

    // MARK: - Phases

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            CodingAccountCard {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Preparing Claude sign-in…")
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        Text("Checking \(machine.displayName) and generating a sign-in link.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .uiKitIdentifier("HostSignInSheet.loading")

        case .signedIn(let status):
            signedInView(status)

        case .idle(let error):
            idleView(error: error)

        case .pendingElsewhere(let sessionId):
            pendingElsewhereView(sessionId: sessionId)

        case .awaitingCode(let sessionId, let authUrl, let returnUrl):
            awaitingCodeView(sessionId: sessionId, authUrl: authUrl, returnUrl: returnUrl)

        case .submitting:
            CodingAccountCard {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connecting to \(machine.displayName)…")
                            .font(.ripul(.headline))
                            .foregroundStyle(.ripul(.text))
                        Text("The Mac is redeeming your authorization code. This can take up to 90 seconds.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .uiKitIdentifier("HostSignInSheet.submitting")

        case .success(let status):
            CodingAccountConnectedCard(
                title: "\(accountLabel) connected",
                email: status?.email,
                plan: status?.subscriptionType?.capitalized ?? status?.orgName,
                machineName: machine.displayName,
                summary: "Claude Code sessions on \(machine.displayName) can now use this account.",
                buttonTitle: "Done"
            ) {
                onCompleted?()
                onDone?()
            }
            .uiKitIdentifier("HostSignInSheet.success")

        case .wrongAccount(let status):
            wrongAccountView(status)

        case .failed(let message):
            CodingAccountCard {
                Label("Sign-in didn't finish", systemImage: "exclamationmark.triangle.fill")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.warning))
                Text(message)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                Text("Authorization codes are single-use — start over to get a fresh Safari link.")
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
                .uiKitIdentifier("HostSignInSheet.failed.startOver")
            }
            .uiKitIdentifier("HostSignInSheet.failed")
        }
    }

    // MARK: - Signed In

    @ViewBuilder
    private func signedInView(_ status: HostAuthStatusInfo) -> some View {
        CodingAccountCard {
            Label("Signed in", systemImage: "checkmark.circle.fill")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.success))
            accountDetails(status)
            Button {
                acceptsAnyAccount = true
                freshBrowser = true
                Task { await begin() }
            } label: {
                Text("Sign in with a Different Account")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .uiKitIdentifier("HostSignInSheet.signedIn.switchAccount")
        }
        .uiKitIdentifier("HostSignInSheet.signedIn")
    }

    // MARK: - Wrong Account

    @ViewBuilder
    private func wrongAccountView(_ status: HostAuthStatusInfo) -> some View {
        let expected = expectedEmail ?? ""
        let actual = status.email ?? "another account"
        CodingAccountCard {
            Label("Signed in to a different account", systemImage: "exclamationmark.triangle.fill")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.warning))
            Text("\(accountLabel) on \(machine.displayName) is now signed in as \(actual), not \(expected).")
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.text))
            Text("Sign in again in a fresh session if you meant to connect \(expected).")
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
            Button {
                Task {
                    freshBrowser = true
                    await ClaudeSignInBrowser.signOutOfClaude()
                    await begin()
                }
            } label: {
                Label("Sign In as \(expected)", systemImage: "person.badge.key")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
            .uiKitIdentifier("HostSignInSheet.wrongAccount.signInAgain")

            Button {
                onCompleted?()
                onDone?()
            } label: {
                Text("Keep \(actual)")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .uiKitIdentifier("HostSignInSheet.wrongAccount.keep")
        }
        .uiKitIdentifier("HostSignInSheet.wrongAccount")
    }

    @ViewBuilder
    private func accountDetails(_ status: HostAuthStatusInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let email = status.email {
                detailRow("envelope", email)
            }
            if let org = status.orgName {
                detailRow("building.2", org)
            }
            if let plan = status.subscriptionType {
                detailRow("creditcard", plan.capitalized)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.ripul(.surfaceSunken))
        )
    }

    private func detailRow(_ icon: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.ripulIcon(.caption))
                .foregroundStyle(.ripul(.textSecondary))
                .frame(width: 18)
            Text(value)
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.text))
        }
    }

    // MARK: - Idle

    @ViewBuilder
    private func idleView(error: String?) -> some View {
        CodingAccountCard {
            Label("Not signed in", systemImage: "person.crop.circle.badge.xmark")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.text))
            Text("Connect a Claude account on \(machine.displayName). Credentials stay on that Mac — nothing sensitive passes through Ripul.")
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))
            if let error, !error.isEmpty {
                CodingAccountBanner(kind: .warning, icon: "exclamationmark.triangle.fill", message: error)
            }
            Button {
                Task { await begin() }
            } label: {
                Label("Start Sign-In", systemImage: "safari")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
            .uiKitIdentifier("HostSignInSheet.idle.signIn")
        }
        .uiKitIdentifier("HostSignInSheet.idle")
    }

    // MARK: - Pending Elsewhere (fallback if older Mac didn't send pendingAuthUrl)

    @ViewBuilder
    private func pendingElsewhereView(sessionId: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CodingAccountBanner(
                kind: .info,
                icon: "hourglass",
                title: "Sign-in waiting on \(machine.displayName)",
                message: "If you already copied your code from Safari, paste it below. Otherwise start a fresh sign-in."
            )

            CodingAccountPasteCodeCard(
                providerName: "Claude",
                machineName: machine.displayName,
                code: $code,
                codeFieldId: "HostSignInSheet.codeField",
                submitButtonId: "HostSignInSheet.submitCode",
                onSubmit: { Task { await submit(sessionId: sessionId, code: code) } }
            )

            Button {
                Task { await startOver() }
            } label: {
                Text("Start Fresh Sign-In")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .uiKitIdentifier("HostSignInSheet.pending.startOver")
        }
        .uiKitIdentifier("HostSignInSheet.pending")
    }

    // MARK: - Awaiting Code (2FA-proof)

    @ViewBuilder
    private func awaitingCodeView(sessionId: String, authUrl: String, returnUrl: String?) -> some View {
        let canUseEmbedded = supportsEmbeddedSafari && returnUrl != nil && URL(string: returnUrl ?? "") != nil
        VStack(alignment: .leading, spacing: 16) {
            if canUseEmbedded, let returnUrl {
                CodingAccountCard {
                    Text("1. Sign in to Claude")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Opens right inside Ripul — stays open if you switch to an authenticator app or email for 2FA, and finishes automatically when you tap Authorize.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))

                    Button {
                        embeddedClosedNotice = false
                        inAppClosedNotice = false
                        openEmbeddedSafari(sessionId: sessionId, returnUrl: returnUrl)
                    } label: {
                        Label("Sign In with Claude", systemImage: "person.badge.key")
                            .frame(maxWidth: .infinity)
                    }
                    .ripulProminentButtonStyle()
                    .controlSize(.large)
                    .uiKitIdentifier("HostSignInSheet.awaiting.openUrl")

                    HStack(spacing: 10) {
                        Button {
                            embeddedClosedNotice = false
                            openInSystemBrowser(authUrl)
                        } label: {
                            Label("Open in Safari", systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .uiKitIdentifier("HostSignInSheet.awaiting.openElsewhere")

                        Button {
                            copyLink(authUrl)
                        } label: {
                            Label(didCopyLink ? "Copied" : "Copy Link", systemImage: didCopyLink ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .uiKitIdentifier("HostSignInSheet.awaiting.copyUrl")
                    }
                    .ripulEvenButtons()

                    if embeddedClosedNotice {
                        Text("Sign-in sheet closed before finishing. Tap Sign In with Claude to try again, or use Open in Safari.")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            } else {
                CodingAccountCard {
                    Text("1. Sign in with Safari")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Safari stays open if you need to switch to an authenticator app, email, or 1Password for 2FA. Approve access, copy the code shown, and come back here.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))

                    Button {
                        inAppClosedNotice = false
                        openInSystemBrowser(authUrl)
                    } label: {
                        Label("Open Sign-In in Safari", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .ripulProminentButtonStyle()
                    .controlSize(.large)
                    .uiKitIdentifier("HostSignInSheet.awaiting.openUrl")

                    HStack(spacing: 10) {
                        Button {
                            copyLink(authUrl)
                        } label: {
                            Label(didCopyLink ? "Copied" : "Copy Link", systemImage: didCopyLink ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .uiKitIdentifier("HostSignInSheet.awaiting.copyUrl")

                        if returnUrl != nil {
                            Button {
                                openInAppLoopback(sessionId: sessionId, returnUrl: returnUrl)
                            } label: {
                                Label(inAppRunning ? "Opening…" : "Quick In-App", systemImage: "person.badge.key")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .disabled(inAppRunning)
                            .uiKitIdentifier("HostSignInSheet.awaiting.openElsewhere")
                        }
                    }
                    .ripulEvenButtons()

                    if inAppClosedNotice {
                        Text("In-app sign-in was closed. If your account uses 2FA, tap Open Sign-In in Safari above instead.")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }

            CodingAccountPasteCodeCard(
                providerName: "Claude",
                machineName: machine.displayName,
                code: $code,
                codeFieldId: "HostSignInSheet.codeField",
                submitButtonId: "HostSignInSheet.submitCode",
                onSubmit: { Task { await submit(sessionId: sessionId, code: code) } }
            )

            Button(role: .destructive) {
                Task {
                    _ = await bridge.cancelHostAuth(machineId: machine.machineId, direct: isDirect)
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
            .uiKitIdentifier("HostSignInSheet.awaiting.cancel")
        }
        .uiKitIdentifier("HostSignInSheet.awaiting")
    }

    // MARK: - Actions

    private func refreshStatus() async {
        phase = .loading
        let status = await bridge.fetchHostAuthStatus(machineId: machine.machineId, profile: profile, direct: isDirect)
        if status.loggedIn {
            phase = .signedIn(status)
        } else if let pending = status.pendingSessionId {
            if let authUrl = status.pendingAuthUrl, !authUrl.isEmpty {
                phase = .awaitingCode(sessionId: pending, authUrl: authUrl, returnUrl: status.pendingReturnUrl)
            } else {
                phase = .pendingElsewhere(sessionId: pending)
            }
        } else {
            phase = .idle(error: status.error)
        }
    }

    private func begin() async {
        activeCatcher?.stop()
        activeCatcher = nil
        embeddedSafari = nil
        phase = .loading
        code = ""
        didCopyLink = false
        inAppClosedNotice = false
        embeddedClosedNotice = false
        let result = await bridge.beginHostAuth(machineId: machine.machineId, profile: profile, direct: isDirect)
        if let sessionId = result.sessionId, let authUrl = result.authUrl {
            phase = .awaitingCode(sessionId: sessionId, authUrl: authUrl, returnUrl: result.returnUrl)
        } else {
            phase = .idle(error: result.error ?? "Could not start the sign-in")
        }
    }

    private func startOver() async {
        phase = .loading
        _ = await bridge.cancelHostAuth(machineId: machine.machineId, direct: isDirect)
        await begin()
    }

    private func submit(sessionId: String, code: String) async {
        phase = .submitting
        let (ok, error) = await bridge.submitHostAuthCode(
            machineId: machine.machineId,
            sessionId: sessionId,
            code: code,
            profile: profile,
            direct: isDirect
        )
        if ok {
            let status = await bridge.fetchHostAuthStatus(machineId: machine.machineId, profile: profile, direct: isDirect)
            if status.loggedIn, !acceptsAnyAccount,
               CodingAccountEmail.isDifferentAccount(expected: expectedEmail, signedIn: status.email) {
                phase = .wrongAccount(status)
            } else {
                phase = .success(status.loggedIn ? status : nil)
            }
        } else {
            phase = .failed(error ?? "The host could not verify the code.")
        }
    }

    private func openInAppLoopback(sessionId: String, returnUrl: String?) {
        guard let returnUrl, let address = URL(string: returnUrl),
              let catcher = LoopbackSignInReturn(authorizeURL: address) else { return }
        inAppClosedNotice = false
        inAppRunning = true
        Task {
            defer { inAppRunning = false }
            _ = await catcher.start()
            defer { catcher.stop() }
            _ = try? await webAuthenticationSession.authenticate(
                using: address,
                callbackURLScheme: LoopbackSignInReturn.scheme,
                preferredBrowserSession: freshBrowser ? .ephemeral : .shared
            )
            guard case .awaitingCode(let waiting, _, _) = phase, waiting == sessionId else { return }
            switch catcher.outcome {
            case .returned(let returned):
                await submit(sessionId: sessionId, code: returned)
            case .denied(let message):
                phase = .failed(message)
            case nil:
                let status = await bridge.fetchHostAuthStatus(machineId: machine.machineId, profile: profile, direct: isDirect)
                guard case .awaitingCode(let still, _, _) = phase, still == sessionId else { return }
                if status.loggedIn && status.pendingSessionId == nil {
                    phase = .success(status)
                } else {
                    inAppClosedNotice = true
                }
            }
        }
    }

    private func openInSystemBrowser(_ authUrl: String) {
        guard let url = URL(string: authUrl) else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #elseif os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }

    private func openEmbeddedSafari(sessionId: String, returnUrl: String) {
        guard let address = URL(string: returnUrl),
              let catcher = LoopbackSignInReturn(authorizeURL: address, responseMode: .htmlDone) else {
            openInSystemBrowser(returnUrl)
            return
        }
        activeCatcher?.stop()
        catcher.onOutcome = { outcome in
            activeCatcher?.stop()
            activeCatcher = nil
            embeddedSafari = nil
            guard case .awaitingCode(let currentId, _, _) = phase, currentId == sessionId else { return }
            switch outcome {
            case .returned(let returned):
                Task { await submit(sessionId: sessionId, code: returned) }
            case .denied(let message):
                phase = .failed(message)
            }
        }
        activeCatcher = catcher
        Task {
            _ = await catcher.start()
            embeddedSafari = EmbeddedSafariSession(sessionId: sessionId, url: address)
        }
    }

    private func handleEmbeddedSafariDismissed() {
        guard let catcher = activeCatcher else { return }
        catcher.stop()
        activeCatcher = nil
        guard case .awaitingCode(let waiting, _, _) = phase else { return }
        Task {
            let status = await bridge.fetchHostAuthStatus(machineId: machine.machineId, profile: profile, direct: isDirect)
            guard case .awaitingCode(let still, _, _) = phase, still == waiting else { return }
            if status.loggedIn && status.pendingSessionId == nil {
                phase = .success(status)
            } else {
                embeddedClosedNotice = true
            }
        }
    }

    private func copyLink(_ authUrl: String) {
        CodingAccountClipboard.copy(authUrl)
        didCopyLink = true
    }
}

#if canImport(SafariServices) && os(iOS) && !targetEnvironment(macCatalyst)
private struct EmbeddedClaudeSafariView: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .cancel
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onFinish()
        }
    }
}
#endif
