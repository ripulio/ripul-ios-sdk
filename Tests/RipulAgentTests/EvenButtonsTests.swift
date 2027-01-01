import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// Buttons in a row are one height whatever icon each has (`ripulEvenButtons`). Peter, 1 January 2027:
/// "two have an icon and one doesn't. But that shouldn't change the height of the buttons."
@MainActor
final class EvenButtonsTests: XCTestCase {
    /// Tall, short, wide and badged: left alone, each makes its button a height of its own.
    private let symbols = ["doc.text.magnifyingglass", "questionmark.circle", "square.and.arrow.up", "trash", "person.badge.plus",
                           "checkmark", "xmark", "chevron.down", "wand.and.stars", "person.crop.circle.badge.plus", "ladybug", "bolt"]
    private let sizes: [(String, ControlSize)] = [("mini", .mini), ("small", .small), ("regular", .regular), ("large", .large)]
    private let fonts: [(String, Font)] = [("caption2", .ripul(.caption2, weight: .semibold)), ("caption", .ripul(.caption, weight: .medium)),
                                           ("subheadline", .ripul(.subheadline)), ("body", .ripul(.body, weight: .medium))]

    private enum Look: String, CaseIterable { case bordered, prominent, glass, pill }

    /// A button as the app draws them: the system's looks, and a pill of words on a capsule.
    private struct Sample<Content: View>: View {
        let look: Look
        @ViewBuilder let content: () -> Content

        @ViewBuilder
        var body: some View {
            switch look {
            case .bordered: Button(action: {}, label: content).buttonStyle(.bordered)
            case .prominent: Button(action: {}, label: content).buttonStyle(.borderedProminent)
            case .glass:
                if #available(iOS 26.0, macOS 26.0, *) { Button(action: {}, label: content).buttonStyle(.glass) }
                else { Button(action: {}, label: content).buttonStyle(.bordered) }
            case .pill:
                Button(action: {}) {
                    content().padding(.horizontal, 8).padding(.vertical, 5).background(Color.gray, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func height(_ view: some View) -> CGFloat {
        #if os(iOS)
        let host = UIHostingController(rootView: view.fixedSize())
        host.safeAreaRegions = []
        return host.sizeThatFits(in: CGSize(width: 2000, height: 2000)).height
        #else
        return NSHostingView(rootView: view.fixedSize()).fittingSize.height
        #endif
    }

    private func eachLook(_ check: (_ look: Look, _ font: Font, _ size: ControlSize, _ words: CGFloat, _ name: String) -> Void) {
        for look in Look.allCases {
            for (sizeName, size) in sizes {
                for (fontName, font) in fonts {
                    // The font is the label's own, as the app sets it: the Mac's buttons take no notice of one around them.
                    let words = height(Sample(look: look) { Text("Stop").font(font) }.controlSize(size))
                    check(look, font, size, words, "\(look.rawValue), \(sizeName), \(fontName)")
                }
            }
        }
    }

    func testALabelsIconAddsNothingToItsButton() {
        eachLook { look, font, size, words, name in
            for symbol in symbols {
                let button = Sample(look: look) { Label("Stop", systemImage: symbol).font(font) }.ripulEvenButtons().controlSize(size)
                XCTAssertEqual(height(button), words, accuracy: 0.01, "\(symbol) in \(name)")
            }
        }
    }

    func testAnIconPlacedByHandAddsNothingEither() {
        eachLook { look, font, size, words, name in
            for symbol in symbols {
                let button = Sample(look: look) { HStack(spacing: 4) { Image(systemName: symbol).ripulEvenIcon(); Text("Stop") }.font(font) }
                    .controlSize(size)
                XCTAssertEqual(height(button), words, accuracy: 0.01, "\(symbol) in \(name)")
            }
        }
    }

    func testAnIconAloneIsAsTallAsTheWordsBesideIt() {
        eachLook { look, font, size, words, name in
            for symbol in symbols {
                let given = Sample(look: look) { Image(systemName: symbol).ripulEvenLoneIcon(font) }.controlSize(size)
                XCTAssertEqual(height(given), words, accuracy: 0.01, "\(symbol), its font given, in \(name)")
                let taken = Sample(look: look) { Image(systemName: symbol).ripulEvenLoneIcon().font(font) }.controlSize(size)
                XCTAssertEqual(height(taken), words, accuracy: 0.01, "\(symbol), the button's font, in \(name)")
            }
        }
    }

    func testABusyButtonIsTheHeightItWas() {
        eachLook { look, font, size, words, name in
            let beside = Sample(look: look) {
                HStack(spacing: 6) { ProgressView().controlSize(.small).ripulEvenIcon(); Text("Stop") }.font(font)
            }
            XCTAssertEqual(height(beside.controlSize(size)), words, accuracy: 0.01, "beside its words in \(name)")
            let alone = Sample(look: look) { ProgressView().controlSize(.small).ripulEvenLoneIcon(font) }
            XCTAssertEqual(height(alone.controlSize(size)), words, accuracy: 0.01, "in place of its words in \(name)")
        }
    }

    /// Only the height changes: nothing beside a button moves sideways.
    func testAButtonIsAsWideAsItWas() {
        func width(_ view: some View) -> CGFloat {
            #if os(iOS)
            return UIHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 2000, height: 2000)).width
            #else
            return NSHostingView(rootView: view.fixedSize()).fittingSize.width
            #endif
        }
        for symbol in symbols {
            let label = Label("Details", systemImage: symbol).font(.ripul(.caption2, weight: .semibold))
            XCTAssertEqual(width(label.ripulEvenButtons()), width(label.labelStyle(.titleAndIcon)), accuracy: 0.01, symbol)
        }
    }

    /// Words over two lines still make a taller button: nothing is cut.
    func testWordsOverTwoLinesStillGrowTheButton() {
        let one = height(Sample(look: .pill) { Label("Stop", systemImage: "trash") }.ripulEvenButtons())
        let two = height(Sample(look: .pill) { Label("Stop\nnow", systemImage: "trash") }.ripulEvenButtons())
        XCTAssertGreaterThan(two, one + 8)
    }
}

#if os(macOS)
/// The app's own rows, drawn and measured in the picture.
@MainActor
final class EvenButtonRowsDrawnTests: XCTestCase {
    private let scale = 2

    /// How tall each pill in the lowest row of `view` is, left to right, in points.
    private func pillHeights(_ view: some View, width: CGFloat = 420, height: CGFloat = 260) throws -> [CGFloat] {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .top).environment(\.colorScheme, .dark))
        host.wantsLayer = true
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()

        let (w, h) = (Int(width) * scale, Int(height) * scale)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            host.layer?.render(in: context)
        }
        func inked(_ x: Int, _ y: Int) -> Bool { pixels[(y * w + x) * 4 + 3] >= 12 }
        // In each column, the runs of ink as tall as a button; words and lines are shorter.
        let least = 15 * scale
        var runs = [[(Int, Int)]](repeating: [], count: w)
        for x in 0..<w {
            var start: Int?
            for y in 0...h {
                let on = y < h && inked(x, y)
                if on, start == nil { start = y }
                if !on, let from = start { if y - from >= least, y - from <= 40 * scale { runs[x].append((from, y)) }; start = nil }
            }
        }
        // The lowest row: the one the most columns agree on, whichever way up the layer was drawn.
        let middles = Dictionary(grouping: runs.flatMap { $0 }) { ($0.0 + $0.1) / 2 / (4 * scale) }
        guard let row = middles.max(by: { $0.value.count < $1.value.count })?.key else { return [] }
        var pills: [Int] = []
        var tallest = 0
        for x in 0..<w {
            let here = runs[x].first { abs(($0.0 + $0.1) / 2 / (4 * scale) - row) <= 1 }
            if let here { tallest = max(tallest, here.1 - here.0) } else if tallest > 0 { pills.append(tallest); tallest = 0 }
        }
        if tallest > 0 { pills.append(tallest) }
        return pills.map { CGFloat($0) / CGFloat(scale) }
    }

