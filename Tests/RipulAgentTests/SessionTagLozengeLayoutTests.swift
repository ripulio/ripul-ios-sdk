#if os(macOS)
import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

/// Renders real `UnifiedSessionRow` instances and measures the actual drawn
/// width of the accent-tinted `TagLozenge` pill on the subtitle line, proving
/// it renders at full width instead of truncating to "…" when tags arrive after
/// initial layout or when project/branch names are long.
@MainActor
final class SessionTagLozengeLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_630_000)

    private func makeSession(
        title: String,
        project: String?,
        branch: String?,
        tags: [String]
    ) -> UnifiedSession {
        UnifiedSession(
            id: "claude-cli:tag-layout-test",
            title: title,
            lastUsed: now.addingTimeInterval(-11 * 3600),
            gitBranch: branch,
            messageCount: 12,
            projectName: project,
            projectPath: nil,
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio",
            machineId: "studio",
            matchKeys: ["claude-cli:tag-layout-test"],
            tags: tags,
            startedBy: nil,
            ripulSession: nil
        )
    }

    /// Measure the width (in points) of the rightmost continuous inked span in
    /// the given vertical band (bottom-up CGContext coordinates). Because
    /// `TagLozenge` has a continuous capsule fill, every horizontal pixel column
    /// across the pill has non-zero alpha, making it a single unbroken span that
    /// works regardless of the host Mac's system accent color.
    private func measureRightmostSpanWidth(
        in host: NSView,
        window: NSWindow,
        size: CGSize,
        yRangeFraction: ClosedRange<CGFloat> = 0.0...1.0,
        maxScanX: CGFloat? = nil
    ) throws -> CGFloat {
        let scale = 2
        let pixelWidth = Int(size.width) * scale
        let pixelHeight = Int(size.height) * scale
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = ctx.data else {
            throw XCTSkip("Could not create CGContext")
        }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        host.layer?.render(in: ctx)

        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let minY = max(0, Int(CGFloat(pixelHeight) * yRangeFraction.lowerBound))
        let maxY = min(pixelHeight - 1, Int(CGFloat(pixelHeight) * yRangeFraction.upperBound))
        let limitX = min(pixelWidth, Int((maxScanX ?? size.width) * CGFloat(scale)))

        var inkedCols = [Bool](repeating: false, count: limitX)
        for px in 0..<limitX {
            for py in minY...maxY {
                if pixels[(py * pixelWidth + px) * 4 + 3] >= 12 {
                    inkedCols[px] = true
                    break
                }
            }
        }
        // Find the rightmost contiguous inked span (the TagLozenge capsule).
        guard let spanEnd = inkedCols.lastIndex(of: true) else { return 0 }
        var spanStart = spanEnd
        while spanStart > 0 && inkedCols[spanStart - 1] {
            spanStart -= 1
        }
        return CGFloat(spanEnd - spanStart + 1) / CGFloat(scale)
    }

    private func standaloneTagDrawnWidth(_ text: String) throws -> CGFloat {
        _ = NSApplication.shared
        let size = CGSize(width: 200, height: 40)
        let view = TagLozenge(text: text)
            .fixedSize()
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        return try measureRightmostSpanWidth(in: host, window: window, size: size)
    }

    func testTagLozengeDoesNotTruncateWhenTagsArriveAfterInitialRowLayout() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires macOS 26+") }
        _ = NSApplication.shared

        let store = SessionListStore()
        let size = CGSize(width: 380, height: 64)

        func makeRow(tags: [String]) -> AnyView {
            AnyView(
                UnifiedSessionRow(
                    sessionStore: store,
                    session: makeSession(title: "WAC Android", project: "ripul", branch: "main", tags: tags),
                    machineIcon: "server.rack",
                    startedChats: 12,
                    startedChatsClosed: true
                )
                .padding(.horizontal, 16)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
            )
        }

        // First render without tags (e.g. before session-list-facts loads or before batch-applying a tag).
        let host = NSHostingView(rootView: makeRow(tags: []))
        host.wantsLayer = true
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        // Now attach tag "wac" to the same mounted row.
        host.rootView = makeRow(tags: ["wac"])
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        // Subtitle sits in the lower half of the row (bottom-up CGContext coordinates: 0.0...0.50);
        // stop before the trailing column at x = 320pt.
        let drawnWidth = try measureRightmostSpanWidth(in: host, window: window, size: size, yRangeFraction: 0.0...0.50, maxScanX: 320)
        let expectedWidth = try standaloneTagDrawnWidth("wac")
        XCTAssertGreaterThan(expectedWidth, 25, "Standalone 'wac' pill should draw measurable width")
        XCTAssertEqual(
            drawnWidth,
            expectedWidth,
            accuracy: 2.0,
            "Tag lozenge must render at full width (\(expectedWidth)pt), not truncated to ellipsis (\(drawnWidth)pt)"
        )
    }

    func testTagLozengeKeepsFullWidthAlongsideLongProjectAndBranch() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires macOS 26+") }
        _ = NSApplication.shared

        let store = SessionListStore()
        let size = CGSize(width: 360, height: 64)
        let row = UnifiedSessionRow(
            sessionStore: store,
            session: makeSession(
                title: "Wac 3.1 end-to-end test runner",
                project: "WAC_ios_app_workspace",
                branch: "feature/shift-planner-redesign",
                tags: ["android"]
            ),
            machineIcon: "server.rack"
        )
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: row)
        host.wantsLayer = true
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        let drawnWidth = try measureRightmostSpanWidth(in: host, window: window, size: size, yRangeFraction: 0.0...0.50, maxScanX: 300)
        let expectedWidth = try standaloneTagDrawnWidth("android")
        XCTAssertGreaterThan(expectedWidth, 40, "Standalone 'android' pill should draw measurable width")
        XCTAssertEqual(
            drawnWidth,
            expectedWidth,
            accuracy: 2.0,
            "Tag lozenge should keep full width alongside long project/branch (\(drawnWidth)pt vs \(expectedWidth)pt)"
        )
    }
}
#endif
