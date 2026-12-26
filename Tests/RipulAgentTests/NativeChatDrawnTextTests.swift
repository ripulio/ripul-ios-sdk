#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

/// `NativeChatDrawnText` (`textDrawnOffMain`): which blocks are drawn, how they are styled, and
/// that a drawn message is as tall as MarkdownUI's. Run by `Tests/DrawnTextHarness/run.sh`.
final class NativeChatDrawnTextTests: XCTestCase {
    private typealias Drawn = NativeChatDrawnText

    func testParagraphsAndHeadingsAreDrawn() {
        XCTAssertEqual(Drawn.parse("Hello *world* and **bold** and ***both***"), [
            .init(isHeading: false, runs: [
                .init(text: "Hello ", bold: false, italic: false),
                .init(text: "world", bold: false, italic: true),
                .init(text: " and ", bold: false, italic: false),
                .init(text: "bold", bold: true, italic: false),
                .init(text: " and ", bold: false, italic: false),
                .init(text: "both", bold: true, italic: true),
            ]),
        ])
        let mixed = Drawn.parse("## Title *here*\nBody text")
        XCTAssertEqual(mixed?.map(\.isHeading), [true, false])
        XCTAssertEqual(mixed?.first?.runs.map(\.bold), [true, true], "a heading's text is semibold throughout")
        XCTAssertEqual(mixed?.first?.runs.last?.italic, true)
    }

    func testInlineCodeIsARunOfItsOwn() {
        XCTAssertEqual(Drawn.parse("run `make test` now")?.first?.runs, [
            .init(text: "run ", bold: false, italic: false),
            .init(text: "make test", bold: false, italic: false, code: true),
            .init(text: " now", bold: false, italic: false),
        ])
        let heading = Drawn.parse("## Fix `foo`")?.first?.runs.last
        XCTAssertEqual(heading, .init(text: "foo", bold: true, italic: false, code: true))
        let palette = Drawn.Palette(base: 14.5, themeVersion: 0)
        let base: CGFloat = 14.5
        XCTAssertEqual(palette.bodyCodeFonts[0].pointSize, (base * 0.88).rounded())
        XCTAssertEqual(palette.headingCodeFonts[2].pointSize, (base * 1.1 * 0.88).rounded(), "in a heading the scales multiply before rounding")
        let layout = Drawn.layout(Drawn.parse("run `make test` now")!, palette: palette, width: 300)
        let rect = layout.lines.first?.codeRects.first
        XCTAssertNotNil(rect)
        XCTAssertGreaterThan(rect?.minX ?? 0, 20, "the background starts at the code, not the line")
        XCTAssertEqual(layout.lines.first?.codeRects.count, 1)
    }

    func testABulletedListIsSpacedAsMarkdownUIsCompactList() {
        let tight = Drawn.parse("Intro:\n- one\n- two")
        XCTAssertEqual(tight?.map { $0.marker != nil }, [false, true, true])
        XCTAssertEqual(tight?.map(\.spacingAbove), [0, 8, 2], "a paragraph's 8 above the list, 2 between tight items")
        XCTAssertEqual(Drawn.parse("- one\n\n- two")?.map(\.spacingAbove), [0, 8], "8 between loose items")
        XCTAssertEqual(Drawn.parse("## Head\n- one")?.map(\.spacingAbove), [0, 4], "a heading's 4 against the list's 4")
        XCTAssertEqual(Drawn.parse("- one\n\nAfter.")?.map(\.spacingAbove), [0, 8], "the list's 8 below")
        let palette = Drawn.Palette(base: 14.5, themeVersion: 0)
        let layout = Drawn.layout(Drawn.parse("- one\n- two")!, palette: palette, width: 300)
        XCTAssertEqual(layout.bullets.count, 2)
        XCTAssertEqual(layout.lines.first?.x, palette.bulletColumn + palette.bulletGap, "text starts after the column and gap: 31 pt at 15 pt")
    }

