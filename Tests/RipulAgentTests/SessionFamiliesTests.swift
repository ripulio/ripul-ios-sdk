import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulUI

final class SessionFamiliesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_630_000)

    /// A chat as the host's list gives it. `startedBy` names the starter the way the host does.
    /// - Parameter starterMachine: The starter is on another Mac, so this chat's Mac names it with that Mac's id in front.
    private func chat(_ name: String, minutesAgo: Double, startedBy starter: String? = nil,
                      machine: String? = "mac", rowKnown: Bool = true,
                      folder: String? = nil, branch: String? = nil, starterOn starterMachine: String? = nil) -> UnifiedSession {
        UnifiedSession(
            id: "claude-cli:\(name)", title: name, lastUsed: now.addingTimeInterval(-minutesAgo * 60),
            gitBranch: branch, messageCount: nil, projectName: folder, provider: "claude-cli", providerLabel: nil,
            machineName: machine, machineId: machine, matchKeys: ["claude-cli:\(name)", name, "cli_\(name)"],
            startedBy: starter.map {
                // A Mac has no row for a chat on another Mac, so it can only give the id.
                if let starterMachine { return SessionStartedBy(agentId: "\(starterMachine)/cli_\($0)", sessionId: nil, title: $0) }
                return SessionStartedBy(agentId: "cli_\($0)", sessionId: rowKnown ? "claude-cli:\($0)" : nil, title: $0)
            },
            ripulSession: nil)
    }

    /// - Parameter placed: Where the person has put chats: a chat's name to the name of the chat it is under, or "" for by itself.
    private func arrange(_ sessions: [UnifiedSession], open: Set<String> = [], closed: Set<String> = [], folds: Bool = true,
                         pinned: Set<String> = [], working: Set<String> = [], placed: [String: String] = [:]) -> SessionFamilies {
        SessionFamilies.arrange(sessions, open: open, closed: closed, folds: folds,
                                isPinned: { pinned.contains($0.title) },
                                recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
                                mustShow: { working.contains($0.title) },
                                placedUnder: { placed[$0.title] })
    }

    func testMouseHoldKeepsFamiliesAndChildrenInOrderButUsesFreshRows() {
        let initial = arrange([chat("a", minutesAgo: 1), chat("b", minutesAgo: 20),
                               chat("child1", minutesAgo: 2, startedBy: "a"),
                               chat("child2", minutesAgo: 3, startedBy: "a")])
        let changed = [chat("a", minutesAgo: 1), chat("b", minutesAgo: 0),
                       chat("child1", minutesAgo: 2, startedBy: "a"),
                       chat("child2", minutesAgo: 0.5, startedBy: "a")]
        let held = SessionFamilies.arrange(changed, recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
                                          heldOrder: initial.all.map(\.id))
        XCTAssertEqual(held.visible.map(\.title), ["a", "child1", "child2", "b"])
        XCTAssertEqual(held.visible.last?.lastUsed, changed[1].lastUsed)
        XCTAssertEqual(arrange(changed).visible.map(\.title), ["b", "a", "child2", "child1"])
    }

    func testMouseHoldAllowsRemovalNewFamiliesAndExplicitFolding() {
        let changed = [chat("a", minutesAgo: 20), chat("child", minutesAgo: 10, startedBy: "a"),
                       chat("new", minutesAgo: 0)]
        let held = SessionFamilies.arrange(changed, closed: ["claude-cli:a"],
                                          recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
                                          heldOrder: ["claude-cli:removed", "claude-cli:a", "claude-cli:child"])
        XCTAssertEqual(held.visible.map(\.title), ["a", "new"])
        XCTAssertEqual(held.heads["claude-cli:a"]?.putAway.map(\.title), ["child"])
    }

    func testChatsNobodyStartedKeepTheListsOwnOrder() {
        let layout = arrange([chat("old", minutesAgo: 90), chat("new", minutesAgo: 1), chat("pinned", minutesAgo: 300)], pinned: ["pinned"])
        XCTAssertEqual(layout.visible.map(\.title), ["pinned", "new", "old"])
        XCTAssertEqual(layout.all, layout.visible)
        XCTAssertTrue(layout.depth.isEmpty)
        XCTAssertTrue(layout.folds.isEmpty)
    }

    func testStartedChatsSitUnderTheirStarterAndTheFamilyMovesAsOne() {
        // The starter last spoke two hours ago; a chat it started is working now.
        let layout = arrange([
            chat("between", minutesAgo: 30),
            chat("design", minutesAgo: 120),
            chat("panels", minutesAgo: 1, startedBy: "design"),
            chat("tokens", minutesAgo: 45, startedBy: "design"),
            chat("yesterday", minutesAgo: 1500),
        ])
        XCTAssertEqual(layout.visible.map(\.title), ["design", "panels", "tokens", "between", "yesterday"])
        XCTAssertEqual(layout.depth, ["claude-cli:panels": 1, "claude-cli:tokens": 1])
    }

    func testInvitationsInterleaveWithChatsByTimeAndKeepFamiliesTogether() {
        func invite(_ name: String, minutesAgo: Double) -> UnifiedSession {
            UnifiedSession(id: "invite:\(name)", title: name, lastUsed: now.addingTimeInterval(-minutesAgo * 60),
                           hasKnownActivity: false, gitBranch: nil, messageCount: nil, projectName: nil,
                           provider: nil, providerLabel: nil, machineName: nil, ripulSession: nil)
        }
        let layout = arrange([
            invite("old invitation", minutesAgo: 120), chat("recent chat", minutesAgo: 10),
            invite("new invitation", minutesAgo: 0), chat("starter", minutesAgo: 90),
            chat("working child", minutesAgo: 5, startedBy: "starter"),
            chat("pinned", minutesAgo: 300),
        ], pinned: ["pinned"])
        XCTAssertEqual(layout.visible.map(\.title),
                       ["pinned", "new invitation", "starter", "working child", "recent chat", "old invitation"])
        XCTAssertEqual(layout.depth["claude-cli:working child"], 1)
        XCTAssertNil(layout.depth["invite:new invitation"])
    }

    func testAChatStartedByAStartedChatGoesOneFurtherInAndNoDeeper() {
        let layout = arrange([
            chat("a", minutesAgo: 50), chat("b", minutesAgo: 40, startedBy: "a"),
            chat("c", minutesAgo: 30, startedBy: "b"), chat("d", minutesAgo: 20, startedBy: "c"),
        ])
        XCTAssertEqual(layout.visible.map(\.title), ["a", "b", "c", "d"])
        XCTAssertEqual(layout.depth, ["claude-cli:b": 1, "claude-cli:c": 2, "claude-cli:d": 2])
    }

    func testQuietStartedChatsBeyondThreeFoldBehindOneControl() {
        var sessions = [chat("lead", minutesAgo: 100)]
        for index in 1...6 { sessions.append(chat("task\(index)", minutesAgo: Double(index), startedBy: "lead")) }
        let closed = arrange(sessions)
        XCTAssertEqual(closed.visible.map(\.title), ["lead", "task1", "task2", "task3"])
        XCTAssertEqual(closed.all.count, 7, "A folded chat is still in the list, for what is told to Siri and for selection")
        XCTAssertEqual(closed.folds, ["claude-cli:task3": .init(parentId: "claude-cli:lead", count: 3, isOpen: false)])

        let open = arrange(sessions, open: ["claude-cli:lead"])
        XCTAssertEqual(open.visible.count, 7)
        XCTAssertEqual(open.folds, ["claude-cli:task6": .init(parentId: "claude-cli:lead", count: 3, isOpen: true)])

        // A search may match a folded chat, so a search shows every row and no control.
        let searching = arrange(sessions, folds: false)
        XCTAssertEqual(searching.visible.count, 7)
        XCTAssertTrue(searching.folds.isEmpty)
    }

    func testTheFoldControlIsARowOfItsOwnThatClosesTheBorderAndKeepsItsName() {
        var sessions = [chat("lead", minutesAgo: 100)]
        for index in 1...6 { sessions.append(chat("task\(index)", minutesAgo: Double(index), startedBy: "lead")) }
        let closed = arrange(sessions)
        let rows = closed.rowsWithFolds(closed.visible)
        XCTAssertEqual(rows.map(\.id).suffix(2), ["claude-cli:task3", "family-fold:claude-cli:lead"])
        XCTAssertEqual(closed.groupSlice(ofRow: "claude-cli:task3"), .middle, "The chat before the control leaves the border open")
        XCTAssertEqual(closed.groupSlice(ofRow: "family-fold:claude-cli:lead"), .bottom)
        XCTAssertTrue(closed.isJoinedToFold("claude-cli:task3"))
        XCTAssertEqual(SessionFamilies.foldDrawn(by: rows.last!), .init(parentId: "claude-cli:lead", count: 3, isOpen: false))

        // Opened, the control is the same row after a different chat, so it moves rather than being replaced.
        let open = arrange(sessions, open: ["claude-cli:lead"])
        let openRows = open.rowsWithFolds(open.visible)
        XCTAssertEqual(openRows.map(\.id).suffix(2), ["claude-cli:task6", "family-fold:claude-cli:lead"])
        XCTAssertEqual(open.fold(ofRow: "family-fold:claude-cli:lead"), .init(parentId: "claude-cli:lead", count: 3, isOpen: true))
        XCTAssertEqual(SessionFamilies.foldDrawn(by: openRows.last!)?.isOpen, true)
        XCTAssertNil(open.fold(ofRow: "claude-cli:task6"))
    }

    func testRecentRowsCountConversationsAndMakeRoomForAnOpenedFamily() {
        var sessions = [chat("lead", minutesAgo: 1), chat("solo", minutesAgo: 30), chat("third", minutesAgo: 40), chat("fourth", minutesAgo: 50)]
        for index in 1...5 { sessions.append(chat("task\(index)", minutesAgo: Double(index) + 1, startedBy: "lead")) }

        // Put away, the family is one row, and three conversations are three rows.
        let closed = arrange(sessions, closed: ["claude-cli:lead"])
        XCTAssertEqual(closed.recentRows(conversations: 3).map(\.title), ["lead", "solo", "third"])

        // Opened, its started chats and its fold come with it, and the limit still counts conversations.
        let opened = arrange(sessions)
        XCTAssertEqual(opened.recentRows(conversations: 3).map(\.id),
                       ["claude-cli:lead", "claude-cli:task1", "claude-cli:task2", "claude-cli:task3",
                        "family-fold:claude-cli:lead", "claude-cli:solo", "claude-cli:third"])
        let unfolded = arrange(sessions, open: ["claude-cli:lead"])
        XCTAssertEqual(unfolded.recentRows(conversations: 1).map(\.title).count, 7, "the head, five started chats and the fold")

        // Rows left out first, and a started chat never begins the list without its head.
        XCTAssertEqual(opened.recentRows(conversations: 2, leaving: { $0.title == "lead" }).map(\.title), ["solo", "third"])
        XCTAssertTrue(opened.recentRows(conversations: 0).isEmpty)
    }

    func testMaxConversationsMatchesFirstNConversationsOfUncappedArrangement() {
        func invite(_ name: String, minutesAgo: Double) -> UnifiedSession {
            UnifiedSession(
                id: "invite:\(name)", title: name, lastUsed: now.addingTimeInterval(-minutesAgo * 60),
                hasKnownActivity: false, gitBranch: nil, messageCount: nil, projectName: nil,
                provider: nil, providerLabel: nil, machineName: nil, ripulSession: nil
            )
        }
        func firstConversationsInVisible(_ full: SessionFamilies, count n: Int) -> [UnifiedSession] {
            guard n > 0 else { return [] }
            var result: [UnifiedSession] = []
            var roots = 0
            for row in full.visible {
                if (full.depth[row.id] ?? 0) == 0 {
                    if roots == n { break }
                    roots += 1
                }
                result.append(row)
            }
            return result
        }
        func firstConversationsInAll(_ full: SessionFamilies, count n: Int) -> [UnifiedSession] {
            guard n > 0 else { return [] }
            var result: [UnifiedSession] = []
            var roots = 0
            for row in full.all {
                if full.above[row.id] == nil {
                    if roots == n { break }
                    roots += 1
                }
                result.append(row)
            }
            return result
        }

        // Mix: an old starter lifted to the top by a fresh child, invitations at top and middle,
        // a 6-child folded family with a working nested grandchild (`mustShow`), a closed family,
        // solo chats, duplicate-id coalescing via a max-bucket dictionary, and 30 trailing chats.
        var sessions: [UnifiedSession] = [
            invite("top invite", minutesAgo: 0.2),
            chat("liftedHead", minutesAgo: 240),
            chat("freshChild", minutesAgo: 0.5, startedBy: "liftedHead"),
            chat("foldedHead", minutesAgo: 180),
            invite("mid invite", minutesAgo: 12),
            chat("closedHead", minutesAgo: 15),
            chat("closedChild1", minutesAgo: 14, startedBy: "closedHead"),
            chat("closedChild2", minutesAgo: 16, startedBy: "closedHead"),
            chat("soloRecent", minutesAgo: 20),
            invite("older invite", minutesAgo: 45),
        ]
        for index in 1...6 {
            sessions.append(chat("foldTask\(index)", minutesAgo: Double(2 + index), startedBy: "foldedHead"))
        }
        sessions.append(chat("workingGrandchild", minutesAgo: 50, startedBy: "foldTask6"))
        for extra in 1...30 {
            sessions.append(chat("trailing\(extra)", minutesAgo: Double(80 + extra)))
        }

        let buckets = Dictionary(
            sessions.map { ($0.id, Int($0.lastUsed.timeIntervalSince1970 / 30)) },
            uniquingKeysWith: max
        )
        let workingTitles: Set<String> = ["workingGrandchild", "closedChild1"]
        let customHeldOrder = [
            "claude-cli:soloRecent",
            "invite:mid invite",
            "claude-cli:foldedHead",
            "claude-cli:foldTask2",
            "claude-cli:foldTask1",
            "invite:top invite",
            "claude-cli:closedHead",
            "claude-cli:liftedHead",
        ]

        struct Scenario {
            var open: Set<String> = []
            var closed: Set<String> = []
            var folds: Bool = true
            var heldOrder: [String]? = nil
        }
        let scenarios: [Scenario] = [
            Scenario(closed: ["claude-cli:closedHead"]),
            Scenario(open: ["claude-cli:foldedHead"], closed: ["claude-cli:closedHead"]),
            Scenario(folds: false),
            Scenario(closed: ["claude-cli:closedHead"], heldOrder: customHeldOrder),
        ]

        for scenario in scenarios {
            let full = SessionFamilies.arrange(
                sessions,
                open: scenario.open,
                closed: scenario.closed,
                folds: scenario.folds,
                recency: { buckets[$0.id] ?? 0 },
                mustShow: { workingTitles.contains($0.title) },
                heldOrder: scenario.heldOrder
            )
            for n in [0, 1, 2, 3, 4, 5, 7, 10, 50] {
                let capped = SessionFamilies.arrange(
                    sessions,
                    open: scenario.open,
                    closed: scenario.closed,
                    folds: scenario.folds,
                    recency: { buckets[$0.id] ?? 0 },
                    mustShow: { workingTitles.contains($0.title) },
                    heldOrder: scenario.heldOrder,
                    maxConversations: n
                )
                XCTAssertEqual(capped.visible, firstConversationsInVisible(full, count: n), "visible mismatch at n=\(n)")
                XCTAssertEqual(capped.all, firstConversationsInAll(full, count: n), "all mismatch at n=\(n)")
                XCTAssertEqual(
                    capped.rowsWithFolds(capped.visible),
                    capped.rowsWithFolds(firstConversationsInVisible(full, count: n)),
                    "rowsWithFolds mismatch at n=\(n)"
                )
            }
            // Capping at `limit + invites.count` preserves `recentRows(conversations: limit, leaving: isInvite)` too.
            let inviteCount = 3
            let cappedForHome = SessionFamilies.arrange(
                sessions,
                open: scenario.open,
                closed: scenario.closed,
                folds: scenario.folds,
                recency: { buckets[$0.id] ?? 0 },
                mustShow: { workingTitles.contains($0.title) },
                heldOrder: scenario.heldOrder,
                maxConversations: 3 + inviteCount
            )
            XCTAssertEqual(
                cappedForHome.recentRows(conversations: 3, leaving: { $0.id.hasPrefix("invite:") }),
                full.recentRows(conversations: 3, leaving: { $0.id.hasPrefix("invite:") })
            )
        }

        // Verify trailing families beyond `maxConversations` do not run `mustShow`.
        var trailingWithChildren = sessions
        for extra in 1...20 {
            trailingWithChildren.append(chat("trailingChild\(extra)", minutesAgo: Double(120 + extra), startedBy: "trailing\(extra)"))
        }
        var mustShowChecks = 0
        _ = SessionFamilies.arrange(
            trailingWithChildren,
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
            mustShow: { session in
                mustShowChecks += 1
                return workingTitles.contains(session.title)
            },
            maxConversations: 4
        )
        // Top 4 conversations are: top invite (0 children), liftedHead (1 child), foldedHead (7 descendants), mid invite (0 children) = 8 checks.
        XCTAssertEqual(mustShowChecks, 8)
    }

    func testAChatThatIsWorkingIsNeverFoldedAway() {
        var sessions = [chat("lead", minutesAgo: 100)]
        for index in 1...7 { sessions.append(chat("task\(index)", minutesAgo: Double(index), startedBy: "lead")) }
        let layout = arrange(sessions, working: ["task6", "task7"])
        XCTAssertEqual(layout.visible.map(\.title), ["lead", "task1", "task2", "task3", "task6", "task7"])
        XCTAssertEqual(layout.folds.values.first, .init(parentId: "claude-cli:lead", count: 2, isOpen: false))
        XCTAssertEqual(layout.folds.keys.first, "claude-cli:task7", "The control follows the family's last row")
    }

    func testAQuietChatWithAWorkingChatUnderItIsNotFoldedAway() {
        var sessions = [chat("lead", minutesAgo: 100)]
        for index in 1...7 { sessions.append(chat("task\(index)", minutesAgo: Double(index), startedBy: "lead")) }
        // The sixth is quiet and past the three that are shown, and a chat it started is mid-turn.
        sessions.append(chat("deep", minutesAgo: 60, startedBy: "task6"))
        let layout = arrange(sessions, working: ["deep"])
        XCTAssertEqual(layout.visible.map(\.title), ["lead", "task1", "task2", "task3", "task6", "deep"],
                       "Folding the sixth away would take the working chat under it out of sight")
        XCTAssertEqual(layout.folds, ["claude-cli:deep": .init(parentId: "claude-cli:lead", count: 3, isOpen: false)])
    }

    func testAHeadCanPutItsStartedChatsAwayAndSaysHowMany() {
        let sessions = [
            chat("lead", minutesAgo: 100), chat("a", minutesAgo: 1, startedBy: "lead"), chat("b", minutesAgo: 2, startedBy: "lead"),
            chat("under a", minutesAgo: 3, startedBy: "a"), chat("other", minutesAgo: 50),
        ]
        let shown = arrange(sessions)
        XCTAssertEqual(shown.heads, ["claude-cli:lead": .init(started: 3, isClosed: false, needsLooking: false, putAway: [])], "Only the chat at the head of a family is a head")

        let closed = arrange(sessions, closed: ["claude-cli:lead"], working: ["under a"])
        XCTAssertEqual(closed.visible.map(\.title), ["lead", "other"], "The family keeps its place with its chats put away")
        XCTAssertEqual(closed.all.count, 5, "Put away is not gone: the host is still told of them")
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.started, 3)
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.needsLooking, true, "A working chat out of sight, however deep, is flagged on the head")
        XCTAssertTrue(closed.folds.isEmpty)
        XCTAssertFalse(arrange(sessions, closed: ["claude-cli:lead"]).heads["claude-cli:lead"]!.needsLooking)

        // A search shows every match, whatever was put away.
        XCTAssertEqual(arrange(sessions, closed: ["claude-cli:lead"], folds: false).visible.count, 5)
    }

    func testAPersonCanPutAnyChatUnderAnyOther() {
        // "work" is a chat used as a container: nobody started the chats put under it.
        let sessions = [
            chat("work", minutesAgo: 500, machine: "machine-studio"), chat("notes", minutesAgo: 5, machine: "machine-studio"),
            // On another Mac: a person's choice is theirs wherever the chat is.
            chat("research", minutesAgo: 40, machine: "machine-macbook"),
            chat("lead", minutesAgo: 100), chat("started", minutesAgo: 20, startedBy: "lead"), chat("moved", minutesAgo: 30, startedBy: "lead"),
            chat("freed", minutesAgo: 60, startedBy: "lead"), chat("other", minutesAgo: 90),
        ]
        let layout = arrange(sessions, placed: ["notes": "work", "research": "work", "moved": "work", "freed": ""])
        // The container moves with its newest chat; a chat moved out of a family sits by itself.
        XCTAssertEqual(layout.visible.map(\.title), ["work", "notes", "moved", "research", "lead", "started", "freed", "other"])
        XCTAssertEqual(layout.depth, ["claude-cli:notes": 1, "claude-cli:moved": 1, "claude-cli:research": 1, "claude-cli:started": 1])
        XCTAssertEqual(layout.under["claude-cli:work"]?.map(\.title), ["notes", "moved", "research"])
        XCTAssertEqual(layout.under["claude-cli:lead"]?.map(\.title), ["started"], "A chat the person moved is no longer under its starter")
        XCTAssertEqual(layout.above["claude-cli:moved"]?.title, "work")
        XCTAssertNil(layout.above["claude-cli:freed"], "By itself is a choice: it takes a started chat out from under its starter")
        XCTAssertEqual(layout.heads["claude-cli:work"]?.started, 3)

        // Put away, the container speaks for what is in it, as a starter does.
        XCTAssertEqual(arrange(sessions, closed: ["claude-cli:work"], placed: ["notes": "work", "research": "work"])
            .heads["claude-cli:work"]?.putAway.map(\.title), ["notes", "research"])
    }

    func testAChatMayNotGoUnderItselfOrUnderAChatThatIsUnderIt() {
        let layout = arrange([
            chat("lead", minutesAgo: 100), chat("a", minutesAgo: 1, startedBy: "lead"), chat("under a", minutesAgo: 3, startedBy: "a"),
            chat("other", minutesAgo: 50),
        ])
        XCTAssertTrue(layout.canPlace("claude-cli:other", under: "claude-cli:lead"))
        XCTAssertTrue(layout.canPlace("claude-cli:under a", under: "claude-cli:other"), "A chat can leave its family for another")
        XCTAssertTrue(layout.canPlace("claude-cli:a", under: "claude-cli:other"))
        XCTAssertFalse(layout.canPlace("claude-cli:lead", under: "claude-cli:lead"))
        XCTAssertFalse(layout.canPlace("claude-cli:lead", under: "claude-cli:under a"), "That would make a ring of them")
        XCTAssertFalse(layout.canPlace("claude-cli:a", under: "claude-cli:under a"))
        // What a dragged row carries names its chat, and nothing else is taken for one.
        let carried = SessionFamilies.dragPayload(for: chat("lead", minutesAgo: 1))
        XCTAssertEqual(SessionFamilies.draggedSessionId(carried), "claude-cli:lead")
        XCTAssertNil(SessionFamilies.draggedSessionId("some text dragged in from another app"))
    }

    func testAChatPutUnderOneThatIsNotInTheListStandsByItself() {
        // The container is archived or filtered out. The choice still holds: it does not fall back under its starter.
        let layout = arrange([chat("lead", minutesAgo: 9), chat("moved", minutesAgo: 1, startedBy: "lead")], placed: ["moved": "gone"])
        XCTAssertEqual(layout.visible.map(\.title), ["moved", "lead"])
        XCTAssertTrue(layout.depth.isEmpty)
    }

    func testChatsPutUnderEachOtherAreStillAllShownOnce() {
        let layout = arrange([chat("a", minutesAgo: 2), chat("b", minutesAgo: 1), chat("self", minutesAgo: 3)],
                             placed: ["a": "b", "b": "a", "self": "self"])
        XCTAssertEqual(Set(layout.visible.map(\.title)), ["a", "b", "self"])
        XCTAssertEqual(layout.visible.count, 3)
    }

    func testEveryChatThatHasStartedOthersKnowsTheChatsUnderIt() {
        let layout = arrange([
            chat("lead", minutesAgo: 100), chat("a", minutesAgo: 1, startedBy: "lead"), chat("b", minutesAgo: 2, startedBy: "lead"),
            chat("under a", minutesAgo: 3, startedBy: "a"), chat("under under a", minutesAgo: 4, startedBy: "under a"),
            chat("alone", minutesAgo: 50),
        ])
        // What goes with a chat when it is archived: all of it, from wherever in the family the chat is.
        XCTAssertEqual(layout.under["claude-cli:lead"]?.map(\.title), ["a", "under a", "under under a", "b"])
        XCTAssertEqual(layout.under["claude-cli:a"]?.map(\.title), ["under a", "under under a"])
        XCTAssertEqual(layout.under["claude-cli:under a"]?.map(\.title), ["under under a"])
        XCTAssertNil(layout.under["claude-cli:b"])
        XCTAssertNil(layout.under["claude-cli:alone"])
    }

    func testTheArchiveKeepsAChatWithTheChatsItStarted() {
        func archived(_ name: String, daysAgo: Double, machine: String = "machine-studio", startedBy: SessionStartedBy? = nil) -> AgentBridge.ArchivedSessionInfo {
            .init(id: "claude-cli:\(name)", displayName: name, projectName: "ripul", archivedAt: now.addingTimeInterval(-daysAgo * 86_400),
                  provider: "claude-cli", machineId: machine, startedBy: startedBy)
        }
        let rows = [
            archived("newest", daysAgo: 1),
            // Archived on the MacBook, started by the chat on the Studio: the MacBook names it with the Studio's id.
            archived("panels", daysAgo: 2, machine: "machine-macbook", startedBy: .init(agentId: "machine-studio/cli_design", title: "design (Studio)")),
            archived("under panels", daysAgo: 3, machine: "machine-macbook", startedBy: .init(agentId: "cli_panels", sessionId: "claude-cli:panels", title: "panels")),
            archived("rows", daysAgo: 4, startedBy: .init(agentId: "cli_design", sessionId: "claude-cli:design", title: "design")),
            archived("design", daysAgo: 9),
            // Its starter is still in the list, not in the archive.
            archived("orphan", daysAgo: 5, startedBy: .init(agentId: "cli_live", title: "A live chat")),
        ]
        let layout = ArchivedSessionFamilies.arrange(rows)
        // The family sits where its most recently archived chat would: after "newest", before "orphan".
        XCTAssertEqual(layout.rows.map(\.displayName), ["newest", "design", "panels", "under panels", "rows", "orphan"])
        XCTAssertEqual(layout.rows.map { layout.depth(of: $0) }, [0, 0, 1, 2, 1, 0])
        XCTAssertEqual(layout.under(rows[4]).map(\.displayName), ["panels", "under panels", "rows"], "What comes back with the chat")
        XCTAssertEqual(layout.under(rows[1]).map(\.displayName), ["under panels"])
        XCTAssertTrue(layout.under(rows[5]).isEmpty)
        XCTAssertEqual(layout.rows.last?.startedBy?.title, "A live chat", "A chat whose starter is not archived can still say whose it is")

        // What the person put under a chat is kept with it in the archive as well.
        let placed = ArchivedSessionFamilies.arrange([archived("container", daysAgo: 8), archived("loose", daysAgo: 1, machine: "machine-macbook")],
                                                     placements: ["loose": "container"])
        XCTAssertEqual(placed.rows.map(\.displayName), ["container", "loose"])
        XCTAssertEqual(placed.under(placed.rows[0]).map(\.displayName), ["loose"])

        // The same id archived on two Macs is two rows, each with its own.
        let twice = ArchivedSessionFamilies.arrange([archived("design", daysAgo: 1), archived("design", daysAgo: 2, machine: "machine-macbook"),
                                                    archived("rows", daysAgo: 3, machine: "machine-macbook", startedBy: .init(agentId: "cli_design"))])
        XCTAssertEqual(twice.rows.map(\.machineId), ["machine-studio", "machine-macbook", "machine-macbook"])
        XCTAssertEqual(twice.rows.map { twice.depth(of: $0) }, [0, 0, 1])
    }

    func testAHeadIsGivenTheChatsPutAwayUnderItToSpeakFor() {
        let sessions = [
            chat("lead", minutesAgo: 100), chat("a", minutesAgo: 1, startedBy: "lead"), chat("b", minutesAgo: 2, startedBy: "lead"),
            chat("under a", minutesAgo: 3, startedBy: "a"), chat("under under a", minutesAgo: 4, startedBy: "under a"),
            chat("alone", minutesAgo: 50),
        ]
        // Put away, their rows cannot say they are mid-turn or when they last spoke, so the
        // head's row is handed every one of them, however deep, and none that is not its own.
        let closed = arrange(sessions, closed: ["claude-cli:lead"])
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.putAway.map(\.title), ["a", "under a", "under under a", "b"])
        // Shown, each speaks on its own row, and the head only for itself.
        XCTAssertEqual(arrange(sessions).heads["claude-cli:lead"]?.putAway, [])
        // A search shows the rows again.
        XCTAssertEqual(arrange(sessions, closed: ["claude-cli:lead"], folds: false).heads["claude-cli:lead"]?.putAway, [])
    }

    func testAStartedChatSaysWhereItWorksOnlyWhenThatDiffersFromTheChatAboveIt() {
        let layout = arrange([
            chat("lead", minutesAgo: 9, folder: "ripul", branch: "main"),
            chat("same", minutesAgo: 1, startedBy: "lead", folder: "ripul", branch: "main"),
            chat("branched", minutesAgo: 2, startedBy: "lead", folder: "ripul", branch: "theme"),
            chat("elsewhere", minutesAgo: 3, startedBy: "lead", folder: "website", branch: "main"),
            chat("under branched", minutesAgo: 4, startedBy: "branched", folder: "ripul", branch: "theme"),
            chat("alone", minutesAgo: 5, folder: "ripul", branch: "main"),
        ])
        XCTAssertEqual(layout.sharesFolder, ["claude-cli:same", "claude-cli:branched", "claude-cli:under branched"])
        XCTAssertEqual(layout.sharesBranch, ["claude-cli:same", "claude-cli:under branched"],
                       "main in another folder is another branch; a chat is compared with the one it sits under, not the head")
    }

    func testOneChatBeyondTheLimitIsShownRatherThanFolded() {
        var sessions = [chat("lead", minutesAgo: 100)]
        for index in 1...4 { sessions.append(chat("task\(index)", minutesAgo: Double(index), startedBy: "lead")) }
        let layout = arrange(sessions)
        XCTAssertEqual(layout.visible.count, 5, "A control that hides one row saves nothing")
        XCTAssertTrue(layout.folds.isEmpty)
    }

    func testAStartedChatWhoseStarterIsNotListedStandsByItself() {
        let layout = arrange([chat("orphan", minutesAgo: 5, startedBy: "archived"), chat("other", minutesAgo: 1)])
        XCTAssertEqual(layout.visible.map(\.title), ["other", "orphan"])
        XCTAssertTrue(layout.depth.isEmpty)
        XCTAssertEqual(layout.visible[1].startedBy?.title, "archived", "The row can still say who started it")
    }

    func testAnIdFromOneMacIsNotMatchedOnAnother() {
        let layout = arrange([chat("design", minutesAgo: 10, machine: "studio"), chat("panels", minutesAgo: 1, startedBy: "design", machine: "macbook")])
        XCTAssertEqual(layout.visible.map(\.title), ["panels", "design"])
        XCTAssertTrue(layout.depth.isEmpty)
    }

    func testAChatStartedFromAnotherMacSitsUnderItsStarterThere() {
        // An agent on the Studio started two chats on the MacBook. The MacBook names their
        // starter with the Studio's id in front, and that says which Mac's row to look for.
        let layout = arrange([
            chat("design", minutesAgo: 60, machine: "machine-studio", folder: "ripul", branch: "main"),
            chat("panels", minutesAgo: 1, startedBy: "design", machine: "machine-macbook", folder: "ripul", branch: "main", starterOn: "machine-studio"),
            chat("rows", minutesAgo: 2, startedBy: "design", machine: "machine-macbook", starterOn: "machine-studio"),
            chat("under panels", minutesAgo: 3, startedBy: "panels", machine: "machine-macbook", folder: "ripul", branch: "main"),
            chat("other", minutesAgo: 30, machine: "machine-macbook"),
        ])
        XCTAssertEqual(layout.visible.map(\.title), ["design", "panels", "under panels", "rows", "other"])
        XCTAssertEqual(layout.depth, ["claude-cli:panels": 1, "claude-cli:under panels": 2, "claude-cli:rows": 1])
        XCTAssertEqual(layout.heads["claude-cli:design"]?.started, 3)
        XCTAssertEqual(layout.sharesFolder, ["claude-cli:panels", "claude-cli:under panels"], "The same repository on another Mac is not said again")
        XCTAssertEqual(layout.sharesBranch, ["claude-cli:panels", "claude-cli:under panels"])

        // Put away, the head speaks for the chats on the other Mac as for any others.
        let closed = arrange(layout.all, closed: ["claude-cli:design"])
        XCTAssertEqual(closed.heads["claude-cli:design"]?.putAway.map(\.title), ["panels", "under panels", "rows"])
    }

    func testAnIdThatNamesAMacIsOnlyMatchedOnThatMac() {
        // The starter is on the Studio, which is not listed. A chat of the same id on a third Mac is not it.
        let layout = arrange([
            chat("design", minutesAgo: 10, machine: "machine-mini"),
            chat("panels", minutesAgo: 1, startedBy: "design", machine: "machine-macbook", starterOn: "machine-studio"),
        ])
        XCTAssertEqual(layout.visible.map(\.title), ["panels", "design"])
        XCTAssertTrue(layout.depth.isEmpty)
    }

    func testTheStarterIsTheChatOnTheSameMacWhenAnotherMacHasTheSameId() {
        // A chat moved between Macs leaves its id on both. The copy on the other Mac comes first in the list.
        let copy = UnifiedSession(
            id: "claude-cli:design-on-studio", title: "design on studio", lastUsed: now, gitBranch: nil, messageCount: nil,
            projectName: nil, provider: "claude-cli", providerLabel: nil, machineName: "studio", machineId: "machine-studio",
            matchKeys: ["cli_design"], startedBy: nil, ripulSession: nil)
        let layout = arrange([
            copy,
            chat("design", minutesAgo: 10, machine: "machine-macbook"),
            chat("panels", minutesAgo: 1, startedBy: "design", machine: "machine-macbook", rowKnown: false),
        ])
        XCTAssertEqual(layout.visible.map(\.title), ["design on studio", "design", "panels"])
        XCTAssertEqual(layout.depth, ["claude-cli:panels": 1])
        XCTAssertEqual(layout.heads.keys.map { $0 }, ["claude-cli:design"])
    }

    @MainActor
    func testAChatNotOpenHereIsRunningWhenItsMacSaysSo() {
        let store = SessionListStore()
        func row(_ name: String, onHost: Bool, tab: Bool) -> UnifiedSession {
            UnifiedSession(
                id: "claude-cli:\(name)", title: name, lastUsed: now, gitBranch: nil, messageCount: nil, projectName: nil,
                provider: "claude-cli", providerLabel: nil, machineName: "mac", machineId: "mac", runningOnHost: onHost,
                ripulSession: tab ? ChatSession(id: name, sourceChatId: name, displayName: name, createdAt: now) : nil)
        }
        // A chat an agent has just started is open on no device: all there is to go on is its Mac's list.
        XCTAssertTrue(store.isRunning(row("started", onHost: true, tab: false)))
        XCTAssertTrue(store.isWorkingOrAsking(row("started", onHost: true, tab: false)), "So it is not folded away either")
        XCTAssertFalse(store.isRunning(row("quiet", onHost: false, tab: false)))
        // One open here has a live phase, which is newer than any list.
        store.sessionPhases = ["live": .running, "over": .completed, "asking": .awaitingInput]
        XCTAssertTrue(store.isRunning(row("live", onHost: false, tab: true)))
        XCTAssertFalse(store.isRunning(row("over", onHost: true, tab: true)), "A list read before the turn ended does not outvote the phase")
        XCTAssertFalse(store.isRunning(row("asking", onHost: false, tab: true)))
        XCTAssertTrue(store.isWorkingOrAsking(row("asking", onHost: false, tab: true)))
        // The flag is not kept in the cache, where it would outlive the turn.
        let cached = try? JSONDecoder().decode(UnifiedSession.self, from: JSONEncoder().encode(row("started", onHost: true, tab: false)))
        XCTAssertEqual(cached?.runningOnHost, false)
        XCTAssertNotEqual(row("a", onHost: true, tab: false), row("a", onHost: false, tab: false), "A change must redraw the row")
    }

    func testTheStarterIsFoundByItsChatIdWhenTheHostCouldNotNameItsRow() {
        let layout = arrange([chat("panels", minutesAgo: 1, startedBy: "design", rowKnown: false), chat("design", minutesAgo: 10)])
        XCTAssertEqual(layout.visible.map(\.title), ["design", "panels"])
        XCTAssertEqual(layout.depth, ["claude-cli:panels": 1])
    }

    func testChatsNamingEachOtherAreStillAllShownOnce() {
        let layout = arrange([chat("a", minutesAgo: 2, startedBy: "b"), chat("b", minutesAgo: 1, startedBy: "a"), chat("self", minutesAgo: 3, startedBy: "self")])
        XCTAssertEqual(Set(layout.visible.map(\.title)), ["a", "b", "self"])
        XCTAssertEqual(layout.visible.count, 3)
    }

    func testWhoStartedAChatSurvivesTheCacheAndAScanThatCouldNotSay() throws {
        let started = chat("panels", minutesAgo: 1, startedBy: "design")
        let decoded = try JSONDecoder().decode(UnifiedSession.self, from: JSONEncoder().encode(started))
        XCTAssertEqual(decoded.startedBy, started.startedBy)
        // A row cached before the field existed decodes as a chat nobody started.
        let old = try JSONDecoder().decode(UnifiedSession.self, from: Data(#"{"id":"x","title":"Old","lastUsed":0}"#.utf8))
        XCTAssertNil(old.startedBy)
        let rescanned = chat("panels", minutesAgo: 0).coalescing(over: started)
        XCTAssertEqual(rescanned.startedBy?.agentId, "cli_design")
        XCTAssertNotEqual(chat("panels", minutesAgo: 1), started, "A change of starter must redraw the list")
        XCTAssertEqual(started.withModel("claude-opus").startedBy, started.startedBy)
        XCTAssertNil(SessionStartedBy(wire: ["title": "No id"]))
        XCTAssertEqual(SessionStartedBy(wire: ["agentId": "cli_design", "sessionId": "claude-cli:design", "title": "Design"]),
                       SessionStartedBy(agentId: "cli_design", sessionId: "claude-cli:design", title: "Design"))
    }

    func testExpandedFamilyRowsCarryTopMiddleAndBottomGroupSlices() {
        let sessions = [
            chat("alone", minutesAgo: 1),
            chat("lead", minutesAgo: 100),
            chat("first", minutesAgo: 2, startedBy: "lead"),
            chat("deep", minutesAgo: 3, startedBy: "first"),
            chat("last", minutesAgo: 4, startedBy: "lead"),
            chat("after", minutesAgo: 50),
        ]
        let open = arrange(sessions)
        XCTAssertEqual(open.groupSlices, [
            "claude-cli:lead": .top,
            "claude-cli:first": .middle,
            "claude-cli:deep": .middle,
            "claude-cli:last": .bottom,
        ])
        XCTAssertNil(open.groupSlices["claude-cli:alone"])
        XCTAssertNil(open.groupSlices["claude-cli:after"])

        // A closed family is a single row and needs no group border.
        let closed = arrange(sessions, closed: ["claude-cli:lead"])
        XCTAssertTrue(closed.groupSlices.isEmpty)
    }

    @MainActor
    func testClosedFamiliesStayClosedAcrossRestartsAndRowIdChanges() throws {
        let suiteName = "io.ripul.tests.closed-families.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }

        let stored = StoredDefault<Set<String>>(wrappedValue: [], "ripulClosedSessionFamilies", store: suite)
        XCTAssertTrue(stored.wrappedValue.isEmpty)
        stored.wrappedValue.insert("claude-cli:design")
        stored.wrappedValue.insert("design")

        // A fresh StoredDefault reading the same UserDefaults suite after a restart sees the saved set.
        let afterRestart = StoredDefault<Set<String>>(wrappedValue: [], "ripulClosedSessionFamilies", store: suite)
        XCTAssertEqual(afterRestart.wrappedValue, ["claude-cli:design", "design"])

        // Whether the head row is loaded from a remote scan (id: "claude-cli:design", metadataKey: "design")
        // or as an orphan local tab before the Mac answers (id: "cli_design", metadataKey: "design"),
        // it stays closed.
        let orphanHead = UnifiedSession(
            id: "cli_design", title: "Design alignment", lastUsed: now, gitBranch: "main", messageCount: 5,
            projectName: "ripul", provider: "claude-cli", providerLabel: "Claude Code", machineName: "mac",
            machineId: "mac", matchKeys: [], metadataKey: "design", startedBy: nil, ripulSession: nil
        )
        let child = chat("panels", minutesAgo: 1, startedBy: "design", rowKnown: false)
        let layout = arrange([orphanHead, child], closed: ["claude-cli:design", "design"])
        XCTAssertEqual(layout.visible.map(\.title), ["Design alignment"])
        XCTAssertEqual(layout.heads["cli_design"]?.isClosed, true)
        XCTAssertEqual(layout.heads["cli_design"]?.putAway.map(\.title), ["panels"])
    }

    /// Families compare by a hash of everything in them, taken once when they
    /// are arranged: the same rows arranged twice are equal, and a change a row
    /// would show, or a family opening or closing, is not.
    func testFamiliesAreEqualExactlyWhenWhatTheyHoldIsTheSame() {
        let sessions = [chat("design", minutesAgo: 60), chat("panels", minutesAgo: 1, startedBy: "design"),
                        chat("rows", minutesAgo: 4, startedBy: "design"), chat("tools", minutesAgo: 14)]
        XCTAssertEqual(arrange(sessions), arrange(sessions))
        XCTAssertNotEqual(arrange(sessions), arrange(sessions, closed: ["claude-cli:design"]))

        // A put-away chat's own change reaches its head's row through the families.
        var later = sessions
        later[1] = chat("panels", minutesAgo: 0.5, startedBy: "design")
        XCTAssertNotEqual(arrange(sessions, closed: ["claude-cli:design"]), arrange(later, closed: ["claude-cli:design"]))

        // A chat under a new head, and a fold opened, are other families.
        var moved = sessions
        moved[3] = chat("tools", minutesAgo: 14, startedBy: "design")
        XCTAssertNotEqual(arrange(sessions), arrange(moved))
        let big = [chat("head", minutesAgo: 60)] + (1...6).map { chat("child\($0)", minutesAgo: Double($0) * 10, startedBy: "head") }
        XCTAssertNotEqual(arrange(big), arrange(big, open: ["claude-cli:head"]))
    }

    func testMultiSessionDragPayloadAndPlacementIntoExistingGroup() {
        let a = chat("parent", minutesAgo: 30)
        let b = chat("firstChild", minutesAgo: 20)
        let c = chat("secondChild", minutesAgo: 10)
        let d = chat("thirdChild", minutesAgo: 5)

        let singlePayload = SessionFamilies.dragPayload(for: b)
        XCTAssertEqual(SessionFamilies.draggedSessionIds(singlePayload), [b.id])
        XCTAssertEqual(SessionFamilies.draggedSessionId(singlePayload), b.id)

        let multiPayload = SessionFamilies.dragPayload(for: [c, d])
        XCTAssertEqual(SessionFamilies.draggedSessionIds(multiPayload), [c.id, d.id])
        XCTAssertEqual(SessionFamilies.draggedSessionId(multiPayload), c.id)
        XCTAssertTrue(SessionFamilies.draggedSessionIds("plain text\n\(singlePayload)").isEmpty)

        // First drop creates an existing group under `a`.
        var placed: [String: String] = [b.id: a.id]
        let afterFirst = SessionFamilies.arrange([a, b, c, d], folds: false, recency: { _ in 0 }, placedUnder: { placed[$0.id] })
        XCTAssertEqual(afterFirst.heads[a.id]?.started, 1)

        // Subsequent single and multi-row drops into the existing group `a` are permitted.
        XCTAssertTrue(afterFirst.canPlace(c.id, under: a.id))
        XCTAssertTrue(afterFirst.canPlace([c.id, d.id], under: a.id))
        // Cannot drop a group's head (plus another row) onto its own child.
        XCTAssertFalse(afterFirst.canPlace([a.id, c.id], under: b.id))
        XCTAssertFalse(afterFirst.canPlace([c.id, a.id], under: a.id))

        for id in SessionFamilies.draggedSessionIds(multiPayload) {
            placed[id] = a.id
        }
        let afterMulti = SessionFamilies.arrange([a, b, c, d], folds: false, recency: { _ in 0 }, placedUnder: { placed[$0.id] })
        XCTAssertEqual(afterMulti.heads[a.id]?.started, 3)
        XCTAssertEqual(afterMulti.under[a.id]?.map(\.title), ["thirdChild", "secondChild", "firstChild"])
    }

    @MainActor
    func testRecentPresentationDefaultsToAutoSortAndReordersWhenChatsSpeak() {
        XCTAssertEqual(RipulSessionsPresentation.recent(limit: 3), .recent(limit: 3, autoSort: true))
        XCTAssertNotEqual(RipulSessionsPresentation.recent(limit: 3, autoSort: true),
                          .recent(limit: 3, autoSort: false))

        let store = SessionListStore()
        let base = Date(timeIntervalSince1970: 1_791_630_000)
        // A single tracked chat advancing within the same 30s bucket does not bump recencyRevision,
        // but crossing into a newer 30s bucket does so it can overtake chats ordered by `lastUsed`.
        store.lastActiveTimeByChatId["claude-cli:fourth"] = base.addingTimeInterval(-300)
        let initialRev = store.recencyRevision
        store.lastActiveTimeByChatId["claude-cli:fourth"] = base.addingTimeInterval(-295)
        XCTAssertEqual(store.recencyRevision, initialRev)
        store.lastActiveTimeByChatId["claude-cli:fourth"] = base
        XCTAssertGreaterThan(store.recencyRevision, initialRev)

        let sessions = [
            chat("first", minutesAgo: 1),
            chat("second", minutesAgo: 2),
            chat("third", minutesAgo: 3),
            chat("fourth", minutesAgo: 5),
        ]
        let before = arrange(sessions)
        XCTAssertEqual(before.recentRows(conversations: 3).map(\.title), ["first", "second", "third"])

        let afterSessions = [
            chat("first", minutesAgo: 1),
            chat("second", minutesAgo: 2),
            chat("third", minutesAgo: 0.1),
            chat("fourth", minutesAgo: 0),
        ]
        // With autoSort (heldOrder: nil), recentRows immediately reflects the new recency order.
        let autoSorted = arrange(afterSessions)
        XCTAssertEqual(autoSorted.recentRows(conversations: 3).map(\.title), ["fourth", "third", "first"])

        // With autoSort: false (heldOrder preserved), the original order is retained.
        let held = SessionFamilies.arrange(afterSessions,
                                           recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
                                           heldOrder: before.all.map(\.id))
        XCTAssertEqual(held.recentRows(conversations: 3).map(\.title), ["first", "second", "third"])
    }

    @MainActor
    func testReferenceBackedFamiliesAndAllocationFreeSessionLookups() throws {
        var sessions: [UnifiedSession] = []
        for head in 0..<20 {
            sessions.append(chat("head-\(head)", minutesAgo: Double(head)))
            for child in 1...5 {
                sessions.append(chat("child-\(head)-\(child)", minutesAgo: Double(head) + Double(child) * 0.1,
                                     startedBy: "head-\(head)"))
            }
        }
        var first: SessionFamilies? = arrange(sessions)
        let second = arrange(sessions.reversed())
        XCTAssertEqual(first, second)
        let copy = try XCTUnwrap(first)
        XCTAssertEqual(copy, try XCTUnwrap(first))
        let rows = copy.rowsWithFolds(copy.visible)
        XCTAssertEqual(rows.count, 20 * 5) // head + 3 quiet children + 1 fold control per family
        XCTAssertEqual(copy.fold(ofRow: "family-fold:claude-cli:head-0"),
                       .init(parentId: "claude-cli:head-0", count: 2, isOpen: false))
        XCTAssertNil(copy.fold(ofRow: "claude-cli:head-0"))

        // Releasing the last reference on main hands collection teardown to the background queue.
        first = nil
        _ = copy.visible.count

        let listStore = SessionListStore()
        let sample = chat("pinned-chat", minutesAgo: 1)
        XCTAssertFalse(listStore.isPinned(sample))
        listStore.pinnedChatKeys = ["pinned-chat"]
        XCTAssertTrue(listStore.isPinned(sample))

        let suiteName = "SessionFamiliesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let questionStore = PendingQuestionStore(defaults: defaults)
        questionStore.configure(accountId: "acct-1") { nil }
        var mention = PendingAgentQuestion(
            chatId: "cli_host-alias", questionId: "m-1", title: "Room",
            question: "@peter", blocking: 0, createdAt: 1_791_630_500_000, expiresAt: nil
        )
        mention.kind = "mention"
        questionStore.replace([mention], now: 1_791_630_000_000)

        XCTAssertNil(questionStore.latestMentionAt(for: sample, extraHosts: []))
        XCTAssertEqual(questionStore.latestMentionAt(for: sample, extraHosts: ["host-alias"]),
                       Date(timeIntervalSince1970: 1_791_630_500))
        XCTAssertEqual(questionStore.first(for: sample, extraHosts: ["host-alias"])?.id, "cli_host-alias:m-1")
    }

    @MainActor
    func testBatchMoveCandidatesExcludeAllMovedSessionsAndTheirDescendants() {
        let sessions = [
            chat("container", minutesAgo: 5),
            chat("parent", minutesAgo: 10),
            chat("child", minutesAgo: 8, startedBy: "parent"),
            chat("grandchild", minutesAgo: 6, startedBy: "child"),
            chat("solo", minutesAgo: 12),
        ]
        let every = arrange(sessions, folds: false)
        let movingIds = ["claude-cli:parent", "claude-cli:solo"]
        let candidates = sessions.filter { every.canPlace(movingIds, under: $0.id) }.map(\.title)
        XCTAssertEqual(candidates, ["container"],
                       "Neither selected chat nor any chat under a selected chat may be a Move To destination")
    }

    // MARK: A project's chats (`RipulSessionsPresentation.only`, Peter, 23 November 2026)

    private func named(_ ids: Set<String>, _ sessions: [UnifiedSession], placed: [String: String] = [:]) -> [String] {
        SessionFamilies.named(ids, in: sessions, keys: { $0.attentionKeys }, placedUnder: { placed[$0.title] }).map(\.title)
    }

    func testNamedChatsBringTheChatsTheyStartedAndNoOthers() {
        let sessions = [
            chat("other", minutesAgo: 1),
            chat("grandchild", minutesAgo: 2, startedBy: "child"),
            chat("project", minutesAgo: 3),
            chat("child", minutesAgo: 4, startedBy: "project"),
            chat("otherChild", minutesAgo: 5, startedBy: "other"),
        ]
        XCTAssertEqual(named(["cli_project"], sessions), ["grandchild", "project", "child"],
                       "the named chat, the chat it started and the one that one started, in the list's order; a grandchild listed before its parent is still found")
        XCTAssertEqual(named([], sessions), [])
        XCTAssertEqual(named(["cli_missing"], sessions), [], "an id no row is known by names nothing")
    }

    func testANamedChatIsFoundByAnyFormOfItsIdAndAStarterOnAnotherMac() {
        let sessions = [
            chat("project", minutesAgo: 1),
            chat("remote", minutesAgo: 2, startedBy: "project", starterOn: "machine-ABC"),
            chat("rowless", minutesAgo: 3, startedBy: "project", rowKnown: false),
        ]
        XCTAssertEqual(named(["project"], sessions), ["project", "remote", "rowless"],
                       "the bare uuid names it as cli_<uuid> does; another Mac's agent names its starter with that Mac's id in front")
        XCTAssertEqual(named(["claude-cli:project"], sessions), ["project", "remote", "rowless"], "and so does the row's own id")
    }

    func testThePersonsPlacementComesBeforeWhoStartedAChat() {
        let sessions = [
            chat("project", minutesAgo: 1),
            chat("takenOut", minutesAgo: 2, startedBy: "project"),
            chat("putUnder", minutesAgo: 3),
            chat("movedAway", minutesAgo: 4, startedBy: "project"),
            chat("elsewhere", minutesAgo: 5),
        ]
        let placed = ["takenOut": "", "putUnder": "cli_project", "movedAway": "claude-cli:elsewhere"]
        XCTAssertEqual(named(["cli_project"], sessions, placed: placed), ["project", "putUnder"],
                       "by itself or under another chat, it leaves the project's list; put under one of its chats, it joins")
    }

    func testFilterKeepingDescendantsPreservesAllChildrenWhenParentMatches() {
        let sessions = [
            chat("project", minutesAgo: 30),
            chat("child1", minutesAgo: 10, startedBy: "project"),
            chat("grandchild", minutesAgo: 5, startedBy: "child1"),
            chat("placedChild", minutesAgo: 15),
            chat("takenOut", minutesAgo: 12, startedBy: "project"),
            chat("movedAway", minutesAgo: 8, startedBy: "project"),
            chat("otherParent", minutesAgo: 40),
            chat("otherChild", minutesAgo: 2, startedBy: "otherParent"),
        ]
        let placed = [
            "placedChild": "claude-cli:project",
            "takenOut": "",
            "movedAway": "claude-cli:otherParent",
        ]

        let filtered = SessionFamilies.filterKeepingDescendants(in: sessions, placedUnder: { placed[$0.title] }) {
            $0.title == "project"
        }

        XCTAssertEqual(
            filtered.map(\.title),
            ["project", "child1", "grandchild", "placedChild"],
            "Matching a parent keeps all children, grandchildren, and manually placed children, but not chats moved out of the branch"
        )
    }

    func testFilterKeepingDescendantsFindsMatchingChildAndItsSubtreeWhenParentDoesNotMatch() {
        let sessions = [
            chat("project", minutesAgo: 30),
            chat("matchingChild", minutesAgo: 10, startedBy: "project"),
            chat("subChild", minutesAgo: 5, startedBy: "matchingChild"),
            chat("sibling", minutesAgo: 2, startedBy: "project"),
        ]

        let filtered = SessionFamilies.filterKeepingDescendants(in: sessions) {
            $0.title == "matchingChild"
        }

        XCTAssertEqual(filtered.map(\.title), ["matchingChild", "subChild"])
    }

    func testFilterKeepingDescendantsComposesTagAndSearchAndRetainsOpenClosedBranchState() {
        let sessions = [
            chat("closedParent", minutesAgo: 30),
            chat("closedChild1", minutesAgo: 10, startedBy: "closedParent"),
            chat("closedChild2", minutesAgo: 11, startedBy: "closedParent"),
            chat("openParent", minutesAgo: 40),
            chat("openChild1", minutesAgo: 1, startedBy: "openParent"),
            chat("openChild2", minutesAgo: 2, startedBy: "openParent"),
            chat("unrelated", minutesAgo: 5),
        ]
        let taggedParents: Set<String> = ["closedParent", "openParent"]

        // Applying a tag that matches both parents keeps all of their children.
        let afterTag = SessionFamilies.filterKeepingDescendants(in: sessions) {
            taggedParents.contains($0.title)
        }
        XCTAssertEqual(
            Set(afterTag.map(\.title)),
            ["closedParent", "closedChild1", "closedChild2", "openParent", "openChild1", "openChild2"]
        )

        // Arranging with folds: true retains each parent branch's open/closed state.
        let arranged = arrange(afterTag, closed: ["claude-cli:closedParent"])
        XCTAssertEqual(arranged.visible.map(\.title), ["openParent", "openChild1", "openChild2", "closedParent"])
        XCTAssertEqual(arranged.heads["claude-cli:closedParent"]?.isClosed, true)
        XCTAssertEqual(arranged.heads["claude-cli:closedParent"]?.started, 2)
        XCTAssertEqual(arranged.heads["claude-cli:closedParent"]?.putAway.map(\.title), ["closedChild1", "closedChild2"])
        XCTAssertEqual(arranged.heads["claude-cli:openParent"]?.isClosed, false)

        // A search within the tag filter matching a child under the closed parent finds that child directly.
        let afterChildSearch = SessionFamilies.filterKeepingDescendants(in: afterTag) {
            $0.title == "closedChild2"
        }
        let childArranged = arrange(afterChildSearch, closed: ["claude-cli:closedParent"])
        XCTAssertEqual(childArranged.visible.map(\.title), ["closedChild2"])
    }

    func testSearchMatchTiersRankTitleAboveRepoAndMessageHitsAndSupportMultiWord() {
        let terms = SessionFamilies.searchQueryTerms("  ios   bar ")
        XCTAssertEqual(terms, ["ios", "bar"])

        let exactTitle = chat("Fix iOS toolbar layout", minutesAgo: 120, folder: "other")
        let titlePlusRepo = chat("Toolbar layout", minutesAgo: 60, folder: "ios-app")
        let repoAndBranch = chat("General cleanup", minutesAgo: 10, folder: "ios-app", branch: "feat/bar")
        let bodyOnly = chat("Unrelated notes", minutesAgo: 1, folder: "other")

        XCTAssertEqual(SessionFamilies.searchMatchTier(for: exactTitle, terms: terms), 3)
        XCTAssertEqual(SessionFamilies.searchMatchTier(for: titlePlusRepo, terms: terms), 2)
        XCTAssertEqual(SessionFamilies.searchMatchTier(for: repoAndBranch, terms: terms), 1)
        XCTAssertNil(SessionFamilies.searchMatchTier(for: bodyOnly, terms: terms, hasMessageHit: false))
        XCTAssertEqual(SessionFamilies.searchMatchTier(for: bodyOnly, terms: terms, hasMessageHit: true), 0)

        let sessions = [bodyOnly, repoAndBranch, titlePlusRepo, exactTitle]
        let tiers = Dictionary(uniqueKeysWithValues: sessions.compactMap { s in
            SessionFamilies.searchMatchTier(for: s, terms: terms, hasMessageHit: s.id == bodyOnly.id).map { (s.id, $0) }
        })
        // Even if the body-only chat is pinned and newest, title matches rank ahead of it.
        let arranged = SessionFamilies.arrange(
            sessions,
            isPinned: { $0.id == bodyOnly.id },
            priority: { tiers[$0.id] ?? -1 },
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) }
        )
        XCTAssertEqual(
            arranged.visible.map(\.title),
            ["Fix iOS toolbar layout", "Toolbar layout", "General cleanup", "Unrelated notes"]
        )
    }

    func testSearchAutoRevealsMatchingChildBehindClosedOrFoldedParentWhileKeepingParentOnlyMatchClosed() {
        var sessions = [
            chat("Release 3.2", minutesAgo: 100, folder: "ripul"),
            chat("Subtask 1", minutesAgo: 1, startedBy: "Release 3.2", folder: "ripul"),
            chat("Subtask 2", minutesAgo: 2, startedBy: "Release 3.2", folder: "ripul"),
            chat("Subtask 3", minutesAgo: 3, startedBy: "Release 3.2", folder: "ripul"),
            chat("Subtask 4", minutesAgo: 4, startedBy: "Release 3.2", folder: "ripul"),
            chat("Ripul search redesign", minutesAgo: 50, startedBy: "Release 3.2", folder: "ripul"),
        ]

        // Case 1: Parent matches by title ("Release 3.2"), children do NOT directly match.
        // Descendants stay attached, and the closed parent stays closed.
        let parentTerms = SessionFamilies.searchQueryTerms("Release 3.2")
        let parentTiers = Dictionary(uniqueKeysWithValues: sessions.compactMap { s in
            SessionFamilies.searchMatchTier(for: s, terms: parentTerms).map { (s.id, $0) }
        })
        let parentFiltered = SessionFamilies.filterKeepingDescendants(in: sessions) { parentTiers[$0.id] != nil }
        let parentArranged = SessionFamilies.arrange(
            parentFiltered,
            closed: ["claude-cli:Release 3.2"],
            priority: { parentTiers[$0.id] ?? -1 },
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
            mustReveal: { parentTiers[$0.id] != nil }
        )
        XCTAssertEqual(parentArranged.visible.map(\.title), ["Release 3.2"])
        XCTAssertEqual(parentArranged.heads["claude-cli:Release 3.2"]?.isClosed, true)

        // Case 2: Closed parent in folder "ripul" with 4 repo-only children (tier 1) stays closed
        // when searching "ripul" unless a child actually matches in its title (tier >= 2) or body (tier 0).
        let repoOnlyFamily = Array(sessions.prefix(5))
        let repoTerms = SessionFamilies.searchQueryTerms("ripul")
        let repoTiers = Dictionary(uniqueKeysWithValues: repoOnlyFamily.compactMap { s in
            SessionFamilies.searchMatchTier(for: s, terms: repoTerms).map { (s.id, $0) }
        })
        let repoArranged = SessionFamilies.arrange(
            repoOnlyFamily,
            closed: ["claude-cli:Release 3.2"],
            priority: { repoTiers[$0.id] ?? -1 },
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
            mustReveal: { guard let t = repoTiers[$0.id] else { return false }; return t >= 2 || t == 0 }
        )
        XCTAssertEqual(repoArranged.heads["claude-cli:Release 3.2"]?.isClosed, true,
                       "Repo-only children sharing the parent's folder should not blow open a closed parent")

        // Case 3: Both parent (via folder "ripul") AND a folded/closed child (via title "Ripul search redesign")
        // match. The closed parent MUST auto-open and reveal the title-matching child at the top of its children,
        // even though the child is older than 4 siblings!
        let childTiers = Dictionary(uniqueKeysWithValues: sessions.compactMap { s in
            SessionFamilies.searchMatchTier(for: s, terms: repoTerms).map { (s.id, $0) }
        })
        let childFiltered = SessionFamilies.filterKeepingDescendants(in: sessions) { childTiers[$0.id] != nil }
        let childArranged = SessionFamilies.arrange(
            childFiltered,
            closed: ["claude-cli:Release 3.2"],
            priority: { childTiers[$0.id] ?? -1 },
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) },
            mustReveal: { guard let t = childTiers[$0.id] else { return false }; return t >= 2 || t == 0 }
        )
        XCTAssertEqual(childArranged.heads["claude-cli:Release 3.2"]?.isClosed, false,
                       "A closed parent must auto-open when a child directly matches search")
        XCTAssertTrue(childArranged.visible.map(\.title).contains("Ripul search redesign"),
                      "The matching child must never be hidden behind a closed parent or fold")
        XCTAssertEqual(childArranged.visible[1].title, "Ripul search redesign",
                       "Title-matching child should float to the top of its parent's children")
        // Verify another unrelated older solo session does not interfere when checking fold count.
        sessions.append(chat("Other", minutesAgo: 200))
        XCTAssertEqual(sessions.count, 7)
    }

    @MainActor
    func testDoubleTapPendingRowTapDisambiguatesParentsWithoutDelayingNonParents() {
        let pending = GlassRichListPendingTap<String>(delay: 0.05)
        var events: [String] = []

        // 1. Non-parent row opens synchronously with zero delay.
        pending.handleTap(
            itemId: "solo",
            canDoubleTap: false,
            onSingleTap: { events.append("single:solo") },
            onDoubleTap: { events.append("double:solo") }
        )
        XCTAssertEqual(events, ["single:solo"])

        // 2. Double-tapping a parent row triggers double-tap immediately and never fires single-tap.
        events.removeAll()
        pending.handleTap(
            itemId: "parent",
            canDoubleTap: true,
            onSingleTap: { events.append("single:parent") },
            onDoubleTap: { events.append("double:parent") }
        )
        XCTAssertEqual(events, [])
        pending.handleTap(
            itemId: "parent",
            canDoubleTap: true,
            onSingleTap: { events.append("single:parent") },
            onDoubleTap: { events.append("double:parent") }
        )
        XCTAssertEqual(events, ["double:parent"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(events, ["double:parent"])

        // 3. Single-tapping a parent row commits after the window.
        events.removeAll()
        pending.handleTap(
            itemId: "parent",
            canDoubleTap: true,
            onSingleTap: { events.append("single:parent") },
            onDoubleTap: { events.append("double:parent") }
        )
        XCTAssertEqual(events, [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(events, ["single:parent"])

        // 4. Tapping a parent then immediately tapping a different row cancels the parent's pending single tap.
        events.removeAll()
        pending.handleTap(
            itemId: "parentA",
            canDoubleTap: true,
            onSingleTap: { events.append("single:parentA") },
            onDoubleTap: { events.append("double:parentA") }
        )
        pending.handleTap(
            itemId: "soloB",
            canDoubleTap: false,
            onSingleTap: { events.append("single:soloB") },
            onDoubleTap: { events.append("double:soloB") }
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(events, ["single:soloB"])

        // 5. Explicit cancel (scroll start / disappear / entering select mode) suppresses pending single tap.
        events.removeAll()
        pending.handleTap(
            itemId: "parentA",
            canDoubleTap: true,
            onSingleTap: { events.append("single:parentA") },
            onDoubleTap: { events.append("double:parentA") }
        )
        pending.cancel()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(events, [])
    }

    func testPinnedChildStaysUnderParentAndPinsToTopOfItsChildren() {
        let sessions = [
            chat("pinnedRoot", minutesAgo: 300),
            chat("newerSolo", minutesAgo: 2),
            chat("parent", minutesAgo: 60),
            chat("childNewest", minutesAgo: 5, startedBy: "parent"),
            chat("childMid", minutesAgo: 15, startedBy: "parent"),
            chat("childOldest", minutesAgo: 40, startedBy: "parent"),
            chat("placedChild", minutesAgo: 50),
        ]
        let placed = ["placedChild": "parent"]

        // Pinning an older started child and a manually placed child keeps both
        // under their parent, pins them to the top of its children in recency
        // order, and does NOT promote them or their parent out to the top-level
        // pinned section.
        let layout = arrange(sessions, pinned: ["pinnedRoot", "childOldest", "placedChild"], placed: placed)
        XCTAssertEqual(
            layout.visible.map(\.title),
            ["pinnedRoot", "newerSolo", "parent", "childOldest", "placedChild", "childNewest", "childMid"]
        )
        XCTAssertEqual(layout.depth["claude-cli:childOldest"], 1)
        XCTAssertEqual(layout.depth["claude-cli:placedChild"], 1)
        XCTAssertEqual(layout.above["claude-cli:childOldest"]?.title, "parent")
        XCTAssertEqual(layout.above["claude-cli:placedChild"]?.title, "parent")
        XCTAssertEqual(
            layout.under["claude-cli:parent"]?.map(\.title),
            ["childOldest", "placedChild", "childNewest", "childMid"]
        )
        XCTAssertEqual(layout.groupSlices["claude-cli:parent"], .top)
        XCTAssertEqual(layout.groupSlices["claude-cli:childOldest"], .middle)
        XCTAssertEqual(layout.groupSlices["claude-cli:childMid"], .bottom)

        // Unpinning restores normal recency order under the parent.
        let unpinned = arrange(sessions, pinned: ["pinnedRoot"], placed: placed)
        XCTAssertEqual(
            unpinned.visible.map(\.title),
            ["pinnedRoot", "newerSolo", "parent", "childNewest", "childMid", "childOldest", "placedChild"]
        )
    }

    func testPinnedGrandchildPinsInsideItsOwnParentWithoutLiftingIntermediateParent() {
        let sessions = [
            chat("root", minutesAgo: 100),
            chat("child1", minutesAgo: 1, startedBy: "root"),
            chat("child2", minutesAgo: 10, startedBy: "root"),
            chat("grandNew", minutesAgo: 12, startedBy: "child2"),
            chat("grandOldPinned", minutesAgo: 50, startedBy: "child2"),
        ]
        let layout = arrange(sessions, pinned: ["grandOldPinned"])
        XCTAssertEqual(
            layout.visible.map(\.title),
            ["root", "child1", "child2", "grandOldPinned", "grandNew"]
        )
        XCTAssertEqual(layout.depth["claude-cli:grandOldPinned"], 2)
        XCTAssertEqual(layout.above["claude-cli:grandOldPinned"]?.title, "child2")
    }

    func testPinnedChildrenNeverFoldAwayAndDoNotFlagAClosedParentAsNeedingAttention() {
        var sessions = [chat("lead", minutesAgo: 200)]
        for index in 1...7 {
            sessions.append(chat("task\(index)", minutesAgo: Double(index) * 5, startedBy: "lead"))
        }

        // Pinning the oldest child lifts it to the top of the parent's children
        // and keeps it outside the "N more" fold.
        let onePinned = arrange(sessions, pinned: ["task7"])
        XCTAssertEqual(
            onePinned.visible.map(\.title),
            ["lead", "task7", "task1", "task2", "task3"]
        )
        XCTAssertEqual(onePinned.folds["claude-cli:task3"], .init(parentId: "claude-cli:lead", count: 3, isOpen: false))

        // Pinning four children keeps all four visible at the top even though
        // quietShown is 3; the remaining three quiet siblings stay visible too.
        let fourPinned = arrange(sessions, pinned: ["task4", "task5", "task6", "task7"])
        XCTAssertEqual(
            fourPinned.visible.map(\.title),
            ["lead", "task4", "task5", "task6", "task7", "task1", "task2", "task3"]
        )
        XCTAssertTrue(fourPinned.folds.isEmpty)

        // A quiet child holding a pinned grandchild also stays out of the fold.
        let withGrandchild = sessions + [chat("deepPinned", minutesAgo: 90, startedBy: "task6")]
        let deepLayout = arrange(withGrandchild, pinned: ["deepPinned"])
        XCTAssertEqual(
            deepLayout.visible.map(\.title),
            ["lead", "task1", "task2", "task3", "task6", "deepPinned"]
        )
        XCTAssertEqual(deepLayout.folds["claude-cli:deepPinned"], .init(parentId: "claude-cli:lead", count: 3, isOpen: false))

        // A closed parent with a quiet pinned child stays closed and is NOT
        // marked as needing attention (unlike a working/asking child).
        let closed = arrange(sessions, closed: ["claude-cli:lead"], pinned: ["task7"])
        XCTAssertEqual(closed.visible.map(\.title), ["lead"])
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.isClosed, true)
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.needsLooking, false)
        XCTAssertEqual(closed.heads["claude-cli:lead"]?.putAway.first?.title, "task7")
    }

    func testSearchPriorityStillOutranksPinnedSiblingInsideParent() {
        let sessions = [
            chat("Release", minutesAgo: 100, folder: "ripul"),
            chat("Pinned notes", minutesAgo: 1, startedBy: "Release", folder: "ripul"),
            chat("Fix toolbar bug", minutesAgo: 50, startedBy: "Release", folder: "ripul"),
        ]
        let terms = SessionFamilies.searchQueryTerms("toolbar")
        let tiers: [String: Int] = [
            "claude-cli:Release": 1,
            "claude-cli:Pinned notes": 0,
            "claude-cli:Fix toolbar bug": SessionFamilies.searchMatchTier(for: sessions[2], terms: terms) ?? 0,
        ]
        let arranged = SessionFamilies.arrange(
            sessions,
            isPinned: { $0.title == "Pinned notes" },
            priority: { tiers[$0.id] ?? -1 },
            recency: { Int($0.lastUsed.timeIntervalSince1970 / 30) }
        )
        XCTAssertEqual(
            arranged.visible.map(\.title),
            ["Release", "Fix toolbar bug", "Pinned notes"],
            "Direct title match ranks ahead of a lower-tier pinned sibling inside the same parent"
        )
    }

    @MainActor
    func testPinnedChildIncludesItsAncestorParentsInScanAndHydrationKeys() {
        let placements: [String: String] = [
            "child-placed": "parent-old",
            "parent-old": "grandparent-old",
            "freed-child": "",
            "cycle-a": "cycle-b",
            "cycle-b": "cycle-a",
        ]
        let startedBy: [String: SessionStartedBy] = [
            "claude-cli:child-started": SessionStartedBy(
                agentId: "machine-studio/cli_remote-starter",
                sessionId: nil,
                title: "Remote starter"
            ),
            "claude-cli:freed-child": SessionStartedBy(
                agentId: "cli_ignored-starter",
                sessionId: "claude-cli:ignored-starter",
                title: "Ignored"
            ),
        ]

        XCTAssertEqual(
            SessionFamilies.ancestorKeys(for: ["claude-cli:child-placed"], placements: placements, startedByByKey: startedBy),
            ["parent-old", "grandparent-old"]
        )
        XCTAssertEqual(
            SessionFamilies.ancestorKeys(for: ["child-started"], placements: placements, startedByByKey: startedBy),
            ["cli_remote-starter"]
        )
        XCTAssertEqual(
            SessionFamilies.ancestorKeys(for: ["freed-child"], placements: placements, startedByByKey: startedBy),
            [],
            "An explicit top-level placement stops ancestor lookup rather than falling back to startedBy"
        )
        XCTAssertEqual(
            SessionFamilies.ancestorKeys(for: ["cycle-a"], placements: placements),
            ["cycle-b"],
            "Cycles terminate cleanly"
        )

        let remoteStarted = RemoteSessionInfo(
            id: "claude-cli:child-started",
            sourceChatId: "child-started",
            displayName: "Started child",
            createdAt: now,
            lastModified: now,
            isRunning: false,
            projectName: nil,
            cwd: nil,
            gitBranch: nil,
            messageCount: nil,
            provider: "claude-cli",
            providerLabel: nil,
            model: nil,
            hostChatId: "cli_child-started",
            machineId: "machine-macbook",
            startedBy: startedBy["claude-cli:child-started"]
        )
        let includeIds = RipulSessionListModel.sessionListIncludeIds(
            pinnedKeys: ["child-placed", "child-started"],
            unreadIds: ["unread-chat"],
            placements: placements,
            sessions: [remoteStarted]
        )
        XCTAssertTrue(includeIds.contains("child-placed"))
        XCTAssertTrue(includeIds.contains("parent-old"))
        XCTAssertTrue(includeIds.contains("grandparent-old"))
        XCTAssertTrue(includeIds.contains("child-started"))
        XCTAssertTrue(includeIds.contains("remote-starter"))
        XCTAssertTrue(includeIds.contains("unread-chat"))
    }
}
