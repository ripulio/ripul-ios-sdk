#if os(iOS)
import XCTest
import UIKit
@testable import RipulAgentCore

@MainActor
final class NativeChatScrollActivityTests: XCTestCase {
    func testReturnButtonStaysHiddenAfterFingerLiftsUntilCoastEnds() async {
        let (window, scroller, handle, button) = makeList()
        defer { window.isHidden = true }
        XCTAssertTrue(button.isVisible)

        scroller.scrollViewWillBeginDragging(scroller)
        await nextTurn()
        XCTAssertFalse(button.isVisible)

        scroller.scrollViewDidEndDragging(scroller, willDecelerate: true)
        await nextTurn()
        XCTAssertFalse(button.isVisible, "Lifting the finger does not end a flick")

        scroller.scrollViewDidEndDecelerating(scroller)
        await nextTurn()
        XCTAssertTrue(button.isVisible)
        withExtendedLifetime(handle) {}
    }

    func testNoCoastAndRemovingTheListBothReleaseTheButton() async {
        let (window, scroller, handle, button) = makeList()
        defer { window.isHidden = true }

        scroller.scrollViewWillBeginDragging(scroller)
        await nextTurn()
        scroller.scrollViewDidEndDragging(scroller, willDecelerate: false)
        await nextTurn()
        XCTAssertTrue(button.isVisible)

        scroller.scrollViewWillBeginDragging(scroller)
        await nextTurn()
        XCTAssertFalse(button.isVisible)
        scroller.removeFromSuperview()
        await nextTurn()
        XCTAssertTrue(button.isVisible, "A removed scroller must not leave the shared button hidden")
        withExtendedLifetime(handle) {}
    }

    func testStatusBarScrollToTopAtTopDoesNotHideButton() async {
        let (window, scroller, handle, button) = makeList()
        defer { window.isHidden = true }
        scroller.contentOffset = .zero

        XCTAssertFalse(scroller.scrollViewShouldScrollToTop(scroller),
                       "UIKit skips scrollViewDidScrollToTop when already at top")
        await nextTurn()
        XCTAssertFalse(button.isScrolling)
        XCTAssertTrue(button.isVisible)
        withExtendedLifetime(handle) {}
    }

    func testStatusBarScrollToTopInterruptedOrMovedOutOfWindowReleasesButton() async throws {
        let (window, scroller, handle, button) = makeList()
        defer { window.isHidden = true }
        scroller.contentSize = CGSize(width: 390, height: 2400)
        scroller.contentOffset = CGPoint(x: 0, y: 600)

        // Interrupted mid-flight: no scrollViewDidScrollToTop arrives; watchdog clears isScrolling.
        XCTAssertTrue(scroller.scrollViewShouldScrollToTop(scroller))
        await nextTurn()
        XCTAssertTrue(button.isScrolling)
        scroller.contentOffset = CGPoint(x: 0, y: 240)
        scroller.scrollViewDidScroll(scroller)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertFalse(button.isScrolling, "Watchdog must clear isScrolling if scroll-to-top stops without delegate callback")
        XCTAssertTrue(button.isVisible)

        // Window detachment during scroll-to-top clears isScrolling immediately and keeps it clear on reattach.
        XCTAssertTrue(scroller.scrollViewShouldScrollToTop(scroller))
        await nextTurn()
        XCTAssertTrue(button.isScrolling)
        let parent = try XCTUnwrap(scroller.superview)
        scroller.removeFromSuperview()
        await nextTurn()
        XCTAssertFalse(button.isScrolling)
        parent.addSubview(scroller)
        await nextTurn()
        XCTAssertFalse(button.isScrolling)
        XCTAssertTrue(button.isVisible)
        withExtendedLifetime(handle) {}
    }

    func testHandleDeallocationMidScrollStillReleasesButton() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        let button = ScrollButtonModel()
        button.show = true
        do {
            let scroller = NativeChatListScroller()
            scroller.frame = window.bounds
            let handle = NativeChatListHandle()
            handle.onScrollActivityChanged = { button.isScrolling = $0 }
            scroller.handle = handle
            controller.view.addSubview(scroller)

            scroller.scrollViewWillBeginDragging(scroller)
            await nextTurn()
            XCTAssertTrue(button.isScrolling)
            scroller.removeFromSuperview()
            // `handle` and `scroller` deallocate immediately before the async false turn executes.
        }
        await nextTurn()
        XCTAssertFalse(button.isScrolling, "Deallocating the handle mid-scroll must still release the shared button")
        XCTAssertTrue(button.isVisible)
    }

    private func makeList() -> (UIWindow, NativeChatListScroller, NativeChatListHandle, ScrollButtonModel) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        let scroller = NativeChatListScroller()
        scroller.frame = window.bounds
        let handle = NativeChatListHandle()
        let button = ScrollButtonModel()
        button.show = true
        handle.onScrollActivityChanged = { button.isScrolling = $0 }
        scroller.handle = handle
        controller.view.addSubview(scroller)
        return (window, scroller, handle, button)
    }

    private func nextTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
#endif
