import XCTest
#if os(iOS)
import SwiftUI
import UIKit
#endif
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

final class NativeChatListOptimizationTests: XCTestCase {
    private func makeToolGroup(
        id: String = "grp-1",
        tools: [NativeToolStripItem] = [
            NativeToolStripItem(id: "t1", label: "Search", count: 2, rendererName: "grep", symbol: nil)
        ],
        taskRuns: [NativeChatTaskRunItem] = [],
        agentComms: [NativeChatAgentCommsItem] = []
    ) -> NativeChatToolGroup {
        NativeChatToolGroup(
            id: id,
            chatId: "chat-1",
            updatedAt: 1_000,
            tools: tools,
            callIdsByToolId: [:],
            taskRuns: taskRuns,
            agentComms: agentComms,
            calls: [],
            allCallIds: ["t1"]
        )
    }

    private func makeMessage(id: String = "m1", role: NativeChatMessage.Role = .assistant) -> NativeChatMessage {
        NativeChatMessage(
            id: id,
            chatId: "chat-1",
            role: role,
            content: "Hello world",
            timestamp: 1_000
        )
    }

    func testFixedRowHeightForStandaloneToolStrip() {
        let row = NativeChatRow.toolGroup(makeToolGroup())
        XCTAssertEqual(NativeChatListRowSizing.fixedRowHeight(for: row, rowState: 0), 44)
    }

    func testFixedRowHeightReturnsNilWhenRowStateIsNonZero() {
        let row = NativeChatRow.toolGroup(makeToolGroup())
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: row, rowState: 1))
    }

    func testFixedRowHeightReturnsNilWhenToolGroupHasNoTools() {
        let row = NativeChatRow.toolGroup(makeToolGroup(tools: []))
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: row, rowState: 0))
    }

    func testFixedRowHeightReturnsNilWhenToolGroupHasTaskRunsOrAgentComms() {
        let taskRun = NativeChatTaskRunItem(
            id: "tr-1",
            kind: .workflow,
            snapshot: NativeTaskRunSnapshot(
                id: "tr-1",
                title: "Run tests",
                detail: "",
                state: .done,
                since: nil,
                marks: [],
                live: [],
                more: nil
            )
        )
        let comms = NativeChatAgentCommsItem(
            id: "ac-1",
            timestamp: 1_000,
            presentation: AgentCommsPresentation(
                verb: "Sent",
                target: .init(name: "Agent"),
                status: .init(text: "ok", tone: "ok")
            ),
            detail: nil
        )
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: .toolGroup(makeToolGroup(taskRuns: [taskRun])), rowState: 0))
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: .toolGroup(makeToolGroup(agentComms: [comms])), rowState: 0))
    }

    func testFixedRowHeightReturnsNilForMessageRows() {
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: .user(makeMessage(id: "u1", role: .user)), rowState: 0))
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: .assistant(makeMessage(id: "a1", role: .assistant)), rowState: 0))
    }

    func testWindowModelUpdatesTotalHeightWhenRowResizes() {
        var model = NativeChatWindowModel(layout: .init(width: 390))
        let d1 = NativeChatWindowModel.Descriptor(id: "g1", revision: 1, kind: "tool", estimate: 44)
        let d2 = NativeChatWindowModel.Descriptor(id: "m1", revision: 1, kind: "assistant", estimate: 80)
        model.update([d1, d2])
        let initialSecondTop = model.prefix[1]
        XCTAssertTrue(model.measure(140, for: model.key(for: d1)))
        XCTAssertEqual(model.heights[0], 140, accuracy: 0.5)
        XCTAssertEqual(model.prefix[1], initialSecondTop + (140 - 44), accuracy: 0.5)
    }

    #if os(iOS)
    @MainActor
    private func makeVisibleList() -> (UIWindow, NativeChatListController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = NativeChatListController()
        window.rootViewController = controller
        window.isHidden = false
        controller.scroller.frame = window.bounds
        return (window, controller)
    }

    @MainActor
    func testToolRowExpansionWithBothLayoutMeasurementModes() {
        let previous = NativeChatPerformance.debugForceLayoutMeasurements
        defer { NativeChatPerformance.debugForceLayoutMeasurements = previous }

        for forceLayout in [false, true] {
            NativeChatPerformance.debugForceLayoutMeasurements = forceLayout
            let (window, controller) = makeVisibleList()
            defer { window.isHidden = true }
            let row = NativeChatRow.toolGroup(makeToolGroup())
            var content = NativeChatListScroller.Content(
                chatId: "chat-1", rows: [row], rowsGeneration: 1
            ) { _ in AnyView(Text("Search").frame(height: 44)) }
            controller.scroller.update(content)
            controller.scroller.layoutIfNeeded()

            guard let host = controller.scroller.childHostForTesting(row.id),
                  let marker = host.view.superview else {
                XCTFail("Expected a mounted tool row")
                continue
            }
            XCTAssertEqual(marker.frame.height, 44, accuracy: 0.5)

            // Opening details changes the row state before rehosting. Both probe
            // modes must measure and place the newly expanded content correctly.
            content.rowStates[row.id] = 1
            content.makeRow = { _ in AnyView(Text("Expanded details").frame(height: 180)) }
            controller.scroller.update(content)
            controller.scroller.layoutIfNeeded()
            XCTAssertEqual(marker.frame.height, 180, accuracy: 0.5)

            content.rowStates[row.id] = 0
            content.makeRow = { _ in AnyView(Text("Search").frame(height: 44)) }
            controller.scroller.update(content)
            controller.scroller.layoutIfNeeded()
            XCTAssertEqual(marker.frame.height, 44, accuracy: 0.5)
        }
    }

    @MainActor
    func testFollowingChangedSuppressesUnchangedLayoutNotifications() async {
        let handle = NativeChatListHandle()
        var callbacks: [Bool] = []
        handle.onFollowingChanged = { callbacks.append($0) }

        handle.followingChanged(true, reason: "layout")
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(callbacks.isEmpty)

        handle.followingChanged(false, reason: "layout")
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(callbacks, [false])

        handle.followingChanged(false, reason: "scroll")
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(callbacks, [false, false])
    }

    @MainActor
    func testMountedRowHostingControllerDisablesPreferredContentSizeSizing() {
        let (window, controller) = makeVisibleList()
        defer { window.isHidden = true }

        let msg = makeMessage(id: "m-sizing", role: .assistant)
        var content = NativeChatListScroller.Content(
            chatId: "chat-1",
            rows: [.assistant(msg)],
            rowsGeneration: 1
        ) { _ in AnyView(Text("Wrapped row content that must measure at rowWidth, never unconstrained width")) }
        content.topInset = 0
        content.bottomInset = 0
        controller.scroller.update(content)
        controller.scroller.layoutIfNeeded()

        guard let host = controller.scroller.childHostForTesting(msg.id) else {
            return XCTFail("Expected mounted child host for row \(msg.id)")
        }
        // `.preferredContentSize` evaluates SwiftUI at unconstrained width and collapses wrapped
        // thinking/assistant/tool rows to single-line or zero height, causing overlapped panels.
        XCTAssertEqual(host.sizingOptions, [])
    }
    #endif
}
