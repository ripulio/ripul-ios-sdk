#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// Questions about everything on the site, and what each finds, by how it looks: Ripul's `site_questions` page, and the ones it leads to.
///
/// Peter, 31 December 2026: "Pulling them together in a list would be useful. So I have to go through them one at a time, outside of
/// the constructs of the site, so I don't have to drill into every page to get to it … and see how they render." And of a sheet with a
/// list of kinds: "It’s not sounding very extensible".
struct SiteCompareView: View {
    let workspace: SiteWorkspace
    /// Another way round, in place of `dismiss`: what holds this puts it away.
    let close: () -> Void
    @State private var shown: [Shown] = []
    /// The one that is being made, and the piece it is from.
    @State private var asked: SiteQuestion?
    @State private var piece: SitePieces.Piece?
    @State private var isNaming = false
    @State private var name = ""
    @StoredDefault("ripul.sites.questions") private var kept = ""

    /// What was gone into: a question that is being made, what one found, all the things of one look, or the looks of one name.
    private enum Shown: Hashable { case ask, found, look(String), name(Int) }

    /// What is asked for: another of these is read once it is.
    private struct Asked: Hashable { let question: SiteQuestion, isFilled: Bool }

    private var saved: [SiteQuestion] { (try? JSONDecoder().decode([SiteQuestion].self, from: Data(kept.utf8))) ?? [] } // main-thread-ok: a few lines that somebody named
    private func save(_ all: [SiteQuestion]) { kept = (try? JSONEncoder().encode(all)).flatMap { String(data: $0, encoding: .utf8) } ?? kept } // main-thread-ok: as above

    var body: some View {
        let finder = workspace.compare, rows = SiteCompareRows(finder: finder)
        NavigationStack(path: $shown) {
            SitesPage(slug: "site_questions", rows: ["host:site_questions": rows.questions(saved)], isSheet: true) { name, said in
                let id = said.string("id")
                switch name {
                case "questions.ask": if let own = (saved + SiteQuestion.own).first(where: { $0.id == id }) { ask(own) }
                case "questions.delete": save(saved.filter { $0.id != id })
                default: break
                }
            }
            .modifier(Bar(title: "Compare", close: close))
            .navigationDestination(for: Shown.self) { what in
                switch what {
                case .ask: asking(rows)
                case .found: found(rows)
                case .look, .name: alike(what, rows)
                }
            }
        }
        .task { if let start = finder.start { finder.start = nil; await begin(start) } }
        .ripulAlert("Name This Question", isPresented: $isNaming) {
            TextField("Headings", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                var own = finder.question
                own.name = name.trimmingCharacters(in: .whitespaces)
                guard !own.name.isEmpty else { return }
                own.id = "own." + SiteNames.newID("question")
                save(saved + [own])
            }
        } message: { Text("It’s kept on this device, and can be asked of any site.") }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.compare")
    }

    private func ask(_ question: SiteQuestion) {
        workspace.compare.question = question
        shown.append(.found)
    }

    // MARK: - From a piece

    /// Of a form only its text boxes are known, and there is a question for those.
    private func begin(_ start: SiteCompareFinder.Start) async {
        if start.home.form != nil { if let boxes = SiteQuestion.ofBoxes { ask(boxes) }; return }
        shown = [.ask]
        guard let own = await workspace.compare.prepare(workspace, from: start) else { shown = []; return }
        (piece, asked) = (own, SiteQuestion(like: own.facts))
    }

    @ViewBuilder
    private func asking(_ rows: SiteCompareRows) -> some View {
        let said = rows.asking(asked ?? SiteQuestion(id: "", name: "", same: [:], compare: []), piece)
        SitesPage(slug: "site_ask", rows: ["host:site_ask": [said.state], "host:site_ask_facts": said.facts], isSheet: true) { name, said in
            switch name {
            case "ask.set":
                guard let fact = piece?.facts[said.string("key") ?? ""], let way = SiteQuestion.Way(rawValue: said.string("to") ?? "") else { return }
                asked?.set(fact, to: way)
            case "ask.show":
                guard var own = asked, let piece else { return }
                own.name = own.title(piece.facts)
                ask(own)
            default: break
            }
        }
        .modifier(Bar(title: "Find All Like This", close: close))
    }

