import XCTest
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

@MainActor
final class NativeChatRoomBubblesTests: XCTestCase {
    func testRoomFlagIsParsedFromWireAndRoomPrefixWithoutAffectingNonRoomChats() throws {
        let store = NativeChatMessageStore()
        store.applyBackfill([
            [
                "messageId": "m_explicit",
                "chatId": "share_tab_1",
                "role": "user",
                "method": "user-message",
                "content": "Hello from shared room",
                "isRoom": true,
                "isGroupChat": true,
                "isOwnMessage": true,
                "senderLabel": "Peter Maude",
                "senderUserId": "user_peter",
                "avatarUrl": "https://img.clerk.com/peter.jpg",
            ],
            [
                "messageId": "m_prefix",
                "chatId": "room_leads",
                "role": "user",
                "method": "user-message",
                "content": "Prefix inferred room",
                "isGroupChat": true,
                "isOwnMessage": false,
                "senderLabel": "Eden Heath",
                "senderUserId": "user_eden",
                "avatarUrl": "https://img.clerk.com/eden.jpg",
            ],
            [
                "messageId": "m_nonroom",
                "chatId": "room",
                "role": "user",
                "method": "user-message",
                "content": "Not a room id",
                "isOwnMessage": true,
            ],
        ], chatId: "room_leads")

        let explicit = try XCTUnwrap(store.messages.first(where: { $0.id == "m_explicit" }))
        XCTAssertTrue(explicit.isRoom)
        XCTAssertEqual(explicit.avatarUrl, "https://img.clerk.com/peter.jpg")

        let inferred = try XCTUnwrap(store.messages.first(where: { $0.id == "m_prefix" }))
        XCTAssertTrue(inferred.isRoom)
        XCTAssertEqual(inferred.avatarUrl, "https://img.clerk.com/eden.jpg")

        let nonRoom = try XCTUnwrap(store.messages.first(where: { $0.id == "m_nonroom" }))
        XCTAssertFalse(nonRoom.isRoom)
    }

    func testAvatarUrlPatchUpdatesExistingRowInPlace() throws {
        let store = NativeChatMessageStore()
        var row: [String: Any] = [
            "messageId": "m1",
            "chatId": "room_leads",
            "role": "user",
            "method": "user-message",
            "content": "Hi there",
            "isRoom": true,
            "isGroupChat": true,
            "isOwnMessage": false,
            "senderLabel": "Eden Heath",
            "senderUserId": "user_eden",
            "timestamp": 1000,
        ]
        store.applyBackfill([row], chatId: "room_leads")
        XCTAssertNil(store.messages.first?.avatarUrl)

        row["avatarUrl"] = "https://img.clerk.com/eden.jpg"
        store.applyPatch([row], chatId: "room_leads")
        let updated = try XCTUnwrap(store.messages.first)
        XCTAssertEqual(updated.avatarUrl, "https://img.clerk.com/eden.jpg")
        XCTAssertEqual(store.rows, [.user(updated)])
    }

    func testRoomMessagesSplitWhenPlainTextAndStayWholeWithRoomAgents() {
        var humanRoom = NativeChatMessage(
            id: "m_room_human",
            chatId: "room_leads",
            role: .user,
            content: Array(repeating: "Long paragraph line in room.", count: 200).joined(separator: "\n\n"),
            timestamp: 1000
        )
        humanRoom.isRoom = true
        humanRoom.isOwnMessage = true
        XCTAssertTrue(NativeChatMessageParts.splittable(humanRoom))
        XCTAssertGreaterThan(NativeChatMessageParts.split(humanRoom).count, 1)

        var withRoomAgents = humanRoom
        withRoomAgents.id = "m_room_agents"
        withRoomAgents.roomAgents = NativeRoomAgentLine.parse([
            ["agentKey": "a1", "name": "Agent", "state": "working", "text": "Agent is working"]
        ])
        XCTAssertFalse(withRoomAgents.roomAgents.isEmpty)
        XCTAssertFalse(NativeChatMessageParts.splittable(withRoomAgents))

        var soloOwn = humanRoom
        soloOwn.id = "m_solo"
        soloOwn.chatId = "cli_123"
        soloOwn.isRoom = false
        soloOwn.isGroupChat = false
        XCTAssertTrue(NativeChatMessageParts.splittable(soloOwn))
    }

