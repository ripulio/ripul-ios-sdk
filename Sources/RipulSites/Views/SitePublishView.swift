#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulThemeKit
import RipulUI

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

    private var isReady: Bool {
        guard let report else { return false }
        return !report.changes.isEmpty && report.problems.isEmpty && report.clashes.allSatisfy { choices[$0.id] != nil }
    }

    var body: some View {
        NavigationStack {
            SitesPage(slug: "site_publish", rows: rows, isSheet: true, act: act)
                .background(Color.ripul(.surfaceSunken))
                .navigationTitle("Publish")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if isPublishing { ProgressView() } else { Button("Publish", action: publish).disabled(!isReady).accessibilityIdentifier("Sites.publish.go") }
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

    // MARK: - Ripul's `site_publish` page

    /// What has to be put right, what to choose between, and what changes.
    private var rows: [String: SitesListRows.Rows] {
        func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
        func line(_ key: String, _ section: String, _ kind: String, _ title: String, _ look: (sf: String, material: String, ink: String, sign: String), _ details: [String] = [],
                  foot: String = "", _ more: [String: CmsJSON] = [:]) -> [String: CmsJSON] {
            let shown = details.prefix(6) + (details.count > 6 ? ["and \(details.count - 6) more"] : [])
            return ["key": .string(key), "section": .string(section), "kind": .string(kind), "title": .string(title),
                    "sf": .string(look.sf), "material": .string(look.material), "ink": .string(look.ink), "sign": .string(look.sign), "foot": .string(foot),
                    "details": .array(shown.enumerated().map { .object(["id": .string("\($0)"), "words": .string($1)]) })].merging(more) { $1 }
        }
        let problems = (report?.problems ?? []).enumerated().map { line("problem \($0)", "To put right first", "problem", $1, ("exclamationmark.triangle", "warning", "error", "Problem")) }
        let clashes = (report?.clashes ?? []).map { clash in
            line(clash.id, "Also changed on the live site", "clash", clash.title, ("arrow.triangle.branch", "call_split", "warning", "Changed twice"), clash.place.map { [$0] } ?? [],
                 foot: "Someone published a change to the same thing since this draft was made. Choose which to keep.",
                 ["mine": .string(clash.mine), "live": .string(clash.live), "chosen": .string(choices[clash.id].map { $0 == .mine ? "mine" : "live" } ?? "")])
        }
        let changes = (report?.changes ?? []).map { change in
            line(change.id, "Changes", "change", change.title, change.kind == .added ? ("plus.circle.fill", "add_circle", "success", "Added")
                : change.kind == .removed ? ("minus.circle.fill", "remove_circle", "error", "Deleted") : ("pencil.circle.fill", "edit", "primary", "Changed"), change.details,
                 foot: "Published, they are on the live site at once.")
        }
        let isEmpty = report != nil && problems.isEmpty && clashes.isEmpty && changes.isEmpty
        return ["host:site_publish": problems + clashes + changes,
                "host:site_publish_state": [["isWaiting": yes(report == nil && problem == nil), "isBroken": yes(problem != nil), "problem": .string(problem ?? ""), "isEmpty": yes(isEmpty), "hasDraft": yes(editor.draft != nil)]]]
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        switch name {
        case "publish.keep": if let id = said.string("id") { choices[id] = said.string("side") == "mine" ? .mine : .live }
        case "publish.discard": asksToDiscard = true
        default: break
        }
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
