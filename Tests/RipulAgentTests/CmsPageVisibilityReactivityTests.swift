import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class CmsPageVisibilityReactivityTests: XCTestCase {
    private func makeRuntime() -> CmsRuntime {
        let client = CmsClient(config: CmsClientConfig(getToken: { "test-token" }, baseUrl: "https://visibility.test"))
        return CmsRuntime(cmsId: "test-cms", client: client)
    }

    private func makeSubpageBlocks() -> [CmsBlock] {
        [
            CmsBlock(
                id: "sec_err",
                slug: "ty_sub_err_sec",
                name: "Error",
                type: "section",
                props: [
                    "visibleWhen": .object([
                        "querySlug": .string("host:ty_subpage_state"),
                        "column": .string("hasError"),
                        "equals": .string("true"),
                    ])
                ]
            ),
            CmsBlock(
                id: "sec_empty",
                slug: "ty_sub_empty_sec",
                name: "Empty",
                type: "section",
                props: [
                    "visibleWhen": .object([
                        "querySlug": .string("host:ty_subpage_state"),
                        "column": .string("showEmpty"),
                        "equals": .string("true"),
                    ])
                ]
            ),
            CmsBlock(
                id: "sec_list",
                slug: "ty_sub_list_sec",
                name: "List",
                type: "section",
                props: [
                    "visibleWhen": .object([
                        "querySlug": .string("host:ty_subpage_state"),
                        "column": .string("hasRows"),
                        "equals": .string("true"),
                    ])
                ]
            ),
        ]
    }

    func testResolveVerticalBlocksTransitionsFromEmptyHostDataToVisibleSection() {
        let runtime = makeRuntime()
        let items = makeSubpageBlocks()

        // Before hostData arrives, all visibleWhen-gated sections are offstage.
        let initial = CmsPageBody.resolveVerticalBlocks(items, runtime: runtime)
        XCTAssertEqual(initial.shown.map(\.id), [])

        // Applying hostData with hasRows=true immediately makes the list section visible.
        runtime.applyHostData([
            "host:ty_subpage_state": [[
                "id": .string("state"),
                "hasError": .string("false"),
                "showEmpty": .string("false"),
                "hasRows": .string("true"),
            ]]
        ])
        let withRows = CmsPageBody.resolveVerticalBlocks(items, runtime: runtime)
        XCTAssertEqual(withRows.shown.map(\.id), ["sec_list"])

        // Switching to empty state swaps the visible section cleanly.
        runtime.applyHostData([
            "host:ty_subpage_state": [[
                "id": .string("state"),
                "hasError": .string("false"),
                "showEmpty": .string("true"),
                "hasRows": .string("false"),
            ]]
        ])
        let empty = CmsPageBody.resolveVerticalBlocks(items, runtime: runtime)
        XCTAssertEqual(empty.shown.map(\.id), ["sec_empty"])
    }

    func testObservedVerticalPageBodyHoldsObservedObjectSubscriptionToRuntime() {
        let runtime = makeRuntime()
        let items = makeSubpageBlocks()
        let body = CmsObservedVerticalPageBody(
            verticalItems: items,
            runtime: runtime,
            rootFrame: nil,
            rootInsets: nil,
            rootMaxWidth: nil,
            floating: nil,
            pinnedTabs: nil,
            scrollToTopSignal: 0,
            scrollPerfPath: nil,
            hidesTopEdgeEffect: false,
            ignoresTopSafeArea: true,
            onHostRefresh: nil,
            fallback: { EmptyView() }
        )

        // Regression guard: CmsObservedVerticalPageBody MUST store `runtime` as
        // `@ObservedObject` (not a plain `let`) so SwiftUI re-evaluates top-level
        // `visibleWhen` filtering as soon as `runtime.applyHostData(...)` publishes.
        let mirror = Mirror(reflecting: body)
        let runtimeProperty = mirror.children.first { $0.label == "_runtime" }
        XCTAssertNotNil(runtimeProperty, "CmsObservedVerticalPageBody must declare @ObservedObject var runtime")
        XCTAssertTrue(runtimeProperty?.value is ObservedObject<CmsRuntime>, "runtime must be ObservedObject<CmsRuntime>, got \(String(describing: type(of: runtimeProperty?.value)))")
    }
}
