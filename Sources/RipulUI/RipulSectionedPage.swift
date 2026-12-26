#if canImport(UIKit)
import UIKit

/// A page that scrolls by its sections: they lie in a view of their own beside the scroll view, not in it.
@MainActor
package protocol RipulSectionedPage: UIScrollView {
    var sectionViews: [UIView] { get }
}

public protocol RipulAssociatedScrollViewHost: UIView {
    var ripulAssociatedScrollView: UIScrollView? { get }
}
#endif
