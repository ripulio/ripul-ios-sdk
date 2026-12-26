import Observation
import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class SessionListVisibilityTests: XCTestCase {
    private func makeSession(
        id: String = "s1",
        title: String = "Audit session list stalls",
        typingNames: [String] = [],
        latestReplyAuthorName: String? = nil,
        runningOnHost: Bool = false
    ) -> UnifiedSession {
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        let chat = ChatSession(
            id: "cli_\(id)",
            sourceChatId: "cli_\(id)",
            displayName: title,
            createdAt: now,
            latestReplyAuthorName: latestReplyAuthorName,
            typingNames: typingNames
        )
        return UnifiedSession(
            id: "claude-cli:\(id)",
            title: title,
            lastUsed: now,
            gitBranch: "main",
            messageCount: 8,
            projectName: "ripul",
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio",
            machineId: "studio",
            matchKeys: ["claude-cli:\(id)", "cli_\(id)"],
            runningOnHost: runningOnHost,
            ripulSession: chat
        )
    }

    func testWorkingOrAskingRevisionAndUnobservedLookupsDoNotAllocateCells() {
        let store = SessionListStore()
        let session = makeSession(id: "alpha")
        XCTAssertEqual(store.workingOrAskingRevision, 0)
        XCTAssertEqual(store.allocatedCellCountForTesting, 0)

        // Entering `.running` increments `workingOrAskingRevision`.
        store.sessionPhases["cli_alpha"] = .running
        XCTAssertEqual(store.workingOrAskingRevision, 1)
        XCTAssertTrue(store.isWorkingOrAskingUnobserved(session))
        XCTAssertEqual(store.allocatedCellCountForTesting, 0)

        // Moving between `.running` and `.awaitingInput` stays in `workingOrAsking`.
        store.sessionPhases["cli_alpha"] = .awaitingInput
        XCTAssertEqual(store.workingOrAskingRevision, 1)
        XCTAssertTrue(store.isWorkingOrAskingUnobserved(session))

        // Leaving `.awaitingInput` into `.completed` leaves `workingOrAsking` and bumps the revision.
        store.sessionPhases["cli_alpha"] = .completed
        XCTAssertEqual(store.workingOrAskingRevision, 2)
        XCTAssertFalse(store.isWorkingOrAskingUnobserved(session))

        // Moving between `.completed`, `.failed`, `.idle`, and `nil` never touches `workingOrAskingRevision`.
        store.sessionPhases["cli_alpha"] = .failed
        XCTAssertEqual(store.workingOrAskingRevision, 2)
        store.sessionPhases["cli_alpha"] = .idle
        XCTAssertEqual(store.workingOrAskingRevision, 2)
        store.sessionPhases.removeValue(forKey: "cli_alpha")
        XCTAssertEqual(store.workingOrAskingRevision, 2)

        // Unobserved row reads never allocate `SessionActivityCell`s while the list is hidden.
        store.pinnedChatKeys = ["cli_alpha"]
        store.unreadChatIds = ["cli_alpha"]
        store.customIconsByChatId["alpha"] = "bolt.fill"
        store.lastActiveTimeByChatId["cli_alpha"] = Date(timeIntervalSince1970: 42)
        XCTAssertTrue(store.isPinned(session, observed: false))
        XCTAssertTrue(store.isUnread(session, observed: false))
        XCTAssertEqual(store.customIcon(for: session, observed: false), "bolt.fill")
        XCTAssertEqual(store.lastActive(for: "cli_alpha", observed: false), Date(timeIntervalSince1970: 42))
        XCTAssertNil(store.turnPhase(for: "cli_alpha", observed: false))
        XCTAssertNil(store.visibleTodoStateForList(for: "cli_alpha", observed: false))
        XCTAssertNil(store.latestToolActivityForList(for: "cli_alpha", observed: false))
        XCTAssertEqual(store.allocatedCellCountForTesting, 0)
    }

    func testSessionListVisibilityParksHiddenRowsAndWakesOnlyParkedGates() {
        let visibility = SessionListVisibility()
        XCTAssertTrue(visibility.observesLiveCells(for: "row-visible-only"))
        XCTAssertEqual(visibility.parkedRowCountForTesting, 0)

        visibility.setSeen(false)

        final class Flag: @unchecked Sendable { var fired = false }
        let rowAWoke = Flag()
        let rowBWoke = Flag()

        withObservationTracking {
            XCTAssertFalse(visibility.observesLiveCells(for: "row-a"))
        } onChange: {
            rowAWoke.fired = true
        }

        // Seed `row-b` as parked, then simulate `row-b` re-rendering immediately when `isSeen` becomes true
        // before `flushParkedRows()` runs: `observesLiveCells(for: "row-b")` clears it from `parkedRowIds`.
        withObservationTracking {
            XCTAssertFalse(visibility.observesLiveCells(for: "row-b"))
        } onChange: {
            rowBWoke.fired = true
        }
        XCTAssertEqual(visibility.parkedRowCountForTesting, 2)

        visibility.isSeen = true
        XCTAssertTrue(visibility.observesLiveCells(for: "row-b"))
        XCTAssertEqual(visibility.parkedRowCountForTesting, 1)
        XCTAssertFalse(rowAWoke.fired)
        XCTAssertFalse(rowBWoke.fired)

        visibility.flushParkedRows()
        XCTAssertTrue(rowAWoke.fired)
        XCTAssertFalse(rowBWoke.fired)
        XCTAssertEqual(visibility.parkedRowCountForTesting, 0)
    }

    func testNavigationStoreNotifiesOnlyOldAndNewNavigatingSessionCells() {
        let nav = NavigationStore()
        final class Counter: @unchecked Sendable { var count = 0 }
        let aChanged = Counter()
        let bChanged = Counter()
        let cChanged = Counter()

        func arm(_ id: String, ripulId: String, counter: Counter) -> Bool {
            withObservationTracking {
                nav.isNavigating(sessionId: id, ripulSessionId: ripulId, observed: true)
            } onChange: {
                counter.count += 1
            }
        }

        XCTAssertFalse(arm("claude-cli:a", ripulId: "cli_a", counter: aChanged))
        XCTAssertFalse(arm("claude-cli:b", ripulId: "cli_b", counter: bChanged))
        XCTAssertFalse(arm("claude-cli:c", ripulId: "cli_c", counter: cChanged))

        // Start navigating to A: only A's observation fires.
        nav.navigatingToSessionId = "cli_a"
        XCTAssertEqual(aChanged.count, 1)
        XCTAssertEqual(bChanged.count, 0)
        XCTAssertEqual(cChanged.count, 0)
        XCTAssertTrue(arm("claude-cli:a", ripulId: "cli_a", counter: aChanged))

        // Switch navigation from A to B: A and B fire, C remains untouched.
        nav.navigatingToSessionId = "cli_b"
        XCTAssertEqual(aChanged.count, 2)
        XCTAssertEqual(bChanged.count, 1)
        XCTAssertEqual(cChanged.count, 0)
    }

    @available(iOS 26.0, macOS 26.0, *)
    func testUnifiedSessionRowEquatableMatchesUnchangedRowsAndDetectsVisualMutations() {
        let store = SessionListStore()
        let nav = NavigationStore()
        let visibility = SessionListVisibility()
        let actions = SessionRowActionBox()
        let baseSession = makeSession(id: "eq")

        func makeRow(
            session: UnifiedSession,
            isOpening: Bool = false,
            attention: PendingAgentQuestion?? = .some(nil),
            unreadMentionCount: Int = 0
        ) -> UnifiedSessionRow {
            UnifiedSessionRow(
                sessionStore: store,
                session: session,
                isOpening: isOpening,
                attention: attention,
                unreadMentionCount: unreadMentionCount
            )
            .listWired(
                navigationStore: nav,
                listVisibility: visibility,
                actionBox: actions
            )
        }

        let lhs = makeRow(session: baseSession)
        let rhs = makeRow(session: baseSession)
        XCTAssertEqual(lhs, rhs)

        // Updating closures inside `SessionRowActionBox` preserves row equality.
        actions.onToggleStartedChats = { _, _ in }
        XCTAssertEqual(lhs, makeRow(session: baseSession))

        // Title, opening state, attention, unread mentions, and typing names all break equality.
        XCTAssertNotEqual(lhs, makeRow(session: makeSession(id: "eq", title: "Renamed chat")))
        XCTAssertNotEqual(lhs, makeRow(session: baseSession, isOpening: true))

        let question = PendingAgentQuestion(
            chatId: "cli_eq",
            questionId: "q1",
            title: "Ship it?",
            question: "Ready to push?",
            blocking: 1,
            createdAt: 1_000,
            expiresAt: nil
        )
        XCTAssertNotEqual(lhs, makeRow(session: baseSession, attention: .some(question)))
        XCTAssertNotEqual(lhs, makeRow(session: baseSession, unreadMentionCount: 2))
        XCTAssertNotEqual(lhs, makeRow(session: makeSession(id: "eq", typingNames: ["Alice"])))
        XCTAssertNotEqual(lhs, makeRow(session: makeSession(id: "eq", latestReplyAuthorName: "Alice")))
    }
}
