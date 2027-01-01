#if os(iOS)
import ObjectiveC
import SwiftUI
import UIKit

/// A light clock and battery over a band. UIKit asks its way down from the outermost controller, and SwiftUI's answer with whichever
/// controller they made last, or from a bar that has no background here. So the outermost one is made to ask the page in front first.
///
/// On iOS 27 a page can say it to SwiftUI itself (`toolbarColorScheme(_:for: .statusBar)`), and it was asked so until 26 December 2026. It
/// isn't enough: `preferredColorScheme` further out wins, and a page that slides in, or changes once it is there, may not be asked again. WAC
/// Next, which holds the light look, had a black clock on every purple header.
struct CmsMastheadClock: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Light { Light() }
    func updateUIViewController(_ controller: Light, context: Context) {}

    /// In a cover that its page shows through. UIKit asks a cover in the page's place, and this one has nothing to say: the page below
    /// it goes on saying.
    struct OfPageBelow: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> Cover { Cover() }
        func updateUIViewController(_ controller: Cover, context: Context) {}
    }

    final class Cover: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            Light.keepsPageBelow(cmsOutermost)
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    final class Light: UIViewController {
        /// The ones on screen, or on their way to it.
        private static let all = NSHashTable<Light>.weakObjects()
        /// The covers that a page shows through.
        private static let covers = NSHashTable<UIViewController>.weakObjects()
        /// The side drawers that are open, each with the screen it is over: one that has closed no longer knows.
        private static let drawers = NSMapTable<UIViewController, UIViewController>.weakToWeakObjects()
        private weak var asked: UIViewController?

        /// An open drawer puts its light glass under the clock, with the header still beside it under the battery. Left to itself, iOS 26
        /// draws each end of the bar for what is under that end; before it the whole bar was one colour, so the header's stays.
        override var preferredStatusBarStyle: UIStatusBarStyle {
            guard #available(iOS 26, *) else { return .lightContent }
            let open = Self.drawers.objectEnumerator()?.allObjects as? [UIViewController] ?? [], screen = cmsOutermost
            return open.contains { $0 === screen } ? .default : .lightContent
        }

        static func opened(_ drawer: UIViewController) {
            let screen = drawer.cmsOutermost
            drawers.setObject(screen, forKey: drawer)
            screen.setNeedsStatusBarAppearanceUpdate()
        }

        static func closed(_ drawer: UIViewController) {
            let screen = drawers.object(forKey: drawer)
            drawers.removeObject(forKey: drawer)
            screen?.setNeedsStatusBarAppearanceUpdate()
        }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            Self.all.add(self)
            asked = cmsOutermost
            Self.asksPageInFront(cmsOutermost)
            setNeedsStatusBarAppearanceUpdate()
        }

        /// Until now the page that was leaving may have been in front.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setNeedsStatusBarAppearanceUpdate()
        }

        /// Where no page with a band takes its place, as after signing out, nobody else would ask again.
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            gone()
        }

        /// On iOS 18 it is still among its parent's as it disappears, which answers with whichever it was given last: this one, on the
        /// white page after an app's splash. So once more when it has been taken out.
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { gone() }
        }

        private func gone() {
            Self.all.remove(self)
            asked?.setNeedsStatusBarAppearanceUpdate()
        }

        static func isLight(on screen: UIViewController) -> Bool { all.allObjects.contains { $0.isInFront(of: screen) } }

        static func keepsPageBelow(_ cover: UIViewController) {
            covers.add(cover)
            asksPageInFront(cover)
        }

        private static func inFront(of outer: UIViewController) -> Light? {
            if let one = all.allObjects.first(where: { $0.isInFront(of: outer) }) { return one }
            return covers.contains(outer) ? outer.presentingViewController.flatMap { inFront(of: $0.cmsOutermost) } : nil
        }

        /// Whether its page is the one on top in the tab that is chosen, and reaches the top of `outer` from side to side: not a
        /// site shown in part of a screen. UIKit asks before the pages have changed places, so what is drawn doesn't say.
        private func isInFront(of outer: UIViewController) -> Bool {
            var child: UIViewController = self, page = parent
            while child !== outer {
                guard let next = child.parent else { return false }
                if let tabs = next as? UITabBarController, tabs.selectedViewController !== child { return false }
                if let stack = next as? UINavigationController {
                    if stack.topViewController !== child { return false }
                    page = child
                }
                child = next
            }
            guard let page = page?.viewIfLoaded, let screen = outer.viewIfLoaded, page.bounds.width >= screen.bounds.width else { return false }
            return page.window == nil || page.convert(CGPoint.zero, to: screen).y <= 0
        }

        /// This one controller's answer to UIKit's `childForStatusBarStyle`; no other's changes.
        private static func asksPageInFront(_ outer: UIViewController) {
            guard let base: AnyClass = object_getClass(outer) else { return }
            let prefix = "CmsPageInFront_", name = NSStringFromClass(base)
            guard !name.hasPrefix(prefix) else { return }
            if let made = objc_lookUpClass(prefix + name) ?? subclass(of: base, named: prefix + name) { object_setClass(outer, made) }
        }

        private static func subclass(of base: AnyClass, named name: String) -> AnyClass? {
            let asked = #selector(getter: UIViewController.childForStatusBarStyle)
            guard let method = class_getInstanceMethod(base, asked), let made = objc_allocateClassPair(base, name, 0) else { return nil }
            typealias Ask = @convention(c) (AnyObject, Selector) -> UIViewController?
            let before = unsafeBitCast(method_getImplementation(method), to: Ask.self)
            let now: @convention(block) (UIViewController) -> UIViewController? = { outer in
                MainActor.assumeIsolated { inFront(of: outer) } ?? before(outer, asked)
            }
            class_addMethod(made, asked, imp_implementationWithBlock(now), method_getTypeEncoding(method))
            objc_registerClassPair(made)
            return made
        }
    }
}

package extension UIViewController {
    /// Whether the page in front of this app's screen has a light clock: for a phone that is drawn, clock and all.
    var cmsHasLightClock: Bool { CmsMastheadClock.Light.isLight(on: self) }
}

private extension UIViewController {
    var cmsOutermost: UIViewController {
        var top: UIViewController = self
        while let next = top.parent { top = next }
        return top
    }
}

extension View {
    /// What a full-screen cover shows over its page, which goes on showing through it, clock and all.
    func cmsSeeThroughCover() -> some View {
        presentationBackground(.clear).background { CmsMastheadClock.OfPageBelow().frame(width: 0, height: 0) }
    }
}

public extension View {
    /// A white clock, signal and battery while this is the page in front: for a screen of an app's own that is dark at the top, such as
    /// its splash, beside a site's pages. Whatever look the app holds, and on every iOS.
    func cmsLightClock() -> some View {
        background { CmsMastheadClock().frame(width: 0, height: 0) }
    }
}
#endif
