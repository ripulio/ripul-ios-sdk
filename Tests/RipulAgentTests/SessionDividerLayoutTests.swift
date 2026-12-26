#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

/// Compare the rendered layout against the original path while keeping each
/// hosting view alive. Updating content must invalidate saved sizes and guides.
@MainActor
final class SessionDividerLayoutTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var title = "A session title"
        @Published var fontSize: CGFloat = 15
        @Published var leading: CGFloat = 32
        @Published var baselineOffset: CGFloat = 0
        @Published var footInset: CGFloat = 4
        @Published var trailing = false
    }

    private struct Fixture: View {
        @ObservedObject var model: Model
        let cached: Bool

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Baseline").font(.system(size: 11)).foregroundStyle(.blue)
                VStack(alignment: model.trailing ? .listRowSeparatorTrailing : .listRowSeparatorLeading, spacing: 12) {
                    GroupFootDividerLayout(footInset: model.footInset, separatorReach: 8,
                                           cacheMeasurements: cached) {
                        Text(model.title)
                            .font(.system(size: model.fontSize))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, model.leading)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in model.leading }
                            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + model.baselineOffset }
                        Color.red
                    }
                    Text("Guide").font(.system(size: 11)).foregroundStyle(.green)
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.white)
            .environment(\.colorScheme, .light)
        }
    }

    private func host(_ fixture: Fixture) -> (NSHostingView<Fixture>, NSWindow) {
        let view = NSHostingView(rootView: fixture)
        view.wantsLayer = true
        view.frame = CGRect(x: 0, y: 0, width: 440, height: 400)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.appearance = NSAppearance(named: .aqua)
        window.orderFrontRegardless()
        return (view, window)
    }

    private func pixels(_ view: NSView) throws -> Data {
        view.layoutSubtreeIfNeeded()
        let width = Int(view.bounds.width) * 2, height = Int(view.bounds.height) * 2
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                                            bitsPerComponent: 8, bytesPerRow: width * 4,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        try XCTUnwrap(view.layer).render(in: context)
        return Data(bytes: try XCTUnwrap(context.data), count: width * height * 4)
    }

    func testSizesDividersAndBaselinesStayIdenticalThroughContentAndWidthChanges() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires macOS 26+") }
        _ = NSApplication.shared
        let model = Model()
        let (cached, cachedWindow) = host(Fixture(model: model, cached: true))
        let (original, originalWindow) = host(Fixture(model: model, cached: false))
        defer { cachedWindow.orderOut(nil); originalWindow.orderOut(nil) }

        var previous: Data?
        for step in 0..<6 {
            switch step {
            case 1: // Same row at a different proposal, without changing its content.
                cached.setFrameSize(CGSize(width: 260, height: 400))
                original.setFrameSize(CGSize(width: 260, height: 400))
            case 2:
                model.title = "An updated session title with enough text to wrap across several lines"
                model.fontSize = 23
            case 3:
                model.leading = 48
                model.baselineOffset = 9
                model.footInset = 10
            case 4:
                model.trailing = true
            case 5:
                model.title = "Short"
                model.fontSize = 12
                cached.setFrameSize(CGSize(width: 440, height: 400))
                original.setFrameSize(CGSize(width: 440, height: 400))
            default: break
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            cachedWindow.displayIfNeeded()
            originalWindow.displayIfNeeded()
            let candidate = try pixels(cached), control = try pixels(original)
            XCTAssertEqual(candidate.count, control.count)
            let differences = zip(candidate, control).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            XCTAssertEqual(differences, 0, "Cached row differs from original at step \(step)")
            XCTAssertGreaterThan(candidate.filter { $0 != 255 && $0 != 0 }.count, 100,
                                 "The check must render actual text, not a blank surface")
            if let previous { XCTAssertTrue(candidate != previous, "The row must respond to step \(step)") }
            previous = candidate
        }
    }
}
#endif
