import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI

@MainActor
final class RoomTopicsCmsAdapterTests: XCTestCase {
    private func makeTopic(
        id: String,
        title: String,
        summary: String? = nil,
        defaultAgentTitle: String? = nil,
        pinned: Bool = false,
        status: String = "open",
        contextMode: String = "shared",
        messageCount: Int = 3,
        updatedAt: Double = 1_797_400_000_000,
        lastMessagePreview: String? = nil,
        lastSenderName: String? = nil,
        activeState: String? = nil,
        activeGoal: String? = nil
    ) -> QuestionThreadRecord {
        QuestionThreadRecord(
            id: id,
            chatId: "room_project",
            machineId: "studio",
            anchorKind: "topic",
            anchorId: nil,
            title: title,
            summary: summary,
            defaultAgentKey: defaultAgentTitle != nil ? "agent:studio/cli_1" : nil,
            defaultAgentTitle: defaultAgentTitle,
            pinned: pinned,
            status: status,
            contextMode: contextMode,
            workerChatId: contextMode == "forked" ? "cli_worker" : nil,
            forkedAt: contextMode == "forked" ? updatedAt : nil,
            forkStrategy: contextMode == "forked" ? "native-fork" : nil,
            messageCount: messageCount,
            createdAt: updatedAt - 60_000,
            updatedAt: updatedAt,
            closedAt: status == "closed" ? updatedAt : nil,
            lastMessagePreview: lastMessagePreview,
            lastSenderKind: "agent",
            lastSenderName: lastSenderName,
            activeState: activeState,
            activeGoal: activeGoal
        )
    }