    func testNumberedAndNestedListsAreSpacedAsMarkdownUIs() {
        XCTAssertEqual(Drawn.parse("3. three\n4. four")?.map(\.marker), [.number("3."), .number("4.")], "numbers from the list's start")
        let nested = Drawn.parse("- a\n- b\n  - c\n    - d\n- e")
        XCTAssertEqual(nested?.map(\.marker), [.bullet(depth: 1), .bullet(depth: 1), .bullet(depth: 2), .bullet(depth: 3), .bullet(depth: 1)])
        XCTAssertEqual(nested?.map(\.spacingAbove), [0, 4, 4, 4, 2], "4 above an item holding a list and inside it, 2 after it (measured)")
        XCTAssertEqual(nested?.map(\.lists.count), [1, 1, 2, 3, 1])
        let palette = Drawn.Palette(base: 14.5, themeVersion: 0)
        let ten = Drawn.layout(Drawn.parse((1...10).map { "\($0). item" }.joined(separator: "\n"))!, palette: palette, width: 300)
        XCTAssertEqual(ten.numbers.count, 10)
        XCTAssertGreaterThan(ten.lines.first?.x ?? 0, palette.bulletColumn + palette.bulletGap, "a list of ten widens its column for \"10.\"")
        let deep = Drawn.layout(nested!, palette: palette, width: 300)
        XCTAssertEqual(deep.lines[3].x, 3 * (palette.bulletColumn + palette.bulletGap), "each level indents by the column and gap")
    }

    func testSoftBreaksAreLineBreaksWithoutTheIndentAfter() {
        XCTAssertEqual(Drawn.parse("one\n   two")?.first?.runs.map(\.text), ["one\u{2028}two"])
        XCTAssertEqual(Drawn.parse("one  \ntwo")?.first?.runs.map(\.text), ["one\u{2028}two"])
    }

    func testEverythingElseStaysOnMarkdownUI() {
        let left = [
            "- [ ] a task", "- one\n\n  two paragraphs", "- a\n  ```\n  code\n  ```", "> a quote", "```\ncode\n```", "    indented code",
            "a [link](https://ripul.io)", "see https://ripul.io", "mail peter@ripul.io", "~~gone~~",
            "| a | b |\n|---|---|\n| 1 | 2 |", "![image](https://ripul.io/a.png)", "an <b>html</b> tag",
            "---", "maths $x^2$ here", "שלום עולם",
        ]
        for source in left {
            XCTAssertNil(Drawn.paragraphs(source, contextMentions: false), source)
        }
        XCTAssertNotNil(Drawn.paragraphs("Plain words, nothing else.", contextMentions: false))
        XCTAssertNotNil(Drawn.paragraphs("A `code` span and **`strong code`**.", contextMentions: false))
        XCTAssertNotNil(Drawn.paragraphs("- a bulleted list\n- of plain items", contextMentions: false))
        XCTAssertNotNil(Drawn.paragraphs("A paragraph and its list:\n- one\n- two", contextMentions: false))
        XCTAssertNotNil(Drawn.paragraphs("1. numbered\n2. list", contextMentions: false))
        XCTAssertNotNil(Drawn.paragraphs("- outer\n  - nested\n    - deeper", contextMentions: false))
    }

