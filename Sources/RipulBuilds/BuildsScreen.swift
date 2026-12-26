import SwiftUI
import RipulAgentCore

// ---------------------------------------------------------------------------
// RipulBuildsScreen — the build feed, rendered
// ---------------------------------------------------------------------------
// Replaces the per-app OTA install page. Any host that publishes to
// POST /v1/builds gets this screen by pointing it at its app slug:
//
//     RipulBuildsScreen(source: .ripulHosted(app: "ripul"))
//
// A host with other things to keep up to date (Ripul's Mac hosts) adds its
// own sections under "This app" with `extraSections`, and joins pull-to-refresh
// with `onRefresh`.
// ---------------------------------------------------------------------------

@available(iOS 17.0, macOS 14.0, *)
public struct RipulBuildsScreen<ExtraSections: View>: View {

    @StateObject private var store: RipulBuildFeedStore
    @State private var pendingInstall: RipulBuild?
    private let extraSections: ExtraSections
    private let onRefresh: () async -> Void

    public init(
        source: RipulBuildFeedSource,
        baseURL: URL = AgentConfiguration.defaultBaseURL,
        tokenProvider: @escaping () -> String? = { MachineTokenStore.token },
        onRefresh: @escaping () async -> Void = {},
        @ViewBuilder extraSections: () -> ExtraSections
    ) {
        _store = StateObject(wrappedValue: RipulBuildFeedStore(
            source: source,
            baseURL: baseURL,
            tokenProvider: tokenProvider
        ))
        self.extraSections = extraSections()
        self.onRefresh = onRefresh
    }

