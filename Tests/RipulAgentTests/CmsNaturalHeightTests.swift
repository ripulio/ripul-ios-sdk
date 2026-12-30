import SwiftUI
import XCTest
@testable import RipulCmsUI

/// What stands on a page is as tall as it wants to be. A stack offered the height it asked for shares it out, and cards that could
/// make do with less were cut short with the room for them there (30 December 2026).
@MainActor
final class CmsNaturalHeightTests: XCTestCase {
    private final class Seen {
        var heights: [Int: CGFloat] = [:]
        var rows = Set<Int>()
    }

    /// A card with words in it: `own` is all of them, and it takes less, down to `least`, when that is what it is offered.
    private struct Words: Layout {
        let id: Int
        let own: CGFloat
        let least: CGFloat
        let seen: Seen

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            CGSize(width: proposal.width ?? 100, height: proposal.height.map { min(own, max(least, $0)) } ?? own)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            seen.heights[id] = bounds.height
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }

    /// The second needs more than an equal share, and can make do with a little less than all of it: that is the one that was cut.
    private static let cards: [(own: CGFloat, least: CGFloat)] = [(97, 60), (160, 140), (90, 60), (110, 70)]
    private static let own = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($0.offset, $0.element.own) })

    private func cards(_ seen: Seen) -> some View {
        ForEach(Self.cards.indices, id: \.self) { i in
            Words(id: i, own: Self.cards[i].own, least: Self.cards[i].least, seen: seen) { Color.clear }
        }
    }

    /// In a window, so that a scroll view lays its content out as it does in an app.
    private func show(_ view: some View, height: CGFloat = 700) {
        let size = CGSize(width: 370, height: height)
        #if os(macOS)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        #else
        let host = UIHostingController(rootView: view)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(origin: .zero, size: size))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        #endif
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        addTeardownBlock { @MainActor in
            #if os(macOS)
            window.close()
            #else
            window.isHidden = true
            #endif
        }
    }

    func testCardsOfferedAllTheyAskedForKeepTheirOwnHeights() {
        let total = Self.cards.map(\.own).reduce(0, +) + 12 * CGFloat(Self.cards.count - 1)
        let seen = Seen()
        show(CmsContentColumnLayout(stack: VStackLayout(alignment: .leading, spacing: 12)) { cards(seen) }.frame(height: total))
        XCTAssertEqual(seen.heights, Self.own)
        // The system's own stack cuts them, which is what this is for. Once it doesn't, neither is needed.
        let shared = Seen()
        show(VStack(alignment: .leading, spacing: 12) { cards(shared) }.frame(height: total))
        XCTAssertNotEqual(shared.heights, Self.own)
    }

    /// A page that slides over its header.
    private func page(@ViewBuilder _ list: @escaping () -> some View) -> some View {
        CmsTopScrollingView(signal: 0) {
            CmsPinnedLayers(frame: nil, resize: CmsPinnedResize(block: CmsBlock(id: "header", type: "cards", props: [:])),
                            viewportHeight: 700, tracker: CmsScrollTracker()) {
                Color.clear.frame(height: 200)
            } list: {
                list()
            }
        }
    }

    func testWhatSlidesOverAHeaderKeepsItsOwnHeights() {
        let seen = Seen()
        show(page { VStack(alignment: .leading, spacing: 12) { self.cards(seen) } })
        XCTAssertEqual(seen.heights, Self.own)
    }

    /// A long list there still makes only the rows near the screen.
    func testALongListOverAHeaderStaysLazy() {
        let seen = Seen()
        show(page {
            VStack(spacing: 12) {
                Color.clear.frame(height: 100)
                LazyVStack(spacing: 0) {
                    ForEach(0..<3000, id: \.self) { i in Color.clear.frame(height: 44).onAppear { seen.rows.insert(i) } }
                }
            }
        })
        XCTAssertGreaterThan(seen.rows.count, 5)
        XCTAssertLessThan(seen.rows.count, 200)
    }
}
