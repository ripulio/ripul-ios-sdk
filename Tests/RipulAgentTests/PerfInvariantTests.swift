import Combine
import Observation
import QuartzCore
import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulLiveStream
@testable import RipulUI

/// Deterministic performance invariants that fail immediately in `swift test`
/// if a future feature PR deletes a layout cache or breaks scroll-path equality.
@MainActor
final class PerfInvariantTests: XCTestCase {
    @available(iOS 17.0, macOS 14.0, *)
    func testSingleLineSlotLayoutCachesWidthAcrossRepeatedPassesAndInvalidatesOnUpdate() {
        let counter = MeasureCounter()
        let key = SingleLineStrutHeights.Key(font: .caption, size: .large, bold: false)

        // Trailing-slot mode (`fillsProposedWidth: false`): repeated same-width layout
        // passes must hit the width cache instead of re-measuring `subviews[1]`.
        let layout = SingleLineSlotLayout(
            minHeight: 16,
            alignment: .trailing,
            fillsProposedWidth: false,
            strutKey: key
        )
        let contentView = layout {
            Color.clear.frame(width: 10, height: 16)
            CountingMeasureView(counter: counter, width: 42, height: 16)
        }
        #if os(macOS)
        let host = NSHostingView(rootView: contentView)
        host.frame = CGRect(x: 0, y: 0, width: 120, height: 24)
        host.layoutSubtreeIfNeeded()
        let afterFirst = counter.measures
        XCTAssertGreaterThanOrEqual(afterFirst, 1, "Expected initial measurement of trailing slot")

        // Force repeated layout passes at the exact same proposal width without content changes.
        for _ in 0..<5 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(
            counter.measures, afterFirst,
            "SingleLineSlotLayout must cache trailing-slot width across repeated same-width layout passes (regression of b35035ec9 / ee6369946)"
        )

        // Updating content must invalidate the cached width so updated text/icons re-measure.
        host.rootView = layout {
            Color.clear.frame(width: 10, height: 16)
            CountingMeasureView(counter: counter, width: 68, height: 16)
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            counter.measures, afterFirst,
            "SingleLineSlotLayout.updateCache must invalidate measured width when subviews update"
        )
        #endif
    }

    @available(iOS 17.0, macOS 14.0, *)
    func testSingleLineSlotLayoutFillsProposedWidthSkipsContentMeasurement() {
        let counter = MeasureCounter()
        let key = SingleLineStrutHeights.Key(font: .body, size: .large, bold: false)
        let layout = SingleLineSlotLayout(
            minHeight: 20,
            alignment: .leading,
            fillsProposedWidth: true,
            strutKey: key
        )
        let contentView = layout {
            Color.clear.frame(width: 10, height: 20)
            CountingMeasureView(counter: counter, width: 180, height: 20)
        }
        #if os(macOS)
        let host = NSHostingView(rootView: contentView.frame(width: 240))
        host.frame = CGRect(x: 0, y: 0, width: 240, height: 28)
        host.layoutSubtreeIfNeeded()
        // `fillsProposedWidth: true` accepts finite proposed width directly without calling
        // `subviews[1].sizeThatFits` during `sizeThatFits`.
        XCTAssertLessThanOrEqual(counter.measures, 1)
        #endif
    }

    func testHeavyRowLayerBudgetDetectsMegaLayerSubtreesAndAllowsNormalRows() {
        let normal = CALayer()
        for _ in 0..<25 { normal.addSublayer(CALayer()) }
        XCTAssertFalse(
            NativeChatLayerBudget.exceedsLimit(normal, limit: NativeChatLayerBudget.heavyRowLimit),
            "Normal ~26-layer chat row must remain eligible for fast hideInPlace"
        )

        let heavy = CALayer()
        let nested = CALayer()
        for _ in 0..<90 { nested.addSublayer(CALayer()) }
        heavy.addSublayer(nested)
        XCTAssertTrue(
            NativeChatLayerBudget.exceedsLimit(heavy, limit: NativeChatLayerBudget.heavyRowLimit),
            "Mega-layer chat row (>80 layers) must exceed budget so NativeChatList detaches it instead of parking it hidden in window"
        )
    }