    func testThePaletteRoundsAsMarkdownUIDoes() {
        let palette = Drawn.Palette(base: 14.5, themeVersion: 0)
        let expectedBody: CGFloat = 14.5
        XCTAssertEqual(palette.bodyFonts[0].pointSize, expectedBody.rounded())
        XCTAssertEqual(palette.headingFonts[0].pointSize, (expectedBody * 1.1).rounded())
        XCTAssertEqual(palette.bodyLineSpacing, (0.2 * expectedBody.rounded()).rounded())
        XCTAssertEqual(palette.headingLineSpacing, (0.15 * expectedBody.rounded()).rounded())
        let semiboldItalic = palette.bodyFonts[Drawn.Palette.fontIndex(bold: true, italic: true)]
        XCTAssertTrue(semiboldItalic.fontDescriptor.symbolicTraits.contains(.traitItalic))
        let weight = (semiboldItalic.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
        XCTAssertEqual(weight ?? 0, UIFont.Weight.semibold.rawValue, accuracy: 0.01, "semibold italic keeps its weight")
    }

    func testTheLayoutIsCachedByWidth() {
        let palette = Drawn.palette(base: 14.5)
        let source = "A paragraph long enough to wrap onto more than one line at a narrow width, for the cache test."
        let narrow = Drawn.layout(source: source, contextMentions: false, palette: palette, width: 120)
        XCTAssertTrue(narrow === Drawn.layout(source: source, contextMentions: false, palette: palette, width: 120.1))
        let wide = Drawn.layout(source: source, contextMentions: false, palette: palette, width: 600)
        XCTAssertFalse(narrow === wide)
        XCTAssertGreaterThan(narrow?.lines.count ?? 0, wide?.lines.count ?? 0)
        XCTAssertNil(Drawn.layout(source: source, contextMentions: false, palette: palette, width: 0))
    }


    /// A drawn line is as tall as SwiftUI's `Text` makes it, and its baseline sits where TextKit's
    /// does, at every size from 11 to 53 pt in both weights, alone and as two lines with spacing.
    @MainActor
    func testLinesAreAsTallAsSwiftUIs() {
        for size in [11.0, 12, 13, 14, 15, 16, 17, 19, 21, 23, 26, 30, 35, 41, 47, 53] as [CGFloat] {
            for weight in [UIFont.Weight.regular, .semibold] {
                // theme-exempt: measuring the system face MarkdownUI draws with
                let font = UIFont.systemFont(ofSize: size, weight: weight)
                let swiftUIWeight: Font.Weight = weight == .regular ? .regular : .semibold
                for (text, spacing) in [("Hg", 0.0), ("Hg\nHg", 3.0)] as [(String, CGFloat)] {
                    let host = UIHostingController(rootView: Text(text).font(.system(size: size, weight: swiftUIWeight)).lineSpacing(spacing))
                    let swiftUI = host.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)).height
                    let drawn = Self.layout(text, font: font, spacing: spacing).height
                    XCTAssertEqual(drawn, swiftUI, accuracy: 0.01, "\(size) pt \(weight.rawValue), \(text.count) characters")
                }
                let storage = NSTextStorage(string: "Hg", attributes: [.font: font])
                let manager = NSLayoutManager()
                let container = NSTextContainer(size: CGSize(width: 300, height: 1000))
                container.lineFragmentPadding = 0
                manager.addTextContainer(container)
                storage.addLayoutManager(manager)
                let textKitBaseline = manager.location(forGlyphAt: 0).y
                let drawnBaseline = Self.layout("Hg", font: font, spacing: 0).lines.first?.baseline ?? 0
                XCTAssertEqual(drawnBaseline, textKitBaseline, accuracy: 0.5, "baseline at \(size) pt")
            }
        }
    }

    private static func layout(_ text: String, font: UIFont, spacing: CGFloat) -> Drawn.Layout {
        let string = NSAttributedString(string: text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: [.font: font])
        return Drawn.layout(string, spacing: spacing, width: 300)
    }

    @MainActor
    func testAWarmUpFillsTheCacheAtTheWidthsSeen() {
        let key = NativeChatPerformance.key(.textDrawnOffMain)
        UserDefaults.standard.set(true, forKey: key)
        NativeChatPerformance.notifyChanged()
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            NativeChatPerformance.notifyChanged()
        }
        let palette = Drawn.palette(base: 14.5)
        let content = "## Warmed \(UUID().uuidString)\n\nA paragraph the warm-up lays out before any row asks for it."
        let blocks = NativeChatMarkdownBlocks.split(content)
        Drawn.noteWidth(271)
        Drawn.noteWidth(333)
        XCTAssertNil(Drawn.cachedLayout(source: blocks[0].source, contextMentions: false, palette: palette, width: 271))
        Drawn.lastPalette = palette
        Drawn.warm([(content: content, contextMentions: false)])
        Drawn.waitForWarmUp()
        for block in blocks {
            for width in [271.0, 333.0] as [CGFloat] {
                XCTAssertNotNil(Drawn.cachedLayout(source: block.source, contextMentions: false, palette: palette, width: width),
                                "block \(block.id) at \(width)")
            }
        }
        XCTAssertNil(Drawn.cachedLayout(source: blocks[0].source, contextMentions: true, palette: palette, width: 271),
                     "a message is warmed only as it is drawn")
    }


    // MARK: Cost (printed, not asserted: a Mac's times, for comparing the two paths)

    private static let costSamples: [(String, String)] = [
        ("plain prose", (1...6).map { "Paragraph \($0) of ordinary prose that wraps over a few lines in a bubble, "
            + "with *emphasis* and **strong** words, as a reply usually reads when it explains something." }
            .joined(separator: "\n\n")),
        ("agent-like", """
            ## What changed

            The `NativeChatList` measures each row in `measure(width:)`, see [the plan](https://ripul.io/plan).

            - first item with `code`
            - second item
            - third item

            ```swift
            let x = 1
            let y = x + 1
            ```

            A closing paragraph that is plain and long enough to wrap onto a second line in the bubble.
            """),
        ("a 30-line code block", "```swift\n" + (1...30).map { "let value\($0) = compute(\($0), scale: 2.5) // line \($0)" }.joined(separator: "\n") + "\n```"),
        ("an 8-row table", "| name | kind | size | note |\n|---|---|---|---|\n" + (1...8).map { "| row \($0) | file | \($0 * 12) KB | a short note |" }.joined(separator: "\n")),
        ("nothing drawn", (1...6).map { "- list item \($0) with words enough to wrap once at a phone's width, maybe twice" }
            .joined(separator: "\n")),
    ]

    @MainActor
    private func firstLayoutMs<V: View>(_ view: V) -> Double {
        let started = CACurrentMediaTime()
        let host = UIHostingController(rootView: view)
        host.sizingOptions = []
        let size = host.sizeThatFits(in: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
        host.view.frame = CGRect(origin: .zero, size: CGSize(width: 360, height: max(1, size.height)))
        host.view.layoutIfNeeded()
        return (CACurrentMediaTime() - started) * 1000
    }

    private func setDrawn(_ on: Bool?) {
        let key = NativeChatPerformance.key(.textDrawnOffMain)
        if let on { UserDefaults.standard.set(on, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        NativeChatPerformance.notifyChanged()
    }

    @MainActor
    func testPrintTheCostOfARowsFirstLayout() {
        defer { setDrawn(nil) }
        var report: [String] = []
        var empty: [Double] = []
        for _ in 0..<12 { empty.append(firstLayoutMs(Text(verbatim: ""))) }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        report.append(String(format: "empty host: %.2f ms", median(Array(empty.dropFirst(2)))))
        let palette = Drawn.palette(base: 14.5)
        for (name, sample) in Self.costSamples {
            var markdown: [Double] = [], cold: [Double] = [], warm: [Double] = []
            for round in 0..<12 {
                let suffix = "\n\nRound \(round) \(UUID().uuidString)."
                setDrawn(false)
                let a = firstLayoutMs(NativeChatMarkdownBody(content: sample + suffix + " a", selectable: false))
                setDrawn(true)
                let b = firstLayoutMs(NativeChatMarkdownBody(content: sample + suffix + " b", selectable: false))
                let warmed = sample + suffix + " c"
                // The cache as the warm-up leaves it: every drawn block laid out at the width used.
                for block in NativeChatMarkdownBlocks.split(warmed) {
                    _ = Drawn.layout(source: block.source, contextMentions: false, palette: palette, width: 360)
                }
                let c = firstLayoutMs(NativeChatMarkdownBody(content: warmed, selectable: false))
                if round >= 2 { markdown.append(a); cold.append(b); warm.append(c) }
            }
            report.append(String(format: "%@: MarkdownUI %.2f ms, drawn cold %.2f ms, drawn warm %.2f ms (median of 10)",
                                 name, median(markdown), median(cold), median(warm)))
        }
        print("[DRAWNTEXT] cost\n" + report.joined(separator: "\n"))
    }


    // MARK: Coverage of real text (printed; skipped without a sample file)

    /// The share of real agent replies that is drawn: `DRAWN_TEXT_SAMPLES` names a JSON array of
    /// message texts (`TEST_RUNNER_DRAWN_TEXT_SAMPLES` through xcodebuild). For each block left to
    /// MarkdownUI it names the first thing that sent it there, so each stage's reach can be read.
    func testPrintTheShareOfRealTextDrawn() throws {
        guard let path = ProcessInfo.processInfo.environment["DRAWN_TEXT_SAMPLES"],
              let data = FileManager.default.contents(atPath: path),
              let texts = try JSONSerialization.jsonObject(with: data) as? [String] else {
            throw XCTSkip("no DRAWN_TEXT_SAMPLES")
        }
        var blocks = 0, drawnBlocks = 0, chars = 0, drawnChars = 0, wholeMessages = 0, anyDrawn = 0
        var reasons: [String: (blocks: Int, chars: Int)] = [:]
        var examples: [String] = []
        for text in texts {
            var allDrawn = true, someDrawn = false
            for block in NativeChatMarkdownBlocks.split(text) {
                blocks += 1
                chars += block.text.count
                if Drawn.paragraphs(block.source, contextMentions: false) != nil {
                    drawnBlocks += 1; drawnChars += block.text.count; someDrawn = true
                } else {
                    allDrawn = false
                    let reason = Self.fallbackReason(block.text)
                    if reason.hasPrefix("something"), examples.count < 6 { examples.append(String(block.text.prefix(160))) }
                    reasons[reason, default: (0, 0)].blocks += 1
                    reasons[reason, default: (0, 0)].chars += block.text.count
                }
            }
            if allDrawn { wholeMessages += 1 }
            if someDrawn { anyDrawn += 1 }
        }
        var report = [String(format: "%d messages: %.0f%% wholly drawn, %.0f%% partly; %d blocks: %.0f%% drawn; characters %.0f%% drawn",
                             texts.count, 100 * Double(wholeMessages) / Double(texts.count),
                             100 * Double(anyDrawn) / Double(texts.count), blocks,
                             100 * Double(drawnBlocks) / Double(max(1, blocks)), 100 * Double(drawnChars) / Double(max(1, chars)))]
        for (reason, count) in reasons.sorted(by: { $0.value.chars > $1.value.chars }) {
            report.append(String(format: "  left to MarkdownUI for %@: %d blocks, %.0f%% of characters", reason, count.blocks,
                                 100 * Double(count.chars) / Double(max(1, chars))))
        }
        report.append("  examples of something else:\n" + examples.map { "    «\($0)»" }.joined(separator: "\n"))
        print("[DRAWNTEXT] coverage\n" + report.joined(separator: "\n"))
    }

    /// The first kind of thing in a block that this renderer doesn't draw yet.
    private static func fallbackReason(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") || text.hasPrefix("    ") { return "a code block" }
        if trimmed.hasPrefix("|") || text.contains("\n|") { return "a table" }
        if text.range(of: #"(?m)^\s*>"#, options: .regularExpression) != nil { return "a quote" }
        if text.range(of: #"(?m)^\s*([-*+]|\d+[.)]) "#, options: .regularExpression) != nil { return "a list" }
        if trimmed.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { return "a rule" }
        if text.contains("`") { return "inline code" }
        if text.contains("](") || text.range(of: #"https?://|www\.|\S+@\S+\.\w"#, options: .regularExpression) != nil { return "a link" }
        if text.contains("~~") { return "strikethrough" }
        if text.contains("$") || text.contains("\\(") || text.contains("\\[") { return "maths" }
        if text.contains("<") { return "HTML" }
        if text.contains("![") { return "an image" }
        return "something else (file reference, right-to-left text)"
    }


    /// Where MarkdownUI paints inline code's background: a code span of spaces only between two
    /// words, so the only marks in its middle columns are the background. Printed in points.
    @MainActor
    func testPrintWhereMarkdownUIPaintsInlineCode() {
        let view = NativeChatMarkdownBody(content: "a `                ` b", selectable: false)
            .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .background(Color.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        guard let image = renderer.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            XCTFail("no image"); return
        }
        let step = image.bitsPerPixel / 8
        var top = Int.max, bottom = -1, left = Int.max, right = -1
        for y in 0..<image.height {
            for x in 60..<min(image.width, 300) {
                let i = y * image.bytesPerRow + x * step
                if Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) < 3 * 250 {
                    top = min(top, y); bottom = max(bottom, y); left = min(left, x); right = max(right, x)
                }
            }
        }
        let code = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular) // theme-exempt: measuring MarkdownUI's code face
        print(String(format: "[DRAWNTEXT] code background: y %.2f-%.2f (%.2f tall), x from %.2f, image %.2f tall; code asc=%.3f desc=%.3f",
                     Double(top) / 3, Double(bottom + 1) / 3, Double(bottom + 1 - top) / 3, Double(left) / 3,
                     Double(image.height) / 3, code.ascender, code.descender))
    }


    /// Where MarkdownUI puts a bulleted list's bullet and text, at several Dynamic Type sizes, from
    /// its pixels: the ink of each column and row of `- HHHH` against `HHHH` alone. Printed in points.
    @MainActor
    func testPrintWhereMarkdownUIPutsABullet() {
        func ink(_ content: String, size: DynamicTypeSize) -> (left: [CGFloat], rows: (CGFloat, CGFloat), clusters: [(CGFloat, CGFloat, CGFloat, CGFloat)])? {
            let view = NativeChatMarkdownBody(content: content, selectable: false)
                .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .background(Color.white).environment(\.colorScheme, .light).environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            guard let image = renderer.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
            let step = image.bitsPerPixel / 8
            func dark(_ x: Int, _ y: Int) -> Bool {
                let i = y * image.bytesPerRow + x * step
                return Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) < 3 * 160
            }
            var columns: [Int] = []
            for x in 0..<image.width where (0..<image.height).contains(where: { dark(x, $0) }) { columns.append(x) }
            var clusters: [(Int, Int)] = []
            for x in columns {
                if let last = clusters.last, x - last.1 <= 3 { clusters[clusters.count - 1].1 = x } else { clusters.append((x, x)) }
            }
            let boxes = clusters.prefix(4).map { cluster -> (CGFloat, CGFloat, CGFloat, CGFloat) in
                var top = Int.max, bottom = -1
                for x in cluster.0...cluster.1 { for y in 0..<image.height where dark(x, y) { top = min(top, y); bottom = max(bottom, y) } }
                return (CGFloat(cluster.0) / 3, CGFloat(cluster.1 + 1) / 3, CGFloat(top) / 3, CGFloat(bottom + 1) / 3)
            }
            return (columns.prefix(1).map { CGFloat($0) / 3 }, (0, CGFloat(image.height) / 3), boxes)
        }
        var report: [String] = []
        for size in [DynamicTypeSize.small, .large, .xLarge, .xxxLarge] {
            guard let list = ink("- HHHH", size: size), let plain = ink("HHHH", size: size) else { continue }
            let bullet = list.clusters[0], text = list.clusters.count > 1 ? list.clusters[1] : (0, 0, 0, 0)
            let plainText = plain.clusters[0]
            report.append(String(format: "%@: bullet x %.2f-%.2f y %.2f-%.2f; text ink x from %.2f (alone %.2f) so text origin %.2f; H ink y %.2f-%.2f (alone %.2f-%.2f); list h %.2f",
                                 "\(size)", bullet.0, bullet.1, bullet.2, bullet.3, text.0, plainText.0, text.0 - plainText.0,
                                 text.2, text.3, plainText.2, plainText.3, list.rows.1))
        }
        print("[DRAWNTEXT] bullets\n" + report.joined(separator: "\n"))
    }


    /// The drawn view's pixels against MarkdownUI's for the same text at the same width: the ink's
    /// bounding box in each, and the share of ink pixels the two don't share. Printed.
    @MainActor
    func testPrintDrawnPixelsAgainstMarkdownUIs() {
        struct Ink { var box: CGRect; var mask: Set<Int>; var width: Int }
        func ink(_ image: CGImage) -> Ink {
            let data = image.dataProvider!.data!, bytes = CFDataGetBytePtr(data)!
            let step = image.bitsPerPixel / 8
            var mask = Set<Int>(), minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let i = y * image.bytesPerRow + x * step
                    let sum = Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2])
                    let alpha = image.alphaInfo == .none ? 255 : Int(bytes[i + 3])
                    if sum < 3 * 160 && alpha > 128 {
                        mask.insert(y * 10_000 + x); minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                    }
                }
            }
            return Ink(box: CGRect(x: CGFloat(minX) / 3, y: CGFloat(minY) / 3, width: CGFloat(maxX - minX + 1) / 3,
                                   height: CGFloat(maxY - minY + 1) / 3), mask: mask, width: image.width)
        }
        let samples = ["A plain paragraph that wraps onto a second line at this width, to compare.",
                       "- one item\n- two items here", "1. first\n2. second\n10. tenth", "- outer\n  - inner\n    - deepest", "Run `make test` now, then `deploy`.", "## A heading line", "## Fix `foo` here", "## **Bold** and *italic*"]
        var report: [String] = []
        for sample in samples {
            let width: CGFloat = 300
            let markdown = ImageRenderer(content: NativeChatMarkdownBody(content: sample, selectable: false)
                .frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .background(Color.white).environment(\.colorScheme, .light))
            markdown.scale = 3
            let palette = Drawn.palette(base: 14.5)
            guard let mdImage = markdown.cgImage,
                  let run = Drawn.run(NativeChatMarkdownBlocks.split(sample).map { Drawn.Part(source: $0.source, spacingAbove: $0.spacingAbove) },
                                      contextMentions: false, palette: palette, width: width) else {
                report.append("\(sample.prefix(20)): not drawn"); continue
            }
            let view = NativeChatDrawnTextView(frame: CGRect(x: 0, y: 0, width: width, height: run.height.rounded(.up)))
            view.overrideUserInterfaceStyle = .light
            view.configure(parts: NativeChatMarkdownBlocks.split(sample).map { Drawn.Part(source: $0.source, spacingAbove: $0.spacingAbove) },
                           contextMentions: false, palette: palette)
            view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            let drawn = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
                UIColor.white.setFill(); context.fill(view.bounds)
                view.layer.render(in: context.cgContext)
            }
            guard let drawnImage = drawn.cgImage else { continue }
            let a = ink(mdImage), b = ink(drawnImage)
            let differing = a.mask.symmetricDifference(b.mask).count
            report.append(String(format: "%@: MarkdownUI ink %@, drawn ink %@, %.1f%% of ink pixels differ",
                                 String(sample.prefix(24)), NSCoder.string(for: a.box), NSCoder.string(for: b.box),
                                 100 * Double(differing) / Double(max(1, a.mask.union(b.mask).count))))
        }
        print("[DRAWNTEXT] pixels\n" + report.joined(separator: "\n"))
    }


    /// Ink widths of "A heading line" in the system face at sizes and weights around MarkdownUI's
    /// heading, to name the size it draws (its ink was 109.33 pt wide, 15.33 tall). Printed.
    func testPrintHeadingInkWidths() {
        var report: [String] = []
        for weight in [UIFont.Weight.medium, .semibold, .bold] {
            for size in stride(from: 15.0, through: 16.01, by: 0.25) as StrideThrough<CGFloat> {
                // theme-exempt: measuring the system face
                let font = UIFont.systemFont(ofSize: size, weight: weight)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "A heading line", attributes: [.font: font]))
                let ink = CTLineGetImageBounds(line, nil)
                report.append(String(format: "w=%.2f %.2f pt: ink %.2f x %.2f", weight.rawValue, size, ink.width, ink.height))
            }
        }
        let palette = Drawn.Palette(base: 14.5, themeVersion: 0)
        let layout = Drawn.layout(Drawn.parse("## A heading line")!, palette: palette, width: 300)
        if let line = layout.lines.first?.line {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                report.append(String(format: "drawn heading run: %@ %.2f pt, ink %.2f", CTFontCopyPostScriptName(font) as String,
                                     CTFontGetSize(font), CTLineGetImageBounds(line, nil).width))
            }
        }
        print("[DRAWNTEXT] heading widths\n" + report.joined(separator: "\n"))
    }


    /// Where MarkdownUI puts numbered and nested lists' markers and text, from its pixels: for each
    /// row of ink (a line), the ink clusters left to right. Printed in points.
    @MainActor
    func testPrintWhereMarkdownUIPutsListMarkers() {
        func lines(_ content: String) -> [String] {
            let view = NativeChatMarkdownBody(content: content, selectable: false)
                .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .background(Color.white).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            guard let image = renderer.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return [] }
            let step = image.bitsPerPixel / 8
            func dark(_ x: Int, _ y: Int) -> Bool {
                let i = y * image.bytesPerRow + x * step
                return Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) < 3 * 160
            }
            var bands: [(Int, Int)] = []
            for y in 0..<image.height where (0..<image.width).contains(where: { dark($0, y) }) {
                if let last = bands.last, y - last.1 <= 2 { bands[bands.count - 1].1 = y } else { bands.append((y, y)) }
            }
            return bands.map { band in
                var columns: [Int] = []
                for x in 0..<image.width where (band.0...band.1).contains(where: { dark(x, $0) }) { columns.append(x) }
                var clusters: [(Int, Int)] = []
                for x in columns { if let last = clusters.last, x - last.1 <= 4 { clusters[clusters.count - 1].1 = x } else { clusters.append((x, x)) } }
                return String(format: "y %.2f-%.2f: ", Double(band.0) / 3, Double(band.1 + 1) / 3)
                    + clusters.prefix(4).map { String(format: "[%.2f-%.2f]", Double($0.0) / 3, Double($0.1 + 1) / 3) }.joined(separator: " ")
            }
        }
        var report: [String] = []
        for sample in ["9. HHHH\n10. HHHH", "1. HHHH\n2. HHHH", "- HHHH\n  - HHHH\n- HHHH", "- HHHH\n- HHHH\n  - HHHH\n- HHHH", "1. HHHH\n2. HHHH\n3. HHHH\n4. HHHH\n5. HHHH\n6. HHHH\n7. HHHH\n8. HHHH\n9. HHHH\n10. HHHH",
                       "- HHHH\n  - HHHH\n    - HHHH"] {
            report.append("«\(sample)»: " + lines(sample).joined(separator: " | "))
        }
        print("[DRAWNTEXT] list markers\n" + report.joined(separator: "\n"))
    }


    /// A code block's first layout split: its whole view (toolbar, copy and wrap buttons, the
    /// width probe, the text) against the text alone in the same font, fixed width. Printed.
    @MainActor
    func testPrintWhereACodeBlocksTimeGoes() {
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        var whole: [Double] = [], text: [Double] = [], drawn: [Double] = []
        for round in 0..<12 {
            let source = (1...30).map { "let value\($0) = compute(\($0), scale: 2.5) // line \($0) \(round)" }.joined(separator: "\n")
            let a = firstLayoutMs(NativeMarkdownSourceBlock(source: source, language: "swift"))
            let b = firstLayoutMs(ScrollView(.horizontal) { Text(source).font(.ripul(.callout, family: .code)).fixedSize() })
            // Core Text lines for the same text, as a drawn block would make them.
            let started = CACurrentMediaTime()
            let font = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular) // theme-exempt: measuring
            for line in source.split(separator: "\n") {
                _ = CTLineCreateWithAttributedString(NSAttributedString(string: String(line), attributes: [.font: font]))
            }
            let c = (CACurrentMediaTime() - started) * 1000
            if round >= 2 { whole.append(a); text.append(b); drawn.append(c) }
        }
        print(String(format: "[DRAWNTEXT] code block: whole view %.2f ms, its text alone %.2f ms, its 30 lines as Core Text %.2f ms (median of 10)",
                     median(whole), median(text), median(drawn)))
    }

    // MARK: Parity with MarkdownUI

    private static let samples: [String] = [
        "Short.",
        "A paragraph of ordinary prose that runs long enough to wrap over several lines in a phone-width "
            + "bubble, with *emphasis* and **strong** words in it, as an assistant's reply usually reads.",
        "## A heading\nAnd the paragraph straight after it, with no blank line between.",
        "# Title\n\nFirst paragraph.\n\nSecond paragraph, a little longer than the first one is.\n\n### Smaller heading\n\nLast.",
        "Line one\nline two\nline three, which is the longest of the three lines here.",
        "Emoji 🎉 and ✅ in a line that wraps around to show how fallback glyphs change a line's height.",
        // Messages of several blocks, drawn and MarkdownUI's in turn: the spacing between runs must be
        // the whole message's.
        "Intro paragraph.\n\n- one\n- two\n- three\n\nAfter the list, a paragraph that wraps onto a second line here.",
        "## Heading\n\nA paragraph.\n\n```swift\nlet x = 1\n```\n\nAnother paragraph after the code block.",
        "Before the quote.\n\n> A quote that is long enough to wrap onto another line in a bubble.\n\nAfter the quote.",
        "Text with `inline code` stays on MarkdownUI.\n\nPlain text is drawn.\n\n### A heading\n\nAnd a [link](https://ripul.io).",
        "A table follows.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nAnd a paragraph after it.",
        "Rule below.\n\n---\n\nRule above.",
        // Bulleted lists: tight, loose, wrapping, with code, after a paragraph and a heading.
        "- one\n- two\n- three",
        "- a loose list\n\n- whose items are farther apart\n\n- than a tight one's",
        "Intro straight into its list:\n- an item long enough to wrap at a phone's width, with `code` in it\n- **bold** item\n- *italic* item",
        "### Steps\n- first step that wraps onto a second line at the narrower widths here\n- second\n\nThen a closing paragraph.",
        // Reference links in two MarkdownUI blocks of one run, their definitions at the end.
        "See [the plan][p] here.\n\n1. and [the docs][d]\n2. two\n\nPlain.\n\n[p]: https://ripul.io/plan\n[d]: https://ripul.io/docs",
        // Numbered and nested lists.
        "1. first\n2. second item long enough to wrap onto another line at the narrow width\n3. third",
        "9. nine\n10. ten\n11. eleven",
        "- outer\n  - nested item that wraps at the narrower widths in these cases\n    - deeper\n- back out",
        "1. step one\n   - a detail\n   - another\n2. step two",
        "- loose outer\n\n  - nested\n\n- second",
        // Inline code: in a paragraph, wrapping, bold, and in a heading.
        "Run `npx tsgo --noEmit` in `chrome-extension`, then `npm run deploy:all`, and check `version.json` once it is live.",
        "## Fix `NativeChatList.measure(width:)`\n\nThe **`Layout`** keeps `lines` and a `codeRects` list for each one of them.",
        "1. first\n2. second\n\nThen prose.\n\n- a\n  - nested\n\nEnd.",
    ]

    private func height(of content: String, drawn: Bool, width: CGFloat) -> CGFloat {
        let key = NativeChatPerformance.key(.textDrawnOffMain)
        UserDefaults.standard.set(drawn, forKey: key)
        NativeChatPerformance.notifyChanged()
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            NativeChatPerformance.notifyChanged()
        }
        let host = UIHostingController(rootView: NativeChatMarkdownBody(content: content, selectable: false))
        host.sizingOptions = []
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    @MainActor
    func testDrawnMessagesAreAsTallAsMarkdownUIs() {
        var report: [String] = []
        for sample in Self.samples {
            for width in [180.0, 300.0, 360.0] as [CGFloat] {
                let markdown = height(of: sample, drawn: false, width: width)
                let drawn = height(of: sample, drawn: true, width: width)
                report.append(String(format: "w=%.0f markdown=%.1f drawn=%.1f  %@", width, markdown, drawn, String(sample.prefix(30))))
                XCTAssertEqual(drawn, markdown, accuracy: 0.5,
                               "drawn height differs from MarkdownUI's at \(width): \(sample)")
            }
        }
        print("[DRAWNTEXT] parity\n" + report.joined(separator: "\n"))
    }
}
#endif
