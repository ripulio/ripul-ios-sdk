import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode compare -kind buttons|boxes|<a question in a file> -site <file> [-out <folder>] [-empty 1] [-dark 1]`: every button of a site kept in a file, or every text box, as
/// the Sites editor's sheet has them (`SiteCompareView`): each look with how many have it, and each thing with its page or form.
///
/// With `-out`, a picture of each too, a list of them all as `<kind>.json`, and a picture of the sheet itself.
struct CompareCheckView: View {
    @State private var workspace: SiteWorkspace?

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: "Playground", close: {}) { _, _ in } } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .preferredColorScheme(setting("dark").isEmpty ? .light : .dark)
        .task {
            guard let made = await askedWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if !setting("dark").isEmpty { made.phones.forEach { $0.look = .dark }; try? await Task.sleep(for: .seconds(1)) }
            await read(made)
            say("END")
        }
    }

    private func read(_ made: SiteWorkspace) async {
        let finder = made.compare, began = CACurrentMediaTime()
        if let own = SiteQuestion.own.first(where: { $0.id == setting("kind") }) { finder.question = own } else if let own = try? JSONDecoder().decode(SiteQuestion.self, from: (try? Data(contentsOf: URL(fileURLWithPath: setting("kind")))) ?? Data()) { finder.question = own }
        finder.isFilled = setting("empty").isEmpty
        // The longest the screen stood still for one drawing.
        var worst = 0.0, last = CACurrentMediaTime()
        let watch = Task { @MainActor in while !Task.isCancelled { let now = CACurrentMediaTime(); worst = max(worst, now - last); last = now; try? await Task.sleep(for: .milliseconds(4)) } } // perf-ok: a check's own clock
        await finder.read(made)
        watch.cancel()
        let sheet = finder.sheet, took = CACurrentMediaTime() - began
        func called(_ thing: SiteThing) -> String { finder.names[thing.source] ?? thing.source }
        for group in sheet.groups { say("LOOK \(group.things.count) | \(group.title)\(group.isOdd ? " | odd" : "")\(group.like.map { " | " + $0 } ?? "")") }
        for name in sheet.names { say("NAME \(name.title) | \(name.groups.map { "\($0.title): \($0.things.map(called).joined(separator: ", "))" }.joined(separator: " | "))") }
        for group in sheet.groups { for thing in group.things { say("THING \(thing.id) | \(thing.title) | \(called(thing)) | \(group.title) | \(group.look.map(\.said).joined(separator: ", ")) \(group.look.map(\.id).filter { $0.contains("#") }.joined(separator: " "))\(finder.unopened.contains(thing.home.form ?? "") ? " | no page opens it" : "")") } }
        say(String(format: "COMPARE %@: %d on %d pages and %d forms, in %d looks; %d names in several; %.1f s, at most %.0f ms at a time", finder.question.id, sheet.count, sheet.pages, sheet.forms, sheet.groups.count, sheet.names.count, took, worst * 1000))
        guard !setting("out").isEmpty else { return }
        let folder = URL(fileURLWithPath: setting("out"))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var all: [[String: Any]] = []
        for group in sheet.groups {
            for thing in group.things {
                let file = "\(all.count).png"
                if let picture = finder.picture(thing.id)?.picture { try? picture.image.pngData()?.write(to: folder.appendingPathComponent(file)) }
                all.append(["id": thing.id, "place": called(thing), "path": SiteForm.written(thing.path), "title": thing.title, "look": group.title, "isOdd": group.isOdd, "isOpened": !finder.unopened.contains(thing.home.form ?? ""), "picture": file,
                            "said": group.look.map(\.said), "colours": group.look.map(\.id).filter { $0.contains("#") }])
            }
        }
        try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("\(finder.question.id).json"))
        // What an agent is told, and shown (`site_compare`): the odd ones out.
        var answer = SiteCompareAnswer(["site": "kept", "kind": finder.question.id, "look": "odd", "pictures": true]).said(finder)
        if let picture = answer.removeValue(forKey: "picture") as? String { try? Data(base64Encoded: picture)?.write(to: folder.appendingPathComponent("answer.jpg")) }
        try? JSONSerialization.data(withJSONObject: answer, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("answer.json"))
        made.sheet = .compare
        try? await Task.sleep(for: .seconds(2.5))
        shotOfApp("sheet", ofSheet: true)
    }
}