    func testBarsFollowScrollDefaultsOffWithMigratedKey() {
        XCTAssertFalse(WorkspaceScrollChromeSettings.barsFollowScrollDefault)
        XCTAssertEqual(
            WorkspaceScrollChromeSettings.barsFollowScrollKey,
            "ripul.nativeChatPerf.barsFollowScroll.off",
            "barsFollowScroll must use a migrated .off key so stale stored true values cannot re-enable 100x/scroll WorkspaceBar redraws"
        )
        let defaults = UserDefaults.standard
        let key = WorkspaceScrollChromeSettings.barsFollowScrollKey
        let legacyKey = "ripul.nativeChatPerf.barsFollowScroll"
        let saved = defaults.object(forKey: key)
        let savedLegacy = defaults.object(forKey: legacyKey)
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            if let savedLegacy { defaults.set(savedLegacy, forKey: legacyKey) } else { defaults.removeObject(forKey: legacyKey) }
            WorkspaceScrollChromeSettings.notifyChanged()
        }
        defaults.removeObject(forKey: key)
        defaults.set(true, forKey: legacyKey)
        WorkspaceScrollChromeSettings.notifyChanged()
        XCTAssertFalse(WorkspaceScrollChromeSettings.barsFollowScroll, "Legacy pre-migration true value must not re-enable barsFollowScroll")
        defaults.set(true, forKey: key)
        WorkspaceScrollChromeSettings.notifyChanged()
        XCTAssertTrue(WorkspaceScrollChromeSettings.barsFollowScroll)
        defaults.removeObject(forKey: key)
        WorkspaceScrollChromeSettings.notifyChanged()
        XCTAssertFalse(WorkspaceScrollChromeSettings.barsFollowScroll)
    }

    func testHeldRowPolicyKeepsPassedRowsInPlaceWithinCapToPreventScrollBackHitches() {
        // B1/B2 (train_10311, train_10315): active-scroll hidden rows stay hideInPlace up to
        // heldRowsCap (16) + heldRowsSlack (8) so scroll-back flips isHidden=false (<1 ms)
        // without retaining hundreds of MB of off-screen CGDrawingLayer bitmaps.
        XCTAssertTrue(NativeChatHeldRowPolicy.shouldHideInPlace(hidesInPlace: true))
        XCTAssertFalse(NativeChatHeldRowPolicy.shouldHideInPlace(hidesInPlace: false))
        XCTAssertEqual(NativeChatHeldRowPolicy.heldRowsCap, 16)
        // Within cap (+ slack while moving), zero hidden rows are evicted mid-scroll.
        XCTAssertEqual(NativeChatHeldRowPolicy.excessCount(hiddenCount: 12), 0)
        XCTAssertEqual(NativeChatHeldRowPolicy.excessCount(hiddenCount: 16), 0)
        XCTAssertEqual(
            NativeChatHeldRowPolicy.excessCount(
                hiddenCount: NativeChatHeldRowPolicy.heldRowsCap + NativeChatHeldRowPolicy.heldRowsSlack,
                slack: NativeChatHeldRowPolicy.heldRowsSlack
            ),
            0
        )
        // Past cap (+ slack), farthest rows beyond cap are evicted.
        XCTAssertEqual(NativeChatHeldRowPolicy.excessCount(hiddenCount: 20), 4)
        XCTAssertEqual(
            NativeChatHeldRowPolicy.excessCount(
                hiddenCount: NativeChatHeldRowPolicy.heldRowsCap + NativeChatHeldRowPolicy.heldRowsSlack + 1,
                slack: NativeChatHeldRowPolicy.heldRowsSlack
            ),
            NativeChatHeldRowPolicy.heldRowsSlack + 1
        )
    }

    func testTallIncomingGroupMessagesSplitToPreventMonolithicRowHitches() {
        // B2 (train_10315): 6,200–9,160 pt incoming group messages stayed monolithic, holding
        // 405 MB of CGDrawingLayer bitmaps (5,734 layers, 38/1000 hitches, 208 ms hitTest stall).
        let longBody = (1...45).map { i in
            "**Finding \(i).** " + String(repeating: "A sentence long enough to wrap across phone width cleanly. ", count: 3)
        }.joined(separator: "\n\n")
        var msg = NativeChatMessage(
            id: "fx_agent_big",
            chatId: "chat_1",
            role: .user,
            content: longBody,
            timestamp: 1
        )
        msg.isOwnMessage = false
        msg.isGroupChat = true
        msg.senderLabel = "Fixture agent"
        msg.replyQuote = NativeReplyQuote(correlationId: "prev", senderDisplayName: "Fixture agent", excerpt: "Earlier")

        let parts = NativeChatMessageParts.split(msg)
        XCTAssertGreaterThanOrEqual(parts.count, 4, "Tall incoming group messages must split into ~screen-sized parts")
        XCTAssertNotNil(parts.first?.replyQuote)
        XCTAssertTrue(parts.dropFirst().allSatisfy { $0.replyQuote == nil })
    }

    func testParkedUnmountPolicyDefersOnTabSwitchAndSyncsOnMemoryPressure() {
        // obs_mxewyth6_8bd9cad4: synchronously unmounting all off-screen UIHostingControllers inside
        // viewDidDisappear caused a ~676 ms tab-switch stall on iPhone 12 (train_10315). Tab parks
        // must detach views immediately and defer host teardown in small budgeted ticks, while
        // background and memory-warning trims remain synchronous before iOS suspension.
        XCTAssertTrue(NativeChatParkedUnmountPolicy.shouldDeferUnmount(for: .tabPark))
        XCTAssertFalse(NativeChatParkedUnmountPolicy.shouldDeferUnmount(for: .background))
        XCTAssertFalse(NativeChatParkedUnmountPolicy.shouldDeferUnmount(for: .memoryWarning))

        XCTAssertGreaterThanOrEqual(NativeChatParkedUnmountPolicy.initialDelaySeconds, 0.1)
        XCTAssertLessThanOrEqual(NativeChatParkedUnmountPolicy.maxHostsPerTick, 2)
        XCTAssertLessThanOrEqual(NativeChatParkedUnmountPolicy.tickBudgetSeconds, 0.002)
        XCTAssertTrue(NativeChatParkedUnmountPolicy.shouldYieldForInteraction(isHoldingScrollOrSlide: true))
        XCTAssertFalse(NativeChatParkedUnmountPolicy.shouldYieldForInteraction(isHoldingScrollOrSlide: false))
        XCTAssertLessThan(
            NativeChatParkedUnmountPolicy.keepMarginRows(for: .memoryWarning),
            NativeChatParkedUnmountPolicy.keepMarginRows(for: .tabPark)
        )

        // Forward progress: first host in a tick always runs even if clock already exceeded budget.
        XCTAssertTrue(NativeChatParkedUnmountPolicy.shouldContinueTick(unmountedCount: 0, elapsedSeconds: 0.05))
        // Within host cap and time budget, tick continues.
        XCTAssertTrue(NativeChatParkedUnmountPolicy.shouldContinueTick(unmountedCount: 1, elapsedSeconds: 0.001))
        // Exceeding host cap or time budget stops the tick until the next slice.
        XCTAssertFalse(
            NativeChatParkedUnmountPolicy.shouldContinueTick(
                unmountedCount: NativeChatParkedUnmountPolicy.maxHostsPerTick,
                elapsedSeconds: 0.001
            )
        )
        XCTAssertFalse(
            NativeChatParkedUnmountPolicy.shouldContinueTick(
                unmountedCount: 1,
                elapsedSeconds: NativeChatParkedUnmountPolicy.tickBudgetSeconds
            )
        )
    }

    func testComposerChromeFrameObserverDeliversWithoutDuplicatesAndPrunesDeallocatedOwners() {
        let chrome = RipulComposerChrome()
        var received: [RipulComposerChrome.Frame] = []
        var publishedFrames: [RipulComposerChrome.Frame] = []
        var objectWillChangeCount = 0
        let willChangeCancellable = chrome.objectWillChange.sink { _ in
            objectWillChangeCount += 1
        }
        let publisherCancellable = chrome.framePublisher.sink { frame in
            publishedFrames.append(frame)
        }
        defer {
            willChangeCancellable.cancel()
            publisherCancellable.cancel()
        }
        var owner: NSObject? = NSObject()
        chrome.observeFrame(owner!) { frame in
            received.append(frame)
        }

        XCTAssertTrue(chrome.isFrameSettled, "Initial progress=0 bounce=0 frame must be settled")
        chrome.frame = RipulComposerChrome.Frame(progress: 0.4, bounce: 0)
        XCTAssertFalse(chrome.isFrameSettled, "Mid-fold frame must not be settled")
        // Writing the identical frame must not re-fire observers.
        chrome.frame = RipulComposerChrome.Frame(progress: 0.4, bounce: 0)
        chrome.frame = RipulComposerChrome.Frame(progress: 1.0, bounce: 2.0)
        XCTAssertFalse(chrome.isFrameSettled, "Spring overshoot bounce must not be settled")
        chrome.frame = RipulComposerChrome.Frame(progress: 1.0, bounce: 0)
        XCTAssertTrue(chrome.isFrameSettled, "Compact resting frame must be settled")
        XCTAssertEqual(received.count, 3)
        XCTAssertEqual(publishedFrames.count, 4, "framePublisher delivers initial frame plus 3 distinct updates")
        XCTAssertEqual(objectWillChangeCount, 0, "120 Hz chrome.frame updates must not broadcast objectWillChange")

        // Deallocating owner automatically stops delivery without needing explicit deinit cleanup.
        owner = nil
        chrome.frame = RipulComposerChrome.Frame(progress: 0.0, bounce: 0)
        XCTAssertEqual(received.count, 3)
        XCTAssertEqual(publishedFrames.count, 5)
        XCTAssertEqual(objectWillChangeCount, 0)
    }

    @available(iOS 17.0, macOS 14.0, *)
    func testShellTopBarHostIgnoresInactiveTabPublishesAndDuplicateFingerprints() {
        let host = RipulShellTopBarHost()
        host.enabled = true
        host.activeRoute = "home"

        let homeId = UUID()
        let filesId = UUID()
        let homeSpec = RipulShellTopBarFallback(title: "Home").makeSpec()
        let filesSpec = RipulShellTopBarFallback(title: "Files").makeSpec()

        host.publish(homeSpec, sourceId: homeId, for: "home")
        let revAfterHome = host.revision
        XCTAssertEqual(host.activeSpec()?.title, "Home")

        // Publishing the identical fingerprint on the active route must not bump revision.
        host.publish(homeSpec, sourceId: homeId, for: "home")
        XCTAssertEqual(host.revision, revAfterHome, "Duplicate fingerprint must not invalidate shell overlay")

        // Background tabs updating their specs must not bump revision while another tab is active.
        host.publish(filesSpec, sourceId: filesId, for: "files")
        XCTAssertEqual(host.revision, revAfterHome, "Inactive tab publishes must not invalidate active shell overlay")

        // Switching to the pre-published route immediately serves its live spec.
        host.setActiveRoute("files", animation: nil)
        XCTAssertEqual(host.activeSpec()?.title, "Files")

        // Withdrawing an entry from a stack must preserve underlying entries and never fall back once mounted.
        host.setFallbacks(["files": RipulShellTopBarFallback(title: "Files Fallback")])
        host.withdraw(sourceId: filesId, for: "files")
        XCTAssertNil(host.activeSpec(), "Emptying a mounted route's stack must hide the bar rather than leaking fallback")
    }

    @available(iOS 17.0, macOS 14.0, *)
    func testShellTopBarHostRetainsLastVisibleSpecWithoutStateFeedbackLoop() {
        let host = RipulShellTopBarHost()
        host.setFallbacks([
            "home": RipulShellTopBarFallback(title: "Home"),
        ])
        host.enabled = true
        host.setActiveRoute("home", animation: nil)
        let shown = host.resolvedDisplaySpec()
        XCTAssertTrue(shown.visible)
        XCTAssertEqual(shown.spec?.title, "Home")

        // Switching to a barless route (e.g. Browser) retains the last visible spec for fade-out
        // without needing @State `.onChange` writes in RipulShellTopBarOverlay.
        host.setActiveRoute("browser", animation: nil)
        let fadingOut = host.resolvedDisplaySpec()
        XCTAssertFalse(fadingOut.visible)
        XCTAssertEqual(fadingOut.spec?.title, "Home")

        host.enabled = false
        let disabled = host.resolvedDisplaySpec()
        XCTAssertFalse(disabled.visible)
        XCTAssertNil(disabled.spec)
    }

    func testRelativeTimeTextBucketsSubMinuteAgesToPrevent1HzGPURedraws() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-0), relativeTo: now), "now")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-14), relativeTo: now), "now")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-15), relativeTo: now), "15s")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-29), relativeTo: now), "15s")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-30), relativeTo: now), "30s")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-45), relativeTo: now), "45s")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-60), relativeTo: now), "1m")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-3600), relativeTo: now), "1h")
        XCTAssertEqual(RelativeTimeText.string(for: now.addingTimeInterval(-86400), relativeTo: now), "1d")
    }

    func testTopBarNoOuterBlurDefaultsOnToPreventNestedBackdropCascade() {
        XCTAssertTrue(
            NativeChatPerformance.Option.topBarNoOuterBlur.defaultsOn,
            "topBarNoOuterBlur must default ON so GlassTopBar does not nest a rounded-clipped CABackdropLayer behind Liquid Glass pills"
        )
    }

    func testCmsFlowLayoutCachesRowsAcrossSizeThatFitsAndPlaceSubviews() {
        let c1 = MeasureCounter()
        let c2 = MeasureCounter()
        let layout = CmsFlowLayout(spacing: 8, lineSpacing: 6)
        let contentView = layout {
            CountingMeasureView(counter: c1, width: 80, height: 24)
            CountingMeasureView(counter: c2, width: 90, height: 24)
        }
        #if os(macOS)
        let host = NSHostingView(rootView: contentView)
        host.frame = CGRect(x: 0, y: 0, width: 220, height: 40)
        host.layoutSubtreeIfNeeded()
        let afterFirst = c1.measures + c2.measures
        XCTAssertGreaterThanOrEqual(afterFirst, 2)

        // Repeated layout passes at the same width must reuse cached rows without
        // re-measuring every child inside `placeSubviews`.
        for _ in 0..<5 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(
            c1.measures + c2.measures, afterFirst,
            "CmsFlowLayout must cache arranged rows across repeated same-width layout passes (B5)"
        )
        #endif
    }

    func testCmsOffstageBlockPolicySkipsDisplayContainersAndKeepsPublishers() {
        let section = CmsBlock(id: "s1", slug: nil, type: "section", props: [:])
        let layout = CmsBlock(id: "l1", slug: nil, type: "layout", props: [:])
        let richList = CmsBlock(id: "r1", slug: nil, type: "richList", props: [:])
        let filterBar = CmsBlock(id: "f1", slug: nil, type: "filterBar", props: [:])
        let agGrid = CmsBlock(id: "g1", slug: nil, type: "agGrid", props: [:])

        XCTAssertFalse(CmsBlockView.keepsMountedOffstage(section))
        XCTAssertFalse(CmsBlockView.keepsMountedOffstage(layout))
        XCTAssertFalse(CmsBlockView.keepsMountedOffstage(richList))
        XCTAssertTrue(CmsBlockView.keepsMountedOffstage(filterBar))
        XCTAssertTrue(CmsBlockView.keepsMountedOffstage(agGrid))
    }

    func testCmsFillViewportRichListBypassesOuterScrollHost() {
        let pageList = CmsBlock(id: "r_page", slug: nil, type: "richList", props: ["scroll": .string("page")])
        let fillList = CmsBlock(id: "r_fill", slug: nil, type: "richList", props: ["scroll": .string("fill")])
        let panelSection = CmsBlock(
            id: "s_panel",
            slug: nil,
            type: "section",
            props: ["surface": .string("panel"), "fillHeight": .bool(true)],
            children: .list(items: [fillList], frame: nil)
        )
        let normalSection = CmsBlock(
            id: "s_normal",
            slug: nil,
            type: "section",
            props: [:],
            children: .list(items: [pageList], frame: nil)
        )

        XCTAssertFalse(
            CmsPageBody.containsFillViewportBlock([normalSection]),
            "Ordinary page-scrolling richList pages must stay inside CmsSectionScrollHost"
        )
        XCTAssertTrue(
            CmsPageBody.containsFillViewportBlock([panelSection]),
            "fill-viewport richList / fillHeight panel sections must bypass outer ScrollView so GlassRichList(layout: .list) keeps cell recycling"
        )
    }

    func testSessionListVisibilitySeenGateTracksLiveVisibilityForHiddenWatchers() {
        // When `ListWhileHidden` skips rebuilding `RipulCmsAgentsView.body` on tab
        // switch, child live watchers must read `visibility.seenGate.isSeen` instead
        // of a stale captured `Bool` so hidden Agents never runs `agentsCms.arrange`
        // behind Home.
        let visibility = SessionListVisibility()
        XCTAssertTrue(visibility.isSeen)
        XCTAssertTrue(visibility.seenGate.isSeen)

        visibility.isSeen = false
        XCTAssertFalse(visibility.seenGate.isSeen)

        visibility.isSeen = true
        XCTAssertTrue(visibility.seenGate.isSeen)
    }

    func testNativeChatStoreDefersParkedPatchesWhileHiddenAndHoldingThenFlushesInOrder() {
        let store = NativeChatMessageStore()
        func msg(_ id: String, at ms: Double, text: String) -> [String: Any] {
            ["messageId": id, "chatId": "c1", "role": "assistant", "content": text, "timestamp": ms]
        }
        store.applyBackfill([msg("m0", at: 1_000, text: "initial")], truncatedCount: 0, chatId: "c1")

        var parkedAndScrolling = true
        store.parkedPatchDeferralCheck = { parkedAndScrolling }

        store.applyPatch([msg("m1", at: 2_000, text: "first")], chatId: "c1")
        store.applyPatch([msg("m2", at: 3_000, text: "second")], chatId: "c1")
        XCTAssertEqual(store.messages.map(\.id), ["m0"], "Parked chat patches must defer while another tab is actively scrolling")
        XCTAssertEqual(store.pendingParkedPatchCount, 2)

        parkedAndScrolling = false
        store.flushPendingParkedPatches()
        XCTAssertEqual(store.pendingParkedPatchCount, 0)
        XCTAssertEqual(store.messages.map(\.id), ["m0", "m1", "m2"], "Deferred parked patches must flush in FIFO order")

        // Clearing the store must drop stale queued patches so they never replay onto another chat.
        parkedAndScrolling = true
        store.applyPatch([msg("m3", at: 4_000, text: "stale")], chatId: "c1")
        XCTAssertEqual(store.pendingParkedPatchCount, 1)
        store.clear()
        XCTAssertEqual(store.pendingParkedPatchCount, 0)
    }

    func testCmsSectionHeightReporterCoalescesSmallDeltasAndResetsCleanly() {
        var reported: [CGFloat] = []
        let exp1 = expectation(description: "first report")
        let exp2 = expectation(description: "after reset")
        var phase = 0
        let reporter = CmsSectionHeightReporter { h in
            reported.append(h)
            if phase == 0 {
                phase = 1
                exp1.fulfill()
            } else if phase == 2 {
                phase = 3
                exp2.fulfill()
            }
        }

        reporter.report(120.2) // rounds up -> 121
        reporter.report(120.9) // rounds up -> 121 (coalesced, <= 0.5pt delta)
        reporter.report(.nan)  // ignored
        wait(for: [exp1], timeout: 1.0)
        XCTAssertEqual(reported, [121])

        // Resetting (e.g. on width change) allows the same height to report again.
        phase = 2
        reporter.reset()
        reporter.report(120.2)
        wait(for: [exp2], timeout: 1.0)
        XCTAssertEqual(reported, [121, 121])
    }

    func testCmsSectionScrollCullingNeverHidesMidScrollOrDuringFoldAnimation() {
        let viewport = CGRect(x: 0, y: 0, width: 440, height: 956)
        let nearFrame = CGRect(x: 16, y: 1200, width: 408, height: 300)
        let farFrame = CGRect(x: 16, y: 3200, width: 408, height: 300)

        // Near section inside 1.5x viewport buffer stays unhidden.
        XCTAssertFalse(CmsSectionDisclosureMath.shouldHideSection(
            frame: nearFrame, height: 300, viewportBounds: viewport,
            currentlyHidden: true, isScrolling: false, isAnimatingLayout: false
        ))
        // Far section is hidden at rest.
        XCTAssertTrue(CmsSectionDisclosureMath.shouldHideSection(
            frame: farFrame, height: 300, viewportBounds: viewport,
            currentlyHidden: false, isScrolling: false, isAnimatingLayout: false
        ))
        // Once unhidden, a section must not be hidden mid-scroll (avoids pop-in commit spikes).
        XCTAssertFalse(CmsSectionDisclosureMath.shouldHideSection(
            frame: farFrame, height: 300, viewportBounds: viewport,
            currentlyHidden: false, isScrolling: true, isAnimatingLayout: false
        ))
        // Disclosure fold animations never hide sections mid-flight.
        XCTAssertFalse(CmsSectionDisclosureMath.shouldHideSection(
            frame: farFrame, height: 300, viewportBounds: viewport,
            currentlyHidden: true, isScrolling: false, isAnimatingLayout: true
        ))
    }

    func testScrollDeferredWorkQueueIsHoldingScrollOtherThanKey() {
        let queue = ScrollDeferredWorkQueue()
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "owned"))
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "home"))

        // While Home scrolls, parked/split chat ("owned") must see another scroll holding
        // so `NativeChatMessageStore` defers live patches until Home rests.
        queue.holdForScroll("home", true)
        XCTAssertTrue(queue.isHoldingScroll(otherThan: "owned"))
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "home"))

        // Scrolling the chat itself ("owned") does not count as another scroll for "owned",
        // but does count for "home".
        queue.holdForScroll("home", false)
        queue.holdForScroll("owned", true)
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "owned"))
        XCTAssertTrue(queue.isHoldingScroll(otherThan: "home"))

        // When both scroll, both see the other holding.
        queue.holdForScroll("home", true)
        XCTAssertTrue(queue.isHoldingScroll(otherThan: "owned"))
        XCTAssertTrue(queue.isHoldingScroll(otherThan: "home"))

        queue.holdForScroll("home", false)
        queue.holdForScroll("owned", false)
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "owned"))
        XCTAssertFalse(queue.isHoldingScroll(otherThan: "home"))
    }

    func testGroupSliceGeometryClippedLayerLayoutHidesJoinedEdgesWithoutOverflow() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 55)

        // `.top`: inset 4pt horizontally, 1pt top margin, extends +1pt past bottom so outer
        // rectangular scissor (`cornerRadius == 0`) clips the joined horizontal border edge.
        let top = GroupSliceGeometry.clippedLayerLayout(in: bounds, for: .top)
        XCTAssertEqual(top.frame, CGRect(x: 4, y: 1, width: 392, height: 55))
        XCTAssertEqual(top.cornerRadius, 12)

        // `.middle`: straight sides, extends 1pt above and 1pt below bounds so both joined edges clip.
        let mid = GroupSliceGeometry.clippedLayerLayout(in: bounds, for: .middle)
        XCTAssertEqual(mid.frame, CGRect(x: 4, y: -1, width: 392, height: 57))
        XCTAssertEqual(mid.cornerRadius, 0)

        // `.bottom`: extends 1pt above bounds, stops 2pt above bottom edge with 12pt rounded corners.
        let bot = GroupSliceGeometry.clippedLayerLayout(in: bounds, for: .bottom)
        XCTAssertEqual(bot.frame, CGRect(x: 4, y: -1, width: 392, height: 54))
        XCTAssertEqual(bot.cornerRadius, 12)

        // Short compact rows clamp corner radius to half the visible height.
        let shortBot = GroupSliceGeometry.clippedLayerLayout(in: CGRect(x: 0, y: 0, width: 400, height: 18), for: .bottom)
        XCTAssertEqual(shortBot.cornerRadius, 8, accuracy: 0.01)
    }

    func testCmsSectionViewportSublayerTranslationAndHitTestMapping() {
        // Resting under a 114pt top inset (`scrollOffsetY == -114`): sublayer shifts down +114pt,
        // so a tap at viewport y=143 maps to document y=29.
        XCTAssertEqual(CmsSectionDisclosureMath.viewportSublayerTranslationY(scrollOffsetY: -114), 114, accuracy: 0.01)
        let topDoc = CmsSectionDisclosureMath.viewportDocumentPoint(CGPoint(x: 75, y: 143), scrollOffsetY: -114)
        XCTAssertEqual(topDoc.x, 75, accuracy: 0.01)
        XCTAssertEqual(topDoc.y, 29, accuracy: 0.01)

        // Scrolled down 1054pt: sublayer shifts up -1054pt, so a tap at viewport y=412 maps to
        // document y=1466 (matching the section's frame origin).
        XCTAssertEqual(CmsSectionDisclosureMath.viewportSublayerTranslationY(scrollOffsetY: 1054), -1054, accuracy: 0.01)
        let scrolledDoc = CmsSectionDisclosureMath.viewportDocumentPoint(CGPoint(x: 75, y: 412), scrollOffsetY: 1054)
        XCTAssertEqual(scrolledDoc.x, 75, accuracy: 0.01)
        XCTAssertEqual(scrolledDoc.y, 1466, accuracy: 0.01)

        // Non-finite offsets guard safely to 0.
        XCTAssertEqual(CmsSectionDisclosureMath.viewportSublayerTranslationY(scrollOffsetY: .nan), 0)
        XCTAssertEqual(CmsSectionDisclosureMath.viewportDocumentPoint(CGPoint(x: 10, y: 20), scrollOffsetY: .infinity), CGPoint(x: 10, y: 20))
    }

    func testCmsSectionScrollViewBottomPlacementPreservesMaxOffsetAndClampsSafely() {
        let page = CGSize(width: 669, height: 951)
        let fullBottom: CGFloat = 115
        let contentHeight: CGFloat = 2400
        let topInset: CGFloat = 82

        let cut = CmsSectionDisclosureMath.scrollViewBottomPlacement(
            page: page,
            bottom: fullBottom,
            bottomCut: fullBottom
        )
        XCTAssertEqual(cut.frame, CGRect(x: 0, y: 0, width: 669, height: 836))
        XCTAssertEqual(cut.bottomInset, 0, accuracy: 0.01)
        XCTAssertEqual(cut.appliedCut, 115, accuracy: 0.01)

        // Algebraic invariance: maxOffsetY and bottom scroll-indicator endpoint stay identical.
        let uncutMax = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: 5000,
            contentHeight: contentHeight,
            viewportHeight: page.height,
            topInset: topInset,
            bottomInset: fullBottom
        )
        let cutMax = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: 5000,
            contentHeight: contentHeight,
            viewportHeight: cut.frame.height,
            topInset: topInset,
            bottomInset: cut.bottomInset
        )
        XCTAssertEqual(cutMax, uncutMax, accuracy: 0.01)
        XCTAssertEqual(cut.frame.maxY - cut.bottomInset, page.height - fullBottom, accuracy: 0.01)

        // Pre-layout zero height does not trim or underflow.
        let preLayout = CmsSectionDisclosureMath.scrollViewBottomPlacement(
            page: .zero,
            bottom: fullBottom,
            bottomCut: fullBottom
        )
        XCTAssertEqual(preLayout.frame, .zero)
        XCTAssertEqual(preLayout.bottomInset, fullBottom, accuracy: 0.01)
        XCTAssertEqual(preLayout.appliedCut, 0, accuracy: 0.01)

        // Zero bottomCut leaves frame and bottom inset unchanged.
        let uncut = CmsSectionDisclosureMath.scrollViewBottomPlacement(
            page: page,
            bottom: fullBottom,
            bottomCut: 0
        )
        XCTAssertEqual(uncut.frame, CGRect(origin: .zero, size: page))
        XCTAssertEqual(uncut.bottomInset, fullBottom, accuracy: 0.01)
        XCTAssertEqual(uncut.appliedCut, 0, accuracy: 0.01)
    }

    #if os(iOS)
    func testRipulChatLayerStateListHiddenMirrorsStaticFlag() {
        let saved = RipulChatLayerState.listHostHidden
        defer { RipulChatLayerState.setListHostHidden(saved) }

        RipulChatLayerState.setListHostHidden(true)
        XCTAssertTrue(RipulChatLayerState.shared.listHidden)
        XCTAssertTrue(RipulChatLayerState.listHostHidden)

        RipulChatLayerState.setListHostHidden(false)
        XCTAssertFalse(RipulChatLayerState.shared.listHidden)
        XCTAssertFalse(RipulChatLayerState.listHostHidden)
    }
    #endif

    func testScrollDeferredWorkQueueWaitersDrainAllWithoutOverwriting() {
        var scheduled: [@MainActor () -> Void] = []
        let queue = ScrollDeferredWorkQueue(restDelay: 0.4, schedule: { _, action in
            scheduled.append(action)
            return {}
        })

        // Idle: runs immediately.
        var ran: [String] = []
        queue.enqueueWaiter { ran.append("immediate") }
        XCTAssertEqual(ran, ["immediate"])

        // While holding: multiple independent waiters queue without overwriting each other.
        queue.holdForScroll("home", true)
        queue.enqueueWaiter { ran.append("auth") }
        queue.enqueueWaiter { ran.append("invites") }
        queue.enqueueWaiter { ran.append("machines") }
        XCTAssertEqual(ran, ["immediate"], "Waiters must stay paused while scrolling")

        queue.holdForScroll("home", false)
        // Still in restDelay window until timer fires.
        XCTAssertEqual(ran, ["immediate"])
        for fire in scheduled { fire() }
        XCTAssertEqual(ran, ["immediate", "auth", "invites", "machines"])
    }

    func testScrollDeferredDefaultsSkipsUnchangedWritesAndDefersMidScrollChanges() {
        let suiteName = "io.ripul.test.scrollDeferredDefaults.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var scheduled: [@MainActor () -> Void] = []
        let queue = ScrollDeferredWorkQueue(restDelay: 0.4, schedule: { _, action in
            scheduled.append(action)
            return {}
        })

        defaults.set("user_1", forKey: "ripul.auth.userId")
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            notifications += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Writing the exact same string (steady-state 20s/30s auth poll) must produce ZERO writes.
        ScrollDeferredDefaults.setIfChanged("user_1", forKey: "ripul.auth.userId", in: defaults, queue: queue)
        XCTAssertEqual(notifications, 0, "Unchanged value must never trigger UserDefaults.didChangeNotification")

        // A real change during an active scroll must stay deferred until scroll rests.
        queue.holdForScroll("home", true)
        ScrollDeferredDefaults.setIfChanged("user_2", forKey: "ripul.auth.userId", in: defaults, queue: queue)
        XCTAssertEqual(defaults.string(forKey: "ripul.auth.userId"), "user_1")
        XCTAssertEqual(notifications, 0)

        // Encoded cache blobs committed after off-main JSON encoding must also stay deferred while scrolling.
        let blob = Data("{\"ok\":true}".utf8)
        ScrollDeferredDefaults.writeEncodedData(blob, forKey: "ripul.testBlob", in: defaults, queue: queue, deferKey: "testBlob")
        XCTAssertNil(defaults.data(forKey: "ripul.testBlob"))
        XCTAssertEqual(notifications, 0)

        // Once the scroll settles, both deferred writes flush cleanly.
        queue.holdForScroll("home", false)
        for fire in scheduled { fire() }
        XCTAssertEqual(defaults.string(forKey: "ripul.auth.userId"), "user_2")
        XCTAssertEqual(defaults.data(forKey: "ripul.testBlob"), blob)
        XCTAssertGreaterThanOrEqual(notifications, 2)
    }

    func testUnifiedSessionSaveToCacheDedupsAndResetsOnAccountPurge() {
        let suiteName = "io.ripul.test.unifiedCache.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suiteName)
        defer { cache.userDefaults.removePersistentDomain(forName: suiteName) }

        let session = UnifiedSession(
            id: "s1",
            title: "Test Session",
            lastUsed: Date(timeIntervalSince1970: 1_800_000_000),
            gitBranch: nil,
            messageCount: nil,
            projectName: nil,
            provider: "claude",
            providerLabel: nil,
            machineName: "Studio",
            machineId: "m1",
            cachedIsOpen: false,
            ripulSession: nil
        )
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: cache.userDefaults,
            queue: nil
        ) { _ in
            notifications += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        UnifiedSession.saveToCache([session], cache: cache)
        XCTAssertEqual(notifications, 1)

        // Identical save must be skipped (0 additional notifications).
        UnifiedSession.saveToCache([session], cache: cache)
        XCTAssertEqual(notifications, 1, "Identical UnifiedSession cache payload must skip redundant UserDefaults writes")

        // Account purge resets the dedup cache so the next identical payload writes cleanly.
        RipulAccountScopedCache.purge(cache: cache)
        let afterPurge = notifications
        UnifiedSession.saveToCache([session], cache: cache)
        XCTAssertGreaterThan(notifications, afterPurge, "Post-purge save must not be suppressed by pre-purge dedup hash")
        XCTAssertEqual(UnifiedSession.loadCached(cache: cache).map(\.id), ["s1"])
    }

    func testScrollDeferredWorkQueuePacesHeavyFlushAcrossTurnsAndRePausesOnNewScroll() {
        var nowTime: TimeInterval = 100.0
        var scheduled: [@MainActor () -> Void] = []
        var yielded: [@MainActor () -> Void] = []
        let queue = ScrollDeferredWorkQueue(
            restDelay: 0.4,
            paceBudgetMs: 4.0,
            schedule: { _, action in
                scheduled.append(action)
                return {}
            },
            yieldTurn: { action in
                yielded.append(action)
            },
            now: { nowTime }
        )

        var ran: [String] = []
        queue.holdForScroll("home", true)
        queue.enqueue("a") {
            ran.append("a")
            nowTime += 0.005 // 5 ms > 4 ms slice budget -> forces yield after first item
        }
        queue.enqueue("b") {
            ran.append("b")
            nowTime += 0.005
        }
        queue.enqueueWaiter {
            ran.append("waiter")
        }

        queue.holdForScroll("home", false)
        // Fire rest timer: only 1 heavy callback should run in the first runloop turn.
        let restCallbacks = scheduled
        scheduled = []
        for fire in restCallbacks { fire() }
        XCTAssertEqual(ran.count, 1, "Paced flush must yield after exceeding 4 ms budget instead of blocking all callbacks in one turn")
        XCTAssertEqual(yielded.count, 1)

        // If the user starts a new scroll before the yielded slice fires, draining MUST re-pause.
        queue.holdForScroll("home", true)
        let pendingSlice = yielded
        yielded = []
        for fire in pendingSlice { fire() }
        XCTAssertEqual(ran.count, 1, "Yielded flush slice must stay paused when a new scroll begins")

        // Once the second scroll rests, remaining items drain cleanly across paced turns.
        queue.holdForScroll("home", false)
        let restCallbacks2 = scheduled
        scheduled = []
        for fire in restCallbacks2 { fire() }
        XCTAssertEqual(ran.count, 2)
        while !yielded.isEmpty {
            let next = yielded
            yielded = []
            for fire in next { fire() }
        }
        XCTAssertEqual(ran.count, 3)
        XCTAssertTrue(ran.contains("waiter"))
    }

    func testAgentBridgeDecodesRemoteSessionsJSONOffMain() {
        let json = """
        {
          "sessions": [
            {
              "id": "s_1",
              "sourceChatId": "cli_1",
              "displayName": "Home Scroll",
              "createdAt": 1797859900000,
              "lastModified": 1797859947000,
              "isRunning": true,
              "provider": "claude",
              "model": "claude-opus-4-6"
            }
          ],
          "failedProviders": ["codex-cli"],
          "timeline": ["+0ms start", "+50ms done"]
        }
        """
        let decoded = AgentBridge.decodeRemoteSessionsJSON(json, defaultMachineId: "machine-studio")
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.sessions.count, 1)
        XCTAssertEqual(decoded?.sessions.first?.id, "s_1")
        XCTAssertEqual(decoded?.sessions.first?.machineId, "machine-studio")
        XCTAssertEqual(decoded?.sessions.first?.isRunning, true)
        XCTAssertEqual(decoded?.failedProviders, ["codex-cli"])
        XCTAssertEqual(decoded?.timeline, ["+0ms start", "+50ms done"])
    }

    func testComposerStoresDeferUpdatesWhileScrollingAndCoalesceAtRest() {
        var scheduledFlush: (@MainActor () -> Void)?
        let queue = ScrollDeferredWorkQueue(
            schedule: { _, action in
                scheduledFlush = action
                return { scheduledFlush = nil }
            },
            yieldTurn: { action in action() }
        )
        let actions = RipulComposerActionStore(deferredWork: queue)
        let goals = RipulComposerGoalStore(deferredWork: queue)
        let room = RipulRoomComposerStore(deferredWork: queue)

        // Seed initial goal before scroll begins so clearing to nil while scrolling is verified.
        goals.update(chatId: "c1", goal: "Initial goal")
        XCTAssertEqual(goals.goal(for: "c1"), "Initial goal")

        queue.holdForScroll("home", true)

        let action = RipulComposerAction(id: "compact", label: "Compact", description: "Compact", sfSymbol: "arrow.down")
        actions.update(chatId: "c1", state: RipulComposerState(actions: [action], runningSendLabel: "Queue"))
        goals.update(chatId: "c1", goal: "Mid-scroll goal")
        goals.update(chatId: "c1", goal: nil)
        room.update(chatId: "r1", status: nil)

        // While scroll is held, none of the stores mutate their observed entries.
        XCTAssertTrue(actions.actions(for: "c1").isEmpty)
        XCTAssertEqual(goals.goal(for: "c1"), "Initial goal")

        // Release scroll and trigger the scheduled rest flush.
        queue.holdForScroll("home", false)
        XCTAssertNotNil(scheduledFlush)
        scheduledFlush?()

        XCTAssertEqual(actions.actions(for: "c1"), [action])
        XCTAssertEqual(actions.runningSendLabel(for: "c1"), "Queue")
        XCTAssertNil(goals.goal(for: "c1"))
        XCTAssertNil(room.status(for: "r1"))
    }

    func testComposerFoldRelayDedupsAndOffTabPublisherFiresOnTransitions() {
        let relay = ComposerFoldRelay()
        var publishCount = 0
        let cancellable = relay.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        relay.setProgress(0)
        XCTAssertEqual(publishCount, 0)
        relay.setProgress(0.5)
        XCTAssertEqual(publishCount, 1)
        relay.setProgress(0.50001)
        XCTAssertEqual(publishCount, 1)
        relay.setProgress(1.0)
        XCTAssertEqual(publishCount, 2)

        let initialOffTab = ComposerChromeRest.offTab
        defer { ComposerChromeRest.setOffTab(initialOffTab) }
        var seen: [Bool] = []
        let offCancellable = ComposerChromeRest.offTabPublisher.sink { seen.append($0) }
        defer { offCancellable.cancel() }

        ComposerChromeRest.setOffTab(!initialOffTab)
        ComposerChromeRest.setOffTab(!initialOffTab)
        ComposerChromeRest.setOffTab(initialOffTab)
        XCTAssertEqual(seen, [!initialOffTab, initialOffTab])
    }

    @available(iOS 17.0, macOS 14.0, *)
    func testCmsRuntimeQueryUpdateDoesNotBroadcastObjectWillChangeAndTracksPerSlug() {
        let client = CmsClient(config: CmsClientConfig(getToken: { "test-token" }, baseUrl: "https://perf.test"))
        let runtime = CmsRuntime(cmsId: "test-cms", client: client)

        runtime.applyHostData([
            "host:home_machines": [["id": .string("mac-1"), "cpu": .number(12)]],
            "host:home_recent_sessions": [["id": .string("s-1"), "title": .string("One")]],
        ])

        var broadcastCount = 0
        let cancellable = runtime.objectWillChange.sink { _ in broadcastCount += 1 }
        defer { cancellable.cancel() }

        final class Counter: @unchecked Sendable { var count = 0 }
        let machinesNotified = Counter()
        let recentNotified = Counter()
        let conditionNotified = Counter()

        withObservationTracking {
            _ = runtime.state(for: "host:home_machines")
        } onChange: {
            machinesNotified.count += 1
        }
        withObservationTracking {
            _ = runtime.state(for: "host:home_recent_sessions")
        } onChange: {
            recentNotified.count += 1
        }
        withObservationTracking {
            XCTAssertTrue(runtime.conditionHolds(["rows": .string("host:home_machines")]))
        } onChange: {
            conditionNotified.count += 1
        }

        // Updating `host:home_machines` with a new non-empty payload must NOT broadcast
        // `runtime.objectWillChange`, must NOT wake `host:home_recent_sessions` readers,
        // and must NOT wake `conditionHolds(["rows": "host:home_machines"])` readers.
        runtime.applyHostData([
            "host:home_machines": [["id": .string("mac-1"), "cpu": .number(48)]],
        ])

        XCTAssertEqual(broadcastCount, 0, "Host query updates must not broadcast CmsRuntime.objectWillChange to every section")
        XCTAssertEqual(machinesNotified.count, 1, "Readers of the updated slug must still be notified")
        XCTAssertEqual(recentNotified.count, 0, "Unrelated query slugs must not be invalidated")
        XCTAssertEqual(conditionNotified.count, 0, "Row-presence condition must not invalidate while staying non-empty")

        // Transitioning from non-empty to empty MUST notify `conditionHolds`.
        runtime.applyHostData([
            "host:home_machines": [],
        ])
        XCTAssertEqual(conditionNotified.count, 1, "Row-presence condition must invalidate when transitioning non-empty -> empty")
        XCTAssertFalse(runtime.conditionHolds(["rows": .string("host:home_machines")]))
    }

    func testRipulFastFormattersParseISO8601AndJoinEnglishListsWithoutICU() {
        let refWithFraction = ISO8601DateFormatter()
        refWithFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let refPlain = ISO8601DateFormatter()
        refPlain.formatOptions = [.withInternetDateTime]

        let samples = [
            "2026-12-21T17:35:10Z",
            "2026-12-21T17:35:10.123Z",
            "2026-12-21T17:35:10.123456Z",
            "2024-02-29T23:59:59Z",
            "2000-02-29T00:00:00Z",
            "1970-01-01T00:00:00Z",
            "2026-06-15T08:30:45+02:00",
            "2026-06-15T08:30:45-05:30",
            "2026-06-15T08:30:45.5-0400",
        ]
        for sample in samples {
            let expected = refWithFraction.date(from: sample) ?? refPlain.date(from: sample)
            let actual = RipulFastFormatters.parseISO8601Date(sample)
            XCTAssertNotNil(expected, "Reference parser should accept \(sample)")
            XCTAssertNotNil(actual, "Fast parser should accept \(sample)")
            if let expected, let actual {
                XCTAssertEqual(actual.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001,
                               "Timestamp mismatch for \(sample)")
            }
        }

        // Invalid strings must fail cleanly.
        for bad in ["", "2026-13-01T00:00:00Z", "2026-02-29T00:00:00Z", "2026-12-21T25:00:00Z", "2026-12-21T10:00:00", "2026-12-21T10:00:00.Z", "not-a-date"] {
            XCTAssertNil(RipulFastFormatters.parseISO8601Date(bad), "Fast parser must reject \(bad)")
        }

        XCTAssertEqual(RipulFastFormatters.joinEnglishList([]), "")
        XCTAssertEqual(RipulFastFormatters.joinEnglishList(["Studio"]), "Studio")
        XCTAssertEqual(RipulFastFormatters.joinEnglishList(["Studio", "Mac mini"]), "Studio and Mac mini")
        XCTAssertEqual(RipulFastFormatters.joinEnglishList(["Studio", "Mac mini", "Macbook"]), "Studio, Mac mini, and Macbook")
    }

    func testPendingQuestionStoreDefersWaitingCountUpdatesWhileScrollIsHeld() {
        let suite = "PerfInvariantTests.pendingQuestions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PendingQuestionStore(defaults: defaults)
        store.configure(accountId: "user_test", tokenProvider: { "tok" })

        var scheduled: [() -> Void] = []
        let queue = ScrollDeferredWorkQueue(
            restDelay: 0.65,
            schedule: { _, work in
                scheduled.append(work)
                return {}
            }
        )

        var waitingCountNotified = 0
        withObservationTracking {
            _ = store.waitingCount
        } onChange: {
            waitingCountNotified += 1
        }

        let incoming = PendingAgentQuestion(
            chatId: "cli_abc",
            questionId: "q1",
            title: "Build check",
            question: "Proceed?",
            blocking: 1,
            createdAt: Date().timeIntervalSince1970 * 1000,
            expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000
        )

        queue.holdForScroll("home", true)
        store.applyServerSnapshotWhenIdle(
            questions: [incoming],
            account: "user_test",
            queue: queue
        )

        // While scrolling, waitingCount must remain untouched so WorkspaceBar.body does not fire mid-scroll.
        XCTAssertEqual(store.waitingCount, 0, "PendingQuestionStore must not mutate waitingCount mid-scroll")
        XCTAssertEqual(waitingCountNotified, 0, "Observed waitingCount must not invalidate WorkspaceBar mid-scroll")

        // Once scrolling stops and the rest timer fires, the queued snapshot applies cleanly.
        queue.holdForScroll("home", false)
        XCTAssertEqual(store.waitingCount, 0, "Snapshot must remain deferred through restDelay window")
        for fire in scheduled { fire() }

        XCTAssertEqual(store.waitingCount, 1, "Queued question snapshot must apply once scroll rests")
        XCTAssertEqual(waitingCountNotified, 1, "Observed waitingCount must notify once after scroll rests")
    }

    func testDeferredStateSnapshotBufferCoalescesPerChatAndNeverOverwritesNewerLiveEvents() {
        var buffer = DeferredStateSnapshotBuffer()

        // Coalesce multiple snapshots per chat, rejecting out-of-order lower sequence.
        buffer.enqueue(.init(chatId: "c1", phase: .running, sequence: 5, timestampMs: 1000, reason: nil), knownSequence: nil)
        buffer.enqueue(.init(chatId: "c1", phase: .idle, sequence: 3, timestampMs: 900, reason: nil), knownSequence: nil)
        buffer.enqueue(.init(chatId: "c1", phase: .awaitingInput, sequence: 6, timestampMs: 1100, reason: "question"), knownSequence: nil)
        buffer.enqueue(.init(chatId: "c2", phase: .running, sequence: nil, timestampMs: 1000, reason: nil), knownSequence: nil)
        buffer.enqueue(.init(chatId: "c3", phase: .running, sequence: 2, timestampMs: 1000, reason: nil), knownSequence: 4)

        XCTAssertEqual(buffer.count, 2, "c3 must be rejected (< knownSequence 4) and c1 coalesced")

        // A live event for c2 evicts its queued snapshot AND blocks later sequence-less snapshots.
        buffer.invalidate(chatId: "c2", whileScrollHolding: true)
        buffer.enqueue(.init(chatId: "c2", phase: .running, sequence: nil, timestampMs: 1200, reason: nil), knownSequence: nil)
        buffer.enqueue(.init(chatId: "c2", phase: .running, sequence: 7, timestampMs: 1200, reason: nil), knownSequence: 7)

        // A live event for c1 (seq 8) evicts c1; a strictly newer snapshot (seq 9 > 8) IS accepted.
        buffer.invalidate(chatId: "c1", whileScrollHolding: true)
        buffer.enqueue(.init(chatId: "c1", phase: .completed, sequence: 9, timestampMs: 1300, reason: nil), knownSequence: 8)

        let drained = buffer.drain()
        XCTAssertEqual(drained.map(\.chatId), ["c1"])
        XCTAssertEqual(drained.first?.phase, .completed)
        XCTAssertEqual(drained.first?.sequence, 9)
        XCTAssertFalse(buffer.hasPendingWork)
    }

    func testAgentBridgeDefersStateSnapshotsWhileScrollIsHeldAndRespectsLiveTurnEvents() {
        let bridge = AgentBridge()
        var scheduled: [() -> Void] = []
        let queue = ScrollDeferredWorkQueue(
            restDelay: 0.65,
            schedule: { _, work in
                scheduled.append(work)
                return {}
            }
        )
        bridge.stateSnapshotScrollQueueForTesting = queue

        queue.holdForScroll("home", true)

        // Batch arrives mid-scroll: must not mutate sessionPhases while scroll is held.
        bridge.handleLifecycleSnapshots([
            ["chatId": "c1", "phase": "running", "sequence": 1, "timestamp": 1_700_000_001_000.0],
            ["chatId": "c2", "phase": "running", "sequence": 1, "timestamp": 1_700_000_001_000.0],
            ["chatId": "c3", "phase": "running", "timestamp": 1_700_000_001_000.0],
        ])
        XCTAssertNil(bridge.sessionList.sessionPhases["c1"], "Deferred snapshot must not mutate sessionPhases mid-scroll")
        XCTAssertNil(bridge.sessionList.sessionPhases["c2"], "Deferred snapshot must not mutate sessionPhases mid-scroll")
        XCTAssertNil(bridge.sessionList.sessionPhases["c3"], "Deferred snapshot must not mutate sessionPhases mid-scroll")

        // Live turnCompleted arrives for c1 (seq 2) and c3 (no sequence) mid-scroll.
        bridge.handleLifecycleEvent(.completed, dict: ["chatId": "c1", "sequence": 2, "timestamp": 1_700_000_002_000.0])
        bridge.handleLifecycleEvent(.completed, dict: ["chatId": "c3", "timestamp": 1_700_000_002_000.0])

        // A second snapshot batch arrives mid-scroll: updates c2 to awaitingInput, tries stale running for c1 and c3.
        bridge.handleLifecycleSnapshots([
            ["chatId": "c1", "phase": "running", "sequence": 1, "timestamp": 1_700_000_001_000.0],
            ["chatId": "c2", "phase": "awaiting_input", "sequence": 2, "reason": "question", "timestamp": 1_700_000_003_000.0],
            ["chatId": "c3", "phase": "running", "timestamp": 1_700_000_001_000.0],
        ])
        XCTAssertNil(bridge.sessionList.sessionPhases["c2"], "Coalesced snapshot must remain deferred while scroll is held")

        // Scroll ends and rest timer flushes: c2 applies its newest phase, c1 & c3 stay completed.
        queue.holdForScroll("home", false)
        for fire in scheduled { fire() }

        XCTAssertEqual(bridge.sessionList.sessionPhases["c1"], .completed, "Deferred snapshot must never overwrite newer live turnCompleted (sequenced)")
        XCTAssertEqual(bridge.sessionList.sessionPhases["c3"], .completed, "Deferred snapshot must never overwrite newer live turnCompleted (unsequenced)")
        XCTAssertEqual(bridge.sessionList.sessionPhases["c2"], .awaitingInput, "Newest coalesced snapshot must apply cleanly after scroll rests")
    }
}

private final class MeasureCounter {
    var measures = 0
}

private struct CountingMeasureView: View {
    let counter: MeasureCounter
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        CountingMeasureLayout(counter: counter, width: width, height: height) {
            Color.clear
        }
    }
}

private struct CountingMeasureLayout: Layout {
    let counter: MeasureCounter
    let width: CGFloat
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        counter.measures += 1
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
        }
    }
}
