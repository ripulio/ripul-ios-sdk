import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode design`: one design that several cards are drawn with, changed through its settings as a person does, on the made-up
/// site's roles (`JobsSite`). After each step the settings, the site and the page are held to what they should be.
struct DesignCheckView: View {
    @State private var workspace: SiteWorkspace?
    private let memories = SiteSettingsMemories()
    private static let shown = "ripul.sites.showsSettings", closed = "ripul.sites.closedGroups"

    var body: some View {
        Group {
            if let workspace {
                HStack(spacing: 0) {
                    SiteWorkspaceView(workspace: workspace, name: "Playground", close: {}) { _, _ in }
                    SiteInspector(workspace: workspace, memories: memories).frame(width: 300)
                }
            } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .task {
            // One panel of settings, and it is this check's, as it is for somebody new.
            let isShown = UserDefaults.standard.object(forKey: Self.shown), groups = UserDefaults.standard.object(forKey: Self.closed)
            UserDefaults.standard.set(false, forKey: Self.shown)
            // With every heading opened, but for the one place that looks at them shut.
            UserDefaults.standard.set("h.from|h.does|h.looks|h.when|item.list|advanced", forKey: Self.closed)
            defer { UserDefaults.standard.set(isShown, forKey: Self.shown); UserDefaults.standard.set(groups, forKey: Self.closed) }
            guard let made = await JobsSite.workspace() else { return say("no site\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if let page = made.pages.first(where: { $0.slug == "roles" }) { made.show(page) }
            await DesignCheck(made, memories).run()
            say("END")
        }
    }
}

@MainActor
private final class DesignCheck {
    private let site: SiteWorkspace, memories: SiteSettingsMemories
    private var failed = 0

    init(_ site: SiteWorkspace, _ memories: SiteSettingsMemories) { (self.site, self.memories) = (site, memories) }

    private var memory: SiteSettingsMemory { memories.of(site.editor.selection!, site.editor.item?.part) }
    private func rest(_ time: Double = 0.5) async { try? await Task.sleep(for: .seconds(time)) }
    private func hold<Value: Equatable>(_ what: String, _ got: Value, _ wanted: Value) {
        if got == wanted { return say("DESIGN ok      \(what)") }
        failed += 1
        say("DESIGN FAILED  \(what): \(got), and not \(wanted)")
    }

    /// What a person reads down the panel: each text by its name, what is in its box, when it is there, and what is said under it.
    private var texts: [String] {
        guard let ref = site.editor.selection, let block = site.editor.document.block(ref) else { return [] }
        return site.words(of: block, ref).showing.compactMap { phrase in
            row("|" + SiteSettingsRows.name(phrase.path)).map { row in
                let said = row.cells
                return [said.string("title"), said.string("value"), said.string("rule"), said.string("reads")].map { $0 ?? "?" }.filter { !$0.isEmpty }.joined(separator: " | ")
            }
        }
    }
    private func row(_ end: String) -> SiteSettingRow? { memory.rows.first { $0.key.hasSuffix(end) }?.value }
    private func cell(_ end: String, _ name: String) -> String { row(end)?.cells.string(name) ?? "no row \(end)" }
    private func press(_ end: String, _ what: String = "press", _ to: String = "") async {
        guard let row = row(end) else { return hold("a row \(end)", "none", "one") }
        row.act(what, to)
        await rest()
    }
    private func tap(_ words: String) async {
        guard let phone = site.active else { return }
        for _ in 0..<60 where !phone.words().contains(where: { $0.text == words }) { try? await Task.sleep(for: .milliseconds(100)) }
        guard let seen = phone.words().first(where: { $0.text == words }) else { return hold(words, "not on the page", "there") }
        site.pick(at: CGPoint(x: seen.frame.midX, y: seen.frame.midY), on: phone)
        await rest(0.9)
    }
    /// How many times the page says it.
    private func said(_ words: String) -> Int { site.active?.words().filter { $0.text == words }.count ?? 0 }
    private func kept(_ kind: String, _ path: [SiteKey]) -> CmsJSON? {
        site.editor.selection.flatMap(site.editor.document.block).flatMap { CmsJSON.object($0)[["props", "items", 0, "rows", "cardsBy", "cards", .key(kind)] + path] }
    }
    private let line: [SiteKey] = ["layout", "children", 1, "children"]

    func run() async {
        // One design, whichever of its cards is tapped.
        await tap("Bar manager")
        hold("how many it is for", cell("|scope", "title"), "One design for 2 cards")
        hold("the one that stands for them", cell("|example", "who"), "Bar manager")
        let bar = texts
        hold("its texts, on a role with rules", bar, ["Heading | {name} | Shows “Bar manager” here", "Badge | Default | when it’s default | Not on Bar manager", "Text | {rate|£#,##0.00}/hr | Shows “£12.00/hr” here",
                                                      "Badge | Overtime rules added | when it has rules", "Badge | No overtime rules | when it has no rules | Not on Bar manager"])
        hold("nothing to delete it by but what is the whole list's", memory.rows.values.filter { $0.cells.string("kind") == "tools" }.map { $0.key.split(separator: "|").last.map(String.init) ?? "" }, ["list.tools"])
        hold("and none beside its name", ways, [])
        await tap("No overtime rules")
        hold("the one that was tapped stands for them now", cell("|example", "who"), "Accountant")
        hold("the same texts", texts.map { $0.components(separatedBy: " | ").prefix(2).joined() }, bar.map { $0.components(separatedBy: " | ").prefix(2).joined() })
        hold("and which are on this one", texts.filter { $0.hasSuffix("Not on Accountant") }, ["Badge | Overtime rules added | when it has rules | Not on Accountant"])
        hold("what was tapped is marked", cell("children/1/children/2/text", "lit"), "primary")
        await press("|example", "turn", "1")
        hold("turned to the next", cell("|example", "who"), "Bar manager")
        await press("|example", "turn", "1")

        // Typed once, and changed on every design that looks like it.
        await press("children/1/children/2/text", "set", "No rules yet")
        hold("the page says it", said("No rules yet"), 1)
        hold("and so does the design that looks the same", kept("single", line + [2, "text"]), .string("No rules yet"))
        hold("one step back", { site.editor.undo(); return kept("single", line + [2, "text"]) }(), .string("No overtime rules"))
        await rest()

        // How it looks, under its words.
        await press("children/1/children/2/text", "look")
        hold("its style, though none was chosen for the other", cell("children/1/children/2/look", "value"), "neutral")
        await press("children/1/children/2/look", "set", "filled")
        hold("both designs", [kept("active", line + [2, "look"]), kept("single", line + [2, "look"])], [.string("filled"), .string("filled")])

        // When it is there.
        hold("when it’s shown", [cell("children/1/children/2/when", "shown"), cell("when|value", "shown"), cell("when|is", "shown")], ["Only when…", "Has rules", "No"])
        await press("children/1/children/2/when|value", "set", "is_default")
        hold("by another value", cell("children/1/children/2/text", "rule"), "when it’s default")
        hold("it asks for a yes", kept("active", line + [2, "when"]), .object(["column": .string("is_default"), "equals": .bool(true)]))
        await press("children/1/children/2/when", "set", "")
        hold("always", [cell("children/1/children/2/text", "rule"), "\(said("No overtime rules"))"], ["", "2"])
        site.editor.undo(); site.editor.undo(); await rest()
        hold("as it was", cell("children/1/children/2/text", "rule"), "when it has no rules")

        // Among the ones it stands beside.
        hold("side by side, it goes left and right", [cell("children/1/children/2/#tools", "before"), cell("children/1/children/2/#tools", "canDown")], ["Left", "false"])
        await press("children/1/children/2/#tools", "up")
        hold("moved", kept("active", line)?.arrayValue?.map { $0[["id"]]?.stringValue ?? "" } ?? [], ["rate", "plain", "conditions"])
        hold("and still open", row("children/1/children/1/#tools") != nil, true)
        hold("its words with it", texts.map { $0.components(separatedBy: " | ")[1] }, ["{name}", "Default", "{rate|£#,##0.00}/hr", "No overtime rules", "Overtime rules added"])
        await press("children/1/children/1/#tools", "duplicate")
        hold("a copy beside it", texts.filter { $0.contains("No overtime rules") }.count, 2)
        await press("children/1/children/2/#tools", "remove")
        hold("and gone again", texts.filter { $0.contains("No overtime rules") }.count, 1)

        // What it is made of.
        await press("active/layout")
        let pieces = memory.rows.values.filter { $0.cells.string("kind") == "piece" }.sorted { $0.key < $1.key }.map { "\($0.cells.string("title") ?? "") (\($0.cells.string("shown") ?? ""))" }
        hold("its pieces", pieces, ["One under another ()", "Side by side ()", "Name (Heading)", "Default (Badge)", "Side by side ()", "Rate/hr (Text)", "No overtime rules (Badge)", "Overtime rules added (Badge)"])
        await press("active/layout/#+", "add", "badge")
        hold("one more", texts.last ?? "", "Badge | New")
        hold("on both cards", said("New"), 2)
        hold("with its settings under it", row("layout/children/2/color") != nil, true)

        // One of them by itself.
        await press("|alike")
        hold("not the others now", cell("|alike", "isOn"), "false")
        await press("layout/children/2/text", "set", "Only here")
        hold("the page", said("Only here"), 2)
        hold("the other design is left", kept("single", ["layout", "children", 2, "text"]), .string("New"))
        hold("and they are alike no more", row("|alike") == nil, true)

        // Another design.
        await press("|kind", "set", "archived")
        hold("the archived one", [cell("|scope", "title"), cell("|example", "who")], ["A design, with one card now", "Barista"])
        hold("says other things", texts.map { $0.components(separatedBy: " | ")[1] }, ["Archived role", "{name}"])
        await press("|kind", "set", "single")
        hold("one that no card has", [cell("|scope", "title"), cell("|scope", "shown")], ["No card uses this design now", "A card gets it when its Status is single. It’s on the phone with Accountant’s details, so you can change it."])
        hold("so the page has it", [said("Accountant"), site.active?.places.held.map { _ in 1 } ?? 0], [2, 1])

        // The whole list, by its own name.
        let groups = memory.rows.values.filter { $0.cells.string("kind") == "group" }.compactMap { $0.cells.string("title") }
        hold("the list has a place of its own", groups.contains("The whole list"), true)
        await tap("Add a role")
        hold("a card by itself has its buttons back", row("|scope") == nil, true)
        hold("and says when it’s shown", [cell("card/when", "shown"), cell("card/when|value", "shown"), cell("card/when|is", "shown")], ["Only when…", "Can add", "Yes"])

        // The block they are all in. The list in its settings is longer than what the phone shows, and says why.
        site.editor.selectedPart = nil
        await rest(0.9)
        hold("nobody but whoever changed it saw it", said("Accountant"), 1)
        hold("how many there are", heading("kindWords"), "5 cards on the page now")
        hold("what can be done with it", ways, ["Move Up", "Move Down", "Duplicate", "Hide", "Delete"])
        hold("each by what it is on the phone, and why it is there or isn't", things, [
            "Accountant, Bar manager, Barista | 3 cards, one for each in “my roles”", "Add a role | When it can add", "Fixed income (grey) | Not showing: only when “Salary” is yes", "Add a photo"])
        UserDefaults.standard.set("", forKey: "ripul.sites.closedGroups")
        await rest()
        hold("what a heading says while it is shut", memory.rows.values.filter { !($0.cells.string("summary") ?? "").isEmpty }.map { "\($0.cells.string("title") ?? ""): \($0.cells.string("summary") ?? "")" }.sorted(), ["How it looks: One under another", "When it shows: Always"])

        // One that isn't on the page is, while it is changed.
        hold("it isn't there", said("Fixed income"), 0)
        await press("items/2")
        await rest()
        hold("and now it is", said("Fixed income"), 1)
        hold("with why it wasn't", [cell("|guest", "title"), cell("|guest", "shown")], ["Not on the page now", "It shows only when “Salary” is yes. You’re seeing it so you can change it."])
        hold("its texts", texts, ["Title | Fixed income", "Body | Paid the same each month"])
        await press("card/title", "set", "A salary")
        hold("changed where it is seen", said("A salary"), 1)
        site.editor.selectedPart = nil
        await rest(0.9)
        hold("and gone for everybody", said("A salary"), 0)
        hold("the others as they were", [said("Accountant"), said("Add a role"), said("Add a photo")], [1, 1, 1])

        // The way a card looks at other times.
        await press("items/3")
        await rest()
        hold("one that is there says nothing of it", row("|guest") == nil, true)
        await press("|look", "set", "done")
        await rest()
        hold("the look that is changed is the one drawn", [said("Photo added"), said("Add a photo")], [1, 0])
        hold("and it is said", cell("|guest", "title"), "It doesn’t look like this now")
        await press("|look", "set", "")
        await rest()
        hold("and back", [said("Photo added"), said("Add a photo")], [0, 1])

        // A block with nothing on the page, one that is hidden, and one in another that isn't there.
        await pick("b_banner")
        hold("nothing of it", [heading("kindWords"), "\(said("Payment failed"))"], ["No cards on the page now", "0"])
        await press("items/0")
        await rest()
        hold("and its card, to be changed", said("Payment failed"), 1)
        await pick("b_closed_words")
        hold("in a section that isn't there", said("We are closed today."), 1)
        hold("which is said", cell("|guest", "shown"), "“Closed for now”, which it’s in, isn’t there. You’re seeing it so you can change it.")
        await pick("b_closed")
        hold("the section's own reason", cell("|guest", "shown"), "It shows only when “Closed” is yes. You’re seeing it so you can change it.")
        await pick("b_roles")
        hold("both gone once something else is picked", [said("Payment failed"), said("We are closed today.")], [0, 0])
        site.editor.set(site.editor.selection!, ["hidden"], to: .bool(true), name: "Hide")
        await rest(0.9)
        hold("hidden, it is still there for whoever hid it", [said("Add a role"), said("Accountant")], [1, 1])
        hold("and it says so", [cell("|guest", "shown"), heading("kindWords")], ["It’s hidden. You’re seeing it so you can change it.", "Cards"])
        await pick("b_banner")
        hold("and for nobody else", said("Add a role"), 0)
        site.editor.undo()
        await rest(0.9)
        hold("as it was", said("Add a role"), 1)

        // A page's title that a list gives: a text like any other, with the list's value in it.
        UserDefaults.standard.set("h.from|h.looks|hiddenWords", forKey: "ripul.sites.closedGroups")
        if let page = site.pages.first(where: { $0.slug == "job" }) { site.show(page) }
        await rest(1.2)
        await tap("Tesco")
        let asItWas = site.editor.document.page("p_job")
        var record: [String: String]? { site.editor.document.page("p_job")?.object("masthead")?.object("record")?.compactMapValues(\.stringValue) }
        hold("the title is the list's, and so is what is under it", texts, ["Title | {job_name} | Shows “Tesco” here", "Subtitle | {how_many} | Shows “3 roles” here"])
        hold("it is what was tapped", site.seen?.touched, ["props", "title"])
        hold("and nobody says it isn't in the site", site.seen?.foreign, nil)
        hold("what is typed is told apart", standIn, ["What it says at other times", "Stand-in title", "Job settings", "Shows only until “the open job” has one"])
        hold("where it comes from", ["title", "shown", "help"].map { cell("record/querySlug", $0) }, ["List", "the open job", "It reads the one that was opened, or else the first."])
        hold("whose header it is", heading("kindWords"), "At the top of “Job settings”")

        // "If I wanted to have 'Tesco - accountant' as the hub title, I could not" (Peter, 28 December 2026).
        await press("|props/title", "set", "{job_name} – ")
        await press("|props/title", "insert")
        hold("each of its values with what it says", [cell("|value|job_name", "shown"), cell("|value|name", "shown"), cell("|value|rate", "shown")], ["Tesco", "Accountant", "£20.00"])
        await press("|value|name")
        hold("two of them, and words between", [said("Tesco – Accountant"), said("Tesco")], [1, 0])
        hold("said where it is changed", texts.first, "Title | {job_name} – {name} | Shows “Tesco – Accountant” here")
        hold("with the first of them kept for apps from before", record, ["querySlug": "job_open", "titleTemplate": "{job_name} – {name}", "titleColumn": "job_name", "subtitleColumn": "how_many"])
        hold("and the page's own title as it was", [site.editor.document.page("p_job")?.object("masthead")?.string("title"), site.editor.document.page("p_job")?.string("title")], ["Job settings", "Job settings"])
        await tap("Tesco – Accountant")
        hold("tapped again, it is the same text", site.seen?.touched, ["props", "title"])
        await press("|props/title", "tag", "1")
        await press("props/title|out")
        hold("one of them taken out", said("Tesco"), 1)
        hold("and nothing is left of it", site.editor.document.page("p_job")?["masthead"], asItWas?["masthead"])
        await press("|props/title", "set", "My job")
        hold("words of its own", [said("My job"), said("Tesco")], [1, 0])
        hold("are no new name for the page", site.editor.document.page("p_job")?.string("title"), "Job settings")
        site.editor.undo()
        await rest()

        // One that says nothing under its title, asked for a line there.
        site.editor.set(site.editor.selection!, ["props", "subtitle"], to: nil, name: "Remove Subtitle")
        await rest()
        await tap("Tesco")
        hold("no line under it", [said("3 roles"), texts.count], [0, 1])
        await press("h.says|props++", "add", "props/subtitle")
        hold("a value can go in it from the first", [cell("|props/subtitle", "kind"), cell("|props/subtitle", "title"), cell("|props/subtitle", "insert")], ["phrase", "Subtitle", "Insert"])
        await press("|props/subtitle", "insert")
        await press("|value|name")
        hold("and it is there", [said("Tesco"), said("Accountant") > 0 ? 1 : 0], [1, 1])
        hold("where it was put in", cell("|props/subtitle", "value"), "{name}")

        // With no list, what stood in is the title.
        await press("record/querySlug", "set", "")
        hold("typed after all", [said("Tesco"), said("Job settings")], [0, 1])
        hold("and then it is the title", texts, ["Title | Job settings"])
        hold("with nothing left of the list", site.editor.document.page("p_job")?.object("masthead")?["record"], nil)
        await press("h.from|props++", "add", "props/record")
        await press("props/record/querySlug", "set", "job_open")
        hold("given one again", record, ["querySlug": "job_open"])
        hold("it says what it said", said("Job settings"), 1)
        await press("|props/title", "insert")
        await press("|value|job_name")
        hold("until one of its values is in it", said("Job settings Tesco"), 1)
        await press("|props/title", "set", "{job_name}")
        hold("by itself", [said("Tesco"), said("Job settings")], [1, 0])
        hold("with what was typed to stand in for it", standIn[2], "Job settings")
        say("DESIGN \(failed == 0 ? "all is well" : "\(failed) failed")")
    }

    private func pick(_ id: String) async {
        site.editor.selection = SiteBlockRef(pageId: "p_roles", blockId: id)
        site.editor.selectedPart = nil
        await rest(1)
    }

    private func heading(_ name: String) -> String { panel?.head.string(name) ?? "none" }
    /// What is typed for a title that a list gives: the group it is in, what it is called, what is in its box and what is said of it.
    private var standIn: [String] {
        guard let row = row("|props/standInTitle") else { return ["none"] }
        let group = memory.rows.values.first { $0.cells.string("kind") == "group" && $0.cells.string("section") == row.cells.string("section") }
        return [group?.cells.string("title") ?? "no group"] + ["title", "value", "reads"].map { row.cells.string($0) ?? "?" }
    }
    private var ways: [String] { panel?.head["actions"]?.arrayValue?.compactMap { $0[["label"]]?.stringValue } ?? [] }
    private var panel: SiteSettings? {
        guard let ref = site.editor.selection, let block = site.editor.document.block(ref) else { return nil }
        return SiteSettings(ref: ref, block: block, item: site.editor.item, workspace: site, memory: memory)
    }
    /// The things in the block, as its settings list them.
    private var things: [String] {
        memory.rows.values.filter { $0.cells.string("kind") == "item" }.sorted { $0.key < $1.key }.map { row in
            let note = [row.cells.string("note"), row.cells.string("rule")].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
            return (row.cells.string("title") ?? "") + (row.cells.string("nameInk") == "mutedText" ? " (grey)" : "") + (note.isEmpty ? "" : " | \(note)")
        }
    }
}
