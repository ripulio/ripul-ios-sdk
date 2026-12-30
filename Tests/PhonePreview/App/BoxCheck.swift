import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode box`: a text with values among its words, typed in as a keyboard types, on the made-up jobs site (`JobsSite`).
/// Each letter goes to the site and comes back, as it does for a person, and after each step the site, the box and the
/// place to go on typing are held to what they should be.
struct BoxCheckView: View {
    @State private var workspace: SiteWorkspace?
    private let memories = SiteSettingsMemories()
    private static let shown = "ripul.sites.showsSettings"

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
            // One panel of settings, and it is this check's.
            let isShown = UserDefaults.standard.object(forKey: Self.shown)
            UserDefaults.standard.set(false, forKey: Self.shown)
            defer { UserDefaults.standard.set(isShown, forKey: Self.shown) }
            guard let made = await JobsSite.workspace() else { return say("no site\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await BoxCheck(made, memories).run()
            say("END")
        }
    }
}

@MainActor
private final class BoxCheck {
    private let site: SiteWorkspace, memories: SiteSettingsMemories
    private var failed = 0

    init(_ site: SiteWorkspace, _ memories: SiteSettingsMemories) { (self.site, self.memories) = (site, memories) }

    /// The row of the card's second text, by the end of its key.
    private let body = "children/1/text"
    /// A text of a design goes by its size.
    private let name = "Text"
    private var memory: SiteSettingsMemory { memories.of(site.editor.selection!, site.editor.item?.part) }
    /// The first text called this, as the site has it.
    private func text(_ name: String) -> String {
        guard let ref = site.editor.selection, let block = site.editor.document.block(ref), let phrase = phrase(name) else { return "?" }
        return CmsJSON.object(block)[phrase.path]?.stringValue ?? ""
    }
    private func phrase(_ name: String) -> SitePhrase? {
        site.editor.selection.flatMap { ref in site.editor.document.block(ref).flatMap { site.words(of: $0, ref).showing.first { $0.label == name } } }
    }
    private func box(_ name: String) -> SiteWordsView? {
        func find(_ view: UIView) -> SiteWordsView? {
            if let box = view as? SiteWordsView, box.accessibilityIdentifier == "Sites.phrase.\(name)" { return box }
            return view.subviews.lazy.compactMap(find).first
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).lazy.compactMap(find).first
    }
    private func row(_ end: String) -> SiteSettingRow? { memory.rows.first { $0.key.hasSuffix(end) }?.value }
    private func press(_ end: String, _ what: String = "press", _ to: String = "") async {
        guard let row = row(end) else { return hold("a row \(end)", "none", "one") }
        row.act(what, to)
        await rest()
    }
    /// Until what was changed has been round and is drawn.
    private func rest(_ time: Double = 0.45) async { try? await Task.sleep(for: .seconds(time)) }

    private func hold<Value: Equatable>(_ what: String, _ got: Value, _ wanted: Value) {
        if got == wanted { return say("BOX ok      \(what)") }
        failed += 1
        say("BOX FAILED  \(what): \(got), and not \(wanted)")
    }
    /// The site, what is heard of the box, and where its caret is, all at once.
    private func hold(_ what: String, _ kept: String, says: String, at place: Int?) {
        let box = box(name)
        hold("\(what): the site", text(name), kept)
        hold("\(what): the box", box?.template.text ?? "no box", kept)
        hold("\(what): its values by name", box?.accessibilityValue ?? "no box", says)
        if let place { hold("\(what): the place to go on", box?.selectedRange.location ?? -1, place) }
    }

    /// As a person does: the words are found on the page, and tapped where they are.
    private func tap(_ words: String) async {
        guard let phone = site.active else { return }
        for _ in 0..<60 where !phone.words().contains(where: { $0.text.contains(words) }) { try? await Task.sleep(for: .milliseconds(100)) }
        guard let seen = phone.words().first(where: { $0.text.contains(words) }) else { return hold(words, "not on the page", "there") }
        site.pick(at: CGPoint(x: seen.frame.midX, y: seen.frame.midY), on: phone)
        await rest(1)
    }

    private func onPage(_ words: String) -> Bool { site.active?.words().contains { $0.text == words } ?? false }

    func run() async {
        await tap("Team Member")
        guard let box = self.box(name) else { return hold("a box with tags", "none", "one") }
        hold("as it is", "{role_label}", says: "Role", at: nil)
        hold("a tag is one character", box.textStorage.length, 1)

        box.selectedRange = NSRange(location: 1, length: 0)
        await rest()
        for letter in " · " { box.insertText(String(letter)) }
        await rest()
        hold("words after a tag", "{role_label} · ", says: "Role · ", at: 4)

        // From the list.
        await press(body, "insert")
        hold("what the list says of pay", row("|value|pay")?.cells.string("shown") ?? "no row", "£1,103.20")
        hold("the colour is not in it", row("|value|color") == nil, true)
        await press("|value|pay")
        hold("chosen from the list", "{role_label} · {pay|£#,##0.00}", says: "Role · Pay", at: 5)
        hold("the list is put away", memory.choosing == nil, true)
        hold("and it is typed in still", self.box(name)?.isFirstResponder ?? false, true)
        hold("the page says it", onPage("Team Member · £1,103.20"), true)

        // Faster than the site comes back.
        for letter in " so far this month, before tax" { box.insertText(String(letter)) }
        await rest(0.8)
        hold("typed fast", "{role_label} · {pay|£#,##0.00} so far this month, before tax", says: "Role · Pay so far this month, before tax", at: 35)
        hold("in the same box", self.box(name) === box, true)

        // Undone a step at a time: the words, and then the value.
        site.editor.undo()
        await rest()
        hold("the words undone", "{role_label} · {pay|£#,##0.00}", says: "Role · Pay", at: 5)
        box.onUndo?(false)
        await rest()
        hold("and the value", "{role_label} · ", says: "Role · ", at: 4)

        // Typed out by hand.
        for letter in "{shifts} shifts" { box.insertText(String(letter)) }
        await rest()
        hold("braces typed by hand", "{role_label} · {shifts} shifts", says: "Role · Shifts shifts", at: 12)
        box.selectedRange = NSRange(location: 5, length: 0)
        box.deleteBackward()
        await rest()
        hold("one press takes a tag out", "{role_label} ·  shifts", says: "Role ·  shifts", at: 4)
        box.insertText("{shi")
        await rest()
        hold("half a name is words", "{role_label} · {shi shifts", says: "Role · {shi shifts", at: 8)
        for _ in 0..<4 { box.deleteBackward() }
        await rest()

        // Put in the middle, and in place of what was chosen.
        await press(body, "insert")
        await press("|value|hours")
        hold("in the middle of words", "{role_label} · {hours} shifts", says: "Role · Hours shifts", at: 5)
        box.selectedRange = NSRange(location: 6, length: 6)
        await rest()
        await press(body, "insert")
        await press("|value|last_shift")
        hold("in place of chosen words", "{role_label} · {hours} {last_shift|EEE d MMM, HH:mm}", says: "Role · Hours Last shift", at: 7)

        // One of them, by a tap on it.
        await tap("Barista")
        if let box = self.box(name) {
            let end = box.layoutManager.boundingRect(forGlyphRange: NSRange(location: 4, length: 1), in: box.textContainer)
            hold("a tap finds the tag under it", box.tag(at: CGPoint(x: end.midX, y: end.midY)), 1)
            hold("and beside them none", box.tag(at: CGPoint(x: end.maxX + 60, y: end.maxY + 40)), nil)
            box.onTag?(1)
            await rest()
            hold("the ways to write it, for the card that was tapped", ["", "#,##0", "#,##0.00", "£#,##0.00"].map { row("|way|\($0)")?.cells.string("title") ?? "-" }, ["31", "31", "31.00", "£31.00"])
            await press("|way|£#,##0.00")
            hold("written as money", text(name), "{role_label} · {hours|£#,##0.00} {last_shift|EEE d MMM, HH:mm}")
            hold("the other jobs", row("|each|1")?.cells.string("title") ?? "none", "KFC")
            await press("|out")
            hold("taken out", "{role_label} · {last_shift|EEE d MMM, HH:mm}", says: "Role · Last shift", at: nil)
        }

        // Letters that are put together are not words until they are done.
        if let box = self.box(name) {
            box.becomeFirstResponder()
            box.selectedRange = NSRange(location: box.textStorage.length, length: 0)
            await rest()
            let before = text(name)
            box.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
            await rest()
            hold("half of a word", text(name), before)
            box.unmarkText()
            await rest()
            hold("and all of it", text(name), before + "に")
            hold("what is copied is what the site has", box.written(in: NSRange(location: 0, length: 1)), "{role_label}")
            // What the keyboard asks before it puts a letter in.
            hold("return is no letter in a line", box.delegate?.textView?(box, shouldChangeTextIn: box.selectedRange, replacementText: "\n"), false)
            await rest()
            hold("it ends it", box.isFirstResponder, false)
            hold("and adds none", text(name), before + "に")
            await press(body, "insert")
            await press("|value|shifts")
            hold("with nobody typing it goes after the rest", text(name), before + "に {shifts}")
        }

        // One the list hasn't got.
        site.editor.set(site.editor.selection!, phrase(name)!.path, to: .string("{role_label} · {payy}"), name: "Misspell")
        await rest()
        hold("a value nobody has", self.box(name)?.accessibilityValue ?? "", "Role · payy")
        hold("is said under it", row(body)?.cells.string("warning") ?? memory.rows.values.compactMap { $0.cells.string("warning") }.first { !$0.isEmpty } ?? "", "Nothing in my job totals is called “payy”, so it shows nothing.")
        self.box(name)?.onTag?(1)
        await rest()
        await press("|value|pay")
        hold("and put right from the list", text(name), "{role_label} · {pay|£#,##0.00}")

        // A card with no list: only what is always there, and once it is typed in.
        await tap("How a shift is rounded")
        hold("words with no list", self.box("Body")?.accessibilityValue ?? "no box", "How a shift is rounded")
        func offer() -> String { memory.rows.values.first { $0.cells.string("phrase") == "Body" }?.cells.string("insert") ?? "?" }
        hold("say nothing of values", offer(), "")
        self.box("Body")?.becomeFirstResponder()
        await rest()
        hold("until they are typed in", offer(), "Insert")

        // The phone turns dark with it open. A tag is a picture, and is another one then.
        await tap("Team Member")
        let there = self.box(name)
        var pictures: [Data?] = []
        for look in [UIUserInterfaceStyle.light, .dark, .light] {
            there?.overrideUserInterfaceStyle = look
            await rest()
            let tag = there?.textStorage.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment
            pictures.append(tag?.image(forBounds: CGRect(x: 0, y: 0, width: 60, height: 18), textContainer: nil, characterIndex: 0)?.pngData())
        }
        there?.overrideUserInterfaceStyle = .unspecified
        hold("a tag in the dark", pictures.count == 3 && pictures[0] != nil && pictures[1] != pictures[0], true)
        hold("and in the light again", pictures.last == pictures.first, true)
        say("BOX \(failed == 0 ? "all is well" : "\(failed) failed")")
    }
}
