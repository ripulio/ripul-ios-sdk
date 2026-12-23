#if os(iOS)
import SwiftUI
import RipulAgent

/// Deleting a site, which nothing here brings back.
struct SiteRemovalView: View {
    let removal: SiteRemoval
    let delete: () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var problem: String?
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let warning = removal.warning {
                        Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.ripul(.warning)) }
                            .accessibilityIdentifier("Sites.delete.warning")
                    }
                    if removal.canGo { Text(verbatim: removal.contents).foregroundStyle(.ripul(.textSecondary)) }
                }
                .ripulThemedListRows()
                if removal.asksForItsName {
                    Section(themed: "To delete it, type its name") {
                        TextField(removal.site.name, text: $typed)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("Sites.delete.name")
                    }
                    .ripulThemedListRows()
                }
                if let problem {
                    Section { Text(verbatim: problem).foregroundStyle(.ripul(.danger)).accessibilityIdentifier("Sites.delete.problem") }
                        .ripulThemedListRows()
                }
                if removal.canGo {
                    Section {
                        Button(role: .destructive, action: go) {
                            HStack {
                                Text("Delete Site")
                                Spacer()
                                if isDeleting { ProgressView() }
                            }
                        }
                        .disabled(isDeleting || !removal.isAgreed(typed))
                        .accessibilityIdentifier("Sites.delete.go")
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .navigationTitle(Text(verbatim: "Delete “\(removal.site.name)”"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .font(.ripul(.body))
        .interactiveDismissDisabled(isDeleting)
        .accessibilityIdentifier("Sites.delete")
    }

    private func go() {
        isDeleting = true
        problem = nil
        Task {
            defer { isDeleting = false }
            do {
                try await delete()
                dismiss()
            } catch { problem = SiteWords.of(error) }
        }
    }
}
#endif