    public var body: some View {
        List {
            runningBuildSection

            extraSections

            if let error = store.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.ripul(.textSecondary))
                } footer: { RipulSectionFooter {
                    // Saying "no builds" when the fetch failed would be a lie,
                    // and the kind that reads as "nothing was ever published".
                    Text("Showing the last build list that loaded, which may be out of date.")
                } }.ripulThemedListRows()
            }

            ForEach(store.feed?.channels ?? []) { channel in
                channelSection(channel)
            }

            if store.feed?.channels.isEmpty == true {
                Section {
                    Text("No builds have been published yet.")
                        .foregroundStyle(.ripul(.textSecondary))
                }.ripulThemedListRows()
            }
        }.ripulThemedList()
        .navigationTitle("Builds")
        .toolbar { ScreenHelpToolbar(key: "builds") }
        .refreshable {
            async let feed: Void = store.refresh()
            async let extra: Void = onRefresh()
            _ = await (feed, extra)
        }
        .task { await store.refresh() }
        .ripulAlert(
            "Install the build from \(RipulBuildNumber.display(pendingInstall?.build ?? "", relative: false))?",
            isPresented: Binding(
                get: { pendingInstall != nil },
                set: { if !$0 { pendingInstall = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { pendingInstall = nil }
            Button("Install") {
                if let build = pendingInstall { RipulBuildInstaller.install(build) }
                pendingInstall = nil
            }
        } message: {
            Text(pendingInstall.map { store.installWarning(for: $0) } ?? "")
        }
    }

    // MARK: - Running build

    @ViewBuilder
    private var runningBuildSection: some View {
        Section {
            LabeledContent("Version", value: RipulBuildFeedStore.runningVersion)
            runningBuildRow(RipulBuildFeedStore.runningBuild)
            statusRow
        } header: { RipulSectionHeader {
            Text("This app")
        } } footer: { RipulSectionFooter {
            if store.ownChannel == nil && store.feed != nil {
                Text("No published channel matches this app's bundle id (\(RipulBuildFeedStore.runningBundleId)), so there is nothing to compare against.")
            }
        } }.ripulThemedListRows()
    }

    /// The running build, decoded to a date, with the exact stamp kept beneath
    /// it — this is the screen people are sent to when a number needs quoting.
    @ViewBuilder
    private func runningBuildRow(_ build: String) -> some View {
        LabeledContent("Build") {
            VStack(alignment: .trailing, spacing: 1) {
                Text(RipulBuildNumber.displayRunning(build))
                Text(build)
                    .font(.ripul(.caption2).monospacedDigit())
                    .foregroundStyle(.ripul(.textTertiary))
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch store.status {
        case .unknown:
            LabeledContent("Status") {
                if store.isLoading {
                    Text("Checking…").foregroundStyle(.ripul(.textSecondary))
                } else {
                    Text("Unknown").foregroundStyle(.ripul(.textSecondary))
                }
            }
        case .upToDate:
            LabeledContent("Status") {
                Label("Latest", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.ripul(.success))
            }
        case .updateAvailable(let build):
            LabeledContent("Status") {
                Label(
                    "Build from \(RipulBuildNumber.display(build.build, relative: false)) available",
                    systemImage: "arrow.down.circle.fill"
                )
                    .foregroundStyle(.ripul(.warning))
            }
            // The whole point of the status check is acting on it — make the
            // newest build installable from here, not just from its row in the
            // channel list below. Same confirmation alert as the row button.
            if RipulBuildInstaller.canInstall {
                Button {
                    pendingInstall = build
                } label: {
                    Label(
                        "Install the build from \(RipulBuildNumber.display(build.build, relative: false))",
                        systemImage: "arrow.down.circle"
                    )
                }
            }
        }
    }

    // MARK: - Channels

    @ViewBuilder
    private func channelSection(_ channel: RipulBuildChannel) -> some View {
        Section {
            ForEach(channel.builds) { build in
                buildRow(build, in: channel)
            }
        } header: { RipulSectionHeader {
            Text(channel.title)
        } } footer: { RipulSectionFooter {
            // The distinction users actually need before tapping Install, and
            // the one no install page ever stated.
            if store.installReplacesRunningApp(channel) {
                Text("Installing from this channel replaces the app you're using now.")
            } else {
                Text("Bundle \(channel.bundleId) — installs alongside this app as a separate icon.")
            }
        } }.ripulThemedListRows()
    }

    @ViewBuilder
    private func buildRow(_ build: RipulBuild, in channel: RipulBuildChannel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(RipulBuildNumber.display(build.build)).ripulText()
                    .font(.ripul(.body))
                if isRunning(build, in: channel) {
                    Text("RUNNING").ripulText()
                        .font(.ripul(.caption2, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.15), in: Capsule())
                }
                Spacer()
                installButton(build, in: channel)
            }

            if let notes = build.notes, !notes.isEmpty {
                Text(notes)
                    .font(.ripul(.callout))
                    .foregroundStyle(.ripul(.textSecondary))
            }

            HStack(spacing: 8) {
                Text("v\(build.version)")
                Text("·")
                // The raw stamp: the row title reads as a date now, but this is
                // still the number the build logs and the API speak in.
                Text(build.build).monospacedDigit()
                Text("·")
                Text(build.formattedSize)
                if let date = build.builtAtDate {
                    Text("·")
                    Text(date, style: .relative)
                }
            }
            .font(.ripul(.caption))
            .foregroundStyle(.ripul(.textTertiary))
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func installButton(_ build: RipulBuild, in channel: RipulBuildChannel) -> some View {
        if isRunning(build, in: channel) {
            EmptyView()
        } else if RipulBuildInstaller.canInstall {
            Button("Install") { pendingInstall = build }
                .modifier(InstallButtonStyle())
        }
    }

    private func isRunning(_ build: RipulBuild, in channel: RipulBuildChannel) -> Bool {
        channel.bundleId == RipulBuildFeedStore.runningBundleId
            && build.build == RipulBuildFeedStore.runningBuild
    }

}

@available(iOS 17.0, macOS 14.0, *)
extension RipulBuildsScreen where ExtraSections == EmptyView {
    public init(
        source: RipulBuildFeedSource,
        baseURL: URL = AgentConfiguration.defaultBaseURL,
        tokenProvider: @escaping () -> String? = { MachineTokenStore.token }
    ) {
        self.init(source: source, baseURL: baseURL, tokenProvider: tokenProvider) { EmptyView() }
    }
}

/// Liquid Glass on iOS 26+, bordered elsewhere.
@available(iOS 17.0, macOS 14.0, *)
private struct InstallButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.ripulGlassProminentButtonStyle()
        } else {
            content.buttonStyle(.bordered)
        }
        #else
        content.buttonStyle(.bordered)
        #endif
    }
}
