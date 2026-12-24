#if os(iOS)
import UIKit

/// The same thing on two copies of a screen: a button on one phone, and that button on another, where it stands somewhere
/// else. A thing is known by what it says it is to VoiceOver and by which of those it is in its part of the page, never by
/// its place alone. Public API only, so a store build does it too.
@MainActor
package struct ScreenTwin {
    fileprivate let element: NSObject
    let id: String?
    let label: String
    let traits: UIAccessibilityTraits
    /// In the points of the phone it is on.
    package let frame: CGRect

    /// It takes words, and only one field at a time can.
    package var isField: Bool { element is UITextInput || (element as? UIView).map { $0.canBecomeFirstResponder && $0 is UIControl && $0 is UITextInput } ?? false }

    private func isLike(_ other: ScreenTwin) -> Bool {
        id == other.id && label == other.label && traits.subtracting(.selected) == other.traits.subtracting(.selected)
    }

    /// The smallest thing under a finger, and which it is of those like it in its part of the page.
    package static func under(_ point: CGPoint, on phone: UIView) -> (thing: ScreenTwin, place: Int)? {
        guard let hit = phone.hitTest(point, with: nil), !opensMenu(hit, in: phone) else { return nil }
        let all = things(in: part(of: hit, on: phone), on: phone)
        let here = all.filter { $0.frame.insetBy(dx: -1, dy: -1).contains(point) && !($0.label.isEmpty && $0.id == nil) }
        guard let thing = here.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
        return (thing, all.filter { $0.isLike(thing) }.firstIndex { $0.element === thing.element } ?? 0)
    }

    /// Its twin on another phone, in the part of the page that is at `point` there: the one that is as many along of those
    /// like it, or the nearest of them.
    package func twin(at point: CGPoint, place: Int, on phone: UIView) -> ScreenTwin? {
        // One that is off that phone's screen is still in its page.
        let within = CGPoint(x: min(max(point.x, 1), phone.bounds.width - 1), y: min(max(point.y, 1), phone.bounds.height - 1))
        guard let hit = phone.hitTest(within, with: nil) else { return nil }
        let alike = Self.things(in: Self.part(of: hit, on: phone), on: phone).filter { $0.isLike(self) }
        if alike.indices.contains(place) { return alike[place] }
        return alike.min { hypot($0.frame.midX - point.x, $0.frame.midY - point.y) < hypot($1.frame.midX - point.x, $1.frame.midY - point.y) }
    }

    /// Press it, as a pointer's click does.
    @discardableResult
    package func press() -> Bool {
        if let control = element as? UIControl, ScreenActuationEngine.actuateControl(control) { return true }
        return element.accessibilityActivate()
    }

    /// What is on a page is told where it is as the page is laid out, and not as it is scrolled (`CmsSectionContentViewportView`).
    /// Told now, it is found where it stands: by a press made on another phone, and by VoiceOver.
    package static func tellPlaces(on page: UIScrollView) {
        guard let sections = (page as? CmsSectionScrollView)?.contentViewport?.subviews else { return }
        UIView.performWithoutAnimation {
            for section in sections where !section.isHidden {
                let place = section.center
                section.center = CGPoint(x: place.x, y: place.y + 1)
                section.center = place
            }
        }
    }

    /// The page is drawn in parts, each by a view of its own: the one that draws what was hit, or the bar it is in. All of
    /// a phone would be a slow search, and full of things with the same name.
    private static func part(of hit: UIView, on phone: UIView) -> UIView {
        var view: UIView? = hit
        while let now = view, now !== phone {
            if now is UINavigationBar || now is UITabBar || now is UICollectionViewCell || ScreenElementFinder.isHostingView(now) { return now }
            view = now.superview
        }
        return phone
    }

    /// A menu opens on a finger, and on one phone at a time.
    private static func opensMenu(_ hit: UIView, in phone: UIView) -> Bool {
        var view: UIView? = hit
        while let now = view, now !== phone {
            if let control = now as? UIControl { return control.showsMenuAsPrimaryAction }
            view = now.superview
        }
        return false
    }

    /// From the top down, and from left to right.
    private static func things(in root: UIView, on phone: UIView) -> [ScreenTwin] {
        guard let screen = phone.window?.screen.coordinateSpace else { return [] }
        var found: [ScreenTwin] = [], seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 60, seen.count < 1500, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement {
                found.append(ScreenTwin(element: object, id: InspectedView.objectAccessibilityIdentifier(object), label: object.accessibilityLabel ?? "",
                                        traits: object.accessibilityTraits, frame: phone.convert(object.accessibilityFrame, from: screen)))
            }
            if let children = object.accessibilityElements as? [NSObject] {
                for child in children { visit(child, depth + 1) }
            } else {
                let count = object.accessibilityElementCount()
                if count > 0, count != NSNotFound { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            }
            if let view = object as? UIView { for child in view.subviews where !child.isHidden && child.alpha > 0.01 { visit(child, depth + 1) } }
        }
        visit(root, 0)
        return found.sorted { abs($0.frame.minY - $1.frame.minY) > 2 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
    }
}
#endif
