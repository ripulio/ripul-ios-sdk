import XCTest
@testable import RipulAgentCore

final class RipulWorkspaceStorageTests: XCTestCase {
    private static let onePixelPNG =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    @MainActor
    func testPreloadedDraftsAndAsyncLoadDraftWithImages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RipulWorkspaceStorageTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstID = UUID(), secondID = UUID()
        let first = RipulWorkspaceStorage(id: firstID, root: root)
        let second = RipulWorkspaceStorage(id: secondID, root: root)

        first.saveDraft(.init(text: "First draft", participants: ["agent-a"]), for: "same/chat")
        second.saveDraft(.init(text: "Second draft"), for: "same/chat")
        first.saveDraft(.init(text: "Nested path"), for: "../other/chat")

        let pngData = try XCTUnwrap(Data(base64Encoded: Self.onePixelPNG))
        let thumb = try XCTUnwrap(PlatformImage(data: pngData))
        first.saveImage(.init(id: "img-1", mediaType: "image/png", data: Self.onePixelPNG, thumbnail: thumb, name: "dot.png"), for: "with-image")
        first.saveDraft(.init(text: "With attachment", participants: ["agent-a"], imageIDs: ["img-1"]), for: "with-image")
        first.updateSelection { $0.sessionID = "session-1"; $0.showingSessions = false }

        // Immediate read exercises the pre-scan sync fallback and selection persistence.
        let immediate = RipulWorkspaceStorage(id: firstID, root: root)
        XCTAssertEqual(immediate.draft(for: "same/chat"), .init(text: "First draft", participants: ["agent-a"]))
        XCTAssertEqual(immediate.draft(for: "../other/chat").text, "Nested path")
        XCTAssertEqual(immediate.draft(for: "never-written"), .init())
        XCTAssertEqual(immediate.selection, first.selection)
        XCTAssertTrue(immediate.hasSavedSelection)
        XCTAssertTrue(immediate.images(for: "same/chat", ids: []).isEmpty)

        // Post-scan read exercises the lock-cached in-memory preload path without io.sync.
        let preloaded = RipulWorkspaceStorage(id: firstID, root: root)
        let scanDone = expectation(description: "background draft preload finished")
        preloaded.notifyWhenPreloaded { scanDone.fulfill() }
        await fulfillment(of: [scanDone], timeout: 2)

        XCTAssertEqual(preloaded.cachedDraftIfReady(for: "same/chat"), .init(text: "First draft", participants: ["agent-a"]))
        XCTAssertEqual(preloaded.cachedDraftIfReady(for: "../other/chat"), .init(text: "Nested path"))
        XCTAssertEqual(preloaded.cachedDraftIfReady(for: "unseen-chat"), .init())
        XCTAssertEqual(preloaded.draft(for: "same/chat"), .init(text: "First draft", participants: ["agent-a"]))
        XCTAssertEqual(preloaded.draft(for: "unseen-chat"), .init())

        // Async loadDraft decodes draft + images off main and delivers on MainActor.
        let asyncRestored = RipulWorkspaceStorage(id: firstID, root: root)
        let loaded = expectation(description: "async loadDraft completed")
        var receivedDraft: RipulWorkspaceStorage.Draft?
        var receivedImages: [NativeImageAttachment] = []
        asyncRestored.loadDraft(for: "with-image") { draft, images in
            receivedDraft = draft
            receivedImages = images
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 2)
        XCTAssertEqual(receivedDraft, .init(text: "With attachment", participants: ["agent-a"], imageIDs: ["img-1"]))
        XCTAssertEqual(receivedImages.map(\.id), ["img-1"])
        XCTAssertEqual(receivedImages.first?.name, "dot.png")

        preloaded.acknowledgeDraft(text: "First draft", imageIDs: [], for: "same/chat")
        asyncRestored.acknowledgeDraft(text: "With attachment", imageIDs: ["img-1"], for: "with-image")
        XCTAssertEqual(RipulWorkspaceStorage(id: firstID, root: root).draft(for: "same/chat"), .init())
        XCTAssertEqual(RipulWorkspaceStorage(id: firstID, root: root).draft(for: "with-image"), .init())
        XCTAssertEqual(RipulWorkspaceStorage(id: secondID, root: root).draft(for: "same/chat").text, "Second draft")
    }
}
