import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode boxes -site <file> [-rows <file>] [-out <folder>] [-empty 1] [-dark 1] [-only slug,slug]`: every text box of a site kept in a file, as the
/// Sites editor's sheet has them (`SiteBoxesView`): each look with how many have it, and each box with its form.
///
/// With `-out`, a picture of each box too, a list of them all as `boxes.json`, and pictures of the sheet itself.
struct BoxesCheckView: View {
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
        let finder = made.boxes, began = CACurrentMediaTime()
        finder.isFilled = setting("empty").isEmpty
        // The longest the screen stood still for one form.
        var worst = 0.0, last = CACurrentMediaTime()
        let watch = Task { @MainActor in while !Task.isCancelled { let now = CACurrentMediaTime(); worst = max(worst, now - last); last = now; try? await Task.sleep(for: .milliseconds(4)) } } // perf-ok: a check's own clock
        await finder.read(made)
        watch.cancel()
        let sheet = finder.sheet, took = CACurrentMediaTime() - began
        for group in sheet.groups { say("LOOK \(group.boxes.count) | \(group.title)\(group.isOdd ? " | odd" : "")\(group.like.map { " | " + $0 } ?? "")") }
        for name in sheet.names { say("NAME \(name.title) | \(name.groups.map { "\($0.title): \($0.boxes.map { finder.names[$0.form] ?? $0.form }.joined(separator: ", "))" }.joined(separator: " | "))") }
        for group in sheet.groups { for box in group.boxes { say("BOX \(box.id) | \(box.title) | \(finder.names[box.form] ?? box.form) | \(group.title)\(finder.unopened.contains(box.form) ? " | no page opens it" : "")") } }
        say(String(format: "BOXES %d on %d forms of %d, in %d looks; %d names in several; %.1f s, at most %.0f ms at a time", sheet.count, sheet.forms, made.editor.document.forms.count, sheet.groups.count, sheet.names.count, took, worst * 1000))
        guard !setting("out").isEmpty else { return }
        let folder = URL(fileURLWithPath: setting("out"))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var all: [[String: Any]] = []
        for group in sheet.groups {
            for box in group.boxes {
                let file = box.id.replacingOccurrences(of: "/props/inputs/", with: "-").replacingOccurrences(of: "/", with: "-") + ".png"
                if let picture = finder.picture(box.id)?.picture { try? picture.image.pngData()?.write(to: folder.appendingPathComponent(file)) }
                all.append(["form": box.form, "formName": finder.names[box.form] ?? box.form, "path": SiteForm.written(box.path), "title": box.title, "look": group.title, "isOdd": group.isOdd, "isOpened": !finder.unopened.contains(box.form), "picture": file,
                            "typed": ["size": box.look.typed.size, "weight": box.look.typed.weight, "ink": box.look.typed.ink]])
            }
        }
        try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("boxes.json"))
        // What an agent is told, and shown (`site_text_boxes`): the odd ones out.
        var answer = SiteBoxAnswer(["site": "kept", "look": "odd", "pictures": true]).said(finder)
        if let picture = answer.removeValue(forKey: "picture") as? String { try? Data(base64Encoded: picture)?.write(to: folder.appendingPathComponent("answer.jpg")) }
        try? JSONSerialization.data(withJSONObject: answer, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("answer.json"))
        made.sheet = .boxes
        try? await Task.sleep(for: .seconds(2.5))
        shotOfApp("sheet", ofSheet: true)
    }
}
