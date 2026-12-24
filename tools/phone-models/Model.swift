import SwiftUI
import UIKit

/// An iPhone's screen as an app meets it: its size, safe areas, corner, size classes and tab bar, held as `-hold` says
/// (portrait or landscapeRight). Printed once, by `measure.sh`.
@main struct ModelApp: App {
    var body: some Scene { WindowGroup { ModelView() } }
}

struct ModelView: View {
    var body: some View {
        TabView {
            ForEach(0..<5) { index in Color.clear.tabItem { Label("Tab \(index)", systemImage: "circle") } }
        }
        .task {
            let hold = UserDefaults.standard.string(forKey: "hold") ?? "portrait"
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            try? await Task.sleep(for: .seconds(1))
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: hold == "portrait" ? .portrait : .landscapeRight)) { print("MODEL refused \($0)") }
            try? await Task.sleep(for: .seconds(2.5))
            guard let window = scene.windows.first else { return }
            var bar = CGRect.null
            func look(_ view: UIView) {
                let kind = String(describing: type(of: view))
                if kind.contains("Platter"), kind.contains("TabBar") { bar = view.convert(view.bounds, to: window) }
                view.subviews.forEach(look)
            }
            look(window)
            let safe = window.safeAreaInsets, traits = window.traitCollection
            func n(_ value: CGFloat) -> String { String(format: "%g", (value * 100).rounded() / 100) }
            var regions = ""
            #if canImport(UIKit, _version: 9127.0.85)
            if #available(iOS 27.1, *) { regions = window.reservedRegions(kind: .occlusion).map { "\($0)" }.joined(separator: ";") }
            #endif
            let corner = (window.screen.value(forKey: "_displayCornerRadius") as? CGFloat) ?? 0
            print("MODEL \(hold) size \(n(window.bounds.width))x\(n(window.bounds.height)) safe \(n(safe.top)),\(n(safe.left)),\(n(safe.bottom)),\(n(safe.right)) corner \(n(corner))",
                  "classes \(traits.horizontalSizeClass == .regular ? "regular" : "compact")/\(traits.verticalSizeClass == .regular ? "regular" : "compact")",
                  "bar \(bar.isNull ? "none" : "\(n(bar.minX)),\(n(bar.minY)) \(n(bar.width))x\(n(bar.height))") regions [\(regions)]")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(0.5))
            exit(0)
        }
    }
}
