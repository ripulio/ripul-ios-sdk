#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import RipulAgentCore
import RipulCmsUI

/// Editing a site in the app that is running it.
///
/// The draft is drawn in the app itself, so its sign-in, its rows and the parts only that app has are
/// all there. A bar over it holds what Sites has: a tap picks a block and brings up its settings, and
/// nothing is live until Publish. `RipulDevTools` starts it, in an app's dev build.
@MainActor
package final class SiteAppEditing {
    private let app: CmsSiteOverlay
    private let siteId: String
    private let server: SiteServer
    /// Told when it is over, with the site as people now see it if that was changed from here.
    private let ended: (CmsSiteSnapshot?) -> Void
    private var window: SiteAppWindow?
    private var marks: SitePhoneMarks?
    private var workspace: SiteWorkspace?

    package init(app: CmsSiteOverlay, siteId: String, server: SiteServer, ended: @escaping (CmsSiteSnapshot?) -> Void) {
        (self.app, self.siteId, self.server, self.ended) = (app, siteId, server, ended)
    }

    /// Open the site, or carry on with a draft of it, on the page the app is showing. `isShown` false
    /// keeps the bar back until `show`, while something is still over the page and has its taps.
    package func begin(with draft: SiteDraft? = nil, isShown: Bool = true) async throws {
        async let document = server.site(draft?.id ?? siteId)
        async let catalogue = SiteBlockCatalogue.bundled()
        let editor = SiteEditor(site: try await document, draft: draft, server: server)
        let next = SiteWorkspace(editor: editor, catalogue: await catalogue, clientConfig: CmsClientConfig(getToken: { nil }), app: app)
        guard let screen, let scene = screen.window?.windowScene else { throw SiteServerError.refused("The app isn't on screen.") }
        putAway()
        workspace = next
        let marks = SitePhoneMarks(phone: next.openApp(app), workspace: next)
        marks.attach(to: screen)
        self.marks = marks
        let window = SiteAppWindow(windowScene: scene)
        window.accessibilityIdentifier = "SiteAppBar.window"  // an agent may work the bar, as it may the app
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        let view = SiteWorkspaceView(workspace: next, name: next.editor.document.json.string("name") ?? "", close: { [weak self] in self?.end() }) { [weak self] _, draft in
            Task { try? await self?.begin(with: draft) }
        }
        let host = UIHostingController(rootView: view)
        host.view.backgroundColor = .clear
        window.installRoot(host)
        window.isHidden = !isShown
        self.window = window
    }

    package func show() { window?.isHidden = false }

    package func end() {
        guard let workspace else { return }
        let site = workspace.editor.changedLiveSite && workspace.editor.draft == nil ? workspace.drawnSite : nil
        putAway()
        ended(site)
    }

    private func putAway() {
        workspace?.use(nil)
        marks?.detach()
        marks = nil
        app.places.onPage = nil
        app.theme = nil
        window?.relinquishKey()
        window?.isHidden = true
        window = nil
        workspace = nil
    }

    /// What holds the app's own screens, and nothing that opens over them.
    private var screen: UIView? {
        var view = app.places.anyView
        while let up = view?.superview, !(up is UIWindow) { view = up }
        return view
    }
}

/// In front of the app, and in the way of nothing but the bar's own touches and those of what it opens.
final class SiteAppWindow: RipulChromeWindow {
    fileprivate let solid = NSHashTable<UIView>.weakObjects()

    /// What the app itself opens belongs in the app's window.
    override var acceptsPresentation: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        // A sheet or a menu of the bar's is not in the root view.
        guard let root = rootViewController?.view, hit.isDescendant(of: root) else { return hit }
        return solid.allObjects.contains { $0.window === self && $0.convert($0.bounds, to: self).contains(point) } ? hit : nil
    }
}

/// Behind each part of the bar that takes touches. Its place is asked for as a finger lands, so it is
/// right while the bar is being dragged.
struct SiteAppSolid: UIViewRepresentable {
    final class Mark: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            (window as? SiteAppWindow)?.solid.add(self)
        }
    }

    func makeUIView(context: Context) -> Mark { Mark() }
    func updateUIView(_ view: Mark, context: Context) {}
}
#endif
