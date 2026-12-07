#if canImport(AppKit) || canImport(UIKit)
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CryptoKit
import Darwin
@_spi(Testing) import MarkdownUI
import QuartzCore
import RipulThemeKit
import SwiftUI
import XCTest
@testable import RipulAgent

final class NativeChatMarkdownParityTests: XCTestCase {
    private var corpus: [(name: String, text: String)] {
        let paragraph = "The list measures each row as it comes near the screen, and a row's text is laid out by MarkdownUI in a hosting controller of its own. Long replies take the most time, so this paragraph wraps over several lines with **bold**, *emphasis*, `inline code` and [a link](https://example.com)."
        let numbered1 = "1. Single numbered item."
        let numbered9 = (1...9).map { "\($0). Numbered item \($0) with `code`." }.joined(separator: "\n")
        let numbered12 = (1...12).map { "\($0). Numbered item \($0) with **bold** and `code`." }.joined(separator: "\n")
        return [
            ("paragraphs_and_headings", """
            # Level 1

            \(paragraph)

            ## Level 2

            ### Level 3

            #### Level 4

            ##### Level 5

            ###### Level 6

            \(paragraph)
            """),
            ("tight_and_loose_lists", """
            - Tight bullet one
            - Tight bullet two with **bold**
            - Tight bullet three with `code`

            Between lists.

            - Loose bullet one

            - Loose bullet two
              with a soft break

            - Loose bullet three
            """),
            ("nested_lists", """
            - Top bullet A
              - Second bullet A1
                - Third bullet A1a
                - Third bullet A1b
              - Second bullet A2
            - Top bullet B
              1. Ordered child 1
              2. Ordered child 2

            1. Loose ordered parent 1

               - Loose child bullet 1

               - Loose child bullet 2

            2. Loose ordered parent 2
            """),
            ("numbered_1_to_12", """
            \(numbered1)

            ---

            \(numbered9)

            ---

            \(numbered12)
            """),
            ("task_lists", """
            - [x] Ship static block margins
            - [ ] Measure on iPhone 15 Pro Max
              - [x] Add benchmark arm
              - [ ] Compare cold and warm medians

            - [x] Loose checked item

            - [ ] Loose unchecked item
            """),
            ("quotes_with_lists_code_and_rules", """
            > Quoted summary paragraph.
            >
            > - Quoted tight bullet 1
            > - Quoted tight bullet 2
            >
            > ```swift
            > let margin = max(own, child)
            > ```
            >
            > ---
            >
            > Trailing paragraph inside quote.

            Paragraph after quote.

            - Tight item 1
            - Tight item 2 with code block:

              ```swift
              let x = 1
              ```
            - Tight item 3 after code item
            """),
            ("tables_code_rules_and_reply", """
            ## Summary

            \(paragraph)

            | Sample | Baseline | Static margins |
            | :--- | ---: | ---: |
            | Long reply | 12.8 ms | faster |
            | 16-item list | 14.2 ms | faster |
            | 15x3 table | 11.1 ms | same look |

            ---

            ```swift
            for index in rows.indices {
                measure(rows[index])
            }
            ```

            ```steps
            1. Compute block margins from parsed tree
            2. Skip BlockMarginsPreference
            ```

            Closing note with inline math $x^2 + 1$.
            """),
        ]
    }

    @MainActor
    func testStaticMarginsMatchHeightsAndRenderedPixelsAcrossCorpus() async {
        // Warm HighlightSwift so the first fenced Swift block does not race cold initialization.
        _ = await NativeSourceHighlighting.shared.attributed(
            .init(source: "let margin = max(own, child)", language: "swift", dark: false)
        )
        _ = await NativeSourceHighlighting.shared.attributed(
            .init(source: "let x = 1", language: "swift", dark: false)
        )
        _ = await NativeSourceHighlighting.shared.attributed(
            .init(
                source: "for index in rows.indices {\n    measure(rows[index])\n}",
                language: "swift",
                dark: false
            )
        )
        for width in [CGFloat(320), CGFloat(400)] {
            for sample in corpus {
                for selectable in [false, true] {
                    let dynamicBaseline = renderDynamicMarginsReference(
                        sample.text,
                        width: width,
                        selectable: selectable
                    )
                    let rendered = render(
                        sample.text,
                        width: width,
                        selectable: selectable
                    )
                    XCTAssertEqual(
                        rendered.height,
                        dynamicBaseline.height,
                        accuracy: 0.5,
                        "Height mismatch vs dynamic-margins reference for \(sample.name) width=\(width) selectable=\(selectable)"
                    )
                    XCTAssertEqual(
                        rendered.imageData,
                        dynamicBaseline.imageData,
                        "Pixel mismatch vs dynamic-margins reference for \(sample.name) width=\(width) selectable=\(selectable)"
                    )
                }
            }
        }
    }

    private struct Snapshot {
        let height: CGFloat
        let imageData: Data?
    }

