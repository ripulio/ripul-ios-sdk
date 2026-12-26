import XCTest
import MarkdownUI
#if os(macOS)
import AppKit
import SwiftUI
#elseif canImport(UIKit)
import UIKit
import SwiftUI
#endif
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI

final class NativeChatMarkdownTests: XCTestCase {
    func testReferenceLinkResolvesAcrossCodeBlock() {
        let html = NativeChatMarkdownDocument.parse("""
        Read [the guide][guide].

        ```swift
        let answer = 42
        ```

        [guide]: https://example.com/guide
        """).renderHTML()
        XCTAssertTrue(html.contains("href=\"https://example.com/guide\""))
        XCTAssertTrue(html.contains("language-swift"))
        XCTAssertFalse(html.contains("[guide]"))
    }

    func testLongFenceKeepsShorterFenceInCode() {
        let html = NativeChatMarkdownDocument.parse("""
        ````markdown
        ```swift
        let answer = 42
        ```
        ````
        """).renderHTML()
        XCTAssertEqual(html.components(separatedBy: "<pre>").count - 1, 1)
        XCTAssertTrue(html.contains("```swift\nlet answer = 42\n```"))
        XCTAssertTrue(html.contains("language-markdown"))
    }

    func testTildeFenceStaysInsideQuote() {
        let html = NativeChatMarkdownDocument.parse("""
        > Example
        >
        > ~~~swift
        > let answer = 42
        > ~~~
        """).renderHTML()
        XCTAssertTrue(html.contains("<blockquote>"))
        XCTAssertTrue(html.contains("language-swift"))
        XCTAssertTrue(html.contains("</code></pre>\n</blockquote>"))
    }

    func testCodeDoesNotBreakOrderedListNumbering() {
        let html = NativeChatMarkdownDocument.parse("""
        3. First

           ```swift
           let answer = 42
           ```

        4. Second
        """).renderHTML()
        XCTAssertTrue(html.contains("<ol start=\"3\">"))
        XCTAssertEqual(html.components(separatedBy: "<ol").count - 1, 1)
        XCTAssertEqual(html.components(separatedBy: "<li>").count - 1, 2)
        XCTAssertTrue(html.contains("</code></pre>\n</li>"))
    }

    func testOpenFenceCanGrowWithoutExposingFenceMarkers() {
        for suffix in ["", "42", "42\nprint(answer)"] {
            let html = NativeChatMarkdownDocument.parse("```swift\nlet answer = " + suffix).renderHTML()
            XCTAssertTrue(html.contains("language-swift"))
            XCTAssertFalse(html.contains("```"))
            XCTAssertTrue(html.contains("let answer = " + suffix))
        }
    }

    func testTablesKeepInlineFormattingAndAlignment() {
        let document = NativeChatMarkdownDocument.parse("""
        | Name | Count |
        | :--- | ---: |
        | **Ready** | `42` |
        """)
        // Verify the tree consumed by SwiftUI, including column alignment and
        // inline formatting, without routing it through an HTML serializer.
        XCTAssertEqual(document, MarkdownContent {
            TextTable {
                TextTableColumn<Int>(alignment: .leading, title: "Name") { _ in Strong("Ready") }
                TextTableColumn<Int>(alignment: .trailing, title: "Count") { _ in Code("42") }
            } rows: {
                TextTableRow(0)
            }
        })
    }

    func testMathPrepareFastPathAndReferenceDefinitions() {
        let loneDollar = "Cost is $50 in total"
        XCTAssertEqual(NativeMarkdownMath.prepare(loneDollar), loneDollar)

        let shellAndRef = "Cost is $50 on $PATH\n[guide]: https://example.com/$1\n    let $x = $y"
        XCTAssertEqual(NativeMarkdownMath.prepare(shellAndRef), shellAndRef)

        let refAndIndented = """
        [math-ref]: https://example.com?a=$x_1$&b=$y_2$
            let code = "$a_1$ + $b_2$"
        Inline $x_1 + y_1$ and \\(z_2\\) and \\[w^2\\].
        """
        let prepared = NativeMarkdownMath.prepare(refAndIndented)
        XCTAssertTrue(prepared.contains("[math-ref]: https://example.com?a=$x_1$&b=$y_2$"))
        XCTAssertTrue(prepared.contains("    let code = \"$a_1$ + $b_2$\""))
        XCTAssertEqual(prepared.components(separatedBy: "ripul-math:").count - 1, 3)

        let loneShell = "export PATH=$HOME/bin\necho $?"
        XCTAssertEqual(NativeMarkdownMath.prepare(loneShell), loneShell)
    }

