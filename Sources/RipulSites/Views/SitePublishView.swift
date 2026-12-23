#if os(iOS)
import SwiftUI
import RipulAgent

/// What a draft changes, and putting it on the live site.
struct SitePublishView: View {
    @ObservedObject var workspace: SiteWorkspace
    /// Told of the version that undoes it.
    let published: (SiteVersion?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var report: SiteReport?
    /// Which to keep of what changed on the live site too, by the clash's id.
    @State private var choices: [String: SitePreference] = [:]
    @State private var problem: String?
    @State private var isPublishing = false
    @State private var asksToDiscard = false

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        NavigationStack {
            Group {
                if let report { content(report) }
                else if let problem { ContentUnavailableView(themed: "Couldn't compare it", systemImage: "exclamationmark.triangle", description: Text(verbatim: problem)) }
                else { ProgressView("Comparing with the live site…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .background(Color.ripul(.canvas))
            .navigationTitle("Publish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    if editor.draft != nil { Button("Discard Draft", role: .destructive) { asksToDiscard = true } }
                }
            }
        }
        .task { await compare() }
        .ripulConfirmationDialog("Throw this draft away?", isPresented: $asksToDiscard, titleVisibility: .visible) {
            Button("Discard Draft", role: .destructive) { act { try await editor.discard(); dismiss() } }
        } message: { Text("The live site stays as it is. The draft can't be brought back.") }
        .interactiveDismissDisabled(isPublishing)
        .accessibilityIdentifier("Sites.publish")
    }

    private func content(_ report: SiteReport) -> some View {
        VStack(spacing: 0) {
            List {
                if !report.problems.isEmpty {
                    Section(themed: "To put right first") {
                        ForEach(report.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.ripul(.danger)) }
                    }
                    .ripulThemedListRows()
                }
                if !report.clashes.isEmpty {
                    Section {
                        ForEach(report.clashes) { clash($0) }
                    } header: { RipulSectionHeader { Text("Also changed on the live site") } } footer: {
                        RipulSectionFooter { Text("Someone published a change to the same thing since this draft was made. Choose which to keep.") }
                    }
                    .ripulThemedListRows()
                }
                Section(themed: report.changes.isEmpty ? "Nothing to publish yet" : "Changes") {
                    ForEach(report.changes) { line($0) }
                }
                .ripulThemedListRows()
            }
            .ripulThemedList()
            if let problem { Text(verbatim: problem).font(.ripul(SiteText.label)).foregroundStyle(.ripul(.danger)).padding(.horizontal, 20).padding(.top, 8) }
            Button { publish() } label: {
                HStack(spacing: 8) {
                    if isPublishing { ProgressView().controlSize(.small) }
                    Text("Publish to the Live Site")
                }
                .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .disabled(report.changes.isEmpty || !report.problems.isEmpty || !report.clashes.allSatisfy { choices[$0.id] != nil } || isPublishing)
            .padding(16)
        }
    }

    private func line(_ change: SiteReport.Change) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: change.kind == .added ? "plus.circle.fill" : change.kind == .removed ? "minus.circle.fill" : "pencil.circle.fill")
                .foregroundStyle(change.kind == .added ? .ripul(.success) : change.kind == .removed ? .ripul(.danger) : .ripul(.accent))
                .accessibilityLabel(change.kind == .added ? "Added" : change.kind == .removed ? "Deleted" : "Changed")
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: change.title).font(.ripul(SiteText.row)).foregroundStyle(.ripul(.text))
                ForEach(Array(change.details.prefix(6).enumerated()), id: \.offset) { Text(verbatim: $1).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
                if change.details.count > 6 { Text("and \(change.details.count - 6) more").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// What it is, then each side's version as a row to choose.
    @ViewBuilder
    private func clash(_ clash: SiteReport.Clash) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: clash.title).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text))
            if let place = clash.place { Text(verbatim: place).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
        }
        side("Yours", clash.mine, .mine, of: clash)
        side("The live site's", clash.live, .live, of: clash)
    }

    private func side(_ whose: LocalizedStringKey, _ words: String, _ preference: SitePreference, of clash: SiteReport.Clash) -> some View {
        let isChosen = choices[clash.id] == preference
        return Button { choices[clash.id] = preference } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? .ripul(.accent) : .ripul(.textTertiary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(whose).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
                    Text(verbatim: words).font(.ripul(SiteText.label)).foregroundStyle(.ripul(.text)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("Sites.publish.\(preference == .mine ? "mine" : "live")")
    }

    private func compare() async {
        do { report = try await editor.report(workspace.catalogue) } catch { problem = SiteWords.of(error) }
    }

    private func publish() {
        // Only what is asked about now: a choice made before may be about something since settled.
        let keeping = choices.filter { choice in report?.clashes.contains { $0.id == choice.key } ?? false }
        act {
            do {
                let before = try await editor.publish(keeping: keeping)
                dismiss()
                published(before)
            } catch SiteServerError.conflicts {
                await compare()  // something new since it was compared
            }
        }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        problem = nil
        isPublishing = true
        Task {
            do { try await work() } catch { problem = SiteWords.of(error) }
            isPublishing = false
        }
    }
}

enum SiteWords {
    static func of(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
}
#endif