    // MARK: - What was found

    @ViewBuilder
    private func found(_ rows: SiteCompareRows) -> some View {
        let finder = workspace.compare
        SitesPage(slug: "site_found", rows: ["host:site_found": [rows.state], "host:site_found_looks": rows.looks],
                  slots: ["compare.picture": { [finder] said in AnyView(SiteComparePicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
            switch name {
            case "compare.way": finder.isFilled = said.string("to") != "empty"
            case "compare.names": shown.append(.name(0))
            case "compare.look": shown.append(.look(said.string("id") ?? ""))
            default: break
            }
        }
        .modifier(Bar(title: finder.question.name, close: close, save: finder.question.id.isEmpty ? { name = ""; isNaming = true } : nil))
        // Again when the other way is asked for. What was drawn is kept.
        .task(id: Asked(question: finder.question, isFilled: finder.isFilled)) { await finder.read(workspace) }
    }

    @ViewBuilder
    private func alike(_ what: Shown, _ rows: SiteCompareRows) -> some View {
        let finder = workspace.compare, sheet = finder.sheet
        let (title, groups, turn): (String, [SiteCompared.Group], (at: Int, of: Int)?) = switch what {
        case .look(let id): (sheet.groups.first { $0.id == id }?.title ?? "", sheet.groups.filter { $0.id == id }, nil)
        case .name(let at) where sheet.names.indices.contains(at): (sheet.names[at].title, sheet.names[at].groups, (at, sheet.names.count))
        default: ("", [], nil)
        }
        let count = groups.reduce(0) { $0 + $1.things.count }
        SitesPage(slug: "site_compare_alike", rows: [
            "host:site_compare_alike": [["says": .string(turn == nil ? finder.question.count(count) : "\(groups.count) looks in \(count) places"), "hasTurn": SiteSettingsRows.yes(turn != nil),
                                         "at": .string(turn.map { "\($0.at + 1) of \($0.of) names" } ?? ""), "backInk": .string(turn.map { $0.at > 0 } == true ? "primary" : "mutedText"), "nextInk": .string(turn.map { $0.at + 1 < $0.of } == true ? "primary" : "mutedText")]],
            "host:site_compare_alike_things": rows.things(groups, named: turn != nil),
        ], slots: ["compare.picture": { [finder] said in AnyView(SiteComparePicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
            switch name {
            case "compare.turn":
                guard let turn else { return }
                let next = turn.at + (said.string("by") == "back" ? -1 : 1)
                // In place of this one: Back goes to the sheet, however many were looked at.
                if (0..<turn.of).contains(next) { shown[shown.count - 1] = .name(next) }
            case "compare.open":
                guard let thing = sheet.groups.lazy.flatMap(\.things).first(where: { $0.id == said.string("id") }) else { return }
                close()
                workspace.bringUp(thing)
            default: break
            }
        }
        .modifier(Bar(title: title, close: close))
    }

    private struct Bar: ViewModifier {
        let title: String
        let close: () -> Void
        /// For a question that hasn't a name yet.
        var save: (() -> Void)?

        func body(content: Content) -> some View {
            content
                .background(Color.ripul(.surfaceSunken))
                .navigationTitle(Text(verbatim: title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let save { ToolbarItem(placement: .primaryAction) { Button("Save", action: save).accessibilityIdentifier("Sites.compare.save") } }
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
                }
        }
    }
}

extension SiteWorkspace {
    /// The others like a piece of the site, all over it: *Compare*, with a question made from this one.
    func findAllLike(_ path: [SiteKey], in home: SiteBlockRef) {
        compare.start = .init(home: home, path: path)
        sheet = .compare
    }
}

/// One thing as its page or form has it, no larger than it is there.
private struct SiteComparePicture: View {
    let finder: SiteCompareFinder
    let id: String

    var body: some View {
        let _ = finder.turn
        ZStack(alignment: .leading) {
            Color.clear
            if let found = finder.picture(id) {
                Image(uiImage: found.picture.image).resizable().aspectRatio(found.picture.size.width / max(1, found.picture.size.height), contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
                    .frame(maxWidth: found.picture.size.width)
                    // One being drawn the other way has its room, and isn't taken for it.
                    .opacity(found.isIt ? 1 : 0.35)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }
}
#endif