    func testAdaptiveGroupBubbleLayoutAcceptsTrailingAlignmentWithoutStripe() {
        let trailingRoom = NativeAdaptiveGroupBubbleLayout(alignment: .trailing, hasSender: true, showsStripe: false)
        XCTAssertEqual(trailingRoom.alignment, .trailing)
        XCTAssertFalse(trailingRoom.showsStripe)

        let leadingRoom = NativeAdaptiveGroupBubbleLayout(alignment: .leading, hasSender: true, showsStripe: false)
        XCTAssertEqual(leadingRoom.alignment, .leading)
        XCTAssertFalse(leadingRoom.showsStripe)

        let leadingGroup = NativeAdaptiveGroupBubbleLayout(hasSender: true)
        XCTAssertEqual(leadingGroup.alignment, .leading)
        XCTAssertTrue(leadingGroup.showsStripe)
    }

    func testUnstripedAdaptiveBubbleChromeFillsProposedHeightInsteadOfCollapsingToZero() {
        var measuredSize: CGSize = .zero
        let probe = ProposedSizeCaptureLayout(onMeasure: { measuredSize = $0 }) {
            NativeAdaptiveBubbleChromeView(
                leading: false,
                showsStripe: false,
                showsAccentTint: true,
                stroke: .gray,
                lineWidth: 1
            )
        }
        let target = CGSize(width: 260, height: 84)
        #if os(macOS)
        let host = NSHostingView(rootView: probe.frame(width: target.width, height: target.height))
        host.frame = CGRect(origin: .zero, size: target)
        host.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let host = UIHostingController(rootView: probe.frame(width: target.width, height: target.height))
        host.view.frame = CGRect(origin: .zero, size: target)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(measuredSize.width, target.width, accuracy: 0.5)
        XCTAssertEqual(measuredSize.height, target.height, accuracy: 0.5)
    }

