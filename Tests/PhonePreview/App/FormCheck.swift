import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulCmsCore
@testable import RipulSites

/// `-mode form [-site <path> -rows <path>] -page job -form edit_job [-with "name=Tesco;job_type=part_time"] -taps "Job title,Payday"`:
/// a form opened over a page, and a tap on each of those words: what comes up, in a picture of the phone and of the settings.
/// `-parts "Job type,Section 4"` picks them in the outline instead. `-outline 1`: a picture of that too, on a Mac.
///
/// `-walk 1`: every form of the site, opened in turn. Each part that the outline has of it is picked, and has to be outlined on the
/// phone where there is one; each name on it is tapped, and has to bring up its own box. `-only slug,slug` keeps to those, and `-part 0/4` to a share of them.
struct FormCheckView: View {
    @State private var workspace: SiteWorkspace?
    private let memories = SiteSettingsMemories()

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: "Playground", close: {}) { _, _ in } } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .preferredColorScheme(setting("dark").isEmpty ? .light : .dark)
        .task {
            UserDefaults.standard.removeObject(forKey: "ripul.sites.closedGroups")
            guard let made = await askedWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if let page = made.pages.first(where: { $0.slug == setting("page") }) { made.show(page); try? await Task.sleep(for: .seconds(1.2)) }
            if setting("walk").isEmpty { await one(made) } else { await walk(made) }
            say("END")
        }
    }

    // MARK: - One form

    private func one(_ made: SiteWorkspace) async {
        guard let phone = made.active, await open(setting("form"), on: phone, in: made) else { return say("none of \(setting("form"))") }
        shotOfPhone("form", phone)
        if let colour = setting("theme").split(separator: ">").last.map(String.init) { return await theme(made, phone, String(setting("theme").prefix { $0 != ">" }), colour) }
        for words in setting("taps").split(separator: ",").map(String.init) {
            guard let seen = phone.words().first(where: { $0.text.contains(words) && $0.isInSight }) else { say("none of \(words)"); continue }
            made.pick(at: CGPoint(x: seen.frame.midX, y: seen.frame.midY), on: phone)
            await shoot(words, made, phone)
        }
        for name in setting("parts").split(separator: ",").map(String.init) {
            guard let ref = made.openForm, let part = made.parts(of: ref).first(where: { $0.title == name }) else { say("none of a part called \(name)"); continue }
            (made.editor.selection, made.editor.selectedPart) = (ref, part.part)
            await shoot(name, made, phone)
        }
    }

    /// The simulator may be another Mac's: `-picture 1`.
    private func overTheConsole(_ name: String, _ phone: SitePhone) {
        guard let window = phone.glass?.window ?? phone.glass as? UIWindow else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).jpegData(withCompressionQuality: 0.8) { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        say("SHOT \(name)")
        let text = Array(picture.base64EncodedString())
        for from in stride(from: 0, to: text.count, by: 900) { say("PICTURE \(String(text[from..<min(from + 900, text.count)]))") }
    }

    /// `-theme "Tesco>warmPurple"`: that word tapped with the theme's tool in hand, the panel at its larger size, the word's
    /// colour changed, then its old colour everywhere, and all of it put back.
    private func theme(_ made: SiteWorkspace, _ phone: SitePhone, _ word: String, _ colour: String) async {
        made.use("theme")
        try? await Task.sleep(for: .seconds(1.5))
        guard let tool = made.tool as? SiteThemeTool, let studio = tool.studio, let seen = phone.words().filter({ $0.text == word && $0.isInSight }).max(by: { $0.frame.minY < $1.frame.minY }) else { return say("none of \(word)") }
        // `-first "68,300"`: something else tapped before it, in the phone's points. The panel begins at its top for each.
        let first = setting("first").split(separator: ",").compactMap { Double($0) }
        if first.count == 2 {
            tool.tapped(CGPoint(x: first[0], y: first[1]), on: phone, in: made)
            for _ in 0..<40 where studio.pick == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(2))
            say("THEME first \(studio.pick.map { "\($0)" } ?? "none")")
            overTheConsole("0-first", phone)
        }
        // Where the word itself was seen: a box says where all of it is.
        let ink = tool.lens(of: phone)?.picture?.pieces.first { $0.frame.height < 40 && $0.frame.intersects(seen.frame) }?.frame ?? seen.frame
        say("THEME \(word) in \(seen.frame.integral), seen at \(ink.integral)")
        tool.tapped(CGPoint(x: ink.midX, y: ink.midY), on: phone, in: made)
        if first.count == 2, let window = phone.glass?.window {
            @MainActor func scrollers(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers) }
            var was = ""
            for tick in 0..<60 {
                let low = scrollers(window).filter { $0.convert($0.bounds, to: window).minY > window.bounds.height * 0.5 && $0.bounds.width > 200 }
                let now = low.map { "\(Int($0.contentOffset.y)) of \(Int($0.contentSize.height)) in \(Int($0.bounds.height)) inset \(Int($0.adjustedContentInset.top))" }.joined(separator: " | ")
                if now != was { say("SCROLL \(tick * 25) ms \(studio.pick.map { "\($0)" } ?? "-"): \(now)"); was = now }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        for _ in 0..<40 where studio.pick == nil { try? await Task.sleep(for: .milliseconds(100)) }
        func step(_ name: String) async {
            try? await Task.sleep(for: .seconds(2))
            if setting("picture").isEmpty { shotOfApp("theme-\(name)"); shotOfPhone("theme-phone-\(name)", phone) } else { overTheConsole(name, phone) }
            let id = studio.scope?.item ?? "", now = studio.map
            say("THEME \(name): \(id) \(now.css(of: id) ?? "-") by \(now.path(from: id).joined(separator: " > ")), \(studio.reach), \(studio.scope?.colour?.id ?? "-") is \(now.colour(studio.scope?.colour?.id ?? "")?.css ?? "-"); choices \(studio.scope?.choices.map(\.id) ?? []), drifted \(studio.drifted?.name ?? "no"); pictures \(studio.seen.map { "\($0.sides.count) changed \($0.isChanged)" } ?? "none")")
        }
        await step("1-small")
        // `-press 36,532`: as a finger does, on the square of colour.
        let at = setting("press").split(separator: ",").compactMap { Double($0) }
        if at.count == 2, let window = phone.glass?.window {
            do { try await TouchSynthesizer.tap(at: CGPoint(x: at[0], y: at[1]), in: window) } catch { say("could not press: \(error)") }
            try? await Task.sleep(for: .milliseconds(600))
            say(studio.isOpen ? "ok      pressed, and it opened up" : "FAILED  pressed, and nothing opened")
        }
        studio.isOpen = true
        await step("2-large")
        if let to = studio.map.colour(colour) { studio.link(to: to) }
        await step("3-alone")
        studio.go(studio.scope?.choices.last ?? .item)
        await step("4-everywhere")
        // A shade of the colour itself, and then one that is another colour, which gets a name.
        studio.putBack()
        studio.paint("#0FAE8E")
        await step("4b-shade")
        studio.paint("#FF453A")
        await step("4c-drifted")
        studio.saveAsNew()
        await step("4d-named")
        studio.go(.item)
        await step("5-alone-again")
        studio.putBack()
        await step("6-back")
        made.editor.undo()
        await step("7-undone")
    }

    private func shoot(_ name: String, _ made: SiteWorkspace, _ phone: SitePhone) async {
        try? await Task.sleep(for: .seconds(1))
        let file = name.lowercased().replacing(" ", with: "-")
        shotOfApp("panel-\(file)")
        shotOfPhone("phone-\(file)", phone)
        say("FORM \(name): \(picked(made))")
    }

    private func picked(_ made: SiteWorkspace) -> String {
        guard let ref = made.editor.selection else { return "nothing" }
        let item = made.editor.item
        return (ref.form.map { "form \($0) / " } ?? "block / ") + (item.map { made.title(of: $0, in: ref) + " (" + SiteForm.written($0.path) + ")" } ?? made.title(of: ref))
    }

    /// Opened as a card would open it, with something in each of its boxes.
    private func open(_ slug: String, on phone: SitePhone, in made: SiteWorkspace) async -> Bool {
        guard let runtime = phone.places.runtime, let def = runtime.mutationDefs[slug] else { return false }
        let given = setting("with").split(separator: ";").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }.reduce(into: [String: CmsJSON]()) { if $1.count == 2 { $0[$1[0]] = .string($1[1]) } }
        let names = (def.action?.inputs ?? []).map(\.name)
        guard let spec = CmsRowFormSpec(.object(["mutationSlug": .string(slug), "values": .object(given.filter { names.contains($0.key) }.reduce(into: [:]) { $0[$1.key] = .string("{\($1.key)}") })])) else { return false }
        runtime.switchedForm = CmsRecordFormRequest(spec: spec, row: given)
        for _ in 0..<40 where phone.form?.slug != slug { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(500))
        return phone.form?.slug == slug
    }

    private func close(_ phone: SitePhone) async {
        guard let glass = phone.glass, let runtime = phone.places.runtime else { return }
        for id in runtime.formPages.keys { runtime.closeFormPage?(id, nil) }
        phone.layer.closeAll()
        (glass as? UIWindow)?.rootViewController?.dismiss(animated: false)
        for _ in 0..<30 where phone.form != nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(250))
    }

    // MARK: - All of them

    private func walk(_ made: SiteWorkspace) async {
        guard let phone = made.active else { return say("no phone") }
        let only = setting("only").split(separator: ",").map(String.init)
        var forms = 0, parts = 0, framed = 0, unframed: [String] = [], taps = 0, wrong: [String] = [], unopened: [String] = []
        let share = setting("part", "0/1").split(separator: "/").compactMap { Int($0) }
        for (index, form) in (made.editor.document.json["mutations"]?.arrayValue ?? []).compactMap(\.objectValue).enumerated() where index % share[1] == share[0] {
            guard let slug = form.string("slug"), only.isEmpty || only.contains(slug), let block = made.editor.document.form(slug), SiteForm.boxes(in: block).contains(where: { $0.bool("hidden") != true }) else { continue }
            guard await open(slug, on: phone, in: made) else { unopened.append(slug); await close(phone); continue }
            forms += 1
            let (began, partsWere, framedWere, tapsWere) = (Date(), parts, framed, taps)
            guard let ref = made.openForm else { unopened.append(slug); continue }
            for part in made.parts(of: ref) where part.canBePicked {
                (made.editor.selection, made.editor.selectedPart) = (ref, part.part)
                var frame: CGRect?
                for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(40)); frame = phone.frame(of: ref, part.part, in: block); if frame != nil { break } }
                parts += 1
                if frame != nil { framed += 1 } else { unframed.append("\(slug)/\(part.kind.rawValue) \(part.title)\(made.isAway(part, in: ref) ? " (away)" : "")") }
            }
            made.editor.selection = nil
            try? await Task.sleep(for: .milliseconds(200))
            // Each name that is in sight brings up its own box.
            let all = made.parts(of: ref), seen = phone.words().filter(\.isInSight)
            for part in all where part.kind == .box && part.path.count == 3 && !made.isAway(part, in: ref) {
                guard let word = seen.first(where: { SiteSight.letters($0.text) == SiteSight.letters(part.title) }), all.filter({ $0.title == part.title }).count == 1 else { continue }
                made.pick(at: CGPoint(x: word.frame.midX, y: word.frame.midY), on: phone)
                taps += 1
                // The title or a sum may say the same word: that is right too, as long as it is the word that was tapped.
                let isItsBox = made.editor.selectedPart?.path == part.path, isTheWord = made.seen?.touched != nil
                if made.editor.selection != ref || !isItsBox && !isTheWord { wrong.append("\(slug)/\(part.title) gave \(picked(made))") }
            }
            made.editor.selection = nil
            say("FORMED \(slug): \(framed - framedWere) of \(parts - partsWere) outlined, \(taps - tapsWere) tapped, \(Int(Date().timeIntervalSince(began) * 10)) tenths")
            await close(phone)
        }
        say("WALK \(forms) forms, \(parts) parts picked, \(framed) outlined; \(taps) names tapped, \(taps - wrong.count) right")
        say("UNOPENED \(unopened.joined(separator: ", "))")
        for line in unframed { say("UNFRAMED \(line)") }
        for line in wrong { say("WRONG \(line)") }
    }
}
