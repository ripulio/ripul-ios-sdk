#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulUI

/// How many rows the session list's `List` builds when its owner draws it again:
/// the ones on screen, not all of them. On Peter's Duo every redraw of the session
/// list built every row, about 200 a time, 15-21 times a minute while chats were
/// opened and closed ([PERFMIN] list.sessionRow, 16 November 2026).
///
/// The cause: a `List` row whose top is an `if` (here `RowDrag`, a modifier that
/// is one) makes the List build every row to count them, 300 of 300 here, while
/// the same row in a one-view container builds the 21 on screen.
@available(iOS 26.0, *)
@MainActor
final class GlassRichListRowBuildTests: XCTestCase {
    struct Item: Identifiable, Hashable { let id: String }
    final class Counter { var rows = 0 }

    /// Set up as the session list sets its list: rows that drag, in families.
    struct Host: View {
        let items: [Item]
        let counter: Counter
        let tick: Int

        var body: some View {
            GlassRichList(
                items: items,
                emptyState: nil,
                identifierPrefix: "RowBuildTest",
                activeToken: "\(tick)",
                onTap: { _ in },
                row: { item in
                    let _ = counter.rows += 1
                    Text(item.id).frame(height: 56)
                },
                swipe: { _ in Button("Archive") {} },
                rowMenu: { _ in Button("Open") {} }
            )
            .draggableRows(payload: { $0.id }, canDrop: { _, _ in true }, onDrop: { _, _ in })
            .groupedRows({ $0.id.hasSuffix("0") ? .top : nil }, joinsNext: { _ in false })
        }
    }

    private func render(_ view: some View, in window: UIWindow) {
        if let host = window.rootViewController as? UIHostingController<AnyView> {
            host.rootView = AnyView(view)
        } else {
            window.rootViewController = UIHostingController(rootView: AnyView(view))
            window.makeKeyAndVisible()
        }
        for _ in 0..<5 {
            window.rootViewController?.view.setNeedsLayout()
            window.rootViewController?.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func testRedrawBuildsOnlyTheRowsOnScreen() {
        let items = (0..<300).map { Item(id: "row-\($0)") }
        let counter = Counter()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        render(Host(items: items, counter: counter, tick: 0), in: window)
        let first = counter.rows
        counter.rows = 0
        render(Host(items: items, counter: counter, tick: 1), in: window)
        let again = counter.rows
        print("[ROWBUILD] first=\(first) again=\(again) of \(items.count)")
        window.isHidden = true
        // About fifteen rows fit; room for the List's own look-ahead.
        XCTAssertLessThan(first, 80)
        XCTAssertLessThan(again, 80)
    }
}
#endif