    private func card(_ items: [[String: Any]]) -> some View {
        let store = ChatTrainyardStore()
        let bridge = AgentBridge()
        bridge.sessions = [ChatSession(id: "tab-1", sourceChatId: "cli_rows", displayName: "Rows", createdAt: Date())]
        bridge.activeSessionId = "tab-1"
        store.receive(["chatId": "cli_rows", "snapshot": ["chatId": "cli_rows", "activeCount": items.count, "runningCount": items.count,
                                                          "items": items] as [String: Any]])
        return ChatTrainyardPanel(bridge: bridge, store: store, expanded: true)
    }

    /// The measure itself: it tells pills two points apart from one another.
    func testTheMeasureTellsUnevenPillsApart() throws {
        let row = HStack(alignment: .top, spacing: 8) {
            ForEach([20, 22, 24], id: \.self) { Capsule().fill(Color.gray.opacity(0.14)).frame(width: 60, height: CGFloat($0)) }
        }
        XCTAssertEqual(try pillHeights(row), [20, 22, 24])
    }

    /// Peter's first picture: Details, Help and Stop under a running job.
    func testDetailsHelpAndStopAreOneHeight() throws {
        let heights = try pillHeights(card([["id": "job_1", "kind": "job", "title": "Wake me", "statusLabel": "Running", "detail": "Running",
                                             "state": "running", "machineId": "mini", "jobId": "job_1", "canStop": true]]))
        XCTAssertEqual(heights.count, 3, "Details, Help and Stop: \(heights)")
        XCTAssertEqual(Set(heights).count, 1, "\(heights)")
    }

    /// Peter's second: Details, Help and Arrive now under a train that waits.
    func testDetailsHelpAndArriveNowAreOneHeight() throws {
        let heights = try pillHeights(card([["id": "train_1", "kind": "train", "title": "mac-host train", "statusLabel": "Live", "detail": "Live",
                                             "state": "waiting", "machineId": "mini", "projectId": "ripul", "trainId": "train_1", "canForce": true]]))
        XCTAssertEqual(heights.count, 3, "Details, Help and Arrive now: \(heights)")
        XCTAssertEqual(Set(heights).count, 1, "\(heights)")
    }
}
#endif
