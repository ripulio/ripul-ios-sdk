import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

final class RipulCmsProjectsHostDataTests: XCTestCase {
    private func sampleSummary(
        id: String = "proj_1",
        name: String = "Ripul CMS",
        role: String? = "owner",
        icon: String? = nil,
        picture: ProjectPicture? = ProjectPicture(artefactId: "art_1", title: "Spec", revision: 3, runtime: "web/v1", chosen: true)
    ) -> ProjectSummary {
        ProjectSummary(
            id: id,
            name: name,
            goal: "Move native screens to CMS",
            createdAt: 1_700_000_000_000,
            decisions: 4,
            chats: 3,
            milestones: 2,
            openObservations: 1,
            openBugs: 2,
            coordinatorChatId: "cli_coord",
            coordinatorTitle: "Coordinator",
            role: role,
            teamId: "team_1",
            teamName: "Core",
            ownerId: "user_1",
            ownerName: "Peter",
            icon: icon,
            picture: picture
        )
    }

    func testHubBuilderFormatsLayoutsPicturesAndPermissions() {
        let owner = sampleSummary(id: "p1", name: "Owner Project", role: "owner", icon: nil)
        let member = sampleSummary(id: "p2", name: "Shared Project", role: "member", icon: "hammer.fill", picture: nil)

        let data = RipulCmsProjectsHubHostDataBuilder.build(.init(
            projects: [owner, member],
            layoutMode: "grid",
            isWide: true,
            loading: false,
            failed: false,
            dropNotes: ["p1": .init(text: "Added 1 chat.", failed: false)],
            listedTitle: { $0 == "cli_coord" ? "Live Coordinator" : nil }
        ))

        let state = data["host:projects_state"]?.first
        XCTAssertEqual(state?["isGrid"]?.stringValue, "true")
        XCTAssertEqual(state?["isList"]?.stringValue, "false")
        XCTAssertEqual(state?["smallMinWidth"]?.doubleValue, 220)
        XCTAssertEqual(state?["pictureAspect"]?.doubleValue ?? 0, 1.6, accuracy: 0.001)

        let rows = data["host:projects_rows"] ?? []
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["hasArtefactPicture"]?.stringValue, "true")
        XCTAssertEqual(rows[0]["pictureArtefactId"]?.stringValue, "art_1")
        XCTAssertEqual(rows[0]["canEditPicture"]?.stringValue, "true")
        XCTAssertEqual(rows[0]["coordinatorLine"]?.stringValue, "Coordinator: Live Coordinator")
        XCTAssertEqual(rows[0]["teamLine"]?.stringValue, "Shared with Core")
        XCTAssertEqual(rows[0]["countsLine"]?.stringValue, "4 decided · 3 chats · 2 open bugs · 1 open observation")
        XCTAssertEqual(rows[0]["dropNoteText"]?.stringValue, "Added 1 chat.")

