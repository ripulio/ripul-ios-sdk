import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
#if os(iOS)
import SwiftUI
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
final class NativeChatMemoryTrimTests: XCTestCase {
    func testImagePreloaderDecodedByteCostAndPurge() {
        let preloader = NativeChatImagePreloader.shared
        preloader.purgeImageCache()

        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        }
        let expectedCost = 300 * 600 * 4
        #else
        let image = NSImage(size: CGSize(width: 100, height: 200))
        let expectedCost = 200 * 400 * 4
        #endif

        XCTAssertEqual(NativeChatImagePreloader.decodedByteCost(of: image), expectedCost)

        let att = NativeChatImageAttachment(
            id: "trim-test-img-1",
            mediaType: "image/png",
            data: nil,
            url: "https://example.test/trim-test-img-1.png",
            name: nil,
            width: 100,
            height: 200
        )
        preloader.notifyLoadedForTesting(image: image, for: att)
        XCTAssertNotNil(preloader.cachedImage(for: att))

        NativeChatMemoryTrim.trim(reason: .background)
        XCTAssertNil(preloader.cachedImage(for: att))
    }

    func testArtefactSessionCachePurgesInlineWebViews() {
        let cache = NativeArtefactSessionCache.shared
        cache.purgeInlineWebViews()
        XCTAssertEqual(cache.liveInlineWebViewCount, 0)

        let ref = NativeArtefactReference(
            artefactId: "art_mem_trim",
            revision: 1,
            surface: "widget",
            presentationId: "pres_1"
        )
        let model = cache.model(for: ref, chatId: "chat_1")
        XCTAssertEqual(model.cacheKey, "art_mem_trim:1:pres_1")
        cache.purgeInlineWebViews()
        XCTAssertEqual(cache.liveInlineWebViewCount, 0)
    }

    #if os(iOS)
    func testScreenSwitcherStorePurgeSnapshotsAndPrepareToOpen() {
        let store = ScreenSwitcherStore()
        let doc1 = SwitcherDocument.singleton(host: "home", title: "Home", icon: "house")
        let doc2 = SwitcherDocument(id: "chat:1", host: "agent", instance: "1", title: "Chat", icon: "message")
        store.open(doc1)
        store.open(doc2)

        let img = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        store.store(snapshot: img, for: "home")
        store.store(snapshot: img, for: "chat:1")
        XCTAssertEqual(store.snapshots.count, 2)

        store.purgeInMemorySnapshots()
        XCTAssertTrue(store.snapshots.isEmpty)
        XCTAssertNil(store.activeSnapshot)

        var preparedCount = 0
        store.onPrepareToOpen = { preparedCount += 1 }
        store.prepareToOpen()
        XCTAssertEqual(preparedCount, 1)
        store.cancelPrepareToOpen()
    }

    func testScreenSwitcherStoreDoesNotPurgeWhileActive() {
        let store = ScreenSwitcherStore()
        let doc = SwitcherDocument.singleton(host: "home", title: "Home", icon: "house")
        store.open(doc)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        store.store(snapshot: img, for: "home")
        store.open()
        XCTAssertTrue(store.isActive)

        store.purgeInMemorySnapshots()
        XCTAssertEqual(store.snapshots.count, 1)

        store.closeImmediately()
        store.purgeInMemorySnapshots()
        XCTAssertTrue(store.snapshots.isEmpty)
    }

    func testParkWhileHiddenDetachesAllRowsAndUnparkRestoresVisibleRows() {
        let controller = NativeChatListController()
        controller.loadViewIfNeeded()
        controller.scroller.frame = CGRect(x: 0, y: 0, width: 390, height: 844)

        let rows: [NativeChatRow] = (0..<24).map { i in
            .assistant(NativeChatMessage(
                id: "park-row-\(i)",
                chatId: "chat-park",
                role: .assistant,
                content: "Message \(i)",
                timestamp: Double(1_000 + i)
            ))
        }
        var content = NativeChatListScroller.Content(
            chatId: "chat-park",
            rows: rows,
            rowsGeneration: 1
        ) { row in
            AnyView(Text(row.id).frame(height: 120))
        }
        content.topInset = 0
        content.bottomInset = 0
        controller.scroller.update(content)
        controller.scroller.layoutIfNeeded()

        let before = controller.scroller.rowsInTree
        XCTAssertGreaterThan(before.total, 0, "Expected visible rows attached before parking")

        let detached = controller.scroller.parkWhileHidden(unmountOffScreen: true)
        XCTAssertEqual(detached, before.total)
        XCTAssertEqual(controller.scroller.rowsInTree.total, 0, "Parked hidden list must retain zero rows in tree")

        // Layout while still parked must not re-attach rows behind Home.
        controller.scroller.setNeedsLayout()
        controller.scroller.layoutIfNeeded()
        XCTAssertEqual(controller.scroller.rowsInTree.total, 0)

        // Unparking re-attaches visible rows on the next layout pass and cancels deferred unmounts.
        controller.scroller.unparkFromHidden(restoreSoon: false)
        XCTAssertEqual(controller.scroller.pendingParkedUnmountCount, 0)
        controller.scroller.layoutIfNeeded()
        XCTAssertGreaterThan(controller.scroller.rowsInTree.total, 0, "Expected visible rows restored after unpark")
    }

    func testParkWhileHiddenDefersOffScreenUnmountsAndMemoryPressureUnmountsSynchronously() {
        let controller = NativeChatListController()
        controller.loadViewIfNeeded()
        controller.scroller.frame = CGRect(x: 0, y: 0, width: 390, height: 400)

        let rows: [NativeChatRow] = (0..<30).map { i in
            .assistant(NativeChatMessage(
                id: "defer-row-\(i)",
                chatId: "chat-defer",
                role: .assistant,
                content: "Message \(i)",
                timestamp: Double(2_000 + i)
            ))
        }
        var content = NativeChatListScroller.Content(
            chatId: "chat-defer",
            rows: rows,
            rowsGeneration: 1
        ) { row in
            AnyView(Text(row.id).frame(height: 100))
        }
        content.topInset = 0
        content.bottomInset = 0
        controller.scroller.update(content)
        controller.scroller.layoutIfNeeded()

        // Scroll to the top and back to mount a broad set of off-screen rows.
        controller.scroller.contentOffset = .zero
        controller.scroller.layoutIfNeeded()
        controller.scroller.contentOffset = CGPoint(x: 0, y: 1_200)
        controller.scroller.layoutIfNeeded()
        controller.scroller.contentOffset = CGPoint(x: 0, y: 2_600)
        controller.scroller.layoutIfNeeded()

        let mountedBeforePark = controller.scroller.mountedRowCount
        XCTAssertGreaterThan(mountedBeforePark, 10)

        // Tab-park detaches every row synchronously, but defers off-screen host teardown.
        _ = controller.scroller.parkWhileHidden(unmountOffScreen: true)
        XCTAssertEqual(controller.scroller.rowsInTree.total, 0)
        XCTAssertEqual(
            controller.scroller.mountedRowCount,
            mountedBeforePark,
            "Tab-switch parkWhileHidden must defer off-screen UIHostingController unmounts"
        )
        let queuedBeforeDrain = controller.scroller.pendingParkedUnmountCount
        XCTAssertGreaterThan(queuedBeforeDrain, 0)

        // One budgeted tick drains at most maxHostsPerTick hosts.
        let drained = controller.scroller.drainDeferredParkedUnmountTick()
        XCTAssertGreaterThanOrEqual(drained, 1)
        XCTAssertLessThanOrEqual(drained, NativeChatParkedUnmountPolicy.maxHostsPerTick)
        XCTAssertEqual(controller.scroller.mountedRowCount, mountedBeforePark - drained)

        // Unparking immediately cancels the remaining deferred unmount queue.
        controller.scroller.unparkFromHidden(restoreSoon: false)
        XCTAssertEqual(controller.scroller.pendingParkedUnmountCount, 0)

        // Background / memory-warning trims still unmount off-screen hosts synchronously.
        _ = controller.scroller.parkWhileHidden(unmountOffScreen: true)
        XCTAssertGreaterThan(controller.scroller.pendingParkedUnmountCount, 0)
        controller.scroller.trimForMemoryPressure(reason: .memoryWarning)
        XCTAssertEqual(controller.scroller.pendingParkedUnmountCount, 0)
        XCTAssertEqual(controller.scroller.rowsInTree.total, 0)
    }
    #endif
}
