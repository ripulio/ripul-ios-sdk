import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode panel -cms … -key … -origin … -out <folder> -kinds cards,agGrid [-dark 1]`: the editor with the first
/// block of each of those kinds picked, every group of its settings open, and a picture of each. `theme`: the theme editor.
struct PanelCheckView: View {
    @State private var workspace: SiteWorkspace?

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: "Playground", close: {}) { _, _ in } } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .preferredColorScheme(setting("dark").isEmpty ? .light : .dark)
        .task {
            UserDefaults.standard.set("frame|where", forKey: "ripul.sites.closedGroups")  // the two that start shut
            guard let made = await publicWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            for kind in setting("kinds").split(separator: ",").map(String.init) {
                if kind == "theme" { await theme(made); continue }
                guard let ref = first(kind, in: made.editor.document), let page = made.page(ref.pageId) else { say("none of \(kind)"); continue }
                made.open(page)
                try? await Task.sleep(for: .seconds(1.5))
                made.editor.selection = ref
                try? await Task.sleep(for: .seconds(1))
                shotOfApp("panel-\(kind)\(setting("dark").isEmpty ? "" : "-dark")")
                say("PANEL \(kind) \(made.title(of: ref))")
            }
            say("END")
        }
    }

    /// The theme editor before anything is picked, with a colour picked, that colour four ways, and what has changed once it has.
    private func theme(_ made: SiteWorkspace) async {
        made.use("theme")
        guard let studio = made.tools.lazy.compactMap({ $0 as? SiteThemeTool }).first?.studio, let page = made.pages.first else { return say("none of theme") }
        made.open(page)
        func shot(_ name: String, after seconds: Double, ofSheet: Bool = false) async {
            try? await Task.sleep(for: .seconds(seconds))
            shotOfApp("panel-theme-\(name)\(setting("dark").isEmpty ? "" : "-dark")", ofSheet: ofSheet)
        }
        await shot("0-start", after: 2)
        // A site may have no colour with a name, only what each part of it is.
        studio.take(studio.map.colour("primary") == nil ? .item("primary") : .colour("primary"))
        if studio.pick == nil { say("none of primary") }
        await shot("1-picked", after: 1.5)
        studio.sheet = .versions
        await shot("2-versions", after: 4, ofSheet: true)
        studio.sheet = nil
        try? await Task.sleep(for: .seconds(1))
        studio.paint("#C2410C")
        await shot("3-changed", after: 1.5)
        studio.sheet = .changes
        await shot("4-changes", after: 3, ofSheet: true)
        studio.sheet = nil
        try? await Task.sleep(for: .seconds(1))
        say("PANEL theme \(studio.changes.count) changed")
    }

    private func first(_ kind: String, in site: SiteDocument) -> SiteBlockRef? {
        for page in (site.json["pages"]?.arrayValue ?? []).compactMap({ $0.objectValue?.string("id") }) {
            var found: SiteBlockRef?
            site.walk(page) { _, blocks in
                found = found ?? blocks.lazy.compactMap(\.objectValue).first { $0.string("type") == kind }?.string("id").map { SiteBlockRef(pageId: page, blockId: $0) }
                return found == nil
            }
            if let found { return found }
        }
        return nil
    }
}

/// The app's own window, not a phone's, or what is up over it, into the folder given by `-out`. A Mac's sheet is a window
/// of its own.
@MainActor func shotOfApp(_ name: String, ofSheet: Bool = false) {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    guard var window: UIView = windows.filter({ $0.traitCollection[RipulPhoneTrait.self] == nil }).max(by: { $0.bounds.width < $1.bounds.width }) else { return }
    if ofSheet {
        var top = (window as? UIWindow)?.rootViewController?.presentedViewController
        while let next = top?.presentedViewController { top = next }
        guard let sheet = top?.viewIfLoaded else { return say("none of a sheet for \(name)") }
        window = sheet.window.flatMap { $0 === window ? nil : $0 } ?? sheet
    }
    let picture = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try? picture.write(to: URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("\(name).png"))
}