    func testCodeBlockSliceLinesPicksWidestProbeWithoutFullCopy() {
        let sample = (1...120).map { i in
            i == 42 ? String(repeating: "x", count: 96) : "line \(i)"
        }.joined(separator: "\n")
        let sliced = NativeToolCodeBlock.sliceLines(sample, maxLines: 80, collectPrefix: false)
        XCTAssertEqual(sliced.totalLines, 120)
        XCTAssertTrue(sliced.prefixLines.isEmpty)
        XCTAssertEqual(sliced.widthProbe, String(repeating: "x", count: 96))
    }

    #if os(macOS)
    @MainActor
    func testWideTablesAndCodeScrollInsideNarrowMessage() {
        let source = """
        | First column | Second column | Third column | Fourth column |
        | --- | --- | --- | --- |
        | A long first value | A long second value | A long third value | A long fourth value |

        ```plaintext
        This deliberately long code line must scroll inside the message without widening its bubble.
        ```
        """
        let host = NSHostingView(rootView: NativeChatMarkdownBody(content: source).frame(width: 320))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants($0) }
        }
        let scrollers = descendants(host).compactMap { $0 as? NSScrollView }
        XCTAssertGreaterThanOrEqual(scrollers.count, 2, "Both table and code need their own scroller")
        for scroller in scrollers {
            XCTAssertGreaterThan(scroller.bounds.width, 0)
            XCTAssertLessThanOrEqual(scroller.bounds.width, 320.5)
        }
    }
    #endif

    #if canImport(UIKit)
    @MainActor
    func testListsWithOccludedLinksDisableTextSelectionWhileProseAndPlainListsKeepIt() {
        func selectionViewCount(for markdown: String) -> Int {
            let host = UIHostingController(
                rootView: VStack(alignment: .leading) {
                    NativeChatMarkdownBody(content: markdown, selectable: true)
                    Spacer()
                }
                .padding(16)
            )
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            func count(_ view: UIView) -> Int {
                let here = String(describing: type(of: view)).contains("TextSelectionInteractionView") ? 1 : 0
                return here + view.subviews.reduce(0) { $0 + count($1) }
            }
            let total = count(host.view)
            window.rootViewController = nil
            window.isHidden = true
            return total
        }

        XCTAssertEqual(selectionViewCount(for: "- [Wikipedia](https://www.wikipedia.org)\n- [NASA](https://www.nasa.gov)"), 0)
        XCTAssertEqual(selectionViewCount(for: "- [Wikipedia](https://www.wikipedia.org)\n- Plain item below"), 0)
        XCTAssertEqual(selectionViewCount(for: "1. [One](https://one.example)\n2. [Two](https://two.example)"), 0)
        XCTAssertEqual(selectionViewCount(for: "- [Parent](https://parent.example)\n  - Plain child"), 0)
        XCTAssertEqual(selectionViewCount(for: "- [x] [Done](https://done.example)\n- [ ] Open"), 0)

        // Surrounding prose keeps in-place selection while the linked list disables it.
        XCTAssertEqual(
            selectionViewCount(for: "Intro paragraph.\n\n- [Wikipedia](https://www.wikipedia.org)\n- [NASA](https://www.nasa.gov)\n\nOutro paragraph."),
            2
        )

        // Plain lists and lists whose only link is in the last item keep text selection.
        XCTAssertEqual(selectionViewCount(for: "- First plain item\n- Second plain item"), 2)
        XCTAssertEqual(selectionViewCount(for: "- First plain item\n- [Last link](https://www.nasa.gov)"), 2)
    }
    #endif
}
