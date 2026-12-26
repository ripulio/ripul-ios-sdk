import CoreGraphics
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class CmsSectionDisclosureTests: XCTestCase {
    private func makeRuntime() -> CmsRuntime {
        let client = CmsClient(config: CmsClientConfig(getToken: { "test-token" }, baseUrl: "https://disclosure.test"))
        return CmsRuntime(cmsId: "test-cms", client: client)
    }

    func testToggleSectionFoldNotifiesListenersBeforeMutatingStateAndStaysInSyncWithHost() {
        let runtime = makeRuntime()
        var hostFolded: Set<String> = []
        var events: [(key: String, willFold: Bool, wasFoldedBeforeMutation: Bool)] = []
        let owner = NSObject()

        runtime.addSectionFoldListener(owner: owner) { key, willFold in
            events.append((key, willFold, runtime.foldedSections.contains(key)))
        }
        runtime.onSectionLayoutChange = { _, _, folded in
            hostFolded = folded
            // Mirrors CmsPageView.onChange(of: foldedSections) { _, next in ... }
            runtime.applyFoldedSections(hostFolded)
        }

        // First tap: immediately folds on tap #1 (no revert back to open).
        runtime.toggleSectionFold("waiting")
        XCTAssertTrue(runtime.isSectionFolded("waiting"))
        XCTAssertEqual(hostFolded, ["waiting"])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].key, "waiting")
        XCTAssertTrue(events[0].willFold)
        XCTAssertFalse(events[0].wasFoldedBeforeMutation, "listener must run before foldedSections mutates so UIKit can snapshot open content")

        // Second tap: immediately unfolds on tap #1, even when foldedSections empties back to [].
        runtime.toggleSectionFold("waiting")
        XCTAssertFalse(runtime.isSectionFolded("waiting"))
        XCTAssertEqual(hostFolded, [])
        XCTAssertEqual(events.count, 2)
        XCTAssertFalse(events[1].willFold)
        XCTAssertTrue(events[1].wasFoldedBeforeMutation)

        // Independent second section does not interfere with the first.
        runtime.toggleSectionFold("resume")
        XCTAssertTrue(runtime.isSectionFolded("resume"))
        XCTAssertFalse(runtime.isSectionFolded("waiting"))
        XCTAssertEqual(hostFolded, ["resume"])

        runtime.removeSectionFoldListener(owner: owner)
    }

    func testMultipleFoldListenersStayIsolatedAndWeakOwnersCleanUp() {
        let runtime = makeRuntime()
        let firstOwner = NSObject()
        var secondOwner: NSObject? = NSObject()
        var firstCount = 0
        var secondCount = 0

        runtime.addSectionFoldListener(owner: firstOwner) { _, _ in firstCount += 1 }
        runtime.addSectionFoldListener(owner: secondOwner!) { _, _ in secondCount += 1 }

        runtime.toggleSectionFold("places")
        XCTAssertEqual(firstCount, 1)
        XCTAssertEqual(secondCount, 1)

        // Simulate popping a detail page sharing the same CmsRuntime.
        secondOwner = nil
        runtime.toggleSectionFold("places")
        XCTAssertEqual(firstCount, 2)
        XCTAssertEqual(secondCount, 1)
    }

    func testApplySectionOrderHiddenAndFoldedUpdateIndependently() {
        let runtime = makeRuntime()
        runtime.applySectionLayout(order: ["waiting", "resume"], hidden: ["help"], folded: ["resume"])

        runtime.applyFoldedSections([])
        XCTAssertEqual(runtime.foldedSections, [])
        XCTAssertEqual(runtime.sectionOrder, ["waiting", "resume"])
        XCTAssertEqual(runtime.hiddenSections, ["help"])

        runtime.applyHiddenSections([])
        XCTAssertEqual(runtime.hiddenSections, [])
        XCTAssertEqual(runtime.sectionOrder, ["waiting", "resume"])

        runtime.applySectionOrder(["resume", "waiting"])
        XCTAssertEqual(runtime.sectionOrder, ["resume", "waiting"])
    }

    func testClampedOffsetYPreventsOvershootOnCollapseNearBottom() {
        // Scrolled to bottom of a 2000pt page in an 800pt viewport (topInset 100, bottomInset 90):
        // old maxOffsetY = 2000 + 90 - 800 = 1290. After folding a 500pt section, contentHeight = 1500:
        // new maxOffsetY = 1500 + 90 - 800 = 790.
        let clamped = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: 1290,
            contentHeight: 1500,
            viewportHeight: 800,
            topInset: 100,
            bottomInset: 90
        )
        XCTAssertEqual(clamped, 790, accuracy: 0.01)

        // When scrolled near the top (offset 120), collapsing does not move the offset.
        let unchanged = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: 120,
            contentHeight: 1500,
            viewportHeight: 800,
            topInset: 100,
            bottomInset: 90
        )
        XCTAssertEqual(unchanged, 120, accuracy: 0.01)

        // When collapsed content becomes shorter than the viewport, clamps to -topInset.
        let shortContent = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: 400,
            contentHeight: 300,
            viewportHeight: 800,
            topInset: 100,
            bottomInset: 90
        )
        XCTAssertEqual(shortContent, -100, accuracy: 0.01)
    }

    func testBlockMatchesCollapsibleSectionHandlesTopLevelSlugIdAndNested() {
        let keyed = CmsBlock(
            id: "b1",
            slug: "home_waiting",
            type: "section",
            props: ["collapsible": .bool(true), "sectionKey": .string("waiting")]
        )
        XCTAssertTrue(CmsSectionDisclosureMath.blockMatchesCollapsibleSection(keyed, key: "waiting"))
        XCTAssertFalse(CmsSectionDisclosureMath.blockMatchesCollapsibleSection(keyed, key: "resume"))

        let slugFallback = CmsBlock(
            id: "b2",
            slug: "home_places",
            type: "section",
            props: ["collapsible": .bool(true)]
        )
        XCTAssertTrue(CmsSectionDisclosureMath.blockMatchesCollapsibleSection(slugFallback, key: "home_places"))

        let nonCollapsible = CmsBlock(
            id: "b3",
            slug: "home_greeting",
            type: "section",
            props: ["collapsible": .bool(false), "sectionKey": .string("greeting")]
        )
        XCTAssertFalse(CmsSectionDisclosureMath.blockMatchesCollapsibleSection(nonCollapsible, key: "greeting"))

        let wrapper = CmsBlock(
            id: "w1",
            type: "container",
            props: [:],
            children: .list(items: [keyed], frame: nil)
        )
        XCTAssertTrue(CmsSectionDisclosureMath.blockMatchesCollapsibleSection(wrapper, key: "waiting"))
    }

    func testIntersectsVerticalWindowHandlesZeroHeightFrames() {
        let zeroInside = CGRect(x: 20, y: 200, width: 350, height: 0)
        let zeroAbove = CGRect(x: 20, y: -50, width: 350, height: 0)
        let zeroBelow = CGRect(x: 20, y: 1200, width: 350, height: 0)
        XCTAssertTrue(CmsSectionDisclosureMath.intersectsVerticalWindow(frame: zeroInside, minY: 0, maxY: 1000))
        XCTAssertFalse(CmsSectionDisclosureMath.intersectsVerticalWindow(frame: zeroAbove, minY: 0, maxY: 1000))
        XCTAssertFalse(CmsSectionDisclosureMath.intersectsVerticalWindow(frame: zeroBelow, minY: 0, maxY: 1000))
    }

    func testResolvedMeasureHeightKeepsFiniteBoundsAndMeasuresUnconstrainedProposals() {
        // Live UIHostingController layout proposals return the hosting view's own bounds height
        // so UIHostingController never vertically centers overflowing or newly collapsed sections.
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: 44, measuredHeight: 364), 44)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: 364, measuredHeight: 44), 364)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: 0, measuredHeight: 120), 0)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: 55_000, measuredHeight: 55_000), 55_000)

        // Unconstrained probes (`nil`, `.greatestFiniteMagnitude`, `.infinity`) return the true measured height.
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: nil, measuredHeight: 364), 364)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: .greatestFiniteMagnitude, measuredHeight: 364), 364)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: CGFloat(Float.greatestFiniteMagnitude), measuredHeight: 184), 184)
        XCTAssertEqual(CmsSectionDisclosureMath.resolvedMeasureHeight(proposedHeight: .infinity, measuredHeight: 44), 44)
    }

    func testDefaultCollapsedWorksWithoutStoragePrefixAndTogglesCleanly() {
        let runtime = makeRuntime()
        var events: [(String, Bool)] = []
        let owner = NSObject()
        runtime.addSectionFoldListener(owner: owner) { key, willFold in
            events.append((key, willFold))
        }

        // Starts collapsed when defaultCollapsed is true, even without sectionLayoutStoragePrefix.
        XCTAssertTrue(runtime.isSectionFolded("available_simulators", defaultCollapsed: true))
        XCTAssertFalse(runtime.isSectionFolded("phones", defaultCollapsed: false))

        // First tap unfolds it and notifies listeners with willFold == false.
        runtime.toggleSectionFold("available_simulators", defaultCollapsed: true)
        XCTAssertFalse(runtime.isSectionFolded("available_simulators", defaultCollapsed: true))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].0, "available_simulators")
        XCTAssertFalse(events[0].1)

        // Second tap folds it again.
        runtime.toggleSectionFold("available_simulators", defaultCollapsed: true)
        XCTAssertTrue(runtime.isSectionFolded("available_simulators", defaultCollapsed: true))
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events[1].1)

        runtime.removeSectionFoldListener(owner: owner)
    }

    func testSectionHeightReporterDispatchesFromBackgroundThreadWithoutTrapping() {
        let expectation = expectation(description: "height delivered on main thread from async renderer")
        var delivered: [CGFloat] = []
        let reporter = CmsSectionHeightReporter { height in
            XCTAssertTrue(Thread.isMainThread)
            delivered.append(height)
            expectation.fulfill()
        }

        // Mirrors SwiftUI's `com.apple.SwiftUI.AsyncRenderer` calling
        // `CmsSectionMeasureLayout.placeSubviews` off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            reporter.reportFromLayout(241.2)
        }

        wait(for: [expectation], timeout: 2.0)
        XCTAssertEqual(delivered, [242])
    }
}