        XCTAssertEqual(rows[1]["hasArtefactPicture"]?.stringValue, "false")
        XCTAssertEqual(rows[1]["icon"]?.stringValue, "hammer.fill")
        XCTAssertEqual(rows[1]["canEditPicture"]?.stringValue, "false")
        XCTAssertEqual(rows[1]["canDropChat"]?.stringValue, "false")
        XCTAssertEqual(rows[1]["teamLine"]?.stringValue, "Peter's · Core")
    }

    func testProjectPageBuilderComputesProgressAndChatsDatasets() {
        let summary = sampleSummary()
        let milestones = (0..<10).map { i in
            ProjectMilestone(chatId: "cli_\(i)", id: "m\(i)", title: "Milestone \(i)", kind: i == 0 ? "decided" : "delivered", at: "2026-12-12T20:00:00Z")
        }
        let builds = [
            ProjectRecord(kind: "build", id: "b1", chatId: "cli_1", title: "ios failed", detail: ["track": "ios", "outcome": "failed", "commit": "c9c63ab8144d", "error": "Exit code 1"], at: "2026-12-12T20:00:00Z"),
        ]
        let progress = ProjectProgress(milestones: milestones, milestoneCount: 12, artefacts: nil, artefactCount: nil, builds: builds, buildCount: 1)

        let data = RipulCmsProjectPageHostDataBuilder.build(.init(
            project: summary,
            isWide: false,
            listedTitle: { _ in "Main Chat" },
            progress: progress,
            observations: [],
            allMilestones: false,
            now: RipulCmsProjects.parseISO8601("2026-12-12T20:30:00Z")!
        ))

        let state = data["host:project_page_state"]?.first
        XCTAssertEqual(state?["bannerHeight"]?.doubleValue, 170)
        XCTAssertEqual(state?["openBugsCount"]?.doubleValue, 2)
        XCTAssertEqual(state?["milestonesHeading"]?.stringValue, "12 milestones")
        XCTAssertEqual(state?["milestonesShowAllLabel"]?.stringValue, "Show All 10")
        XCTAssertEqual(state?["buildsHeading"]?.stringValue, "1 build")

        let mRows = data["host:project_progress_milestones"] ?? []
        XCTAssertEqual(mRows.count, 8)
        XCTAssertEqual(mRows[0]["icon"]?.stringValue, "diamond.fill")
        XCTAssertEqual(mRows[1]["icon"]?.stringValue, "checkmark.circle.fill")
        XCTAssertEqual(mRows[0]["line"]?.stringValue, "Main Chat · 30m")

        let bRows = data["host:project_progress_builds"] ?? []
        XCTAssertEqual(bRows.count, 1)
        XCTAssertEqual(bRows[0]["title"]?.stringValue, "iPhone build failed")
        XCTAssertEqual(bRows[0]["problem"]?.stringValue, "Exit code 1")
        XCTAssertEqual(bRows[0]["iconColor"]?.stringValue, "error")
    }

    func testProjectDetailBuilderFormatsBriefAreasChatsAndRecords() {
        let def = ProjectDefinition(
            id: "proj_1",
            name: "Ripul CMS",
            goal: "Ship CMS Projects",
            words: nil,
            doneWhen: "All 3 screens match native",
            rules: ["Prefer generic blocks"],
            keepsStartedAgents: true,
            coordinatorChatId: "cli_1",
            coordinatorTitle: "Coordinator",
            teamId: "team_1",
            teamName: "Core",
            role: "owner",
            people: [ProjectPerson(userId: "u1", name: "Peter", role: "owner")],
            icon: nil,
            leadArtefactId: nil,
            createdAt: 1,
            updatedAt: 2,
            areas: [ProjectArea(id: "area_ios", name: "iOS", leadChatId: "cli_1", chats: 2)],
            chats: [ProjectChat(chatId: "cli_1", areaId: "area_ios", addedAt: 1, title: "Lead Chat")],
            outsideStarts: nil,
            decisions: 5,
            questions: 2,
            bugs: 3
        )

        let data = RipulCmsProjectDetailHostDataBuilder.build(.init(
            project: def,
            failed: false,
            hasChatSource: true,
            teams: [ProjectTeamChoice(teamId: "team_1", teamName: "Core")],
            artefactCount: 7
        ))

        let state = data["host:project_detail_state"]?.first
        XCTAssertEqual(state?["loaded"]?.stringValue, "true")
        XCTAssertEqual(state?["words"]?.stringValue, "Not written down yet")
        XCTAssertEqual(state?["wordsColor"]?.stringValue, "mutedText")
        XCTAssertEqual(state?["showTeamPicker"]?.stringValue, "true")
        XCTAssertEqual(state?["hasRules"]?.stringValue, "true")
        XCTAssertEqual(data["host:project_detail_rules"]?.count, 1)
        XCTAssertEqual(data["host:project_detail_areas"]?.first?["line"]?.stringValue, "Led by Lead Chat · 2 chats")
        XCTAssertEqual(data["host:project_detail_chats"]?.first?["line"]?.stringValue, "Coordinator · iOS")
        XCTAssertEqual(data["host:project_detail_records"]?.map { $0["value"]?.stringValue ?? "" }, ["3", "5", "2", "7"])
    }

    func testProjectDetailBuilderCapsInitialChatsAndExpandsOnAllChats() {
        let chats = (0..<30).map { i in
            ProjectChat(chatId: "cli_\(i)", areaId: nil, addedAt: Double(i), title: "Chat \(i)")
        }
        let def = ProjectDefinition(
            id: "proj_big",
            name: "Big Project",
            goal: nil,
            words: nil,
            doneWhen: nil,
            rules: [],
            keepsStartedAgents: true,
            coordinatorChatId: nil,
            coordinatorTitle: nil,
            teamId: nil,
            teamName: nil,
            role: "owner",
            people: [],
            icon: nil,
            leadArtefactId: nil,
            createdAt: 1,
            updatedAt: 2,
            areas: [],
            chats: chats,
            outsideStarts: nil,
            decisions: 0,
            questions: 0,
            bugs: 0
        )

        let capped = RipulCmsProjectDetailHostDataBuilder.build(.init(project: def, failed: false, allChats: false))
        XCTAssertEqual(capped["host:project_detail_chats"]?.count, RipulCmsProjectDetailHostDataBuilder.chatsPreviewLimit)
        XCTAssertEqual(capped["host:project_detail_state"]?.first?["chatsShowAllLabel"]?.stringValue, "Show all 30 chats")

        let expanded = RipulCmsProjectDetailHostDataBuilder.build(.init(project: def, failed: false, allChats: true))
        XCTAssertEqual(expanded["host:project_detail_chats"]?.count, 30)
        XCTAssertEqual(expanded["host:project_detail_state"]?.first?["chatsShowAllLabel"]?.stringValue, "")
    }
}
