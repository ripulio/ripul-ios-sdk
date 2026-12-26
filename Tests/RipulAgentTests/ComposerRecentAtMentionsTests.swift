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
final class ComposerRecentAtMentionsTests: XCTestCase {

    private func makeChatToken(chatId: String, sessionId: String? = nil, machineId: String? = "mac-1", title: String) -> String {
        var dict: [String: String] = ["chatId": chatId]
        if let sessionId { dict["sessionId"] = sessionId }
        if let machineId { dict["machineId"] = machineId }
        let jsonData = try! JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])
        let b64 = jsonData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "[context: ripul.chats/\(b64) | \(title)]"
    }

    func testChatScopedMRUOrderingDeduplicationAndIsolationAcrossSessions() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        let alice = RipulRecentAtMention.person(id: "human-alice", name: "Alice")
        let bob = RipulRecentAtMention.person(id: "human-bob", name: "Bob")
        let chatToken = makeChatToken(chatId: "chat-deploy", title: "Deploy pipeline")
        let deployChat = RipulRecentAtMention.chat(name: "Deploy pipeline", token: chatToken)
        let claude = RipulRecentAtMention.person(id: "claude", name: "Claude")

        store.record(alice, inSession: "chat-current")
        XCTAssertEqual(store.shortcuts(forSession: "chat-current").map(\.name), ["Alice"])
        // Unrelated chat sessions stay empty:
        XCTAssertTrue(store.shortcuts(forSession: "chat-unrelated").isEmpty)
        XCTAssertTrue(store.shortcuts(forSession: nil).isEmpty)

        store.record(bob, inSession: "chat-current")
        XCTAssertEqual(store.shortcuts(forSession: "chat-current").map(\.name), ["Bob", "Alice"])

        // Recording a 3rd item in chat-current keeps only the 2 most recent in shortcuts(forSession:).
        store.record(deployChat, inSession: "chat-current")
        XCTAssertEqual(store.shortcuts(forSession: "chat-current").map(\.name), ["Deploy pipeline", "Bob"])

        // Recording in a second chat populates only that second chat's shortcuts.
        store.record(claude, inSession: "chat-second")
        XCTAssertEqual(store.shortcuts(forSession: "chat-second").map(\.name), ["Claude"])
        XCTAssertEqual(store.shortcuts(forSession: "chat-current").map(\.name), ["Deploy pipeline", "Bob"])

        // Re-recording Alice in chat-current promotes Alice to index 0 without duplicating.
        store.record(alice, inSession: "chat-current")
        XCTAssertEqual(store.shortcuts(forSession: "chat-current").map(\.name), ["Alice", "Deploy pipeline"])
        XCTAssertEqual(store.items(forSession: "chat-current").map(\.name), ["Alice", "Deploy pipeline", "Bob"])
    }

    func testNormalizesPrefixedSessionIDsIntoSameChatBucketAndIgnoresSelfMentions() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        let uuid = "77a8c900-1111-4222-8333-444455556666"
        let selfToken = makeChatToken(chatId: "cli_\(uuid)", sessionId: uuid, title: "Auth refactor")
        let selfChat = RipulRecentAtMention.chat(name: "Auth refactor", token: selfToken)
        let claude = RipulRecentAtMention.person(id: "claude", name: "Claude")
        let bob = RipulRecentAtMention.person(id: "human-bob", name: "Bob")

        // Recording under cli_<uuid> and <provider>:<uuid> lands in the same chat session bucket:
        store.record(bob, inSession: "cli_\(uuid)")
        store.record(claude, inSession: "claude:\(uuid)")

        XCTAssertEqual(store.shortcuts(forSession: uuid).map(\.name), ["Claude", "Bob"])
        XCTAssertEqual(store.shortcuts(forSession: "cli_\(uuid)").map(\.name), ["Claude", "Bob"])
        XCTAssertEqual(store.shortcuts(forSession: "claude:\(uuid)").map(\.name), ["Claude", "Bob"])
        XCTAssertTrue(store.shortcuts(forSession: "different-uuid").isEmpty)

        // Recording a chat reference that matches the open session itself is ignored:
        store.record(selfChat, inSession: "cli_\(uuid)")
        XCTAssertEqual(store.shortcuts(forSession: "cli_\(uuid)").map(\.name), ["Claude", "Bob"])
    }

    func testEmploymentAndNilSessionsNeitherRecordNorDisplayShortcuts() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        let alice = RipulRecentAtMention.person(id: "human-alice", name: "Alice")

        store.record(alice, inSession: "ecv_secret_job")
        store.record(alice, inSession: nil)
        XCTAssertTrue(store.entries.isEmpty)

        store.record(alice, inSession: "normal_chat")
        XCTAssertEqual(store.shortcuts(forSession: "normal_chat").count, 1)
        XCTAssertTrue(store.shortcuts(forSession: "ecv_secret_job").isEmpty)
        XCTAssertTrue(store.shortcuts(forSession: nil).isEmpty)
    }

    func testPreservesTeammateInviteEmailAndPersistsPerChatBucketsOffMain() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("recent-by-chat.json")

        let writer = RipulRecentAtMentionsStore(fileURL: fileURL, persistToDisk: true, debounceNanoseconds: 0)
        await writer.waitUntilLoaded()

        let teammate = RipulRecentAtMention.person(id: "human-sam", name: "Sam Carter", inviteEmail: "sam@example.com")
        let chat = RipulRecentAtMention.chat(
            name: "Release checklist",
            token: makeChatToken(chatId: "rel-1", title: "Release checklist"),
            icon: "hammer.fill"
        )
        let otherPerson = RipulRecentAtMention.person(id: "human-dana", name: "Dana")

        writer.record(teammate, inSession: "chat-1")
        writer.record(chat, inSession: "chat-1")
        writer.record(otherPerson, inSession: "chat-2")
        // Re-picking Sam in chat-1 as an already-joined participant (inviteEmail == nil) keeps Sam's inviteEmail.
        writer.record(.person(id: "human-sam", name: "Sam Carter", inviteEmail: nil), inSession: "chat-1")
        await writer.flush()

        let reader = RipulRecentAtMentionsStore(fileURL: fileURL, persistToDisk: true, debounceNanoseconds: 0)
        await reader.waitUntilLoaded()
        let chat1Shortcuts = reader.shortcuts(forSession: "chat-1")
        XCTAssertEqual(chat1Shortcuts.map(\.name), ["Sam Carter", "Release checklist"])
        XCTAssertEqual(chat1Shortcuts.first?.inviteEmail, "sam@example.com")
        XCTAssertEqual(chat1Shortcuts.last?.icon, "hammer.fill")

        XCTAssertEqual(reader.shortcuts(forSession: "chat-2").map(\.name), ["Dana"])
        XCTAssertTrue(reader.shortcuts(forSession: "chat-3").isEmpty)
    }

    // MARK: - Responsive Width & Interaction Tests

    #if os(macOS) || os(iOS)
    private func withHostedView<V: View, T>(
        _ rootView: V,
        width: CGFloat,
        height: CGFloat = 180,
        body: (_ pumpLayout: () -> Void) throws -> T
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
        let pump = {
            for _ in 0..<5 {
                hosting.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
        }
        #elseif os(iOS)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        let hosting = UIHostingController(rootView: rootView)
        window.rootViewController = hosting
        window.isHidden = false
        hosting.view.frame = window.bounds
        defer { window.isHidden = true; window.rootViewController = nil }
        let pump = {
            for _ in 0..<5 {
                hosting.view.setNeedsLayout()
                hosting.view.layoutIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
        }
        #endif
        pump()
        return try body(pump)
    }

    private func measureMountedShortcuts(
        width: CGFloat,
        layout: String = "twoRow",
        initialText: String = "",
        sessionID: String = "chat-active",
        store: RipulRecentAtMentionsStore
    ) -> (identifiers: [String], sizes: [String: CGSize]) {
        var draft = initialText
        var attachments: [NativeImageAttachment] = []
        var photos: [PhotosPickerItem] = []
        var addressed: [String] = []
        let probe = ComposerRecentAtProbe()
        let history = MessageHistory(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        history.record("Previous prompt", chatID: "chat-prev", chatTitle: "Prev")

        let view = NativeChatInput(
            text: Binding(get: { draft }, set: { draft = $0 }),
            imageAttachments: Binding(get: { attachments }, set: { attachments = $0 }),
            selectedPhotos: Binding(get: { photos }, set: { photos = $0 }),
            onSubmit: { _ in },
            onSubmitNote: {},
            messageHistory: history,
            chatInputLayout: layout,
            addressedParticipants: Binding(get: { addressed }, set: { addressed = $0 }),
            contextSessionID: sessionID,
            recentAtStore: store
        )
        .environment(\.composerRecentAtProbe, probe)
        .frame(width: width)

        return withHostedView(view, width: width) { _ in
            (probe.visibleIdentifiers, probe.mounted.mapValues(\.size))
        }
    }

    func testTwoRowResponsiveWidthShowsZeroOneOrTwoShortcutsScopedToActiveChat() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        store.record(
            .chat(
                name: "Investigate background push token refresh race condition in production",
                token: makeChatToken(chatId: "c1", title: "Investigate background push token refresh race condition in production")
            ),
            inSession: "chat-active"
        )
        store.record(.person(id: "human-alice", name: "Alice"), inSession: "chat-active")

        // Another wide chat session with no mentions of its own renders 0 shortcuts:
        XCTAssertEqual(
            measureMountedShortcuts(width: 640, layout: "twoRow", initialText: "", sessionID: "chat-other", store: store).identifiers,
            []
        )

        // Narrow phone / closed Duo width (~358pt): 0 shortcuts.
        XCTAssertEqual(measureMountedShortcuts(width: 358, layout: "twoRow", initialText: "", store: store).identifiers, [])

        // Medium composer width (~450pt): fits 1 shortcut (most recent), not both.
        let mediumEmpty = measureMountedShortcuts(width: 450, layout: "twoRow", initialText: "", store: store)
        XCTAssertEqual(mediumEmpty.identifiers, ["NativeChatInput.recentAt.0"])
        // And when text is inserted (Note + Send appear), the 1 shortcut remains mounted!
        let mediumFilled = measureMountedShortcuts(width: 450, layout: "twoRow", initialText: "@Alice ", store: store)
        XCTAssertEqual(mediumFilled.identifiers, ["NativeChatInput.recentAt.0"])

        // Wide composer width (~640pt): fits both shortcuts, both when empty and when typing,
        // and caps the long 70-character chat title pill at <= 148pt.
        let wideEmpty = measureMountedShortcuts(width: 640, layout: "twoRow", initialText: "", store: store)
        XCTAssertEqual(wideEmpty.identifiers, ["NativeChatInput.recentAt.0", "NativeChatInput.recentAt.1"])
        XCTAssertLessThanOrEqual(wideEmpty.sizes["NativeChatInput.recentAt.1"]?.width ?? 999, 148.5)
        let wideFilled = measureMountedShortcuts(width: 640, layout: "twoRow", initialText: "@Alice ", store: store)
        XCTAssertEqual(wideFilled.identifiers, ["NativeChatInput.recentAt.0", "NativeChatInput.recentAt.1"])
    }

    func testSingleRowResponsiveWidthScalesZeroOneTwoShortcuts() {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        store.record(.chat(name: "Deploy pipeline", token: makeChatToken(chatId: "c1", title: "Deploy pipeline")), inSession: "chat-active")
        store.record(.person(id: "human-alice", name: "Alice"), inSession: "chat-active")

        XCTAssertEqual(measureMountedShortcuts(width: 420, layout: "single", initialText: "", store: store).identifiers, [])
        XCTAssertEqual(
            measureMountedShortcuts(width: 570, layout: "single", initialText: "", store: store).identifiers,
            ["NativeChatInput.recentAt.0"]
        )
        XCTAssertEqual(
            measureMountedShortcuts(width: 760, layout: "single", initialText: "", store: store).identifiers,
            ["NativeChatInput.recentAt.0", "NativeChatInput.recentAt.1"]
        )
    }

    func testTappingPersonAndChatShortcutsInsertsMentionsExpandsTokenAndPromotesOnSubmit() throws {
        let store = RipulRecentAtMentionsStore(persistToDisk: false)
        let chatToken = makeChatToken(chatId: "c-architecture", title: "Architecture notes")
        store.record(.chat(name: "Architecture notes", token: chatToken), inSession: "chat-active")
        store.record(.person(id: "human-alderbay", name: "AlderBay Retreats"), inSession: "chat-active")

        final class Box {
            var draft = ""
            var addressed: [String] = []
            var submitted: [String] = []
        }
        let box = Box()
        let probe = ComposerRecentAtProbe()

        struct Harness: View {
            let box: Box
            let probe: ComposerRecentAtProbe
            @ObservedObject var store: RipulRecentAtMentionsStore
            @State private var draft = ""
            @State private var attachments: [NativeImageAttachment] = []
            @State private var photos: [PhotosPickerItem] = []
            @State private var addressed: [String] = []

            var body: some View {
                NativeChatInput(
                    text: Binding(
                        get: { draft },
                        set: { draft = $0; box.draft = $0 }
                    ),
                    imageAttachments: $attachments,
                    selectedPhotos: $photos,
                    onSubmit: { box.submitted.append($0) },
                    onSubmitNote: {},
                    chatInputLayout: "twoRow",
                    addressedParticipants: Binding(
                        get: { addressed },
                        set: { addressed = $0; box.addressed = $0 }
                    ),
                    contextSessionID: "chat-active",
                    recentAtStore: store
                )
                .environment(\.composerRecentAtProbe, probe)
                .frame(width: 680)
            }
        }

        try withHostedView(Harness(box: box, probe: probe, store: store), width: 680) { pumpLayout in
            XCTAssertEqual(probe.visibleIdentifiers, ["NativeChatInput.recentAt.0", "NativeChatInput.recentAt.1"])

            // Tap shortcut 0 (@AlderBay Retreats) -> flattens spaces to _ and records participant ID.
            XCTAssertTrue(probe.tap("NativeChatInput.recentAt.0"))
            pumpLayout()
            XCTAssertEqual(box.draft, "@AlderBay_Retreats ")
            XCTAssertEqual(box.addressed, ["human-alderbay"])

            // Tap shortcut 1 (@Architecture notes) -> appends readable alias without swapping mid-draft.
            XCTAssertTrue(probe.tap("NativeChatInput.recentAt.1"))
            pumpLayout()
            XCTAssertEqual(box.draft, "@AlderBay_Retreats @Architecture notes ")
            XCTAssertEqual(store.shortcuts(forSession: "chat-active").first?.name, "AlderBay Retreats")

            // Submit -> expands chat alias to [context: ripul.chats/... | Architecture notes] and promotes Architecture notes to #1!
            let submit = try XCTUnwrap(probe.submitAction)
            submit()
            pumpLayout()
            XCTAssertEqual(box.submitted, ["@AlderBay_Retreats \(chatToken) "])
            XCTAssertEqual(store.shortcuts(forSession: "chat-active").map(\.name), ["Architecture notes", "AlderBay Retreats"])
            XCTAssertTrue(store.shortcuts(forSession: "chat-other").isEmpty)
        }
    }
    #endif
}
