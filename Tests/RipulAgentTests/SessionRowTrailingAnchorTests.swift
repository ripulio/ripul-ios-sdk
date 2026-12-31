#if os(macOS)
import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// Renders real `UnifiedSessionRow` instances and measures the actual drawn ink
/// of the trailing timestamp and trailing icons, verifying that the timer stays
/// centred above the rightmost trailing icon rather than shifting left over the
/// middle icon as tool and running icons appear beside it (Peter, 19 November 2026).
@MainActor
final class SessionRowTrailingAnchorTests: XCTestCase {
    private struct HorizontalSpan {
        let minX: CGFloat
        let maxX: CGFloat
        var midX: CGFloat { (minX + maxX) / 2 }
        var width: CGFloat { maxX - minX }
    }

    private struct InkMeasurement {
        let timer: HorizontalSpan
        let topSpans: [HorizontalSpan]
        let icons: [HorizontalSpan]
    }

    private func renderAndMeasureInk(
        ageSeconds: TimeInterval,
        running: Bool = false,
        toolName: String? = nil,
        machineIcon: String? = "server.rack",
        isGroupChat: Bool = false,
        isTeamShared: Bool = false,
        unreadMentionCount: Int = 0,
        isOpening: Bool = false,
        isArchiving: Bool = false,
        activeSimulator: SessionActiveSimulator? = nil
    ) throws -> InkMeasurement {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires macOS 26+") }
        _ = NSApplication.shared

        let now = Date()
        let id = "anchor-test-\(UUID().uuidString)"
        let used = now.addingTimeInterval(-ageSeconds)
        let tab = ChatSession(
            id: id,
            sourceChatId: id,
            displayName: "Release",
            createdAt: used,
            remoteMachineName: "Studio Mac",
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6"
        )
        let session = UnifiedSession(
            id: id,
            title: "Release",
            lastUsed: used,
            gitBranch: nil,
            messageCount: 12,
            projectName: nil,
            projectPath: nil,
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio Mac",
            machineId: "fixture-studio",
            matchKeys: [id],
            tags: [],
            startedBy: nil,
            activeSimulator: activeSimulator,
            ripulSession: tab
        )
        let store = SessionListStore()
        if running {
            store.sessionPhases[id] = .running
        }
        if let toolName {
            store.latestActivityByChatId[id] = .toolStart(
                toolName: toolName,
                toolId: "tool-1",
                toolLabel: nil,
                toolDetail: nil
            )
        }

        let width: CGFloat = 402
        let height: CGFloat = 64
        let row = UnifiedSessionRow(
            sessionStore: store,
            session: session,
            isOpening: isOpening,
            isArchiving: isArchiving,
            machineIcon: machineIcon,
            isGroupChat: isGroupChat,
            isTeamShared: isTeamShared,
            unreadMentionCount: unreadMentionCount
        )
        .padding(.horizontal, 16)
        .frame(width: width, height: height)
        .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: row)
        host.wantsLayer = true
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let scale = 2
        let pixelWidth = Int(width) * scale
        let pixelHeight = Int(height) * scale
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
            window.orderOut(nil)
            throw XCTSkip("Could not create CGContext")
        }
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        host.layer?.render(in: ctx)
        window.orderOut(nil)

        let pixels = data.assumingMemoryBound(to: UInt8.self)
        // Scan trailing region (x >= 260pt) where only the trailing column draws.
        // Note: CGContext has origin at bottom-left, so y=0 is bottom and y=pixelHeight-1 is top.
        let minScanX = 260 * scale
        let alphaThreshold: UInt8 = 30

        // Find vertical bands with ink in the trailing region to split top line (timer) and bottom line (icons).
        var inkedRows: [Int] = []
        for py in 0..<pixelHeight {
            var hasInk = false
            for px in minScanX..<pixelWidth {
                if pixels[(py * pixelWidth + px) * 4 + 3] >= alphaThreshold {
                    hasInk = true
                    break
                }
            }
            if hasInk { inkedRows.append(py) }
        }

        // Group consecutive inked scanlines into vertical bands (bottom-to-top in CGContext coordinates).
        var bands: [(minY: Int, maxY: Int)] = []
        for py in inkedRows {
            if let last = bands.last, py <= last.maxY + 2 {
                bands[bands.count - 1].maxY = py
            } else {
                bands.append((py, py))
            }
        }

        // Bottom band (smaller py in CGContext) is icons; top band (larger py) is timer.
        // If icons are empty, there is only 1 band (the timer).
        let timerBand: (minY: Int, maxY: Int)
        let iconBand: (minY: Int, maxY: Int)?
        if bands.count >= 2 {
            iconBand = bands.first
            timerBand = bands.last!
        } else if let only = bands.first {
            timerBand = only
            iconBand = nil
        } else {
            XCTFail("Expected inked pixels in trailing column, found none")
            return InkMeasurement(timer: HorizontalSpan(minX: 0, maxX: 0), topSpans: [], icons: [])
        }

        func horizontalSpans(in band: (minY: Int, maxY: Int), mergeGapPt: CGFloat) -> [HorizontalSpan] {
            let maxGapPx = Int(mergeGapPt * CGFloat(scale))
            var inkedCols: [Int] = []
            for px in minScanX..<pixelWidth {
                var hasInk = false
                for py in band.minY...band.maxY {
                    if pixels[(py * pixelWidth + px) * 4 + 3] >= alphaThreshold {
                        hasInk = true
                        break
                    }
                }
                if hasInk { inkedCols.append(px) }
            }
            var spans: [(minX: Int, maxX: Int)] = []
            for px in inkedCols {
                if let last = spans.last, px <= last.maxX + maxGapPx {
                    spans[spans.count - 1].maxX = px
                } else {
                    spans.append((px, px))
                }
            }
            return spans.map {
                HorizontalSpan(minX: CGFloat($0.minX) / CGFloat(scale),
                               maxX: CGFloat($0.maxX + 1) / CGFloat(scale))
            }
        }

        // Split distinct top-line elements (simulator icon vs timer separated by HStack spacing 4pt)
        // while keeping timer characters ("25m") merged together (internal glyph gap <= 2.5pt).
        let topSpans = horizontalSpans(in: timerBand, mergeGapPt: 3.0)
        guard let timer = topSpans.last else {
            XCTFail("Expected timer ink span")
            return InkMeasurement(timer: HorizontalSpan(minX: 0, maxX: 0), topSpans: [], icons: [])
        }
        // Individual icons are separated by HStack spacing (4pt) plus symbol blanks (>= 3.5pt),
        // while internal gaps inside a single glyph (e.g. person.2.fill, server.rack) are <= 2pt.
        let icons = iconBand.map { horizontalSpans(in: $0, mergeGapPt: 2.5) } ?? []
        return InkMeasurement(timer: timer, topSpans: topSpans, icons: icons)
    }

    /// The screenshot case: tool + running server + group chat icons under "2s".
    /// The timer must stay in the exact same horizontal position as when only the
    /// group icon is shown, centred above the rightmost icon (`person.2.fill`),
    /// NOT above the middle icon (`server.rack`).
    func testTimerStaysCentredAboveRightmostGroupIconAcrossOneTwoAndThreeIcons() throws {
        let one = try renderAndMeasureInk(ageSeconds: 2, running: false, toolName: nil, isGroupChat: true)
        let two = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: nil, isGroupChat: true)
        let three = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "mcp__ripul_tools__send_to_agent", isGroupChat: true)

        XCTAssertEqual(one.icons.count, 1, "Expected 1 icon span for [group], got \(one.icons)")
        XCTAssertEqual(two.icons.count, 2, "Expected 2 icon spans for [running, group], got \(two.icons)")
        XCTAssertEqual(three.icons.count, 3, "Expected 3 icon spans for [tool, running, group], got \(three.icons)")

        let rightmost3 = try XCTUnwrap(three.icons.last)
        let middle3 = three.icons[1]

        // Timer must stay in the exact same horizontal place across 1, 2, and 3 icons.
        XCTAssertEqual(two.timer.midX, one.timer.midX, accuracy: 0.5,
                       "Adding running icon must not shift timer left (one=\(one.timer), two=\(two.timer))")
        XCTAssertEqual(three.timer.midX, one.timer.midX, accuracy: 0.5,
                       "Adding tool + running icons must not shift timer left (one=\(one.timer), three=\(three.timer))")

        // Timer must be centred over the rightmost group icon's ink, and strictly to the
        // right of the middle running icon.
        XCTAssertEqual(three.timer.midX, rightmost3.midX, accuracy: 1.0,
                       "Timer (\(three.timer)) must be centred over rightmost icon (\(rightmost3))")
        XCTAssertGreaterThan(three.timer.midX, middle3.maxX,
                             "Timer (\(three.timer)) must sit over rightmost icon, not middle icon (\(middle3))")
    }

    /// With a wider timestamp ("25m") than the rightmost icon, both the timer and
    /// the rightmost icon stay put across 1, 2, and 3 icons.
    func testWideTimerAndRightmostIconStayPutAcrossIconCounts() throws {
        let one = try renderAndMeasureInk(ageSeconds: 25 * 60, running: false, toolName: nil, isGroupChat: true)
        let three = try renderAndMeasureInk(ageSeconds: 25 * 60, running: true, toolName: "Read", isGroupChat: true)

        let rightmost1 = try XCTUnwrap(one.icons.last)
        let rightmost3 = try XCTUnwrap(three.icons.last)

        XCTAssertEqual(three.timer.midX, one.timer.midX, accuracy: 0.5,
                       "Wide timer must not move when tool and running icons appear")
        XCTAssertEqual(rightmost3.midX, rightmost1.midX, accuracy: 0.5,
                       "Rightmost icon must not move when tool and running icons appear")
        XCTAssertEqual(three.timer.midX, rightmost3.midX, accuracy: 1.0,
                       "Wide timer must remain centred over the rightmost icon")
    }

    /// Non-group running row with a tool icon (`[tool, running]`): the running
    /// icon is rightmost, so the timer centres over it and matches `[running]`.
    func testTimerCentresOverRunningIconWhenRunningIsRightmost() throws {
        let one = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: nil, machineIcon: "server.rack")
        let two = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "Read", machineIcon: "server.rack")

        let running2 = try XCTUnwrap(two.icons.last)
        XCTAssertEqual(two.icons.count, 2, "Expected 2 icons for [tool, running], got \(two.icons)")
        XCTAssertEqual(two.timer.midX, one.timer.midX, accuracy: 0.5,
                       "Adding tool icon must not shift timer away from running icon")
        XCTAssertEqual(two.timer.midX, running2.midX, accuracy: 1.0,
                       "Timer (\(two.timer)) must centre over running icon (\(running2))")
    }

    /// Unread mention badge (18pt circle) as the rightmost icon alongside tool + running.
    func testTimerCentresOverUnreadMentionBadgeWhenRightmost() throws {
        let one = try renderAndMeasureInk(ageSeconds: 2, running: false, toolName: nil, unreadMentionCount: 3)
        let three = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "Read", unreadMentionCount: 3)

        let badge3 = try XCTUnwrap(three.icons.last)
        XCTAssertEqual(three.icons.count, 3, "Expected 3 icons for [tool, running, badge], got \(three.icons)")
        XCTAssertEqual(three.timer.midX, one.timer.midX, accuracy: 0.5)
        XCTAssertEqual(three.timer.midX, badge3.midX, accuracy: 1.0)
    }

    /// Team-shared icon (`person.3.fill`) as the rightmost icon alongside tool + running + group.
    func testTimerCentresOverTeamSharedIconWhenRightmost() throws {
        let one = try renderAndMeasureInk(ageSeconds: 2, running: false, toolName: nil, isTeamShared: true)
        let four = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "Read", isGroupChat: true, isTeamShared: true)

        let team4 = try XCTUnwrap(four.icons.last)
        XCTAssertEqual(four.icons.count, 4, "Expected 4 icons for [tool, running, group, team], got \(four.icons)")
        XCTAssertEqual(four.timer.midX, one.timer.midX, accuracy: 0.5)
        XCTAssertEqual(four.timer.midX, team4.midX, accuracy: 1.0)
    }

    /// Opening spinner replaces the timer on the same trailing anchor over the rightmost icon.
    func testOpeningSpinnerCentresOverRightmostIconWithThreeIcons() throws {
        let normal = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "Read", isGroupChat: true)
        let opening = try renderAndMeasureInk(ageSeconds: 2, running: true, toolName: "Read", isGroupChat: true, isOpening: true)

        let rightmost = try XCTUnwrap(opening.icons.last)
        XCTAssertEqual(opening.timer.midX, normal.timer.midX, accuracy: 0.75,
                       "Opening spinner (\(opening.timer)) must sit where the timer (\(normal.timer)) was")
        XCTAssertEqual(opening.timer.midX, rightmost.midX, accuracy: 1.0,
                       "Opening spinner (\(opening.timer)) must centre over rightmost icon (\(rightmost))")
    }

    /// Idle row with no trailing icons keeps the timer flush against the trailing edge.
    func testIdleRowWithNoIconsKeepsTimerOnTrailingEdge() throws {
        let idle = try renderAndMeasureInk(ageSeconds: 2)
        XCTAssertTrue(idle.icons.isEmpty, "Expected no icons on idle non-group row")
        // Row is 402pt wide with 16pt horizontal padding -> trailing edge at x = 386pt.
        XCTAssertEqual(idle.timer.maxX, 386, accuracy: 1.0,
                       "Timer on iconless row (\(idle.timer)) should end on the trailing edge")
    }

    /// Active simulator icon sits immediately before the timer on the top line
    /// WITHOUT shifting the timer off-centre above the rightmost bottom icon.
    func testActiveSimulatorIconSitsBeforeTimerAndPreservesTrailingAnchor() throws {
        let sim = SessionActiveSimulator(platform: "ios", family: "iphone", name: "iPhone 17 Pro")

        let withoutSim = try renderAndMeasureInk(
            ageSeconds: 2,
            running: true,
            toolName: "Read",
            isGroupChat: true
        )
        let withSim = try renderAndMeasureInk(
            ageSeconds: 2,
            running: true,
            toolName: "Read",
            isGroupChat: true,
            activeSimulator: sim
        )

        XCTAssertEqual(withSim.topSpans.count, 2, "Expected [simulatorIcon, timer] spans on top line, got \(withSim.topSpans)")
        let simSpan = withSim.topSpans[0]
        let timerSpan = withSim.topSpans[1]
        let rightmost = try XCTUnwrap(withSim.icons.last)

        XCTAssertLessThan(simSpan.maxX, timerSpan.minX,
                          "Simulator icon (\(simSpan)) must sit strictly to the left of the timer (\(timerSpan))")
        XCTAssertEqual(timerSpan.midX, withoutSim.timer.midX, accuracy: 0.5,
                       "Adding simulator icon must not shift timer horizontally (without=\(withoutSim.timer), with=\(timerSpan))")
        XCTAssertEqual(timerSpan.midX, rightmost.midX, accuracy: 1.0,
                       "Timer (\(timerSpan)) must stay centred over rightmost bottom icon (\(rightmost))")

        // Also check an idle iconless row: timer stays flush at trailing edge, simulator sits to its left.
        let idleWithSim = try renderAndMeasureInk(ageSeconds: 2, activeSimulator: sim)
        XCTAssertTrue(idleWithSim.icons.isEmpty)
        XCTAssertEqual(idleWithSim.topSpans.count, 2, "Expected [simulatorIcon, timer] on idle row, got \(idleWithSim.topSpans)")
        XCTAssertLessThan(idleWithSim.topSpans[0].maxX, idleWithSim.topSpans[1].minX)
        XCTAssertEqual(idleWithSim.timer.maxX, 386, accuracy: 1.0,
                       "Timer on iconless simulator row (\(idleWithSim.timer)) must remain on the trailing edge")
    }
}
#endif
