import SwiftUI
import UIKit
@testable import RipulAgent
@testable import RipulSites

/// `-mode panel -cms … -key … -origin … -out <folder> -kinds cards,agGrid [-dark 1]`: the editor with the first
/// block of each of those kinds picked, every group of its settings open, and a picture of each.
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

/// The app's own window, not a phone's, into the folder given by `-out`.
@MainActor func shotOfApp(_ name: String) {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    guard let window = windows.filter({ $0.traitCollection[RipulPhoneTrait.self] == nil }).max(by: { $0.bounds.width < $1.bounds.width }) else { return }
    let picture = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try? picture.write(to: URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("\(name).png"))
}
