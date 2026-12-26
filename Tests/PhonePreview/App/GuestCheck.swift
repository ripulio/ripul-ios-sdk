#if !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulUI
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulSites

/// `-mode guest -cms … -key … -origin … [-hold landscapeRight] [-filled 1]`: a public site open in Sites under tabs of the
/// app's own, held as asked. It prints what each page of the site's app has for edges, against its phone's own, and who holds
/// each: on an iPhone Duo iOS lays an app out for the Duo, wherever in the screen that app is.
struct GuestCheckView: View {
    @State private var workspace: SiteWorkspace?

    var body: some View {
        TabView {
            Group {
                if let workspace { SiteWorkspaceView(workspace: workspace, name: "Playground", close: {}) { _, _ in } } else { ProgressView() }
            }
            .tabItem { Label("Sites", systemImage: "rectangle.3.group") }
            Color.clear.tabItem { Label("Elsewhere", systemImage: "ellipsis") }
        }
        .task {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: setting("hold", "portrait") == "portrait" ? .portrait : .landscapeRight))
            guard let made = await publicWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<150 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            made.isFilled = !setting("filled").isEmpty
            try? await Task.sleep(for: .seconds(4))
            guard let window = scene?.windows.first, let phone = made.active, let glass = phone.glass else { return say("no phone\nEND") }
            say("GUEST window \(window.bounds.size) safe \(short(window.safeAreaInsets)); phone \(phone.setup.name) \(phone.setup.size), on screen \(glass.convert(glass.bounds, to: window).integral)")
            var isRight = true
            let own = phone.setup.insets
            @MainActor func look(_ controller: UIViewController, _ depth: Int, _ isInside: Bool) {
                let isInside = isInside || controller.viewIfLoaded === glass.subviews.first
                if isInside, let view = controller.viewIfLoaded, view.window != nil {
                    let kind = String(describing: type(of: controller)).prefix(34), safe = view.safeAreaInsets
                    say("GUEST \(String(repeating: "  ", count: depth))\(kind) \(Int(view.bounds.width))x\(Int(view.bounds.height)) safe \(short(safe)) more \(short(controller.additionalSafeAreaInsets))")
                    if let tabs = controller as? UITabBarController { say("GUEST \(String(repeating: "  ", count: depth))bar \(glass.convert(tabs.tabBar.bounds, from: tabs.tabBar).integral) hidden \(tabs.tabBar.isHidden)") }
                    if abs(safe.left - own.left) > 1 || abs(safe.right - own.right) > 1 { isRight = false }
                }
                controller.children.forEach { look($0, isInside ? depth + 1 : 0, isInside) }
            }
            if let root = window.rootViewController { look(root, 0, false) }
            say("GUEST edges \(isRight ? "RIGHT" : "WRONG")\nEND")
            try? await Task.sleep(for: .seconds(8))
        }
    }

    private func short(_ insets: UIEdgeInsets) -> String { "\(Int(insets.top)),\(Int(insets.left)),\(Int(insets.bottom)),\(Int(insets.right))" }
}
#endif
