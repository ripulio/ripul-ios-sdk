#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

/// `NativeDrawnCode` (`textDrawnOffMain`, stage 3a): a code block drawn is the size its `Text` was.
/// Run by `Tests/DrawnTextHarness/run.sh`.
final class NativeDrawnCodeTests: XCTestCase {
    private func setDrawn(_ on: Bool?) {
        let key = NativeChatPerformance.key(.textDrawnOffMain)
        if let on { UserDefaults.standard.set(on, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        NativeChatPerformance.notifyChanged()
    }

    override func tearDown() { setDrawn(nil) }

    private static let samples: [String] = [
        "let x = 1",
        (1...30).map { "let value\($0) = compute(\($0), scale: 2.5) // line \($0)" }.joined(separator: "\n"),
        "func f() {\n\n    return\n}\n",
        "a\tb\tc\n\tindented with a tab",
        "{\"key\": \"" + String(repeating: "long value ", count: 30) + "\"}",
    ]

    @MainActor
    private func size<V: View>(_ view: V, width: CGFloat) -> CGSize {
        let host = UIHostingController(rootView: view)
        host.sizingOptions = []
        return host.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
    }

    /// One line of code as SwiftUI's `Text` sets it: as tall and as wide drawn.
    @MainActor
    func testALineOfCodeIsAsTallAndWideAsSwiftUIs() {
        let font = NativeDrawnCode.font(for: .large)
        for text in ["let x = 1", "a\tb", "    indented", "{}"] {
            let swiftUI = size(Text(text).font(.ripul(.callout, family: .code)).fixedSize().environment(\.dynamicTypeSize, .large), width: 1000)
            let layout = NativeDrawnCode.layout(text, spans: [], font: font, wrapWidth: nil)
            XCTAssertEqual(layout.height, swiftUI.height, accuracy: 0.5, "height of «\(text)»")
            XCTAssertEqual(layout.unwrappedWidth, swiftUI.width, accuracy: 1, "width of «\(text)»")
        }
    }

    /// A whole code block (unwrapped, its default) is as tall drawn as with its `Text`; and wrapped
    /// text is as tall drawn as SwiftUI's `Text` wrapped at the same width.
    @MainActor
    func testACodeBlockIsAsTallDrawn() {
        var report: [String] = []
        let font = NativeDrawnCode.font(for: .large)
        for sample in Self.samples {
            setDrawn(false)
            let text = size(TestCodeBlock(source: sample), width: 340).height
            setDrawn(true)
            let drawn = size(TestCodeBlock(source: sample), width: 340).height
            let swiftUIWrapped = size(Text(sample).font(.ripul(.callout, family: .code)).frame(width: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).environment(\.dynamicTypeSize, .large), width: 280).height
            let drawnWrapped = NativeDrawnCode.layout(sample, spans: [], font: font, wrapWidth: 280).height
            report.append(String(format: "block text=%.1f drawn=%.1f | wrapped at 280 text=%.1f drawn=%.1f «%@»",
                                 text, drawn, swiftUIWrapped, drawnWrapped, String(sample.prefix(24))))
            XCTAssertEqual(drawn, text, accuracy: 1, "block: \(sample.prefix(40))")
            XCTAssertEqual(drawnWrapped, swiftUIWrapped, accuracy: 1, "wrapped: \(sample.prefix(40))")
        }
        print("[DRAWNCODE] heights\n" + report.joined(separator: "\n"))
    }


    @MainActor
    func testPrintTheCodeFacesMetrics() {
        let font = NativeDrawnCode.font(for: .large)
        func bounding(_ t: String) -> CGFloat {
            (t as NSString).boundingRect(with: CGSize(width: 1000, height: 1000), options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil).height
        }
        let one = size(Text("Hg").font(.ripul(.callout, family: .code)).fixedSize().environment(\.dynamicTypeSize, .large), width: 1000).height
        let two = size(Text("Hg\nHg").font(.ripul(.callout, family: .code)).fixedSize().environment(\.dynamicTypeSize, .large), width: 1000).height
        let three = size(Text("Hg\nHg\nHg").font(.ripul(.callout, family: .code)).fixedSize().environment(\.dynamicTypeSize, .large), width: 1000).height
        print(String(format: "[DRAWNCODE] font %@ %.2f asc %.3f desc %.3f leading %.3f lineHeight %.3f ctLeading %.3f | bounding 1=%.2f 2=%.2f | SwiftUI 1=%.2f 2=%.2f 3=%.2f",
                     font.fontName, font.pointSize, font.ascender, font.descender, font.leading, font.lineHeight, CTFontGetLeading(font),
                     bounding("Hg"), bounding("Hg\nHg"), one, two, three))
    }

    /// Wrapped, the layout still knows its unwrapped width, so the Wrap switch stays to turn it off.
    func testAWrappedLayoutKeepsItsUnwrappedWidth() {
        let font = NativeDrawnCode.font(for: .large)
        let text = String(repeating: "word ", count: 80)
        let wrapped = NativeDrawnCode.layout(text, spans: [], font: font, wrapWidth: 200)
        let unwrapped = NativeDrawnCode.layout(text, spans: [], font: font, wrapWidth: nil)
        XCTAssertGreaterThan(wrapped.lines.count, 1)
        XCTAssertEqual(wrapped.unwrappedWidth, unwrapped.unwrappedWidth)
        XCTAssertGreaterThan(wrapped.unwrappedWidth, 200)
    }

    /// A minified line wider than a layer can hold is left to `Text`.
    func testAVeryWideBlockIsNotDrawn() {
        let font = NativeDrawnCode.font(for: .large)
        let wide = NativeDrawnCode.layout(String(repeating: "x", count: 2_000), spans: [], font: font, wrapWidth: nil)
        XCTAssertFalse(NativeDrawnCode.fits(wide))
        XCTAssertTrue(NativeDrawnCode.fits(NativeDrawnCode.layout("let x = 1", spans: [], font: font, wrapWidth: nil)))
    }

    /// Colours from the highlighter land on their ranges and the rest is left to the context.
    func testColourSpansColourOnlyTheirRanges() {
        let font = NativeDrawnCode.font(for: .large)
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor // theme-exempt: a test colour
        let layout = NativeDrawnCode.layout("let x = 1", spans: [NativeCodeColourSpan(range: NSRange(location: 0, length: 3), color: red)],
                                            font: font, wrapWidth: nil)
        let runs = CTLineGetGlyphRuns(layout.lines[0].line) as? [CTRun] ?? []
        XCTAssertGreaterThanOrEqual(runs.count, 2)
        let first = CTRunGetAttributes(runs[0]) as NSDictionary
        XCTAssertNotNil(first[kCTForegroundColorAttributeName])
        let last = CTRunGetAttributes(runs[runs.count - 1]) as NSDictionary
        XCTAssertNotNil(last[kCTForegroundColorFromContextAttributeName])
    }
}

/// A code block as a message draws one.
private struct TestCodeBlock: View {
    let source: String
    var body: some View {
        NativeToolCodeBlock(text: source, title: "swift", titleFont: .ripul(.caption, weight: .semibold),
                            syntax: .language("swift"), compact: true, preservesSource: true)
            .environment(\.dynamicTypeSize, .large)
    }
}
#endif
