import SwiftUI

/// Personal Ripul settings shared by the app and signed-in SDK consoles.
/// Identity and service keys use the account; speech choices remain app-local.
@available(iOS 26.0, macOS 26.0, *)
public struct RipulProfileScreen<PlanContent: View>: View {
    var bridge: AgentBridge
    let userName: String?
    let userEmail: String?
    let tokenProvider: () -> String?
    let baseURL: URL
    let onSignOut: () async -> Void
    let planContent: PlanContent
    /// Optional app-specific preference sections, without exposing controls in
    /// other SDK hosts that have not installed the corresponding behavior.
    let additionalPreferences: (() -> AnyView)?
    /// Called after the signed-in user uploads or removes their profile photo.
    let onAvatarChanged: (() -> Void)?

    public init(
        bridge: AgentBridge,
        userName: String?,
        userEmail: String?,
        baseURL: URL = AgentConfiguration.defaultBaseURL,
        tokenProvider: @escaping () -> String?,
        onSignOut: @escaping () async -> Void,
        onAvatarChanged: (() -> Void)? = nil,
        additionalPreferences: (() -> AnyView)? = nil,
        @ViewBuilder planContent: () -> PlanContent
    ) {
        self.bridge = bridge
        self.userName = userName
        self.userEmail = userEmail
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.onSignOut = onSignOut
        self.onAvatarChanged = onAvatarChanged
        self.planContent = planContent()
        self.additionalPreferences = additionalPreferences
    }

    @State private var secrets: UserSecretsSnapshot = .empty
    @State private var loadingSecrets = true
    @State private var secretsError: String?

    public var body: some View {
        Form {
            identitySection
            planContent
            serviceKeysSection
            preferencesSection
            additionalPreferences?()
            signOutSection
        }.ripulThemedList()
        .navigationTitle("Profile")
        .toolbar { ScreenHelpToolbar(key: "profile") }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .task { await loadSecrets() }
    }

    // MARK: Identity

    private var identitySection: some View {
        Section {
            RipulProfilePhotoEditor(name: userName, email: userEmail, baseURL: baseURL, tokenProvider: tokenProvider) {
                RipulAvatarImageCache.shared.clear()
                Task {
                    _ = try? await bridge.callAsyncJavaScript("""
                        if (window.__ripulAuth?.reloadUser) { try { await window.__ripulAuth.reloadUser(); } catch {} }
                        else { try { await window.Clerk?.user?.reload?.(); } catch {} }
                        window.dispatchEvent(new Event('ripul:membership-changed'));
                        return true;
                        """)
                    onAvatarChanged?()
                }
            }
        }.ripulThemedListRows()
    }

    // MARK: Service keys

    private var serviceKeysSection: some View {
        Section {
            if loadingSecrets {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking…")
                        .foregroundStyle(.ripul(.textSecondary))
                }
            } else {
                ProviderKeyRow(
                    provider: ProviderKeyRow.elevenLabs,
                    status: secrets.status(for: ProviderKeyRow.elevenLabs.id),
                    storageEnabled: secrets.storageEnabled,
                    baseURL: baseURL,
                    tokenProvider: tokenProvider,
                    onChange: { updated in
                        secrets = UserSecretsSnapshot(
                            secrets: secrets.secrets.map {
                                $0.provider == updated.provider ? updated : $0
                            },
                            storageEnabled: secrets.storageEnabled
                        )
                    }
                )
                if secrets.status(for: ProviderKeyRow.elevenLabs.id)?.configured == true {
                    NavigationLink {
                        ElevenLabsUsageScreen { [baseURL, tokenProvider] in
                            try await UserSecretsClient(baseURL: baseURL, tokenProvider: tokenProvider).elevenLabsUsage()
                        }
                    } label: {
                        Label("ElevenLabs usage & billing", systemImage: "chart.bar")
                    }
                    .uiKitIdentifier("RipulProfileScreen.elevenLabsUsage")
                }
                if secrets.status(for: ProviderKeyRow.elevenLabs.id)?.platformUsageAvailable == true {
                    NavigationLink {
                        ElevenLabsUsageScreen(title: "Ripul ElevenLabs Account") { [baseURL, tokenProvider] in
                            try await UserSecretsClient(baseURL: baseURL, tokenProvider: tokenProvider).platformElevenLabsUsage()
                        }
                    } label: {
                        Label("Ripul ElevenLabs account", systemImage: "building.2")
                    }
                    .uiKitIdentifier("RipulProfileScreen.platformElevenLabsUsage")
                }
            }

            if let secretsError {
                Text(secretsError)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.danger))
            }
        } header: { RipulSectionHeader {
            Text("Service Keys")
        } } footer: { RipulSectionFooter {
            Text(serviceKeysFooter)
        } }.ripulThemedListRows()
    }

    /// The footer answers the only question this section really raises: what
    /// happens if I leave it empty. Three different answers, and guessing
    /// wrong is the difference between "my mic is broken" and "it's fine".
    private var serviceKeysFooter: String {
        if !secrets.storageEnabled {
            return "This deployment can't store personal keys yet, so speech runs on Ripul's shared key."
        }
        let elevenLabs = secrets.status(for: ProviderKeyRow.elevenLabs.id)
        if elevenLabs?.configured == true {
            return "Speech runs on your own ElevenLabs account — your voices, your quota, billed to you."
        }
        if elevenLabs?.platformFallbackAvailable == true {
            return "Speech is running on Ripul's shared key. Add your own to use your own voices and quota instead."
        }
        return "Add an ElevenLabs key to turn on cloud speech. Without one, dictation and read-aloud fall back to the on-device Apple voice."
    }

    // MARK: Preferences

    private var preferencesSection: some View {
        RipulLocalPreferencesSection(bridge: bridge, tokenProvider: tokenProvider)
    }

    // MARK: Sign out

    private var signOutSection: some View {
        Section {
            Button(role: .destructive) {
                Task { await onSignOut() }
            } label: {
                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .uiKitIdentifier("ProfileScreen.account.signOutButton")
        }.ripulThemedListRows()
    }

    private func loadSecrets() async {
        loadingSecrets = true
        secretsError = nil
        do {
            secrets = try await UserSecretsClient(baseURL: baseURL, tokenProvider: tokenProvider).list()
        } catch {
            secretsError = error.localizedDescription
        }
        loadingSecrets = false
    }
}
