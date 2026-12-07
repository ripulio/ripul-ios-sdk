#if os(iOS)
import SwiftUI
import UIKit

/// A spare place in the app's toolbar. The same counted question button lives
/// here or in its floating window; an empty slot takes no touches.
public struct WaitingOnYouToolbarSlot: View {
    private let frame: () -> CGRect?

    public init(frame: @escaping () -> CGRect?) { self.frame = frame }

    public var body: some View {
        if WaitingOnYouCentre.shared.offersButton, !WaitingOnYouCentre.shared.isPresented, let frame = frame() {
            Slot()
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
        }
    }

    private struct Slot: UIViewRepresentable {
        func makeUIView(context: Context) -> WaitingOnYouToolbarHost { WaitingOnYouToolbarHost() }
        func updateUIView(_ host: WaitingOnYouToolbarHost, context: Context) { host.placementChanged() }
    }
}

@MainActor
final class WaitingOnYouToolbarHost: UIView {
    private static let hosts = NSHashTable<WaitingOnYouToolbarHost>.weakObjects()
    private var testingSlot = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { Self.hosts.remove(self) } else { Self.hosts.add(self) }
        placementChanged()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placementChanged()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        placementChanged()
        window?.rootViewController?.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
            self?.placementChanged()
        }
    }

    func placementChanged() { WaitingOnYouFloatingButtonWindow.toolbarChanged() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self && !testingSlot ? nil : hit
    }

    static func available(for view: UIView, avoiding obstacles: [CGRect]) -> WaitingOnYouToolbarHost? {
        guard let scene = view.window?.windowScene, let app = RipulChrome.appWindow(in: scene) else { return nil }
        return hosts.allObjects.first { host in
            guard host.window === app, host.tintAdjustmentMode != .dimmed,
                  host.bounds.width >= 44, host.bounds.height >= 44 else { return false }
            let frame = host.convert(host.bounds, to: view)
            guard view.bounds.contains(frame), !obstacles.contains(where: { !$0.isEmpty && $0.intersects(frame) })
            else { return false }
            host.testingSlot = true
            defer { host.testingSlot = false }
            let point = host.convert(CGPoint(x: host.bounds.midX, y: host.bounds.midY), to: app)
            guard let hit = app.hitTest(point, with: nil) else { return false }
            return hit.isDescendant(of: host)
        }
    }
}
#endif
