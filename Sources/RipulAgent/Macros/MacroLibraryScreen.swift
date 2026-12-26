#if os(iOS)
import SwiftUI

public extension Notification.Name {
    /// Post this notification to open the macro library sheet
    /// (`RipulAgentConsole` listens) — same pattern as `.ripulShowDevTools`.
    /// Any view in the host's hierarchy can trigger it (a menu item, a
    /// button next to the console's own dev-tools entry point, etc.).
    static let ripulShowMacroLibrary = Notification.Name("ripulShowMacroLibrary")
    /// Posted by the replay HUD's open-context action: the Solution
    /// management section and the macro library consume it (alongside
    /// `MacroDeepLink.pendingEditorMacro`) to land on the editor for the
    /// macro that just ran.
    static let ripulOpenMacroEditor = Notification.Name("ripulOpenMacroEditor")
}

/// Lists every macro in scope, with a publish/unpublish toggle and delete —
/// the developer-facing peer of the View Explorer's recording flow. A macro
/// recorded via the Macro tab shows up here as a draft; publishing it here is
/// what makes `RipulAgentConsole.refreshMacroTools()` register it under
/// `.endUser` instead of `.developer` on the next refresh.
@available(iOS 16.0, *)
package struct MacroLibraryScreen: View {
    package let client: RipulMacroClient
    /// Called after any create/publish/delete so the caller can re-run
    /// `refreshMacroTools()` — the screen doesn't own the registry itself.
    package let onChange: () -> Void

    @State private var macros: [RipulMacro] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// The macro open in the in-place editor/replayer (`MacroEditScreen`).
    @State private var editingMacro: RipulMacro?
    @Environment(\.dismiss) private var dismiss

    package var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if macros.isEmpty {
                    ContentUnavailableViewCompat(
                        title: "No macros yet",
                        message: "Record one from the View Explorer's Macro tab."
                    )
                } else {
                    List {
                        ForEach(macros) { macro in
                            row(macro)
                        }
                    }.ripulThemedList()
                }
            }
            .navigationTitle("Macros")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        Button {
                            recordNewMacro()
                        } label: {
                            Image(systemName: "record.circle")
                        }
                        .accessibilityLabel("Record a new macro")
                        .uiKitIdentifier("MacroLibraryScreen.recordButton")
                        Button {
                            Task { await load() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .uiKitIdentifier("MacroLibraryScreen.refreshButton")
                    }
                }
            }
            .ripulAlert("Couldn't load macros", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .ripulSheet(item: $editingMacro) { macro in
                MacroEditScreen(macro: macro, client: client, onSaved: {
                    Task { await load(); onChange() }
                })
            }
            .onAppear { consumeDeepLink() }
            .onReceive(NotificationCenter.default.publisher(for: .ripulOpenMacroEditor)) { _ in
                consumeDeepLink()
            }
            .onReceive(MacroReplayHUDController.shared.$phase) { phase in
                // A HUD-mode replay takes over the bottom strip — the modal
                // sheet stack (library + replay sheet) must unwind
                // SwiftUI-side or it floats over the host screen. Hiding the
                // console panel never dismisses modal presentations (they're
                // siblings of the panel in the window, not children of it),
                // and dismissing them UIKit-side would desync the
                // .ripulSheet(isPresented:) bindings and re-present them.
                if phase == .running { dismiss() }
            }
        }
        .task { await load() }
    }

    /// The replay HUD's return ticket: tap the finished strip → the console
    /// expands → the library opens the editor for exactly the macro that
    /// just ran. Consumed once.
    private func consumeDeepLink() {
        guard let macro = MacroDeepLink.pendingEditorMacro else { return }
        MacroDeepLink.pendingEditorMacro = nil
        editingMacro = macro
    }

    /// Start a recording straight from the library: unwind this sheet,
    /// collapse the console, and present the View Explorer already in record
    /// mode over the HOST window (never the overlay's own — the explorer
    /// inspects the host app, not the console). The pending-library flag
    /// tells the console's macroRecordedAction to bring you back here after
    /// the save lands.
    private func recordNewMacro() {
        MacroDeepLink.pendingLibraryOpen = true
        dismiss()
        if #available(iOS 26.0, *) {
            RipulDevAssistantOverlay.shared.collapse()
            RipulViewExplorer.present(in: ScreenElementFinder.hostWindow(), recording: true)
        }
    }

    private func row(_ macro: RipulMacro) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(macro.name).ripulText()
                    .font(.ripul(.headline))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(.caption))
                    .foregroundStyle(.ripul(.textTertiary))
                Text(macro.published ? "Published" : "Draft")
                    .font(.ripul(.caption))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(macro.published ? Color.ripul(.success).opacity(0.2) : Color.ripul(.neutral).opacity(0.2))
                    .foregroundStyle(macro.published ? .ripul(.success) : .ripul(.neutral))
                    .clipShape(Capsule())
            }
            Text(macro.description)
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))
            Text("\(macro.steps.count) step\(macro.steps.count == 1 ? "" : "s")")
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textTertiary))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { editingMacro = macro }
        .uiKitIdentifier("MacroLibraryScreen.row.\(macro.name)")
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await delete(macro) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .uiKitIdentifier("MacroLibraryScreen.row.\(macro.name).deleteButton")
        }
        .swipeActions(edge: .leading) {
            Button {
                Task { await togglePublished(macro) }
            } label: {
                Label(macro.published ? "Unpublish" : "Publish",
                     systemImage: macro.published ? "eye.slash" : "eye")
            }
            .tint(macro.published ? Color.ripul(.warning) : Color.ripul(.success))
            .uiKitIdentifier("MacroLibraryScreen.row.\(macro.name).publishToggle")
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            macros = try await client.list()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePublished(_ macro: RipulMacro) async {
        do {
            _ = try await client.update(id: macro.id, edit: RipulMacroEdit(published: !macro.published))
            await load()
            onChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ macro: RipulMacro) async {
        do {
            try await client.delete(id: macro.id)
            await load()
            onChange()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    package init(client: RipulMacroClient, onChange: @escaping () -> Void) {
        self.client = client
        self.onChange = onChange
    }
}

/// `ContentUnavailableView` is iOS 17+; this SDK's iOS floor for these
/// screens is 16 (matching `ViewInspectorOverlay`'s own `@available`), so a
/// minimal stand-in covers 16–16.x rather than raising the floor for one screen.
@available(iOS 16.0, *)
private struct ContentUnavailableViewCompat: View {
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 8) {
            Text(title).ripulText().font(.ripul(.headline))
            Text(message).font(.ripul(.subheadline)).foregroundStyle(.ripul(.textSecondary))
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}
#endif