    func testCleanSenderLabelRemovesRedundantSentAMessageAndRoomKindSuffixes() {
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("3.1 coordinator (sent a message)", isRoom: true), "3.1 coordinator")
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("3.1 coordinator (replied)", isRoom: true), "3.1 coordinator")
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("3.1 coordinator (sent a task)", isRoom: true), "3.1 coordinator")
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("Build checker (sent a message)", isRoom: false), "Build checker")
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("Build checker (replied)", isRoom: false), "Build checker (replied)")
        XCTAssertEqual(NativeRoomTabBubbleLayout.cleanSenderLabel("Peter Maude", isRoom: true), "Peter Maude")
    }

    func testRoomTabBubbleLayoutCutsTabIntoBubbleTopEdgeForLeftAgentAndRightHuman() {
        var agentChromeFrame: CGRect = .zero
        var agentTabFrame: CGRect = .zero
        let agentView = NativeRoomTabBubbleLayout(alignment: .leading, showsSideAvatar: false, hasTab: true) {
            FrameProbeView { agentChromeFrame = $0 }
            Color.clear.frame(width: 0, height: 0)
            Color.clear.frame(width: 40, height: 22)
            FrameProbeView { agentTabFrame = $0 }.frame(width: 120, height: 16)
        }
        let containerSize = CGSize(width: 360, height: 120)
        #if os(macOS)
        let agentHost = NSHostingView(rootView: agentView.frame(width: containerSize.width))
        agentHost.frame = CGRect(origin: .zero, size: containerSize)
        agentHost.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let agentHost = UIHostingController(rootView: agentView.frame(width: containerSize.width))
        agentHost.view.frame = CGRect(origin: .zero, size: containerSize)
        agentHost.view.setNeedsLayout()
        agentHost.view.layoutIfNeeded()
        #endif
        // Short message bubble stretches past the 120pt tab width so the tab stays inside its top edge.
        XCTAssertEqual(agentChromeFrame.minX, 0, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(agentChromeFrame.width, 148)
        // Tab straddles the top edge of the bubble (midY == chrome.minY).
        XCTAssertEqual(agentTabFrame.midY, agentChromeFrame.minY, accuracy: 0.5)
        XCTAssertEqual(agentTabFrame.minX, agentChromeFrame.minX + 10, accuracy: 0.5)

        var humanChromeFrame: CGRect = .zero
        var humanAvatarFrame: CGRect = .zero
        var humanTabFrame: CGRect = .zero
        let humanView = NativeRoomTabBubbleLayout(alignment: .trailing, showsSideAvatar: true, hasTab: true) {
            FrameProbeView { humanChromeFrame = $0 }
            FrameProbeView { humanAvatarFrame = $0 }
            Color.clear.frame(width: 80, height: 22)
            FrameProbeView { humanTabFrame = $0 }.frame(width: 90, height: 16)
        }
        #if os(macOS)
        let humanHost = NSHostingView(rootView: humanView.frame(width: containerSize.width))
        humanHost.frame = CGRect(origin: .zero, size: containerSize)
        humanHost.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let humanHost = UIHostingController(rootView: humanView.frame(width: containerSize.width))
        humanHost.view.frame = CGRect(origin: .zero, size: containerSize)
        humanHost.view.setNeedsLayout()
        humanHost.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(humanAvatarFrame.width, 30, accuracy: 0.5)
        XCTAssertEqual(humanAvatarFrame.maxX, containerSize.width, accuracy: 0.5)
        XCTAssertEqual(humanChromeFrame.maxX, humanAvatarFrame.minX - 8, accuracy: 0.5)
        XCTAssertEqual(humanTabFrame.midY, humanChromeFrame.minY, accuracy: 0.5)
        XCTAssertEqual(humanTabFrame.maxX, humanChromeFrame.maxX - 10, accuracy: 0.5)

        // Split human room part 0: forces full maxBubbleWidth [36, width - 38] and suppresses avatar until last part.
        var splitChromeFrame: CGRect = .zero
        var splitAvatarFrame: CGRect = .zero
        let splitView = NativeRoomTabBubbleLayout(
            alignment: .trailing,
            showsSideAvatar: true,
            showAvatar: false,
            hasTab: true,
            forceFullWidth: true,
            bottomPad: 0
        ) {
            FrameProbeView { splitChromeFrame = $0 }
            FrameProbeView { splitAvatarFrame = $0 }
            Color.clear.frame(width: 80, height: 22)
            Color.clear.frame(width: 90, height: 16)
        }
        #if os(macOS)
        let splitHost = NSHostingView(rootView: splitView.frame(width: containerSize.width))
        splitHost.frame = CGRect(origin: .zero, size: containerSize)
        splitHost.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let splitHost = UIHostingController(rootView: splitView.frame(width: containerSize.width))
        splitHost.view.frame = CGRect(origin: .zero, size: containerSize)
        splitHost.view.setNeedsLayout()
        splitHost.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(splitAvatarFrame.width, 0, accuracy: 0.5)
        XCTAssertEqual(splitChromeFrame.minX, 36, accuracy: 0.5)
        XCTAssertEqual(splitChromeFrame.maxX, containerSize.width - 38, accuracy: 0.5)
    }

    func testRoomTabBubbleLayoutLeadingHumanAvatarAndTrailingUnavataredMargins() {
        let containerSize = CGSize(width: 360, height: 120)

        // Leading shared-chat human: 30pt avatar on leading edge, bubble to its right, tab on top-leading border.
        var leadingChrome: CGRect = .zero
        var leadingAvatar: CGRect = .zero
        var leadingTab: CGRect = .zero
        let leadingHuman = NativeRoomTabBubbleLayout(alignment: .leading, showsSideAvatar: true, hasTab: true) {
            FrameProbeView { leadingChrome = $0 }
            FrameProbeView { leadingAvatar = $0 }
            Color.clear.frame(width: 240, height: 22)
            FrameProbeView { leadingTab = $0 }.frame(width: 96, height: 16)
        }
        #if os(macOS)
        let leadingHost = NSHostingView(rootView: leadingHuman.frame(width: containerSize.width))
        leadingHost.frame = CGRect(origin: .zero, size: containerSize)
        leadingHost.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let leadingHost = UIHostingController(rootView: leadingHuman.frame(width: containerSize.width))
        leadingHost.view.frame = CGRect(origin: .zero, size: containerSize)
        leadingHost.view.setNeedsLayout()
        leadingHost.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(leadingAvatar.minX, 0, accuracy: 0.5)
        XCTAssertEqual(leadingAvatar.width, 30, accuracy: 0.5)
        XCTAssertEqual(leadingChrome.minX, 38, accuracy: 0.5)
        XCTAssertLessThanOrEqual(leadingChrome.maxX, containerSize.width - 35.5)
        XCTAssertEqual(leadingTab.midY, leadingChrome.minY, accuracy: 0.5)
        XCTAssertEqual(leadingTab.minX, leadingChrome.minX + 10, accuracy: 0.5)

        // Trailing own group message without side avatar: retains 36pt leading opposite margin.
        var trailingChrome: CGRect = .zero
        var trailingAvatar: CGRect = .zero
        var trailingTab: CGRect = .zero
        let trailingOwn = NativeRoomTabBubbleLayout(alignment: .trailing, showsSideAvatar: false, hasTab: true) {
            FrameProbeView { trailingChrome = $0 }
            FrameProbeView { trailingAvatar = $0 }
            Color.clear.frame(width: 340, height: 22)
            FrameProbeView { trailingTab = $0 }.frame(width: 96, height: 16)
        }
        #if os(macOS)
        let trailingHost = NSHostingView(rootView: trailingOwn.frame(width: containerSize.width))
        trailingHost.frame = CGRect(origin: .zero, size: containerSize)
        trailingHost.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let trailingHost = UIHostingController(rootView: trailingOwn.frame(width: containerSize.width))
        trailingHost.view.frame = CGRect(origin: .zero, size: containerSize)
        trailingHost.view.setNeedsLayout()
        trailingHost.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(trailingAvatar.width, 0, accuracy: 0.5)
        XCTAssertEqual(trailingChrome.maxX, containerSize.width, accuracy: 0.5)
        XCTAssertEqual(trailingChrome.minX, 36, accuracy: 0.5)
        XCTAssertEqual(trailingTab.midY, trailingChrome.minY, accuracy: 0.5)
        XCTAssertEqual(trailingTab.maxX, trailingChrome.maxX - 10, accuracy: 0.5)
    }

    /// An avatar is the size it is given, whatever it is offered. Beside the last part of a split
    /// message, which fills its row, it took half the row instead (22 December 2026).
    func testAvatarHoldsItsSizeBesideContentThatFillsTheRow() {
        var content: CGRect = .zero
        let row = HStack(alignment: .bottom, spacing: 8) {
            RipulAvatarView(name: "Eden Heath", avatarUrl: nil, size: 30)
            FrameProbeView { content = $0 }
        }
        let containerSize = CGSize(width: 360, height: 120)
        #if os(macOS)
        let host = NSHostingView(rootView: row.frame(width: containerSize.width, height: containerSize.height))
        host.frame = CGRect(origin: .zero, size: containerSize)
        host.layoutSubtreeIfNeeded()
        #elseif os(iOS)
        let host = UIHostingController(rootView: row.frame(width: containerSize.width, height: containerSize.height))
        host.view.frame = CGRect(origin: .zero, size: containerSize)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        #endif
        XCTAssertEqual(content.minX, 38, accuracy: 0.5)
        XCTAssertEqual(content.width, containerSize.width - 38, accuracy: 0.5)
    }

    func testRemoteSearchStateEqualityIgnoresClosureIdentity() {
        let a = RemoteSearchState(
            revision: 3, query: "scroll", sessions: [], snippetsById: ["s1": "hit"],
            archivedIds: ["s2"], isSearching: false, includesArchived: true,
            allKnownTags: ["perf"], isLoadingFilterMatches: false,
            onToggleArchived: { _ in }, onOpenArchived: { _ in }, onFilterChanged: { _, _ in }
        )
        let b = RemoteSearchState(
            revision: 3, query: "scroll", sessions: [], snippetsById: ["s1": "hit"],
            archivedIds: ["s2"], isSearching: false, includesArchived: true,
            allKnownTags: ["perf"], isLoadingFilterMatches: false,
            onToggleArchived: { _ in }, onOpenArchived: { _ in }, onFilterChanged: { _, _ in }
        )
        let c = RemoteSearchState(
            revision: 4, query: "scroll", sessions: [], snippetsById: ["s1": "hit"],
            archivedIds: ["s2"], isSearching: true, includesArchived: true,
            allKnownTags: ["perf"], isLoadingFilterMatches: false,
            onToggleArchived: { _ in }, onOpenArchived: { _ in }, onFilterChanged: { _, _ in }
        )
        let d = RemoteSearchState(
            revision: 3, query: "scroll", sessions: [], snippetsById: ["s1": "hit"],
            archivedIds: ["s2"], isSearching: false, includesArchived: true, includesMessages: true,
            allKnownTags: ["perf"], isLoadingFilterMatches: false,
            onToggleArchived: { _ in }, onToggleMessages: { _ in }, onOpenArchived: { _ in }, onFilterChanged: { _, _ in }
        )
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertNotEqual(a, d)
    }

    func testRenderCircularAvatarDownsamplesToSquareAndClipsCorners() throws {
        #if os(macOS)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 120,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 200, height: 120).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let avatar = try XCTUnwrap(RipulAvatarImageCache.renderCircularAvatar(from: png, pixelSize: 96))
        XCTAssertEqual(avatar.size.width, 96, accuracy: 0.5)
        XCTAssertEqual(avatar.size.height, 96, accuracy: 0.5)
        let tiff = try XCTUnwrap(avatar.tiffRepresentation)
        let outRep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let cornerAlpha = outRep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1
        let centerAlpha = outRep.colorAt(x: outRep.pixelsWide / 2, y: outRep.pixelsHigh / 2)?.alphaComponent ?? 0
        XCTAssertLessThan(cornerAlpha, 0.05)
        XCTAssertGreaterThan(centerAlpha, 0.95)
        #endif
    }
}

private struct FrameProbeView: View {
    let onFrame: (CGRect) -> Void

    var body: some View {
        FrameProbeLayout(onFrame: onFrame) {
            Color.clear
        }
    }
}

private struct FrameProbeLayout: Layout {
    let onFrame: (CGRect) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        onFrame(bounds)
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
        }
    }
}

private struct ProposedSizeCaptureLayout: Layout {
    let onMeasure: (CGSize) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        onMeasure(size)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
        }
    }
}