    func testBuildsRichListRowsWithLiveStatusPinnedAndResolvedTabs() {
        let nowMs: Double = 1_797_400_300_000 // +5m
        let topics = [
            makeTopic(
                id: "thr_live",
                title: "B60 tax repair",
                summary: "Recomputing 760 owners",
                defaultAgentTitle: "Server lead",
                pinned: false,
                status: "open",
                contextMode: "forked",
                messageCount: 12,
                updatedAt: nowMs - 30_000,
                activeState: "working",
                activeGoal: "Running pay-rule sweep"
            ),
            makeTopic(
                id: "thr_pinned",
                title: "Release checklist",
                defaultAgentTitle: "Release",
                pinned: true,
                status: "open",
                messageCount: 5,
                updatedAt: nowMs - 180_000,
                lastMessagePreview: "All green on staging",
                lastSenderName: "Peter"
            ),
            makeTopic(
                id: "thr_closed",
                title: "Old migration",
                summary: "Merged to main",
                status: "closed",
                messageCount: 8,
                updatedAt: nowMs - 7_200_000
            ),
        ]

        // Default Open tab excludes resolved topics, puts pinned first then live
        let openData = RoomTopicsCmsHostDataBuilder.build(.init(
            topics: topics,
            activeTab: "",
            searchQuery: "",
            loaded: true,
            nowMs: nowMs
        ))
        let openRows = openData["host:topics_rows"] ?? []
        XCTAssertEqual(openRows.map { $0["id"]?.stringValue }, ["thr_pinned", "thr_live"])
        XCTAssertEqual(openRows[0]["icon"]?.stringValue, "pin.fill")
        XCTAssertEqual(openRows[0]["material"]?.stringValue, "push_pin")
        XCTAssertEqual(openRows[0]["color"]?.stringValue, "warning")
        XCTAssertEqual(openRows[0]["lozengeText"]?.stringValue, "")
        XCTAssertEqual(openRows[0]["segments"]?.arrayValue?.count, 2)
        XCTAssertEqual(openRows[0]["subtitleSnippet"]?.stringValue, "Peter: All green on staging")
        XCTAssertEqual(openRows[0]["trailing"]?.stringValue, "3m")
        XCTAssertEqual(openRows[0]["canUnpin"]?.stringValue, "true")

        XCTAssertEqual(openRows[1]["icon"]?.stringValue, "sparkles")
        XCTAssertEqual(openRows[1]["material"]?.stringValue, "sparkles")
        XCTAssertEqual(openRows[1]["color"]?.stringValue, "warning")
        XCTAssertEqual(openRows[1]["busyLabel"]?.stringValue, "")
        XCTAssertEqual(openRows[1]["pulseIcon"]?.stringValue, "sparkles")
        XCTAssertEqual(openRows[1]["pulseMaterial"]?.stringValue, "sparkles")
        XCTAssertEqual(openRows[1]["trailingPill"]?.stringValue, "Forked")
        XCTAssertEqual(openRows[1]["trailingPillTone"]?.stringValue, "accent")
        XCTAssertEqual(openRows[1]["lozengeText"]?.stringValue, "Working")
        XCTAssertEqual(openRows[1]["lozengeDetail"]?.stringValue, "Server lead · Running pay-rule sweep")
        XCTAssertEqual(openRows[1]["countPill"]?.stringValue, "12")
        XCTAssertEqual(openRows[1]["countPillTone"]?.stringValue, "accent")
        XCTAssertEqual(openRows[1]["trailing"]?.stringValue, "now")

        let tabs = openData["host:topics_tabs"] ?? []
        XCTAssertEqual(tabs.map { $0["value"]?.stringValue }, ["", "pinned", "resolved", "all"])

        // Resolved tab shows closed topics with checkmark icon & Reopen swipe capability
        let resolvedData = RoomTopicsCmsHostDataBuilder.build(.init(
            topics: topics,
            activeTab: "resolved",
            searchQuery: "",
            loaded: true,
            nowMs: nowMs
        ))
        let resolvedRows = resolvedData["host:topics_rows"] ?? []
        XCTAssertEqual(resolvedRows.map { $0["id"]?.stringValue }, ["thr_closed"])
        XCTAssertEqual(resolvedRows[0]["icon"]?.stringValue, "checkmark.circle.fill")
        XCTAssertEqual(resolvedRows[0]["material"]?.stringValue, "check")
        XCTAssertEqual(resolvedRows[0]["trailingPill"]?.stringValue, "Resolved")
        XCTAssertEqual(resolvedRows[0]["isClosed"]?.stringValue, "true")
        XCTAssertEqual(resolvedRows[0]["lozengeText"]?.stringValue, "")
        XCTAssertEqual(resolvedRows[0]["segments"]?.arrayValue?.first?.objectValue?["text"]?.stringValue, "Group")
        XCTAssertEqual(resolvedRows[0]["trailing"]?.stringValue, "2h")

        // Search filters across title, summary, agent, and preview
        let searchData = RoomTopicsCmsHostDataBuilder.build(.init(
            topics: topics,
            activeTab: "all",
            searchQuery: "760 owners",
            loaded: true,
            nowMs: nowMs
        ))
        XCTAssertEqual((searchData["host:topics_rows"] ?? []).map { $0["id"]?.stringValue }, ["thr_live"])
        XCTAssertEqual(searchData["host:topics_state"]?.first?["showsSearch"]?.stringValue, "true")
    }

    func testBundledSnapshotHydratesRoomTopicsPageSynchronously() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let snapshotURL = repoRoot.appendingPathComponent("shared/ripul-app-snapshot.json")
        let data = try Data(contentsOf: snapshotURL)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ripul-topics-snap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CmsSiteSnapshotStore(directory: dir)

        let loader = CmsPageLoader(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            clientConfig: CmsClientConfig(getToken: { nil }, userRole: "member", preferClerkToken: true),
            visitorSiteKey: "pk_test",
            initialPageSlug: "room_topics",
            bundledSnapshot: data,
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )
        XCTAssertEqual(loader.loadedPage?.slug, "room_topics")
        let blocks = loader.loadedPage?.blocks?.allBlocks() ?? []
        XCTAssertTrue(blocks.contains { $0.slug == "room_topics_toolbar" && $0.type == "filterScope" })
        XCTAssertTrue(blocks.contains { $0.slug == "room_topics_list" && $0.type == "richList" })
    }
}
