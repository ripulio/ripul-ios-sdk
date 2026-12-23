#if canImport(UIKit) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// The window's content, held at its size, size classes and appearance while the scene is in
/// the background (`NativeChatPerformance.sceneSizeHold`; plan 1b′ in
/// `docs/plans/agents-split-container.md`).
///
/// iOS takes the app switcher's pictures by laying the window out at other sizes and in the
/// other appearance while the app is away. Each reached SwiftUI: a trace of one 10 s background
/// period on the open Duo spent 470 ms in hosting layout and 190 ms in `viewWillTransition` for
/// them (obs_mwrn9n38), and every return laid the screen out again from those sizes
/// (`[HOSTTIME] pose 678x466`, then `pose 669x951 busy=303-338`, Peter's Duo, 22 November
/// 2026). Here only this container takes the snapshot sizes; its hosted content keeps the frame
/// and traits it had, and gets the real ones once when the scene is active again (nothing, if
/// they never changed).
///
/// The switcher's pictures then show the content at its kept size: the same pose is right, and
/// another pose's picture is the kept layout cut to fit.
private struct HeldRoot<Root: View>: View {
    let content: Root
    let environment: EnvironmentValues
    let colorScheme: ColorScheme

    var body: some View {
        content
            .environment(\.self, environment)
            .environment(\.colorScheme, colorScheme)
    }
}

public struct ActiveSceneSizeHold<Content: View>: UIViewControllerRepresentable {
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public func makeUIViewController(context: Context) -> Controller {
        Controller(content: content, environment: context.environment)
    }

    public func updateUIViewController(_ controller: Controller, context: Context) {
        controller.setRoot(content, environment: context.environment)
    }

    public final class Controller: UIViewController {
        private let host: UIHostingController<HeldRoot<Content>>
        /// The scene is in the background: the content keeps its frame and traits. Not while only
        /// inactive: in Split View or Slide Over Ripul stays on screen without focus, and a resize
        /// then must reach it (an upright window drawn at the landscape layout, the bottom third
        /// black; the stage-1 agent, 23 November 2026).
        private var held = false
        /// The newest root given while held, and its environment. Each is applied at once, under
        /// the appearance the hold began with, so the snapshots' light/dark pass draws nothing;
        /// on return it is given again only if the appearance really changed. Holding the roots
        /// until the return moved the shell's own re-render on going away (`root=y` with
        /// `sizes=0` on every return) into the return: about a 220 ms block between foreground
        /// and active on the Test iPhone 12 (stage-1 agent, obs_mwskhfw4, 24 November 2026).
        private var latestHeld: (content: Content, environment: EnvironmentValues)?
        private var colorScheme: ColorScheme
        private var heldColorScheme: ColorScheme = .light
        #if DEBUG
        private var rootsWhileHeld = 0
        #endif
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        #if DEBUG
        private var heldAt: CFTimeInterval = 0
        private var sizesWhileHeld = 0
        #endif

        init(content: Content, environment: EnvironmentValues) {
            self.colorScheme = environment.colorScheme
            self.host = UIHostingController(
                rootView: HeldRoot(content: content, environment: environment, colorScheme: environment.colorScheme)
            )
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override public func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = nil
            addChild(host)
            host.view.backgroundColor = nil
            host.view.translatesAutoresizingMaskIntoConstraints = true
            host.view.autoresizingMask = []
            host.view.frame = view.bounds
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }

        private weak var observedScene: UIWindowScene?

        override public func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            guard let scene = view.window?.windowScene, scene !== observedScene else { return }
            observedScene = scene
            observers.forEach(NotificationCenter.default.removeObserver)
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: scene, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.hold() }
                },
                center.addObserver(forName: UIScene.willEnterForegroundNotification, object: scene, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.release() }
                },
                // A backstop, should a return come without the foreground notice.
                center.addObserver(forName: UIScene.didActivateNotification, object: scene, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.release() }
                },
            ]
            if scene.activationState == .background { hold() } else { release() }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        func setRoot(_ content: Content, environment: EnvironmentValues) {
            self.colorScheme = environment.colorScheme
            if held {
                latestHeld = (content, environment)
                host.rootView = HeldRoot(content: content, environment: environment, colorScheme: heldColorScheme)
                #if DEBUG
                rootsWhileHeld += 1
                #endif
                return
            }
            latestHeld = nil
            host.rootView = HeldRoot(content: content, environment: environment, colorScheme: environment.colorScheme)
        }

        private func hold() {
            // Never while the scene is in the foreground, active or not: only a scene in the
            // background is held (a launch onto the screen releases in `viewIsAppearing`).
            guard !held, observedScene?.activationState == .background else { return }
            held = true
            heldColorScheme = colorScheme
            // Kept as they are: the snapshots' other size classes and appearance would each
            // redraw the screen.
            let traits = host.traitCollection
            host.traitOverrides.horizontalSizeClass = traits.horizontalSizeClass
            host.traitOverrides.verticalSizeClass = traits.verticalSizeClass
            host.traitOverrides.userInterfaceStyle = traits.userInterfaceStyle
            #if DEBUG
            heldAt = CACurrentMediaTime()
            sizesWhileHeld = 0
            rootsWhileHeld = 0
            PerfJournal.appendMeasurement(String(format: "[SIZEHOLD] held %.0fx%.0f",
                                                 host.view.bounds.width, host.view.bounds.height))
            #endif
        }

        private func release() {
            guard held else { return }
            held = false
            host.traitOverrides.remove(UITraitHorizontalSizeClass.self)
            host.traitOverrides.remove(UITraitVerticalSizeClass.self)
            host.traitOverrides.remove(UITraitUserInterfaceStyle.self)
            #if DEBUG
            let kept = host.view.bounds.size
            PerfJournal.appendMeasurement(String(format: "[SIZEHOLD] released after %.1fs kept=%.0fx%.0f now=%.0fx%.0f sizes=%d roots=%d appearanceChanged=%@",
                                                 CACurrentMediaTime() - heldAt, kept.width, kept.height,
                                                 view.bounds.width, view.bounds.height, sizesWhileHeld,
                                                 rootsWhileHeld,
                                                 latestHeld.map { $0.environment.colorScheme != heldColorScheme ? "y" : "n" } ?? "n"))
            #endif
            if let latest = latestHeld, latest.environment.colorScheme != heldColorScheme {
                host.rootView = HeldRoot(content: latest.content, environment: latest.environment, colorScheme: latest.environment.colorScheme)
            }
            latestHeld = nil
            view.setNeedsLayout()
        }

        override public func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            // Not passed on while held: the hosted content would lay out for the snapshot.
            if held {
                #if DEBUG
                sizesWhileHeld += 1
                #endif
                return
            }
            super.viewWillTransition(to: size, with: coordinator)
        }

        override public func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !held else { return }
            let bounds = CGRect(origin: .zero, size: view.bounds.size)
            if host.view.bounds != bounds { host.view.bounds = bounds }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            if host.view.center != center { host.view.center = center }
        }
    }
}
#endif
