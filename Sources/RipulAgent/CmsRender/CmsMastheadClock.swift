#if os(iOS)
import ObjectiveC
import SwiftUI
import UIKit

/// A light clock and battery over a band, before iOS 27 gave a page a say in them. UIKit asks its way down from the outermost
/// controller, and SwiftUI's answer with whichever controller they made last, or from a bar that has no background here. So the
/// outermost one is made to ask the page in front first.
struct CmsMastheadClock: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Light { Light() }
    func updateUIViewController(_ controller: Light, context: Context) {}

    final class Light: UIViewController {
        /// The ones on screen, or on their way to it.
        private static let all = NSHashTable<Light>.weakObjects()
        private weak var asked: UIViewController?

        override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            Self.all.add(self)
            asked = outermost
            Self.asksPageInFront(outermost)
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
            Self.all.remove(self)
            asked?.setNeedsStatusBarAppearanceUpdate()
        }

        private var outermost: UIViewController {
            var top: UIViewController = self
            while let next = top.parent { top = next }
            return top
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
                MainActor.assumeIsolated { all.allObjects.first { $0.isInFront(of: outer) } } ?? before(outer, asked)
            }
            class_addMethod(made, asked, imp_implementationWithBlock(now), method_getTypeEncoding(method))
            objc_registerClassPair(made)
            return made
        }
    }
}
#endif
