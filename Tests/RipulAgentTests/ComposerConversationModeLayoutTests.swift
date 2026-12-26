import Foundation
import PhotosUI
import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class ComposerConversationModeLayoutTests: XCTestCase {

    #if os(macOS) || os(iOS)
    private func withHostedView<V: View, T>(
        _ rootView: V,
        width: CGFloat,
        height: CGFloat = 180,
        body: () throws -> T
    ) rethrows -> T {
        #if os(macOS)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        for _ in 0..<6 {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        #elseif os(iOS)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        let hosting = UIHostingController(rootView: rootView)
        window.rootViewController = hosting
        window.isHidden = false
        hosting.view.frame = window.bounds
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<6 {
            hosting.view.setNeedsLayout()
            hosting.view.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        #endif
        return try body()
    }

    private func measureBar(
        width: CGFloat,
        layout: String = "twoRow",
        draft: String = "",
        running: Bool = false,
        paused: Bool = false,
        withNoteButton: Bool = true,
        withActions: Bool = false,
        mode: String = "agent",
        agentLabel: String? = nil,
        withMentionCallback: Bool = true,
        recentAtStore: RipulRecentAtMentionsStore? = nil
    ) -> ComposerModeProbe {
        var text = draft
        var attachments: [NativeImageAttachment] = []
        var photos: [PhotosPickerItem] = []
        var addressed: [String] = []
        let probe = ComposerModeProbe()
        let history = MessageHistory(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        history.record("Previous prompt", chatID: "chat-prev", chatTitle: "Prev")
        let steerActions: [RipulComposerAction] = withActions
            ? (try! JSONDecoder().decode([RipulComposerAction].self, from: Data(
                #"[{"id":"steer","label":"Steer","description":"Add this message","sfSymbol":"arrow.triangle.branch"}]"#.utf8
            )))
            : []

        let view = NativeChatInput(
            text: Binding(get: { text }, set: { text = $0 }),
            imageAttachments: Binding(get: { attachments }, set: { attachments = $0 }),
            selectedPhotos: Binding(get: { photos }, set: { photos = $0 }),
            isAgentRunning: running,
            isAgentPaused: paused,
            onSubmit: { _ in },
            onSubmitNote: withNoteButton ? {} : nil,
            conversationMode: mode,
            conversationModeControl: RipulComposerConversationMode(
                mode: mode,
                agentLabel: agentLabel,
                onChange: { _ in },
                onMention: withMentionCallback ? {} : nil
            ),
            composerActions: steerActions,
            onPause: running ? {} : nil,
            onStop: paused ? {} : nil,
            messageHistory: history,
            chatInputLayout: layout,
            addressedParticipants: Binding(get: { addressed }, set: { addressed = $0 }),
            contextSessionID: "chat-room",
            recentAtStore: recentAtStore ?? RipulRecentAtMentionsStore(persistToDisk: false)
        )
        .environment(\.composerModeProbe, probe)
        .frame(width: width)

        withHostedView(view, width: width) {}
        return probe
    }

    func testWideIdleTwoRowModePillExpandsToFullWidthAndCoexistsWithShortcuts() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        store.record(.person(id: "human-alice", name: "Alice"), inSession: "chat-room")
        store.record(.person(id: "human-bob", name: "Bob"), inSession: "chat-room")
        let atProbe = ComposerRecentAtProbe()

        var text = ""
        var attachments: [NativeImageAttachment] = []
        var photos: [PhotosPickerItem] = []
        var addressed: [String] = []
        let modeProbe = ComposerModeProbe()
        let history = MessageHistory(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        history.record("Previous prompt", chatID: "chat-prev", chatTitle: "Prev")

        let view = NativeChatInput(
            text: Binding(get: { text }, set: { text = $0 }),
            imageAttachments: Binding(get: { attachments }, set: { attachments = $0 }),
            selectedPhotos: Binding(get: { photos }, set: { photos = $0 }),
            onSubmit: { _ in },
            onSubmitNote: {},
            conversationMode: "agent",
            conversationModeControl: RipulComposerConversationMode(
                mode: "agent",
                agentLabel: "Release & Deploy Ops",
                onChange: { _ in }
            ),
            messageHistory: history,
            chatInputLayout: "twoRow",
            addressedParticipants: Binding(get: { addressed }, set: { addressed = $0 }),
            contextSessionID: "chat-room",
            recentAtStore: store
        )
        .environment(\.composerModeProbe, modeProbe)
        .environment(\.composerRecentAtProbe, atProbe)
        .frame(width: 680)

        let visibleShortcuts = withHostedView(view, width: 680) {
            atProbe.visibleIdentifiers
        }

        // Full pinned label fits without truncation and stays inside the bar.
        XCTAssertGreaterThan(modeProbe.modeFrame.width, 130)
        XCTAssertLessThanOrEqual(modeProbe.modeFrame.maxX, modeProbe.rowBounds.maxX + 0.5)
        XCTAssertGreaterThanOrEqual(modeProbe.modeFrame.minX, modeProbe.rowBounds.minX - 0.5)
        // Wide composer still keeps the @ shortcut pill(s) mounted alongside the mode pill.
        XCTAssertFalse(visibleShortcuts.isEmpty)
    }

    func testModePillShrinksGracefullyAndStaysLeftOfTrailingButtonsAcrossStates() {
        let wideIdle = measureBar(width: 640, draft: "", running: false, agentLabel: "Release Planning Room")
        let wideBusy = measureBar(width: 640, draft: "Check logs", running: true, withActions: true, agentLabel: "Release Planning Room")
        let mediumBusy = measureBar(width: 430, draft: "Check logs", running: true, withActions: true, agentLabel: "Release Planning Room")
        let narrowBusy = measureBar(width: 358, draft: "Check logs", running: true, withActions: true, agentLabel: "Release Planning Room")

        for probe in [wideBusy, mediumBusy, narrowBusy] {
            XCTAssertGreaterThanOrEqual(probe.modeFrame.width, 28)
            XCTAssertGreaterThan(probe.trailingFrame.width, 0)
            XCTAssertLessThanOrEqual(probe.modeFrame.maxX, probe.trailingFrame.minX + 0.5, "Mode pill must stay to the left of Send/Pause/Comment")
            XCTAssertGreaterThanOrEqual(probe.modeFrame.minX, probe.rowBounds.minX - 0.5)
            XCTAssertLessThanOrEqual(probe.trailingFrame.maxX, probe.rowBounds.maxX + 0.5)
        }

        XCTAssertGreaterThan(wideIdle.modeFrame.width, 140)
        XCTAssertGreaterThan(wideBusy.modeFrame.width, mediumBusy.modeFrame.width)
        XCTAssertGreaterThanOrEqual(mediumBusy.modeFrame.width, narrowBusy.modeFrame.width)
    }

    func testGroupModePlacesMentionAgentLeftOfModePillAndDropsItBeforeOverflowing() {
        let wide = measureBar(width: 640, draft: "Hello", running: true, mode: "group", agentLabel: nil)
        XCTAssertGreaterThan(wide.mentionFrame.width, 40)
        XCTAssertGreaterThan(wide.modeFrame.width, 60)
        XCTAssertLessThanOrEqual(wide.mentionFrame.maxX, wide.modeFrame.minX + 0.5)
        XCTAssertLessThanOrEqual(wide.modeFrame.maxX, wide.trailingFrame.minX + 0.5)

        let narrow = measureBar(width: 358, draft: "Hello", running: true, mode: "group", agentLabel: nil)
        XCTAssertGreaterThanOrEqual(narrow.modeFrame.width, 28)
        XCTAssertLessThanOrEqual(narrow.modeFrame.maxX, narrow.trailingFrame.minX + 0.5)
        XCTAssertLessThanOrEqual(narrow.trailingFrame.maxX, narrow.rowBounds.maxX + 0.5)
        if narrow.mentionFrame.width > 1 {
            XCTAssertLessThanOrEqual(narrow.mentionFrame.maxX, narrow.modeFrame.minX + 0.5)
        }
    }

    func testSingleRowLayoutPlacesModePillLeftOfActionsAndShrinksWithoutOverflow() {
        let wide = measureBar(width: 680, layout: "single", draft: "Hello", running: false, agentLabel: "Release Planning Room")
        let narrow = measureBar(width: 380, layout: "single", draft: "Hello", running: false, agentLabel: "Release Planning Room")

        for probe in [wide, narrow] {
            XCTAssertGreaterThanOrEqual(probe.modeFrame.width, 28)
            XCTAssertGreaterThan(probe.trailingFrame.width, 0)
            XCTAssertLessThanOrEqual(probe.modeFrame.maxX, probe.trailingFrame.minX + 0.5)
            XCTAssertLessThanOrEqual(probe.trailingFrame.maxX, probe.rowBounds.maxX + 0.5)
        }
        XCTAssertGreaterThan(wide.modeFrame.width, narrow.modeFrame.width)
    }
    #endif
}