    private func dynamicMarginsTheme() -> Theme {
        let base = NativeChatMarkdownTheme.theme(fastCellStyle: false)
        func margin(_ kind: NativeChatMarkdownBlocks.Kind) -> (top: CGFloat, bottom: CGFloat) {
            NativeChatMarkdownBlocks.margins(kind)
        }
        let h = margin(.heading)
        let p = margin(.paragraph)
        let l = margin(.list)
        let q = margin(.quote)
        let c = margin(.code)
        let t = margin(.table)
        let r = margin(.rule)
        return base
            .heading1 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .heading2 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .heading3 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .heading4 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .heading5 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .heading6 { $0.label.markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) }.relativeLineSpacing(.em(0.15)).markdownMargin(top: h.top, bottom: h.bottom) }
            .paragraph { $0.label.fixedSize(horizontal: false, vertical: true).relativeLineSpacing(.em(0.2)).markdownMargin(top: p.top, bottom: p.bottom) }
            .list { $0.label.markdownMargin(top: l.top, bottom: l.bottom) }
            .listItem { $0.label.markdownMargin(top: 2, bottom: 2) }
            .blockquote {
                $0.label
                    .markdownTextStyle { ForegroundColor(.ripul(.textSecondary)) }
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color.ripul(.separator)).frame(width: 3)
                    }
                    .markdownMargin(top: q.top, bottom: q.bottom)
            }
            .codeBlock {
                NativeMarkdownFencedBlock(source: $0.content, language: $0.language)
                    .nativeChatRowStateScope("code:" + $0.blockPath.map(String.init).joined(separator: "."))
                    .markdownMargin(top: c.top, bottom: c.bottom)
            }
            .table { NativeChatMarkdownTheme.makeTable($0, fastCellStyle: false).markdownMargin(top: t.top, bottom: t.bottom) }
            .thematicBreak {
                Rectangle().fill(Color.ripul(.separator)).frame(height: 1)
                    .markdownMargin(top: r.top, bottom: r.bottom)
            }
    }

    private struct DynamicMarginsReferenceView: View {
        let text: String
        let selectable: Bool
        let theme: Theme
        @ScaledMetric(relativeTo: .body) private var mathFontSize: CGFloat = 14.5

        var body: some View {
            let content = Markdown(NativeChatMarkdownDocument.parse(text))
                .markdownTheme(theme)
                .markdownSoftBreakMode(.lineBreak)
                .markdownImageProvider(NativeChatMarkdownTheme.mathImageProvider(fontSize: mathFontSize))
                .markdownInlineImageFlow()
                .frame(maxWidth: .infinity, alignment: .leading)
            if selectable {
                content.textSelection(.enabled)
            } else {
                content
            }
        }
    }

    private func dynamicMarginsView(_ text: String, selectable: Bool) -> some View {
        DynamicMarginsReferenceView(text: text, selectable: selectable, theme: dynamicMarginsTheme())
    }

    #if canImport(AppKit)
    @MainActor
    private func renderDynamicMarginsReference(_ text: String, width: CGFloat, selectable: Bool) -> Snapshot {
        let registry = NativeChatRowStateRegistry()
        let root = dynamicMarginsView(text, selectable: selectable)
            .nativeChatRowStateRoot(registry: registry, rowId: "parity")
            .frame(width: width)
        return renderAppKitView(root, width: width)
    }

    @MainActor
    private func render(
        _ text: String,
        width: CGFloat,
        selectable: Bool
    ) -> Snapshot {
        let registry = NativeChatRowStateRegistry()
        let root = NativeChatMarkdownBody(
            content: text,
            selectable: selectable
        )
            .nativeChatRowStateRoot(registry: registry, rowId: "parity")
            .frame(width: width)
        return renderAppKitView(root, width: width)
    }

    @MainActor
    private func renderAppKitView<V: View>(_ root: V, width: CGFloat) -> Snapshot {
        let host = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 2400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        defer { window.contentView = nil }

        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015))
        }
        let height = host.fittingSize.height
        host.frame = NSRect(x: 0, y: 0, width: width, height: max(1, ceil(height)))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        host.layoutSubtreeIfNeeded()

        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        if let bitmap {
            host.cacheDisplay(in: host.bounds, to: bitmap)
        }
        return Snapshot(height: height, imageData: bitmap?.tiffRepresentation)
    }
    #elseif canImport(UIKit)
    @MainActor
    private func renderDynamicMarginsReference(_ text: String, width: CGFloat, selectable: Bool) -> Snapshot {
        let registry = NativeChatRowStateRegistry()
        let root = dynamicMarginsView(text, selectable: selectable)
            .nativeChatRowStateRoot(registry: registry, rowId: "parity")
            .frame(width: width)
        return renderUIKitView(root, width: width)
    }

    @MainActor
    private func render(
        _ text: String,
        width: CGFloat,
        selectable: Bool
    ) -> Snapshot {
        let registry = NativeChatRowStateRegistry()
        let root = NativeChatMarkdownBody(
            content: text,
            selectable: selectable
        )
            .nativeChatRowStateRoot(registry: registry, rowId: "parity")
            .frame(width: width)
        return renderUIKitView(root, width: width)
    }

    @MainActor
    private func renderUIKitView<V: View>(_ root: V, width: CGFloat) -> Snapshot {
        let host = UIHostingController(rootView: root)
        host.sizingOptions = []
        host.safeAreaRegions = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 2400))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.isHidden = false
        window.rootViewController?.view.addSubview(host.view)
        defer {
            host.view.removeFromSuperview()
            window.isHidden = true
        }

        host.view.frame = CGRect(x: 0, y: 0, width: width, height: 2400)
        for _ in 0..<10 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015))
        }
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let height = host.sizeThatFits(in: fitting).height
        let bounds = CGRect(x: 0, y: 0, width: width, height: max(1, ceil(height)))
        host.view.frame = bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        host.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        var nonWhitePixels = 0
        let png = renderer.pngData { context in
            UIColor.white.setFill()
            context.fill(bounds)
            host.view.layer.render(in: context.cgContext)
        }
        if let cgImage = UIImage(data: png)?.cgImage,
           let providerData = cgImage.dataProvider?.data,
           let ptr = CFDataGetBytePtr(providerData) {
            let length = CFDataGetLength(providerData)
            var idx = 0
            while idx + 3 < length {
                if ptr[idx] < 250 || ptr[idx + 1] < 250 || ptr[idx + 2] < 250 {
                    nonWhitePixels += 1
                    break
                }
                idx += 4
            }
        }
        XCTAssertGreaterThan(nonWhitePixels, 0, "Rendered blank image on UIKit")
        return Snapshot(height: height, imageData: png)
    }

    @MainActor
    func testBenchSamplesFirstPassStaticEqualsSettledDynamic() {
        let width: CGFloat = 400
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 2400))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }

        for sample in Self.benchSamples {
            let text = sample.text + "\n\nRound 0."

            let dynHost = UIHostingController(rootView: dynamicMarginsView(text, selectable: false))
            dynHost.sizingOptions = []
            dynHost.safeAreaRegions = []
            dynHost.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
            window.rootViewController?.view.addSubview(dynHost.view)
            let unsettledHeight = dynHost.sizeThatFits(in: fitting).height
            dynHost.view.frame = CGRect(x: 0, y: 0, width: width, height: max(10, ceil(unsettledHeight)))
            for _ in 0..<8 {
                dynHost.view.setNeedsLayout()
                dynHost.view.layoutIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015))
            }
            let settledHeight = dynHost.sizeThatFits(in: fitting).height
            dynHost.view.removeFromSuperview()

            let host = UIHostingController(rootView: NativeChatMarkdownBody(content: text, selectable: false))
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
            window.rootViewController?.view.addSubview(host.view)
            let firstPass = host.sizeThatFits(in: fitting).height
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: max(10, ceil(firstPass)))
            for _ in 0..<4 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            let settled = host.sizeThatFits(in: fitting).height
            host.view.removeFromSuperview()

            print(String(
                format: "[IOSHEIGHTS] %@: dynUnsettled=%.1f dynSettled=%.1f firstPass=%.1f settled=%.1f",
                sample.name, unsettledHeight, settledHeight, firstPass, settled
            ))
            XCTAssertEqual(
                firstPass,
                settledHeight,
                accuracy: 0.5,
                "First-pass height mismatch vs settled dynamic for \(sample.name)"
            )
            XCTAssertEqual(
                settled,
                settledHeight,
                accuracy: 0.5,
                "Settled height mismatch vs settled dynamic for \(sample.name)"
            )
        }
    }

    private struct C6d0fccRecord {
        let key: String
        let kind: String
        let sample: String
        let width: CGFloat
        let selectable: Bool
        let firstPassHeight: CGFloat?
        let height: CGFloat
        let bytes: Int
        let sha256: String
    }

    private static let c6d0fccBaseline: [C6d0fccRecord] = [
        .init(key: "corpus__paragraphs_and_headings__w320__sel_false", kind: "corpus", sample: "paragraphs_and_headings", width: 320, selectable: false, firstPassHeight: nil, height: 386.66666666666663, bytes: 57331, sha256: "e1162c21dee67b7c9f75011e47c73b5f1b0a741a5913ef6e8d1e9388a11bd8ad"),
        .init(key: "corpus__paragraphs_and_headings__w320__sel_true", kind: "corpus", sample: "paragraphs_and_headings", width: 320, selectable: true, firstPassHeight: nil, height: 386.66666666666663, bytes: 57251, sha256: "987d72b6f1cd2e539a4116891a92d620cd250ceab34506d8fc10252614d9df37"),
        .init(key: "corpus__tight_and_loose_lists__w320__sel_false", kind: "corpus", sample: "tight_and_loose_lists", width: 320, selectable: false, firstPassHeight: nil, height: 174.66666666666666, bytes: 18220, sha256: "cb90631d3e18699db3c9c5161820297e315b457b7487ace1c18b6e8beb46396c"),
        .init(key: "corpus__tight_and_loose_lists__w320__sel_true", kind: "corpus", sample: "tight_and_loose_lists", width: 320, selectable: true, firstPassHeight: nil, height: 174.66666666666666, bytes: 18220, sha256: "cb90631d3e18699db3c9c5161820297e315b457b7487ace1c18b6e8beb46396c"),
        .init(key: "corpus__nested_lists__w320__sel_false", kind: "corpus", sample: "nested_lists", width: 320, selectable: false, firstPassHeight: nil, height: 258, bytes: 23002, sha256: "fc5e06ebad07619d3f5c9435576e14935c660a8a885c1a8fe233c4705379fd95"),
        .init(key: "corpus__nested_lists__w320__sel_true", kind: "corpus", sample: "nested_lists", width: 320, selectable: true, firstPassHeight: nil, height: 258, bytes: 23002, sha256: "fc5e06ebad07619d3f5c9435576e14935c660a8a885c1a8fe233c4705379fd95"),
        .init(key: "corpus__numbered_1_to_12__w320__sel_false", kind: "corpus", sample: "numbered_1_to_12", width: 320, selectable: false, firstPassHeight: nil, height: 462, bytes: 59267, sha256: "1fb06b05cb9b8ab54bed2b9857d64fd3f0646b16f1670f8d0a6b4a1074e408b7"),
        .init(key: "corpus__numbered_1_to_12__w320__sel_true", kind: "corpus", sample: "numbered_1_to_12", width: 320, selectable: true, firstPassHeight: nil, height: 462, bytes: 59267, sha256: "1fb06b05cb9b8ab54bed2b9857d64fd3f0646b16f1670f8d0a6b4a1074e408b7"),
        .init(key: "corpus__task_lists__w320__sel_false", kind: "corpus", sample: "task_lists", width: 320, selectable: false, firstPassHeight: nil, height: 136, bytes: 16592, sha256: "302ef94ea26a6ecf1593412713bd57cc9cdccfd93e005ca4f9a32b594400c28e"),
        .init(key: "corpus__task_lists__w320__sel_true", kind: "corpus", sample: "task_lists", width: 320, selectable: true, firstPassHeight: nil, height: 136, bytes: 16592, sha256: "302ef94ea26a6ecf1593412713bd57cc9cdccfd93e005ca4f9a32b594400c28e"),
        .init(key: "corpus__quotes_with_lists_code_and_rules__w320__sel_false", kind: "corpus", sample: "quotes_with_lists_code_and_rules", width: 320, selectable: false, firstPassHeight: nil, height: 371, bytes: 31085, sha256: "6977cfdf52b93db64d19a8d4824e6a500adea271fa4c511e916239107c65e73f"),
        .init(key: "corpus__quotes_with_lists_code_and_rules__w320__sel_true", kind: "corpus", sample: "quotes_with_lists_code_and_rules", width: 320, selectable: true, firstPassHeight: nil, height: 371, bytes: 31085, sha256: "6977cfdf52b93db64d19a8d4824e6a500adea271fa4c511e916239107c65e73f"),
        .init(key: "corpus__tables_code_rules_and_reply__w320__sel_false", kind: "corpus", sample: "tables_code_rules_and_reply", width: 320, selectable: false, firstPassHeight: nil, height: 472.33333333333331, bytes: 60179, sha256: "5a8650376f3da93ddcd5c6f4eb6c13c2cb53bc1fd2eb801bdb636e7eba109a7e"),
        .init(key: "corpus__tables_code_rules_and_reply__w320__sel_true", kind: "corpus", sample: "tables_code_rules_and_reply", width: 320, selectable: true, firstPassHeight: nil, height: 472.33333333333331, bytes: 60127, sha256: "9811f73e03321cf7b9d7b3295d92392935afeb057b4c98e4dd66f8c5fa5588a0"),
        .init(key: "corpus__paragraphs_and_headings__w400__sel_false", kind: "corpus", sample: "paragraphs_and_headings", width: 400, selectable: false, firstPassHeight: nil, height: 347.33333333333331, bytes: 56406, sha256: "4517b746c50013f4cc4fa38304a15836858561b744f7ca8a0092f1ec5e09b474"),
        .init(key: "corpus__paragraphs_and_headings__w400__sel_true", kind: "corpus", sample: "paragraphs_and_headings", width: 400, selectable: true, firstPassHeight: nil, height: 347.33333333333331, bytes: 56356, sha256: "5480c9df20818b7c7fb60d2036ee25ee9793a2480d626440b8cf8f9211402b3f"),
        .init(key: "corpus__tight_and_loose_lists__w400__sel_false", kind: "corpus", sample: "tight_and_loose_lists", width: 400, selectable: false, firstPassHeight: nil, height: 174.66666666666666, bytes: 19497, sha256: "bda4767c36d3d76024ff172c0a608ecb41b29c5484f260c9a205335a76d5b18e"),
        .init(key: "corpus__tight_and_loose_lists__w400__sel_true", kind: "corpus", sample: "tight_and_loose_lists", width: 400, selectable: true, firstPassHeight: nil, height: 174.66666666666666, bytes: 19497, sha256: "bda4767c36d3d76024ff172c0a608ecb41b29c5484f260c9a205335a76d5b18e"),
        .init(key: "corpus__nested_lists__w400__sel_false", kind: "corpus", sample: "nested_lists", width: 400, selectable: false, firstPassHeight: nil, height: 258, bytes: 25423, sha256: "79f2695c64a65b64cf9a391cd2b03d06374a2e3030f877fc47c9db06fd27b8c5"),
        .init(key: "corpus__nested_lists__w400__sel_true", kind: "corpus", sample: "nested_lists", width: 400, selectable: true, firstPassHeight: nil, height: 258, bytes: 25423, sha256: "79f2695c64a65b64cf9a391cd2b03d06374a2e3030f877fc47c9db06fd27b8c5"),
        .init(key: "corpus__numbered_1_to_12__w400__sel_false", kind: "corpus", sample: "numbered_1_to_12", width: 400, selectable: false, firstPassHeight: nil, height: 462, bytes: 61747, sha256: "07b52d6f5b854a2f41d9f56d2d645a77e3dec10d16488b13614f75aa7c20798d"),
        .init(key: "corpus__numbered_1_to_12__w400__sel_true", kind: "corpus", sample: "numbered_1_to_12", width: 400, selectable: true, firstPassHeight: nil, height: 462, bytes: 61747, sha256: "07b52d6f5b854a2f41d9f56d2d645a77e3dec10d16488b13614f75aa7c20798d"),
        .init(key: "corpus__task_lists__w400__sel_false", kind: "corpus", sample: "task_lists", width: 400, selectable: false, firstPassHeight: nil, height: 136, bytes: 18463, sha256: "a5eda9732147fca230df9f14780b7c26920957a8a9d39f52e5d92a1321ee1548"),
        .init(key: "corpus__task_lists__w400__sel_true", kind: "corpus", sample: "task_lists", width: 400, selectable: true, firstPassHeight: nil, height: 136, bytes: 18463, sha256: "a5eda9732147fca230df9f14780b7c26920957a8a9d39f52e5d92a1321ee1548"),
        .init(key: "corpus__quotes_with_lists_code_and_rules__w400__sel_false", kind: "corpus", sample: "quotes_with_lists_code_and_rules", width: 400, selectable: false, firstPassHeight: nil, height: 371, bytes: 32643, sha256: "f904e2f9c2782c6eb54b6f2bea4c69fd0bdf3c5b56574985de47d250066440bd"),
        .init(key: "corpus__quotes_with_lists_code_and_rules__w400__sel_true", kind: "corpus", sample: "quotes_with_lists_code_and_rules", width: 400, selectable: true, firstPassHeight: nil, height: 371, bytes: 32643, sha256: "f904e2f9c2782c6eb54b6f2bea4c69fd0bdf3c5b56574985de47d250066440bd"),
        .init(key: "corpus__tables_code_rules_and_reply__w400__sel_false", kind: "corpus", sample: "tables_code_rules_and_reply", width: 400, selectable: false, firstPassHeight: nil, height: 452.66666666666663, bytes: 58545, sha256: "2823c002a350d066e9a23b868a8b0281b15bbd69ffa268bbe0d1cfd16053ae42"),
        .init(key: "corpus__tables_code_rules_and_reply__w400__sel_true", kind: "corpus", sample: "tables_code_rules_and_reply", width: 400, selectable: true, firstPassHeight: nil, height: 452.66666666666663, bytes: 58520, sha256: "ba9ad7603bf83b5d0a931ce833069be2b92d38e8e5b0408491e58178684742c9"),
        .init(key: "bench__reply__w400", kind: "bench", sample: "reply", width: 400, selectable: false, firstPassHeight: 887, height: 887, bytes: 156236, sha256: "abfa6a2d07732878d7116437c926750457d9cea04658691b23c8201676b27c29"),
        .init(key: "bench__notice__w400", kind: "bench", sample: "notice", width: 400, selectable: false, firstPassHeight: 437, height: 437, bytes: 91674, sha256: "447b15ba67b9e39c9786c372f9c3213d395b7ebc94b65b2c089a129114421566"),
        .init(key: "bench__short__w400", kind: "bench", sample: "short", width: 400, selectable: false, firstPassHeight: 42, height: 42, bytes: 6173, sha256: "72086d3040a618802498d61adc3b9a52c6c97876f44c4ad595e0696bf6d4fb89"),
        .init(key: "bench__paragraphs__w400", kind: "bench", sample: "paragraphs", width: 400, selectable: false, firstPassHeight: 535.33333333333326, height: 535.33333333333326, bytes: 129736, sha256: "b8b08e883184688f30a907923ed410b41e900513165bb44fba72468a20c8fee2"),
        .init(key: "bench__list__w400", kind: "bench", sample: "list", width: 400, selectable: false, firstPassHeight: 641.66666666666663, height: 641.66666666666663, bytes: 125610, sha256: "f2e3731500b78f78dfde41a53fdaf9174904cc5e1919bebca047b4c1d8f10ccf"),
        .init(key: "bench__table__w400", kind: "bench", sample: "table", width: 400, selectable: false, firstPassHeight: 506, height: 506, bytes: 56935, sha256: "3a4f1090eb6609b97b49ce3c78b5efe163e389a087dced257b4dd4010055e036"),
        .init(key: "bench__code__w400", kind: "bench", sample: "code", width: 400, selectable: false, firstPassHeight: 679, height: 679, bytes: 144020, sha256: "63bad2e60f6417de66e479cc0abab52e28aaf2c39ef067e25fdd947c2b92c907"),
    ]

    /// Cross-revision parity check comparing `NativeChatMarkdownBody` (always-on Passes 1-7)
    /// against the 35 UIKit PNG digests, byte counts, first-pass heights, and settled heights
    /// captured from `e1b1eb1ed` (fork `c6d0fcc`).
    @MainActor
    func testDefaultConfigurationMatchesForkC6d0fccBaseline() async throws {
        for snippet in [
            "let margin = max(own, child)",
            "let x = 1",
            "for index in rows.indices {\n    measure(rows[index])\n}",
            "for _ in 0..<6 {\n    guard let pass = layoutPass(placing: false) else { break }\n    last = pass.geometry\n    if !pass.changed { break }\n}",
            (1...30).map { "let value\($0) = ledger.prefix[index + \($0)] + origin // line \($0)" }.joined(separator: "\n"),
        ] {
            _ = await NativeSourceHighlighting.shared.attributed(.init(source: snippet, language: "swift", dark: false))
        }

        let fitting = CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 2400))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }

        let baselineDir = ProcessInfo.processInfo.environment["RIPUL_COMPARE_BASELINE_DIR"]
        let checkExactSHA = UIDevice.current.systemVersion.hasPrefix("27.") && abs(UIScreen.main.scale - 3.0) < 0.01

        for record in Self.c6d0fccBaseline {
            let text: String
            if record.kind == "corpus" {
                text = try XCTUnwrap(corpus.first { $0.name == record.sample }?.text)
            } else {
                text = try XCTUnwrap(Self.benchSamples.first { $0.name == record.sample }?.text) + "\n\nRound 0."
                if let expectedFirstPass = record.firstPassHeight {
                    let host = UIHostingController(
                        rootView: NativeChatMarkdownBody(content: text, selectable: false)
                    )
                    host.sizingOptions = []
                    host.safeAreaRegions = []
                    host.view.frame = CGRect(x: 0, y: 0, width: 400, height: 10)
                    window.rootViewController?.view.addSubview(host.view)
                    let actualFirstPass = host.sizeThatFits(in: fitting).height
                    host.view.removeFromSuperview()
                    XCTAssertEqual(
                        actualFirstPass,
                        expectedFirstPass,
                        accuracy: 0.5,
                        "c6d0fcc first-pass height mismatch for \(record.key)"
                    )
                }
            }

            let expectedPNG: Data? = try {
                guard let dir = baselineDir, !dir.isEmpty else { return nil }
                return try Data(contentsOf: URL(fileURLWithPath: (dir as NSString).appendingPathComponent("\(record.key).png")))
            }()

            let snap = render(text, width: record.width, selectable: record.selectable)
            let actualPNG = try XCTUnwrap(snap.imageData)
            let actualSHA = SHA256.hash(data: actualPNG).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(
                snap.height,
                record.height,
                accuracy: 0.5,
                "c6d0fcc settled height mismatch for \(record.key)"
            )
            if checkExactSHA {
                XCTAssertEqual(
                    actualPNG.count,
                    record.bytes,
                    "c6d0fcc PNG byte count mismatch for \(record.key)"
                )
                XCTAssertEqual(
                    actualSHA,
                    record.sha256,
                    "c6d0fcc PNG SHA-256 mismatch for \(record.key)"
                )
            }
            if let expectedPNG {
                XCTAssertEqual(
                    actualPNG,
                    expectedPNG,
                    "c6d0fcc raw PNG bytes mismatch for \(record.key)"
                )
            }
        }
    }

    #if DEBUG
    @MainActor
    func testProfileSamplesWhenRequested() {
        guard let mode = ProcessInfo.processInfo.environment["RIPUL_MD_PROFILE"], !mode.isEmpty else {
            return
        }
        let width: CGFloat = 400
        let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 1600))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }

        let replySample = Self.benchSamples.first { $0.name == "reply" }!.text
        let paragraphsSample = Self.benchSamples.first { $0.name == "paragraphs" }!.text
        let listSample = Self.benchSamples.first { $0.name == "list" }!.text
        let tableSample = Self.benchSamples.first { $0.name == "table" }!.text
        let iterations = Int(ProcessInfo.processInfo.environment["RIPUL_MD_PROFILE_ITERS"] ?? "") ?? 250

        let baseText: String
        var isPlain = false
        switch mode {
        case "list", "list_v7":
            baseText = listSample
        case "plain_list":
            baseText = listSample; isPlain = true
        case "table", "table_v7":
            baseText = tableSample
        case "plain_table":
            baseText = tableSample; isPlain = true
        case "reply", "reply_v7":
            baseText = replySample
        case "plain_reply":
            baseText = replySample; isPlain = true
        case "paragraphs", "paragraphs_v7":
            baseText = paragraphsSample
        case "plain_paragraphs":
            baseText = paragraphsSample; isPlain = true
        default:
            baseText = listSample + "\n\n" + tableSample
        }

        // Pre-parse documents into cache so Time Profiler captures pure SwiftUI view/layout work,
        // matching warm parse cache in chat scrolling, or uncached when RIPUL_MD_UNCACHED=1.
        let uncached = ProcessInfo.processInfo.environment["RIPUL_MD_UNCACHED"] == "1"
        let selectable = ProcessInfo.processInfo.environment["RIPUL_MD_SELECTABLE"] == "1"
        let texts = (0..<iterations).map { i in
            uncached ? "\(baseText)\n\nRound \(i)." : "\(baseText)\n\nRound \(i % 32)."
        }
        if !uncached {
            for i in 0..<32 {
                _ = NativeChatMarkdownDocument.parse("\(baseText)\n\nRound \(i).", contextMentions: false)
            }
        }

        let attachAsChild = ProcessInfo.processInfo.environment["RIPUL_MD_CHILD_VC"] == "1"
        let start = CACurrentMediaTime()
        var totalHeight: CGFloat = 0
        if isPlain {
            for text in texts {
                let plainRoot: AnyView = selectable
                    ? AnyView(Text(text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled))
                    : AnyView(Text(text).frame(maxWidth: .infinity, alignment: .leading))
                let host = UIHostingController(rootView: plainRoot)
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                host.view.alpha = 0
                host.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
                if attachAsChild, let parent = window.rootViewController {
                    parent.addChild(host)
                    parent.view.addSubview(host.view)
                    host.didMove(toParent: parent)
                } else {
                    window.rootViewController?.view.addSubview(host.view)
                }
                totalHeight += host.sizeThatFits(in: fitting).height
                if host.parent != nil {
                    host.willMove(toParent: nil)
                }
                host.view.removeFromSuperview()
                if host.parent != nil {
                    host.removeFromParent()
                }
            }
            let elapsedMs = (CACurrentMediaTime() - start) * 1000
            print(String(
                format: "[MDPROFILE] mode=%@ sel=%d iters=%d total=%.1fms avg=%.2fms sumH=%.0f",
                mode, selectable ? 1 : 0, iterations, elapsedMs, elapsedMs / Double(iterations), totalHeight
            ))
            return
        }
        for text in texts {
            let root = NativeChatMarkdownBody(content: text, selectable: selectable)
            let host = UIHostingController(rootView: root)
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.alpha = 0
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
            if attachAsChild, let parent = window.rootViewController {
                parent.addChild(host)
                parent.view.addSubview(host.view)
                host.didMove(toParent: parent)
            } else {
                window.rootViewController?.view.addSubview(host.view)
            }
            totalHeight += host.sizeThatFits(in: fitting).height
            if host.parent != nil {
                host.willMove(toParent: nil)
            }
            host.view.removeFromSuperview()
            if host.parent != nil {
                host.removeFromParent()
            }
        }
        let elapsedMs = (CACurrentMediaTime() - start) * 1000
        print(String(
            format: "[MDPROFILE] mode=%@ sel=%d iters=%d total=%.1fms avg=%.2fms sumH=%.0f",
            mode, selectable ? 1 : 0, iterations, elapsedMs, elapsedMs / Double(iterations), totalHeight
        ))
    }
    #endif

    private static var benchSamples: [(name: String, text: String)] {
        let paragraph = "The list measures each row as it comes near the screen, and a row's text is laid out by MarkdownUI in a hosting controller of its own. Long replies take the most time, so this paragraph is long enough to wrap over several lines at a phone's width, with **bold**, *emphasis* and `inline code` in it."
        let reply = """
        ## What changed

        \(paragraph)

        \(paragraph)

        - The passes stop at the first that changes nothing, measured with `[LISTSLOW]`.
        - Rows near the screen are placed once a layout, far ones keep their frames.
        - Positions come from an array in the rows' order, built once per change of rows.
        - Rows past 200 are dropped two a layout, not forty at once.
        - Text is parsed once per message and kept in a cache of 128 messages.
        - The thermal state is read every minute and written to the journal.

        | | Before | After |
        |---|---|---|
        | Layout a frame | 1.16 ms | 0.50 ms |
        | Positions a layout | 2.6 ms | 0.2 ms |
        | Worst frame | 82 ms | 25 ms |

        ```swift
        for _ in 0..<6 {
            guard let pass = layoutPass(placing: false) else { break }
            last = pass.geometry
            if !pass.changed { break }
        }
        ```

        \(paragraph)
        """
        let noticeParagraph = "Trainyard: the ios train you asked for has arrived. The commit shipped. Built and published on Macbook: it had more room (load 0.19 per core, 16 of 36 GB in use, against load 0.66 per core here), and its build folder is warm."
        let notice = [noticeParagraph, noticeParagraph, "This is an automatic notice from Trainyard, not from a person or another agent, and it needs no reply. If something was waiting on this train, carry on with it; if nothing was, there is nothing to do.", noticeParagraph, noticeParagraph].joined(separator: "\n\n")
        let paragraphs = [paragraph, paragraph, paragraph, paragraph, paragraph].joined(separator: "\n\n")
        let list = (1...16).map { "- Item \($0): the rows near the screen are placed once a layout, with `code` and **bold** in it." }
            .joined(separator: "\n")
        let table = "| Part | Before | After |\n|---|---|---|\n" + (1...14).map { "| Layout part \($0) | \($0 * 3).2 ms | \($0).1 ms |" }
            .joined(separator: "\n")
        let code = "```swift\n" + (1...30).map { "let value\($0) = ledger.prefix[index + \($0)] + origin // line \($0)" }
            .joined(separator: "\n") + "\n```"
        return [
            ("reply", reply),
            ("notice", notice),
            ("short", "Thanks, that's done: the build is on the phone."),
            ("paragraphs", paragraphs),
            ("list", list),
            ("table", table),
            ("code", code),
        ]
    }
    #endif

    @MainActor
    func testPass6BulletListStreamingAndIdleConvergence() async {
        _ = await NativeSourceHighlighting.shared.attributed(.init(
            source: """
            cd /Users/petermaude/repos/batch-acceptance-20261111
            /Users/petermaude/.ripul/bin/ripul-train batch \\
              --label "acceptance-distributed" \\
              --each 'inbox/*.raw' \\
              -- /usr/bin/python3 transcribe_sim.py {} config/vocab.bin {out}
            """,
            language: "bash",
            dark: false
        ))

        let msg15885 = """
        Canary #8 (build 202611111534, b7304295d) is published.

        - **Studio:** already running the batch code; its Trainyard restarted on the new checkout at 15:30.
        - **Mac mini:** still on the previous canary. Its host installs canary #8 once its agents are idle, and the Antigravity agent there is busy getting the acceptance run ready. A job (job_1627) watches the mini and will tell me when its host is running the new build.
        - **MacBook:** still stuck on c83d32c62. A `sudo` prompt has been waiting for your password there for 15 hours: the Shell chat running the Xcode 27.3 migration (`~/.ripul/xcode-migration-27.3/activate.sh`). While that chat's turn stays open, the host never sees its agents idle, so it never updates. Only you can clear it, by entering the password on the MacBook or stopping that chat. I've recorded it as obs_mwcaeckw, along with the wider gap: nothing tells you a prompt like that is waiting.

        Once the mini is on the new build and the Antigravity agent has replied with its plan, I'll check the plan and tell it to start the run on the Studio and the mini.
        """

        let msg15886 = """
        [Agent reply · from "Trainyard as a job runner (Mac mini)" (machine-2B451796DFEA4A2D91EBE09D2DCBA8B5/cli_270a2248-8700-428b-88f6-0c147a03c426) · Antigravity · antigravity-cli-raw-default · hop 4/8]
        The acceptance fixture is staged and pre-checked on the mini at `/Users/petermaude/repos/batch-acceptance-20261111` (no batch started yet).

        ### 1. Prepared Fixture (`/Users/petermaude/repos/batch-acceptance-20261111`)
        - **Outside any git repository:** `/Users/petermaude/repos` has no `.git` above it, is not a container root, and is outside macOS privacy-guarded folders (`~/Documents`, `~/Desktop`, `~/Downloads`).
        - **Script (`transcribe_sim.py`, 922 B, invoked via `/usr/bin/python3`):**
          - Probing Studio + mini showed differing login-shell `node`/`python3` versions (`node` 23.6 vs 24.x; `python3` 3.9 vs 3.14), whereas `/usr/bin/python3` (Xcode 27.1 CLT) matches on both and Studio already answers `eligible: true, batchJobs: true`. (MacBook is on `Trainyard c83d32c62`, so [`Batches`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/batches.mjs#L765-L768) automatically leaves it untouched.)
          - Runs `115,000,000` PBKDF2-HMAC-SHA256 iterations (~22 s of deterministic single-core CPU work per item) and writes `{ input, host, digest, bytes, cpuSeconds, finishedAt }` to `{out}`.
        - **Inputs omitted from snapshot (~10.8 MB total):**
          - `inbox/item-01.raw` … `inbox/item-42.raw`: **42 files × 256 KB** (passed via `--each 'inbox/*.raw'`), with **`inbox/item-17.raw`** prefixed by `CORRUPT_FRAME\\n`.
          - `config/vocab.bin`: **64 KB** shared input passed via `--in config/vocab.bin`.
          - Pre-checked with [`takeSnapshot`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/fleet-snapshot.mjs#L365): `git ls-tree -r` lists **only `transcribe_sim.py`**.

        ---

        ### 2. Commands I Will Run When You Say Go

        1. **Distributed batch across Studio + Mac mini (41 good + 1 bad input):**
           ```bash
           cd /Users/petermaude/repos/batch-acceptance-20261111
           /Users/petermaude/.ripul/bin/ripul-train batch \\
             --label "acceptance-distributed" \\
             --each 'inbox/*.raw' \\
             -- /usr/bin/python3 transcribe_sim.py {} config/vocab.bin {out}
           ```
           *(End turn immediately; woken once by the single `batch-ended` notice.)*

        ---

        ### 3. What a Pass Looks Like for Each Check

        | Check | Pass Criteria |
        |---|---|
        | **Plain folder & snapshot exclusion** | Runs outside Git (`plain: true`); `git ls-tree -r <snapshot_commit>` lists **only `transcribe_sim.py`**. |
        | **Warm workers & cross-Mac spread** | Studio (`batchCapacity = 4` of `5`) and Mac mini (`batchCapacity = 3` of `4`) both execute items. |

        ---

        ### 4. Proving `"A Mac in use takes no new items"` Without Touching Peter's MacBook

        1. **What is already proven today without live changes:**
           - [`xcode-signin.test.mjs`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/xcode-signin.test.mjs) verifies [`macInUse`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/xcode-signin.mjs#L112-L120).
           - [`batches.test.mjs`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/batches.test.mjs#L292-L385) proves end-to-end that `inUse: true` starts 0 items.
        2. **If we also want a live multi-Mac daemon proof across Studio + mini:**
           - Add a **batch-scoped** `pretendInUse` list (`--pretend-in-use <machine>`) stored **on that batch record only**.
           - In [`probeJob`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/fleet-worker.mjs#L550) and [`schedulePass`](file:///Users/petermaude/repos/ripul-batch-jobs/ripul-native-app/macOS/trainyard/batches.mjs#L818), treat `inUse` as `true` **for that batch alone**.
           - Live proof with that flag:
             - Start a 12-item batch across Studio + mini; once wave 1 is running on both, mark `Studio` in `pretendInUse` on that batch;
             - Mark both `Studio` and `Mac mini` in `pretendInUse` -> batch pauses at `running: 0, waitingForIdle: true`.
        """

        #if canImport(UIKit)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 424, height: 920))
        let rootVC = UIViewController()
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for contextMentions in [false, true] {
            for clearCache in [true, false] {
                _BulletedListLayoutDebug.reset(clearProbeCache: clearCache, enabled: true)
                defer { _ = _BulletedListLayoutDebug.stop() }

                var prefixes: [String] = []
                var idx = msg15885.startIndex
                while idx < msg15885.endIndex {
                    idx = msg15885.index(idx, offsetBy: 24, limitedBy: msg15885.endIndex) ?? msg15885.endIndex
                    prefixes.append(String(msg15885[..<idx]))
                }

                let makeView: (String, Bool) -> AnyView = { text, mentions in
                    AnyView(
                        NativeChatMarkdownBody(
                            content: text,
                            contextMentions: mentions,
                            streamsByBlock: true,
                            selectable: true
                        )
                    )
                }

                let host1 = UIHostingController(rootView: makeView(prefixes[0], contextMentions))
                host1.sizingOptions = []
                host1.safeAreaRegions = []
                rootVC.addChild(host1)
                rootVC.view.addSubview(host1.view)
                host1.didMove(toParent: rootVC)

                for prefix in prefixes {
                    host1.rootView = makeView(prefix, contextMentions)
                    let s = host1.sizeThatFits(in: CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
                    host1.view.frame = CGRect(x: 12, y: 0, width: 400, height: ceil(s.height))
                    host1.view.setNeedsLayout()
                    host1.view.layoutIfNeeded()
                    try? await Task.sleep(nanoseconds: 4_000_000)
                }

                // Mount second row (msg15886, warm cache, 3-level nested list + code + table)
                let host2 = UIHostingController(rootView: makeView(msg15886, true))
                host2.sizingOptions = []
                host2.safeAreaRegions = []
                rootVC.addChild(host2)
                rootVC.view.addSubview(host2.view)
                host2.didMove(toParent: rootVC)
                let s2 = host2.sizeThatFits(in: CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
                host2.view.frame = CGRect(x: 12, y: 300, width: 400, height: ceil(s2.height))
                host2.view.setNeedsLayout()
                host2.view.layoutIfNeeded()
                try? await Task.sleep(nanoseconds: 80_000_000)

                let settled = _BulletedListLayoutDebug.snapshot()
                var tickDeltas: [Int] = []
                for _ in 0..<25 {
                    let b = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
                    try? await Task.sleep(nanoseconds: 16_000_000)
                    let a = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
                    tickDeltas.append(a - b)
                }
                let finalSnap = _BulletedListLayoutDebug.snapshot()
                print("[SDK-CONVERGE-IOS] mentions=\(contextMentions) cold=\(clearCache) settled=\(settled) final=\(finalSnap) ticks=\(tickDeltas)")

                host1.willMove(toParent: nil); host1.view.removeFromSuperview(); host1.removeFromParent()
                host2.willMove(toParent: nil); host2.view.removeFromSuperview(); host2.removeFromParent()

                XCTAssertEqual(finalSnap.sizeThatFitsCalls - settled.sizeThatFitsCalls, 0)
            }
        }

        // Also exercise full NativeChatListScroller + NativeChatMessageStore + ripulThemeRoot + NativeAdaptiveGroupBubbleLayout
        _BulletedListLayoutDebug.reset(clearProbeCache: true, enabled: true)
        defer { _ = _BulletedListLayoutDebug.stop() }

        let bridge = AgentBridge()
        bridge.nativeChatScrollerEnabled = true
        let chatHost = UIHostingController(
            rootView: AgentView(
                configuration: AgentConfiguration(baseURL: URL(string: "http://127.0.0.1:9")!),
                bridge: bridge
            ) { _ in EmptyView() }
            .ripulThemeRoot(theme: "ripul")
        )
        rootVC.addChild(chatHost)
        chatHost.view.frame = CGRect(x: 0, y: 0, width: 424, height: 920)
        rootVC.view.addSubview(chatHost.view)
        chatHost.didMove(toParent: rootVC)
        defer {
            chatHost.willMove(toParent: nil)
            chatHost.view.removeFromSuperview()
            chatHost.removeFromParent()
        }

        await bridge.focusSession(id: "repro-chat")
        var history: [[String: Any]] = []
        for i in 0..<20 {
            let isUser = (i % 2 == 0)
            let role = isUser ? "user" : "assistant"
            let rowContent = (i % 3 == 0) ? msg15885 : "Plain message \(i) before streaming."
            let ts = 1_729_900_000_000.0 + Double(i) * 1000.0
            var entry: [String: Any] = [:]
            entry["messageId"] = "m-\(i)"
            entry["chatId"] = "repro-chat"
            entry["role"] = role
            entry["kind"] = role
            entry["content"] = rowContent
            entry["status"] = "complete"
            entry["timestamp"] = ts
            entry["isOwnMessage"] = isUser
            entry["isGroupChat"] = true
            if isUser {
                entry["senderLabel"] = "Peter Maude"
            }
            history.append(entry)
        }
        bridge.nativeChat.applyBackfill(history, chatId: "repro-chat")
        try? await Task.sleep(nanoseconds: 150_000_000)

        // Stream msg15885 token-by-token, then deliver incoming group bubble with bullets only
        var idx = msg15885.startIndex
        while idx < msg15885.endIndex {
            idx = msg15885.index(idx, offsetBy: 20, limitedBy: msg15885.endIndex) ?? msg15885.endIndex
            bridge.nativeChat.applyPatch([[
                "messageId": "m-stream-1",
                "chatId": "repro-chat",
                "role": "assistant",
                "kind": "assistant",
                "content": String(msg15885[..<idx]),
                "status": idx == msg15885.endIndex ? "complete" : "streaming",
                "timestamp": 1_729_900_050_000.0,
                "isGroupChat": true,
            ]], chatId: "repro-chat")
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        bridge.nativeChat.applyPatch([[
            "messageId": "m-group-bullets",
            "chatId": "repro-chat",
            "role": "user",
            "kind": "user",
            "content": msg15885,
            "status": "complete",
            "timestamp": 1_729_900_055_000.0,
            "isOwnMessage": false,
            "isGroupChat": true,
            "senderLabel": "Agent · Trainyard",
        ]], chatId: "repro-chat")
        try? await Task.sleep(nanoseconds: 250_000_000)

        let bulletsOnlySettled = _BulletedListLayoutDebug.snapshot()
        var bulletsOnlyTicks: [Int] = []
        for _ in 0..<20 {
            let b = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
            try? await Task.sleep(nanoseconds: 20_000_000)
            let a = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
            bulletsOnlyTicks.append(a - b)
        }
        let bulletsOnlyFinal = _BulletedListLayoutDebug.snapshot()
        print("[AGENTVIEW-GROUP-BULLETS] settled=\(bulletsOnlySettled) final=\(bulletsOnlyFinal) ticks=\(bulletsOnlyTicks)")

        // Now deliver exact [15886] incoming group bubble (nested bullet lists + bash code + table)
        bridge.nativeChat.applyPatch([[
            "messageId": "m-reply-2",
            "chatId": "repro-chat",
            "role": "user",
            "kind": "user",
            "content": msg15886,
            "status": "complete",
            "timestamp": 1_729_900_060_000.0,
            "isOwnMessage": false,
            "isGroupChat": true,
            "senderLabel": "Agent · Trainyard as a job runner (Mac mini)",
        ]], chatId: "repro-chat")
        try? await Task.sleep(nanoseconds: 300_000_000)

        let listSettled = _BulletedListLayoutDebug.snapshot()
        var listTicks: [Int] = []
        for _ in 0..<30 {
            let b = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
            try? await Task.sleep(nanoseconds: 20_000_000)
            let a = _BulletedListLayoutDebug.snapshot().sizeThatFitsCalls
            listTicks.append(a - b)
        }
        let listFinal = _BulletedListLayoutDebug.snapshot()
        print("[AGENTVIEW-CONVERGE-IOS] settled=\(listSettled) final=\(listFinal) corr=\(NativeChatListScroller.debugCorrections) ticks=\(listTicks)")
        XCTAssertEqual(bulletsOnlyFinal.sizeThatFitsCalls - bulletsOnlySettled.sizeThatFitsCalls, 0)
        XCTAssertEqual(listFinal.sizeThatFitsCalls - listSettled.sizeThatFitsCalls, 0)
        #endif
    }

    /// Simulates container layouts (such as `NativeAdaptiveGroupBubbleLayout` or an ideal-size probe)
    /// that measure a Markdown body at `firstWidth` (or `.unspecified` when `nil`) before measuring
    /// and placing it at `placedWidth`.
    private struct TrialThenPlacedWidthLayout: Layout {
        let firstWidth: CGFloat?
        let placedWidth: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
            guard let child = subviews.first else { return .zero }
            if let firstWidth {
                _ = child.sizeThatFits(ProposedViewSize(width: firstWidth, height: nil))
            } else {
                _ = child.sizeThatFits(.unspecified)
            }
            let settled = child.sizeThatFits(ProposedViewSize(width: placedWidth, height: nil))
            return CGSize(width: placedWidth, height: settled.height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
            guard let child = subviews.first else { return }
            child.place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: placedWidth, height: bounds.height)
            )
        }
    }

    private final class HeightProbeBox {
        var height: CGFloat = 0
    }

    @MainActor
    func testDirectBlocksGroupBubbleTableRemeasuresToPlacedWidth() async throws {
        let sample = """
        ### What a Pass Looks Like for Each Check

        Introductory prose before the table so `DirectBlockSequenceView` uses `BlockSpacedStackLayout`.

        | Check | Pass Criteria |
        |---|---|
        | **Plain folder & snapshot exclusion** | Runs outside Git (`plain: true`); `git ls-tree -r <snapshot_commit>` lists **only `transcribe_sim.py`** (0 of the 42 `inbox/*.raw` files and no `config/vocab.bin`). |
        | **Warm workers & cross-Mac spread** | Studio (`batchCapacity = 4` of `5`) and Mac mini (`batchCapacity = 3` of `4`) both execute items (`host` field across `out/item-*.json` split across Studio and mini). |
        | **Two-Mac wall-clock speedup vs `--here`** | Mini alone (`3` batch slots, 42 × ~22 s ≈ ~308 s) vs Studio + mini (`4 + 3 = 7` batch slots, ≈ ~150–175 s): **~1.8×–2.1× wall-clock speedup** across the two headless Macs. |

        Closing prose after the table.
        """

        @MainActor
        func measureSettledHeight<Content: View>(_ view: Content) async -> CGFloat {
            let probe = HeightProbeBox()
            let tracked = view
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { probe.height = geo.size.height }
                            .onChange(of: geo.size.height) { _, newValue in probe.height = newValue }
                    }
                )
                .ripulThemeRoot(theme: "ripul")
            #if canImport(UIKit)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 424, height: 1200))
            let vc = UIHostingController(rootView: VStack(spacing: 0) { tracked; Spacer(minLength: 0) })
            window.rootViewController = vc
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 120_000_000)
            window.layoutIfNeeded()
            return probe.height
            #elseif canImport(AppKit)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 424, height: 1200),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            let host = NSHostingView(rootView: VStack(spacing: 0) { tracked; Spacer(minLength: 0) })
            host.frame = NSRect(x: 0, y: 0, width: 424, height: 1200)
            window.contentView = host
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 120_000_000)
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            return probe.height
            #endif
        }

        let referenceHeight = await measureSettledHeight(
            NativeChatMarkdownBody(
                content: sample,
                selectable: true
            )
            .frame(width: 365)
        )
        XCTAssertGreaterThan(referenceHeight, 100)

        let trials: [(label: String, firstWidth: CGFloat?)] = [
            ("side283->under365", 283),
            ("unspecified0->placed365", nil),
        ]

        for trial in trials {
            let settled = await measureSettledHeight(
                TrialThenPlacedWidthLayout(firstWidth: trial.firstWidth, placedWidth: 365) {
                    NativeChatMarkdownBody(
                        content: sample,
                        selectable: true
                    )
                }
            )
            XCTAssertEqual(
                settled,
                referenceHeight,
                accuracy: 0.5,
                "Expected (\(trial.label)) settled height \(settled) to match 365pt reference \(referenceHeight)"
            )
        }
    }

    #if canImport(UIKit)
    private static func currentThreadCPUMilliseconds(port: thread_act_t) -> Double {
        var info = thread_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let userMs = Double(info.user_time.seconds) * 1000.0 + Double(info.user_time.microseconds) / 1000.0
        let sysMs = Double(info.system_time.seconds) * 1000.0 + Double(info.system_time.microseconds) / 1000.0
        return userMs + sysMs
    }

    private static func findChatListScroller(in root: UIView) -> NativeChatListScroller? {
        if let scroller = root as? NativeChatListScroller { return scroller }
        for sub in root.subviews {
            if let found = findChatListScroller(in: sub) { return found }
        }
        return nil
    }

    @MainActor
    func testReplayChatHistoryWhenRequested() async throws {
        guard let fixturePath = ProcessInfo.processInfo.environment["RIPUL_CHAT_REPLAY_JSON"],
              !fixturePath.isEmpty else {
            return
        }
        let rawData = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        let chatId = (payload["chatId"] as? String) ?? "replay-chat"
        let truncatedCount = (payload["truncatedCount"] as? Int) ?? 0
        let allMessages = try XCTUnwrap(payload["messages"] as? [[String: Any]])
        XCTAssertGreaterThan(allMessages.count, 50)

        // Pre-warm syntax highlighting for fenced code blocks in the fixture so cold JSContext boot does not skew Arm 1.
        for msg in allMessages {
            guard let text = msg["content"] as? String, text.contains("```") else { continue }
            let parts = text.components(separatedBy: "```")
            var idx = 1
            while idx < parts.count {
                let block = parts[idx]
                let firstNewline = block.firstIndex(of: "\n")
                let lang = firstNewline.map { String(block[..<$0]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let src = firstNewline.map { String(block[block.index(after: $0)...]) } ?? block
                _ = await NativeSourceHighlighting.shared.attributed(.init(source: src, language: lang.isEmpty ? "text" : lang, dark: false))
                idx += 2
            }
        }

        // Split at m-15885 if present (so Phase 1 backfills history before 15:41:50Z and Phase 2 streams/delivers m-15885..end),
        // otherwise backfill all but the last 40 messages and patch the tail.
        let splitIdx = allMessages.firstIndex { ($0["messageId"] as? String) == "m-15885" }
            ?? max(0, allMessages.count - 40)
        let backfillMessages = Array(allMessages[..<splitIdx])
        let tailMessages = Array(allMessages[splitIdx...])

        let mainPort = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, mainPort) }

        var awakeSince: Double = 0
        var runLoopBusyMs: Double = 0
        var maxTurnAwakeMs: Double = 0
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.max) { _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting {
                awakeSince = now
            } else if awakeSince > 0 {
                let dt = (now - awakeSince) * 1000.0
                runLoopBusyMs += dt
                if dt > maxTurnAwakeMs { maxTurnAwakeMs = dt }
                awakeSince = 0
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 424, height: 920))
        window.overrideUserInterfaceStyle = .light
        let rootVC = UIViewController()
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var baselineHeight: CGFloat?
        var baselineCorrectionsCount: Int?
        for round in 1...2 {
            NativeChatListScroller.debugCorrections = []
            _BulletedListLayoutDebug.reset(clearProbeCache: round == 1, enabled: true)

            let bridge = AgentBridge()
            bridge.nativeChatScrollerEnabled = true
            let chatHost = UIHostingController(
                rootView: AgentView(
                    configuration: AgentConfiguration(baseURL: URL(string: "http://127.0.0.1:9")!),
                    bridge: bridge
                ) { _ in EmptyView() }
                .ripulThemeRoot(theme: "ripul")
            )
            rootVC.addChild(chatHost)
            chatHost.view.frame = CGRect(x: 0, y: 0, width: 424, height: 920)
            rootVC.view.addSubview(chatHost.view)
            chatHost.didMove(toParent: rootVC)

            await bridge.focusSession(id: chatId)
            try? await Task.sleep(nanoseconds: 80_000_000)

            // Phase 1: Backfill initial history
            let cpu0 = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy0 = runLoopBusyMs
            maxTurnAwakeMs = 0
            bridge.nativeChat.applyBackfill(backfillMessages, truncatedCount: truncatedCount, chatId: chatId)
            window.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 250_000_000)
            let cpu1 = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy1 = runLoopBusyMs
            let backfillMaxTurn = maxTurnAwakeMs
            let snapAfterBackfill = _BulletedListLayoutDebug.snapshot()

            // Phase 2: Replay tail messages (streaming m-15885, delivering m-15886 + remaining messages)
            maxTurnAwakeMs = 0
            let cpu2Start = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy2Start = runLoopBusyMs
            for msg in tailMessages {
                if (msg["messageId"] as? String) == "m-15885", let full = msg["content"] as? String {
                    var idx = full.startIndex
                    while idx < full.endIndex {
                        idx = full.index(idx, offsetBy: 40, limitedBy: full.endIndex) ?? full.endIndex
                        var partial = msg
                        partial["content"] = String(full[..<idx])
                        partial["status"] = (idx == full.endIndex) ? "complete" : "streaming"
                        bridge.nativeChat.applyPatch([partial], truncatedCount: truncatedCount, chatId: chatId)
                        window.layoutIfNeeded()
                        try? await Task.sleep(nanoseconds: 8_000_000)
                    }
                } else {
                    bridge.nativeChat.applyPatch([msg], truncatedCount: truncatedCount, chatId: chatId)
                    window.layoutIfNeeded()
                    try? await Task.sleep(nanoseconds: 8_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            let cpu2End = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy2End = runLoopBusyMs
            let tailMaxTurn = maxTurnAwakeMs
            let snapAfterTail = _BulletedListLayoutDebug.snapshot()

            // Phase 3: Full end-to-end scroll Bottom -> Top -> Bottom through all rows
            let scroller = try XCTUnwrap(Self.findChatListScroller(in: chatHost.view))
            var slowTraceCount = 0
            let prevTrace = scroller.handle?.onTrace
            scroller.handle?.onTrace = { line in
                if line.contains("[LISTSLOW]") { slowTraceCount += 1 }
                prevTrace?(line)
            }

            maxTurnAwakeMs = 0
            let cpu3Start = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy3Start = runLoopBusyMs
            var scrollSteps = 0
            var maxStepCpuMs: Double = 0

            scroller.scrollViewWillBeginDragging(scroller)
            // Scroll upward from bottom all the way to top (mounting & measuring every row in the chat)
            var guardUp = 0
            while guardUp < 800 {
                guardUp += 1
                let minY = -scroller.adjustedContentInset.top
                if scroller.contentOffset.y <= minY + 1 { break }
                let stepCpu0 = Self.currentThreadCPUMilliseconds(port: mainPort)
                let targetY = max(minY, scroller.contentOffset.y - 320)
                scroller.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
                scroller.layoutIfNeeded()
                let stepCpu = Self.currentThreadCPUMilliseconds(port: mainPort) - stepCpu0
                if stepCpu > maxStepCpuMs { maxStepCpuMs = stepCpu }
                scrollSteps += 1
                if scrollSteps % 4 == 0 {
                    try? await Task.sleep(nanoseconds: 4_000_000)
                }
            }

            // Scroll downward from top all the way back to bottom
            var guardDown = 0
            while guardDown < 800 {
                guardDown += 1
                let minY = -scroller.adjustedContentInset.top
                let maxY = max(minY, scroller.contentSize.height + scroller.adjustedContentInset.bottom - scroller.bounds.height)
                if scroller.contentOffset.y >= maxY - 1 { break }
                let stepCpu0 = Self.currentThreadCPUMilliseconds(port: mainPort)
                let targetY = min(maxY, scroller.contentOffset.y + 320)
                scroller.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
                scroller.layoutIfNeeded()
                let stepCpu = Self.currentThreadCPUMilliseconds(port: mainPort) - stepCpu0
                if stepCpu > maxStepCpuMs { maxStepCpuMs = stepCpu }
                scrollSteps += 1
                if scrollSteps % 4 == 0 {
                    try? await Task.sleep(nanoseconds: 4_000_000)
                }
            }
            scroller.scrollViewDidEndDragging(scroller, willDecelerate: false)
            try? await Task.sleep(nanoseconds: 150_000_000)

            let cpu3End = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busy3End = runLoopBusyMs
            let scrollMaxTurn = maxTurnAwakeMs
            let snapAfterScroll = _BulletedListLayoutDebug.snapshot()

            // Phase 4: Sit completely idle for 2.0s (100 x 20ms) and verify 0 idle layout spin
            let cpuIdleStart = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busyIdleStart = runLoopBusyMs
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            let cpuIdleEnd = Self.currentThreadCPUMilliseconds(port: mainPort)
            let busyIdleEnd = runLoopBusyMs
            let snapFinal = _BulletedListLayoutDebug.stop()

            let backfillCpuMs = cpu1 - cpu0
            let tailCpuMs = cpu2End - cpu2Start
            let scrollCpuMs = cpu3End - cpu3Start
            let totalActiveCpuMs = backfillCpuMs + tailCpuMs + scrollCpuMs
            let idleCpuMs = cpuIdleEnd - cpuIdleStart

            let backfillBusyMs = busy1 - busy0
            let tailBusyMs = busy2End - busy2Start
            let scrollBusyMs = busy3End - busy3Start
            let idleBusyMs = busyIdleEnd - busyIdleStart

            let idleSizeThatFitsDelta = snapFinal.sizeThatFitsCalls - snapAfterScroll.sizeThatFitsCalls
            let settledContentHeight = scroller.contentSize.height
            let corrections = NativeChatListScroller.debugCorrections

            print(String(
                format: "[CHATREPLAY] round=%d arm=default rows=%d height=%.0f steps=%d | cpuMs(backfill=%.1f tail=%.1f scroll=%.1f total=%.1f maxStep=%.2f idle2s=%.2f) | awakeMs(backfill=%.1f[max=%.1f] tail=%.1f[max=%.1f] scroll=%.1f[max=%.1f] idle2s=%.2f) | bulletLayout(backfill=%d/%d tail=+%d/+%d scroll=+%d/+%d totalSizeThatFits=%d totalMeasure=%d probeStore=%d place=%d idleDelta=%d) | corr=%d(%@) slow=%d",
                round,
                bridge.nativeChat.rows.count,
                settledContentHeight,
                scrollSteps,
                backfillCpuMs, tailCpuMs, scrollCpuMs, totalActiveCpuMs, maxStepCpuMs, idleCpuMs,
                backfillBusyMs, backfillMaxTurn, tailBusyMs, tailMaxTurn, scrollBusyMs, scrollMaxTurn, idleBusyMs,
                snapAfterBackfill.sizeThatFitsCalls, snapAfterBackfill.measureCalls,
                snapAfterTail.sizeThatFitsCalls - snapAfterBackfill.sizeThatFitsCalls,
                snapAfterTail.measureCalls - snapAfterBackfill.measureCalls,
                snapAfterScroll.sizeThatFitsCalls - snapAfterTail.sizeThatFitsCalls,
                snapAfterScroll.measureCalls - snapAfterTail.measureCalls,
                snapFinal.sizeThatFitsCalls, snapFinal.measureCalls, snapFinal.probeStoreCalls, snapFinal.placeSubviewsCalls,
                idleSizeThatFitsDelta,
                corrections.count, corrections.prefix(6).joined(separator: ","),
                slowTraceCount
            ))

            chatHost.willMove(toParent: nil)
            chatHost.view.removeFromSuperview()
            chatHost.removeFromParent()

            XCTAssertEqual(
                idleSizeThatFitsDelta,
                0,
                "Expected 0 idle BulletedListLayout.sizeThatFits calls after full chat replay + scroll in round \(round)"
            )
            if let expectedHeight = baselineHeight, let maxCorr = baselineCorrectionsCount {
                XCTAssertEqual(
                    settledContentHeight,
                    expectedHeight,
                    accuracy: 0.5,
                    "Expected round \(round) settled chat height \(settledContentHeight) to equal round 1 \(expectedHeight)"
                )
                XCTAssertLessThanOrEqual(
                    corrections.count,
                    maxCorr,
                    "Expected round \(round) height corrections (\(corrections.count)) to not exceed round 1 (\(maxCorr))"
                )
            } else {
                baselineHeight = settledContentHeight
                baselineCorrectionsCount = corrections.count
            }
        }
    }
    #endif
}
#endif
