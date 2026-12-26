#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent
import RipulSites

/// Who reads `dismiss` is drawn again whenever anything is pushed over it, and a view that is, and that pushes the page itself
/// (`navigationDestination`), can go round for good: a tap on Sign In stopped the app (25 December 2026). So the button reads it.
private struct DoneButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button("Done") { dismiss() } }
}

/// What the card opens: the tools, and which build this is.
struct DevToolsView: View {
    @ObservedObject var tools: DevTools
    @ObservedObject var account: DevAccount
    @State private var signsIn = false

    var body: some View {
        NavigationStack {
            List {
                builder
                build
                if case .signedIn(let name) = account.state { ripul(name) }
            }
            .ripulThemedList()
            .navigationTitle("Developer tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
            .navigationDestination(isPresented: $signsIn) {
                DevSignInPage(account: account)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Sign in to Ripul")
                    .navigationBarTitleDisplayMode(.inline)
                    .accessibilityIdentifier("DevTools.signInPage")
            }
        }
        .task { if account.state == .checking { await account.check() } }
        .task(id: account.state) { await tools.findDrafts() }
        .onChange(of: account.state) { _, state in if case .signedIn = state { signsIn = false } }
        .interactiveDismissDisabled(tools.isStarting)
        .accessibilityIdentifier("DevTools")
    }

    // MARK: - The site builder

    private var builder: some View {
        Section {
            switch account.state {
            case .checking:
                HStack(spacing: 12) { ProgressView(); Text("Checking your Ripul sign-in…").foregroundStyle(.ripul(.textSecondary)) }
            case .signedOut:
                Button { signsIn = true } label: { row("Sign in to Ripul", "person.crop.circle", "To change this app’s pages") }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("DevTools.signIn")
            case .signedIn:
                Button { tools.edit() } label: { row("Edit this app", "pencil.and.outline", "Tap any part of a page to change it", isBusy: tools.isStarting) }
                    .buttonStyle(.plain)
                    .disabled(tools.isStarting)
                    .accessibilityIdentifier("DevTools.edit")
                ForEach(tools.drafts.prefix(4)) { draft in
                    Button { tools.edit(draft) } label: { row("Carry on with \(draft.name)", "doc.badge.clock", draft.updatedAt.map { "Saved \($0.formatted(.relative(presentation: .named)))" }) }
                        .buttonStyle(.plain)
                        .disabled(tools.isStarting)
                        .accessibilityIdentifier("DevTools.draft")
                }
            }
            if let problem = tools.problem { Text(verbatim: problem).foregroundStyle(.ripul(.danger)) }
        } header: { RipulSectionHeader { Text("Site builder") } } footer: {
            RipulSectionFooter {
                Text(account.state == .signedOut ? "Your Ripul account must be able to edit this site. It is separate from your sign-in to the app."
                     : "Changes are saved as a draft. Nobody else sees them until you publish.")
            }
        }
        .ripulThemedListRows()
    }

    private func row(_ title: String, _ symbol: String, _ detail: String?, isBusy: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.ripul(.title3)).foregroundStyle(.ripul(.accent)).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.ripul(.body)).foregroundStyle(.ripul(.text))
                if let detail { Text(verbatim: detail).font(.ripul(.footnote)).foregroundStyle(.ripul(.textSecondary)) }
            }
            Spacer(minLength: 0)
            if isBusy { ProgressView() } else { Image(systemName: "chevron.right").font(.ripul(.footnote, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)) }
        }
        .contentShape(Rectangle())
    }

    // MARK: - This build

    private var build: some View {
        Section {
            fact("App", [info("CFBundleDisplayName") ?? info("CFBundleName"), info("CFBundleShortVersionString")].compactMap { $0 }.joined(separator: " "))
            if let number = info("CFBundleVersion") { fact("Build", number) }
            fact("Site", tools.cmsId)
        } header: { RipulSectionHeader { Text("This build") } } footer: {
            RipulSectionFooter { Text("A dev build. The tools on this page are not in the one people get.") }
        }
        .ripulThemedListRows()
    }

    private func fact(_ name: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(name).font(.ripul(.body)).foregroundStyle(.ripul(.text))
            Spacer()
            Text(verbatim: value).font(.ripul(.callout)).foregroundStyle(.ripul(.textSecondary)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
        }
    }

    private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    private func ripul(_ name: String) -> some View {
        Section {
            fact("Signed in as", name)
            Button("Sign Out of Ripul", role: .destructive) { Task { await account.signOut() } }
                .accessibilityIdentifier("DevTools.signOut")
        } header: { RipulSectionHeader { Text("Ripul") } }
        .ripulThemedListRows()
    }
}
#endif
