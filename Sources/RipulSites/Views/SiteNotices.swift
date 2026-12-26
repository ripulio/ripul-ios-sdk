#if os(iOS)
import SwiftUI
import RipulCmsCore

/// What is said over an open site until it is put away: Ripul's `site_notices` page.
struct SiteNotices: View {
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var showing: SiteShowing
    /// To another site.
    let open: (SiteSummary) -> Void

    init(workspace: SiteWorkspace, open: @escaping (SiteSummary) -> Void) { (self.workspace, showing, self.open) = (workspace, workspace.showing, open) }

    private struct Line {
        let id: String, words: String
        var action = "", act: () -> Void = {}
        /// Nil: it goes by itself once there is nothing to say.
        var dismiss: (() -> Void)?
    }

    private var lines: [Line] {
        let workspace = workspace, editor = workspace.editor, showing = showing
        var all: [Line] = []
        if let base = workspace.borrowsFrom, !workspace.saidWhose {
            all.append(Line(id: "base", words: "These pages belong to \(base.name). Look at them here; change them there.", action: "Open It", act: { open(base) }, dismiss: { workspace.saidWhose = true }))
        }
        if let version = workspace.undoes {
            all.append(Line(id: "published", words: "Published.", action: "Undo", act: {
                workspace.undoes = nil
                Task { do { try await editor.restore(version) } catch { workspace.problem = SiteWords.of(error) } }
            }, dismiss: { workspace.undoes = nil }))
        }
        // Why nobody is signed in any more, when that was not asked for.
        if let problem = showing.problem { all.append(Line(id: "signIn", words: problem, dismiss: { showing.problem = nil })) }
        if let notice = editor.notice { all.append(Line(id: "notice", words: notice, dismiss: { editor.notice = nil })) }
        if let problem = workspace.problem { all.append(Line(id: "problem", words: problem, dismiss: { workspace.problem = nil })) }
        if case .failed(let why) = editor.saveState { all.append(Line(id: "save", words: "Not saved. \(why)", action: "Try Again", act: { Task { await editor.save() } })) }
        return all
    }

    var body: some View {
        let lines = lines
        ZStack {
            if !lines.isEmpty {
                SitesPage(slug: "site_notices", rows: ["host:site_notices": lines.map { ["id": .string($0.id), "words": .string($0.words), "action": .string($0.action), "canGo": SiteSettingsRows.yes($0.dismiss != nil)] }], within: EdgeInsets()) { name, said in
                    guard let line = self.lines.first(where: { $0.id == said.string("id") }) else { return }
                    if name == "notice.act" { line.act() } else { line.dismiss?() }
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: lines.map(\.id))
    }
}
#endif
