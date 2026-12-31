import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// The Waiting on You screen: which items it can answer, in what order, what each answer
/// sends, and when it comes forward by itself.
/// Peter, 30 October 2026: "a unified question-answer center that pulls together everything
/// that is waiting on me", answered "without having to drill into all the chats".
@MainActor
final class WaitingOnYouTests: XCTestCase {
    /// As the server lists them for the owner of the chats: a permission request, a question
    /// with several choices, one with values and typed words, one with a date, one with only
    /// its words (a table to choose from), a mention and a macOS question on a Mac.
    private let listed = """
    [{"chatId":"cli_review","questionId":"owner_browser_access_1","title":"Review","question":"George asked to read files.",
      "blocking":1,"createdAt":5,"expiresAt":null,"kind":"question","answerPolicy":"owner","header":"Folder access",
      "machineId":"studio","threadId":"owner-approval-owner_browser_access_1","actionId":"owner-approval-action-owner_browser_access_1",
      "options":[{"label":"Allow once"},{"label":"Don't allow"}]},
     {"chatId":"cli_release","questionId":"cli_ask_user_t_0","title":"Release","question":"Which checks?","blocking":1,"createdAt":2,
      "expiresAt":null,"kind":"question","threadId":"cli-question-t-0","actionId":"cli-action-t-0","machineId":"studio",
      "multiSelect":true,"recipients":["Peter Maude","Sam Rivers"],"options":[{"label":"Unit tests"},{"label":"Phone/install","value":"phone"}]},
     {"chatId":"cli_site","questionId":"ask_colour","title":"Site","question":"Which colour?","blocking":1,"createdAt":3,
      "expiresAt":null,"kind":"question","threadId":"t","actionId":"a","machineId":"studio","allowsText":true,
      "options":[{"label":"Navy","value":"navy-1"},{"label":"Teal"}]},
     {"chatId":"cli_rota","questionId":"ask_date","title":"Rota","question":"Start?","blocking":1,"createdAt":4,
      "expiresAt":null,"kind":"question","threadId":"t2","actionId":"a2","dateInput":{"includeTime":true,"minDate":"2026-10-30"}},
     {"chatId":"cli_clean","questionId":"ask_table","title":"Clean-up","question":"Which rows?","blocking":1,"createdAt":1,
      "expiresAt":null,"kind":"question"},
     {"chatId":"cli_design","questionId":"msg_1","title":"Design","question":"Look at this?","blocking":0,"createdAt":0,
      "expiresAt":null,"kind":"mention","fromName":"Sam"},
     {"chatId":"mac-dialog:studio","questionId":"tcc_1","title":"Studio","question":"Allow access to Documents?","blocking":1,
      "createdAt":6,"expiresAt":null,"kind":"question"}]
    """

    private func items() throws -> [PendingAgentQuestion] {
        try JSONDecoder().decode([PendingAgentQuestion].self, from: Data(listed.utf8))
    }

    func testWhatCanBeAnsweredOnTheScreen() throws {
        let byId = Dictionary(uniqueKeysWithValues: try items().map { ($0.questionId, $0) })
        XCTAssertTrue(byId["owner_browser_access_1"]!.isAnswerableHere)
        XCTAssertTrue(byId["cli_ask_user_t_0"]!.isAnswerableHere)
        XCTAssertEqual(byId["cli_ask_user_t_0"]!.recipients, ["Peter Maude", "Sam Rivers"])
        XCTAssertTrue(byId["ask_colour"]!.isAnswerableHere)
        XCTAssertTrue(byId["ask_date"]!.isAnswerableHere, "A date alone is enough")
        XCTAssertFalse(byId["ask_table"]!.isAnswerableHere, "Only its words came: it is answered in its chat")
        XCTAssertFalse(byId["msg_1"]!.isAnswerableHere, "A mention is read, not answered")
        XCTAssertTrue(byId["tcc_1"]!.isMacDialog)
        XCTAssertFalse(byId["tcc_1"]!.isAnswerableHere, "macOS's own question is pressed on the Mac's screen")
        // A signed-out Mac host card (`mac-signin:<machineId>`) has its own one-tap Sign In button.
        let macSignIn = PendingAgentQuestion(
            chatId: "mac-signin:machine-studio", questionId: "ripul-signin-1", title: "Studio",
            question: "Studio is signed out of Ripul.", blocking: 1, createdAt: 7, expiresAt: nil
        )
        XCTAssertTrue(macSignIn.isMacSignIn)
        XCTAssertEqual(macSignIn.macSignInMachineId, "machine-studio")
        XCTAssertFalse(macSignIn.isAnswerableHere)
        XCTAssertFalse(macSignIn.agentMovedOn())
        var arrivals = QuestionArrivals()
        _ = arrivals.take([], isViewing: { _ in false })
        XCTAssertNil(arrivals.take([macSignIn], isViewing: { _ in false }), "mac-signin uses broughtForward, not QuestionArrivals")
        // A question with a form but no ids to route the answer is answered in its chat.
        var stray = byId["ask_colour"]!
        stray.threadId = nil
        XCTAssertFalse(stray.isAnswerableHere)
    }

    func testEachAnswerIsWhatTheCardInTheChatSends() throws {
        let byId = Dictionary(uniqueKeysWithValues: try items().map { ($0.questionId, $0) })
        XCTAssertEqual(WaitingOnYouRules.answer(choosing: [0], of: byId["ask_colour"]!), "navy-1", "A choice's value, when it has one")
        XCTAssertEqual(WaitingOnYouRules.answer(choosing: [1], of: byId["ask_colour"]!), "Teal")
        XCTAssertEqual(WaitingOnYouRules.answer(choosing: [1, 0], of: byId["cli_ask_user_t_0"]!), #"["Unit tests","phone"]"#)
        XCTAssertNil(WaitingOnYouRules.answer(choosing: [], of: byId["cli_ask_user_t_0"]!))
        XCTAssertNil(WaitingOnYouRules.answer(choosing: [7], of: byId["ask_colour"]!))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 14, minute: 5))!
        XCTAssertEqual(WaitingOnYouRules.dateAnswer(date, includeTime: true, calendar: calendar), "2026-10-30T14:05")
        XCTAssertEqual(WaitingOnYouRules.dateAnswer(date, includeTime: false, calendar: calendar), "2026-10-30")
        XCTAssertEqual(WaitingOnYouRules.date("2026-10-30T14:05", calendar: calendar), date)
        XCTAssertNil(WaitingOnYouRules.date("soon", calendar: calendar))
    }

    /// Peter, 30 October 2026: "The cards should start with newest to oldest, newest first".
    func testTheNewestComesFirstWhateverItsKind() throws {
        let order = WaitingOnYouRules.ordered(try items()).map(\.questionId)
        XCTAssertEqual(order, ["tcc_1", "owner_browser_access_1", "ask_date", "ask_colour", "cli_ask_user_t_0", "ask_table", "msg_1"])
    }

    /// Peter, 30 October 2026: "What about questions that have timed out and the agent has moved on then?"
    func testACardSaysWhenTheAgentHasMovedOn() throws {
        let now = Date()
        let byId = Dictionary(uniqueKeysWithValues: try items().map { ($0.questionId, $0) })
        func asked(_ id: String, minutesAgo: Double, blocking: Int = 1) -> PendingAgentQuestion {
            var item = byId[id]!
            item = PendingAgentQuestion(chatId: item.chatId, questionId: item.questionId, title: item.title, question: item.question,
                blocking: blocking, createdAt: now.timeIntervalSince1970 * 1000 - minutesAgo * 60_000, expiresAt: nil)
            item.answerPolicy = byId[id]!.answerPolicy
            item.kind = byId[id]!.kind
            return item
        }
        // CLI question calls hand back after a few minutes; the card stays open for a late answer.
        XCTAssertFalse(asked("cli_ask_user_t_0", minutesAgo: 1).agentMovedOn(now: now))
        XCTAssertTrue(asked("cli_ask_user_t_0", minutesAgo: 10).agentMovedOn(now: now))
        let mcpInteraction = PendingAgentQuestion(
            chatId: "cli_release", questionId: "cli_interaction_1_question_0", title: "Release", question: "Which spot?",
            blocking: 1, createdAt: now.timeIntervalSince1970 * 1000 - 10 * 60_000, expiresAt: nil
        )
        XCTAssertTrue(mcpInteraction.agentMovedOn(now: now))
        XCTAssertTrue(asked("owner_browser_access_1", minutesAgo: 10).agentMovedOn(now: now))
        // A question the agent never stopped for; one an agent in a page still waits on; a person's mention.
        XCTAssertTrue(asked("ask_colour", minutesAgo: 1, blocking: 0).agentMovedOn(now: now))
        XCTAssertFalse(asked("ask_colour", minutesAgo: 600).agentMovedOn(now: now))
        XCTAssertFalse(asked("msg_1", minutesAgo: 600, blocking: 0).agentMovedOn(now: now))
    }

    func testItComesForwardOnOpeningAndAfterAWhileAway() {
        let now = Date()
        XCTAssertTrue(WaitingOnYouRules.comesForward(launch: true, awaySince: nil, now: now, showOnOpen: true, awayMinutes: 5))
        XCTAssertFalse(WaitingOnYouRules.comesForward(launch: true, awaySince: nil, now: now, showOnOpen: false, awayMinutes: 5))
        XCTAssertFalse(WaitingOnYouRules.comesForward(launch: false, awaySince: now.addingTimeInterval(-120), now: now, showOnOpen: true, awayMinutes: 5),
                       "Two minutes away is not a gap")
        XCTAssertTrue(WaitingOnYouRules.comesForward(launch: false, awaySince: now.addingTimeInterval(-301), now: now, showOnOpen: true, awayMinutes: 5))
        XCTAssertTrue(WaitingOnYouRules.comesForward(launch: false, awaySince: now.addingTimeInterval(-2), now: now, showOnOpen: true, awayMinutes: 0),
                      "Any Time: every return")
        XCTAssertFalse(WaitingOnYouRules.comesForward(launch: false, awaySince: nil, now: now, showOnOpen: true, awayMinutes: 0),
                       "Never away: nothing to come back from")
    }

    func testAutomaticButtonDoesNotOpenCardsUntilTappedAndReturnsAfterClosing() {
        let centre = WaitingOnYouCentre()
        centre.offer(focusing: "first", asButton: true)
        XCTAssertTrue(centre.offersButton)
        XCTAssertFalse(centre.isPresented, "A new question must not interrupt the current screen")
        XCTAssertEqual(centre.openings, 0)

        centre.offer(focusing: "newest", asButton: true)
        XCTAssertEqual(centre.focusId, "newest")
        XCTAssertEqual(centre.openings, 0, "Several arrivals update the button without opening cards")

        // The FAB uses the offered focus, including when another question arrived meanwhile.
        centre.open(focusing: centre.focusId)
        XCTAssertTrue(centre.isPresented)
        XCTAssertEqual(centre.focusId, "newest")
        XCTAssertEqual(centre.openings, 1)
        centre.close()
        XCTAssertFalse(centre.isPresented)
        XCTAssertTrue(centre.offersButton, "Putting cards away must leave the unanswered items reachable")

        centre.clearButton()
        XCTAssertFalse(centre.offersButton, "Nothing waiting, signing out or disabling the setting removes the button")
        XCTAssertFalse(centre.isPresented, "Removing the button never opens a card")
    }

    /// Peter, 23 November 2026: a question asked in the chat on screen waited on him, never came forward, and so the
    /// button never showed. The button now stands for whatever waits, wherever it was asked.
    func testTheButtonShowsWhateverWaitsEvenAQuestionInTheChatOnScreen() {
        XCTAssertTrue(WaitingOnYouRules.showsButton(enabled: true, waiting: 1, presented: false))
        XCTAssertFalse(WaitingOnYouRules.showsButton(enabled: true, waiting: 0, presented: false), "nothing waits: no button")
        XCTAssertFalse(WaitingOnYouRules.showsButton(enabled: true, waiting: 2, presented: true), "the cards are up")
        XCTAssertFalse(WaitingOnYouRules.showsButton(enabled: false, waiting: 2, presented: false), "the setting is off")
        // Offering it chooses no card, and keeps the card an earlier arrival chose.
        let centre = WaitingOnYouCentre()
        centre.offer(focusing: "newest", asButton: true)
        centre.offerButton()
        XCTAssertEqual(centre.focusId, "newest")
        XCTAssertEqual(centre.openings, 0, "offering the button never opens the cards")
        let quiet = WaitingOnYouCentre()
        quiet.offerButton()
        XCTAssertTrue(quiet.offersButton)
        XCTAssertNil(quiet.focusId)
    }

    func testFullCardPreferenceAndExplicitNotificationTapsStillOpenImmediately() {
        let centre = WaitingOnYouCentre()
        centre.offer(focusing: "question", asButton: false)
        XCTAssertTrue(centre.isPresented)
        XCTAssertFalse(centre.offersButton)
        XCTAssertEqual(centre.focusId, "question")
        centre.close()

        centre.offer(focusing: "deferred", asButton: true)
        // A notification or the Agents question chip calls open, never offer.
        centre.open(focusing: "notification")
        XCTAssertTrue(centre.isPresented)
        XCTAssertEqual(centre.focusId, "notification")
        XCTAssertEqual(centre.openings, 2)
    }

    /// Peter, 4 November 2026: "if I'm in another chat and there's a pending question, I'm not gonna see it".
    func testAQuestionArrivingFromAnotherChatComesForward() throws {
        let listed = try items()
        func asked(_ id: String, in chat: String, at createdAt: Double) -> PendingAgentQuestion {
            var item = PendingAgentQuestion(chatId: chat, questionId: id, title: "New", question: "Which one?",
                blocking: 1, createdAt: createdAt, expiresAt: nil)
            item.kind = "question"
            return item
        }
        var arrivals = QuestionArrivals()
        XCTAssertNil(arrivals.take(listed, isViewing: { _ in false }), "What waits at opening is the opening rule's")
        XCTAssertNil(arrivals.take(listed, isViewing: { _ in false }), "Nothing new")
        // Two arrive at once: the newest comes first. One answered only in its chat comes forward too.
        let site = asked("ask_new_site", in: "cli_site", at: 10)
        let clean = asked("ask_new_clean", in: "cli_clean", at: 11)
        XCTAssertEqual(arrivals.take(listed + [site, clean], isViewing: { _ in false })?.questionId, "ask_new_clean")
        XCTAssertNil(arrivals.take(listed + [site, clean], isViewing: { _ in false }), "Each comes forward once")
        // Asked in the chat on screen: seen there, and not brought forward when the person leaves that chat.
        let release = asked("ask_new_release", in: "cli_release", at: 12)
        XCTAssertNil(arrivals.take(listed + [release], isViewing: { $0 == "cli_release" }))
        XCTAssertNil(arrivals.take(listed + [release], isViewing: { _ in false }))
        // A mention, a permission request and a macOS question are not this rule's.
        var mention = asked("msg_new", in: "cli_design", at: 13)
        mention.kind = "mention"
        var permission = asked("owner_browser_access_new", in: "cli_review", at: 14)
        permission.answerPolicy = "owner"
        let dialog = asked("tcc_new", in: "mac-dialog:studio", at: 15)
        XCTAssertNil(arrivals.take(listed + [mention, permission, dialog], isViewing: { _ in false }))
    }

    func testAnAnsweredQuestionGoesAndAClearedOneStaysAnsweredNowhere() throws {
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: "io.ripul.tests.waiting.\(UUID().uuidString)")!)
        store.configure(accountId: "owner", tokenProvider: { nil })
        store.replace(try items())
        let colour = store.waiting.first { $0.questionId == "ask_colour" }!
        store.settle(colour)
        XCTAssertFalse(store.waiting.contains(colour))
        // Clearing a question from the list never answers it, and a permission request is cleared only by an answer.
        let permission = store.waiting.first(where: \.isPermission)!
        store.dismiss(permission)
        XCTAssertTrue(store.waiting.contains(permission))
        let table = store.waiting.first { $0.questionId == "ask_table" }!
        store.dismiss(table)
        XCTAssertFalse(store.waiting.contains(table))
        // A macOS dialog question can also be dismissed permanently from its card.
        let macDialog = store.waiting.first { $0.questionId == "tcc_1" }!
        store.dismiss(macDialog)
        XCTAssertFalse(store.waiting.contains(macDialog))
    }

    /// A macOS question was answered from its card and the Mac wouldn't lock again: the Mac takes the question off the list
    /// at once, and the card still has that to say.
    func testACardWithSomethingLeftToSayStaysAfterItsQuestionHasClosed() throws {
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: "io.ripul.tests.waiting.\(UUID().uuidString)")!)
        store.configure(accountId: "owner", tokenProvider: { nil })
        let all = try items()
        store.replace(all)
        let macDialog = store.waiting.first { $0.questionId == "tcc_1" }!
        let count = store.waitingCount
        store.hold(macDialog)
        store.hold(macDialog)
        XCTAssertEqual(store.waiting.filter { $0.id == macDialog.id }.count, 1, "Never shown twice")
        XCTAssertEqual(store.waitingCount, count)
        store.replace(all.filter { $0.id != macDialog.id })
        XCTAssertTrue(store.waiting.contains(macDialog), "Its card stays to be read")
        XCTAssertEqual(store.waitingCount, count)
        store.settle(macDialog)
        XCTAssertFalse(store.waiting.contains(macDialog), "Until the person has done with it")
        XCTAssertEqual(store.waitingCount, count - 1)
        store.hold(macDialog)
        store.configure(accountId: "somebody-else", tokenProvider: { nil })
        XCTAssertTrue(store.waiting.isEmpty, "Another account never sees it")
    }

    /// Peter, 23 November 2026: a question its agent withdrew "still needs to be surfaced to end users". The server lists
    /// it under `withdrawn` with the agent's reason; it keeps the id it had while it waited, and stays gone once dismissed.
    func testAWithdrawnQuestionIsShownWithItsReasonUntilDismissed() throws {
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: "io.ripul.tests.waiting.\(UUID().uuidString)")!)
        let listed = try JSONDecoder().decode([WithdrawnAgentQuestion].self, from: Data("""
        [{"chatId":"cli_release","questionId":"cli_ask_user_t_0","title":"Release","question":"Which checks?",
          "reason":"Settled under your rule: run them all","withdrawnAt":1700000000000,"project":"wac v3"},
         {"chatId":"cli_site","questionId":"ask_colour","title":"Site","question":"Which colour?","reason":null,"withdrawnAt":1700000001000}]
        """.utf8))
        let waiting = try items().first { $0.questionId == "cli_ask_user_t_0" }!
        XCTAssertEqual(listed[0].id, waiting.id, "the card on screen turns into the withdrawn one in place")
        XCTAssertEqual(listed[0].reason, "Settled under your rule: run them all")
        XCTAssertEqual(listed[0].project, "wac v3")
        XCTAssertNil(listed[1].reason)
        store.receiveWithdrawn(listed)
        XCTAssertEqual(store.withdrawn.map(\.questionId), ["cli_ask_user_t_0", "ask_colour"])
        XCTAssertEqual(store.waitingCount, 0, "a withdrawn question is never counted as waiting")
        store.dismissWithdrawn(listed[0])
        XCTAssertEqual(store.withdrawn.map(\.questionId), ["ask_colour"])
        // Listed again before the server has the dismissal: it stays gone here.
        store.receiveWithdrawn(listed)
        XCTAssertEqual(store.withdrawn.map(\.questionId), ["ask_colour"])
        // Once the server no longer lists it, nothing is held for it.
        store.receiveWithdrawn([listed[1]])
        store.receiveWithdrawn(listed)
        XCTAssertEqual(store.withdrawn.map(\.questionId), ["cli_ask_user_t_0", "ask_colour"])
    }

    /// A reply from a server older than 23 November 2026 has no `withdrawn`, and still decodes.
    func testAReplyWithoutWithdrawnStillDecodes() throws {
        struct Reply: Decodable { let questions: [PendingAgentQuestion]; let withdrawn: [WithdrawnAgentQuestion]? }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(#"{"questions":[]}"#.utf8))
        XCTAssertNil(reply.withdrawn)
    }

    /// Peter, 24 November 2026: "answering a question in the ux needs to be tow steps (even for a multi choice)", and
    /// D10 in Projects: a card its agent marked as a decision says so.
    func testAQuestionIsConfirmedBeforeItIsSentAndADecisionSaysWhereItIsKept() throws {
        let byId = Dictionary(uniqueKeysWithValues: try items().map { ($0.questionId, $0) })
        XCTAssertTrue(byId["ask_colour"]!.confirmsAnswer)
        XCTAssertTrue(byId["cli_ask_user_t_0"]!.confirmsAnswer, "Several choices too")
        XCTAssertFalse(byId["owner_browser_access_1"]!.confirmsAnswer, "A permission request stays one tap")
        XCTAssertNil(byId["ask_colour"]!.decision)
        let marked = try JSONDecoder().decode(PendingAgentQuestion.self, from: Data("""
        {"chatId":"cli_release","questionId":"cli_ask_user_d_0","title":"Release","question":"Ship the fix in 3.1?","blocking":1,
         "createdAt":7,"expiresAt":null,"kind":"question","threadId":"t3","actionId":"a3","project":"wac 3.1",
         "decision":{"level":"release","title":"Pay-in-advance fix in 3.1","context":"Whether it waits for 3.2."},
         "options":[{"label":"In 3.1"},{"label":"Wait for 3.2"}]}
        """.utf8))
        XCTAssertEqual(marked.decision?.levelName, "Release call")
        XCTAssertEqual(marked.decision?.keptNote(project: marked.project), "Kept as a release call in wac 3.1: Pay-in-advance fix in 3.1")
        XCTAssertEqual(PendingQuestionDecision(level: "strategic").keptNote(project: nil),
                       "Kept as a strategic decision in the project's decision log.")
        XCTAssertEqual(PendingQuestionDecision(level: "working", title: "Cache layout").levelName, "Working ruling")
    }

    func testAPushKeepsHowTheListSaidToAnswer() throws {
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: "io.ripul.tests.waiting.\(UUID().uuidString)")!)
        store.configure(accountId: "owner", tokenProvider: { nil })
        store.replace(try items())
        XCTAssertTrue(store.receivePush([
            "userId": "owner", "type": "agentQuestion", "chatId": "cli_release", "questionId": "cli_ask_user_t_0",
            "title": "Release", "createdAt": 2.0, "expiresAt": Date().timeIntervalSince1970 * 1000 + 60_000,
            "aps": ["alert": ["title": "Release · Waiting for your answer", "body": "Which checks?"]],
        ]))
        let pushed = store.waiting.first { $0.questionId == "cli_ask_user_t_0" }!
        XCTAssertEqual(pushed.multiSelect, true)
        XCTAssertEqual(pushed.options?.last?.answer, "phone")
        XCTAssertTrue(pushed.isAnswerableHere)
        // A decision's mark and project are not lost to a push either.
        var marked = try items().first { $0.questionId == "ask_colour" }!
        marked.decision = PendingQuestionDecision(level: "release", title: "Header colour")
        marked.project = "Website"
        store.replace(try items().filter { $0.questionId != "ask_colour" } + [marked])
        XCTAssertTrue(store.receivePush([
            "userId": "owner", "type": "agentQuestion", "chatId": "cli_site", "questionId": "ask_colour",
            "title": "Site", "createdAt": 3.0, "expiresAt": Date().timeIntervalSince1970 * 1000 + 60_000,
            "aps": ["alert": ["title": "Site · Waiting for your answer", "body": "Which colour?"]],
        ]))
        let repushed = store.waiting.first { $0.questionId == "ask_colour" }!
        XCTAssertEqual(repushed.decision?.title, "Header colour")
        XCTAssertEqual(repushed.project, "Website")
        // A late-arriving APNs push with a truncated alert body does not overwrite the full question text.
        let fullNarrative = String(repeating: "Detailed explanation about old payslips. ", count: 20) + "Which do you want?"
        var longItem = PendingAgentQuestion(chatId: "cli_long", questionId: "ask_long", title: "3.1 coordinator",
                                            question: fullNarrative, blocking: 1, createdAt: 4.0, expiresAt: nil)
        longItem.options = [PendingQuestionOption(label: "Keep as-is", description: nil)]
        longItem.discussionThreadId = "thr_123"
        longItem.discussionMessageCount = 3
        store.replace([longItem])
        XCTAssertTrue(store.receivePush([
            "userId": "owner", "type": "agentQuestion", "chatId": "cli_long", "questionId": "ask_long",
            "title": "3.1 coordinator", "createdAt": 4.0, "expiresAt": Date().timeIntervalSince1970 * 1000 + 60_000,
            "aps": ["alert": ["title": "3.1 coordinator · Waiting for your answer", "body": String(fullNarrative.prefix(499)) + "…"]],
        ]))
        let afterPush = store.waiting.first { $0.questionId == "ask_long" }!
        XCTAssertEqual(afterPush.question, fullNarrative)
        XCTAssertEqual(afterPush.discussionThreadId, "thr_123")
        XCTAssertEqual(afterPush.discussionMessageCount, 3)
    }

    func testReplyInChatCtaStaysQuietOnArrivalSurvivesPeekAndClearsOnReply() throws {
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: "io.ripul.tests.waiting.replycta.\(UUID().uuidString)")!)
        store.configure(accountId: "owner", tokenProvider: { nil })
        let replyCta = try JSONDecoder().decode(PendingAgentQuestion.self, from: Data("""
        {"chatId":"cli_arch","questionId":"reply_cta_1","title":"Architecture chat",
         "question":"Where do you want to draw that line?","blocking":0,"createdAt":20,
         "expiresAt":null,"kind":"reply","header":"Reply in chat","machineId":"studio",
         "messageId":"req_42_completion","messageTs":19}
        """.utf8))
        XCTAssertTrue(replyCta.isReplyCta)
        XCTAssertTrue(replyCta.canReplyInCard)
        XCTAssertEqual(replyCta.anchorCorrelationId, "req_42_completion")
        XCTAssertEqual(replyCta.anchorTimestamp, 19)
        XCTAssertFalse(replyCta.isMention)
        XCTAssertFalse(replyCta.isPermission)
        XCTAssertFalse(replyCta.isAnswerableHere)
        XCTAssertFalse(replyCta.canDiscuss)
        XCTAssertFalse(replyCta.agentMovedOn())

        // Legacy reply CTA without messageId omits synthetic reply_cta_* from anchorCorrelationId and falls back to createdAt.
        let legacyReplyCta = try JSONDecoder().decode(PendingAgentQuestion.self, from: Data("""
        {"chatId":"cli_arch","questionId":"reply_cta_legacy","title":"Architecture chat",
         "question":"Thoughts?","blocking":0,"createdAt":500,"expiresAt":null,"kind":"reply"}
        """.utf8))
        XCTAssertNil(legacyReplyCta.anchorCorrelationId)
        XCTAssertEqual(legacyReplyCta.anchorTimestamp, 500)
        XCTAssertFalse(legacyReplyCta.canReplyInCard, "Needs owning Mac id to reply in-card")

        var arrivals = QuestionArrivals()
        _ = arrivals.take([], isViewing: { _ in false })
        XCTAssertNil(arrivals.take([replyCta], isViewing: { _ in false }), "Reply CTAs do not hijack another chat on arrival")

        store.replace([replyCta])
        XCTAssertTrue(store.hasMentions)
        XCTAssertEqual(store.waitingCount, 1)

        // Opening the chat clears @mentions, but a Reply-in-Chat CTA survives a peek until the person replies.
        store.clearMentions(anyOf: ["cli_arch"])
        XCTAssertEqual(store.waitingCount, 1)

        // Sending a reply in that chat clears the CTA immediately.
        store.clearReplyCtas(anyOf: ["arch"])
        XCTAssertEqual(store.waitingCount, 0)

        // Incoming APNs push preserves kind == "reply" and message anchor metadata.
        XCTAssertTrue(store.receivePush([
            "userId": "owner", "type": "agentQuestion", "kind": "reply", "chatId": "cli_arch",
            "questionId": "reply_cta_2", "title": "Architecture chat", "createdAt": 21.0,
            "messageId": "req_43_completion", "messageTs": 20.5,
            "expiresAt": Date().timeIntervalSince1970 * 1000 + 60_000,
            "aps": ["alert": ["title": "Architecture chat · Reply in chat", "body": "How does that sit with you?"]],
        ]))
        let pushed = store.waiting.first { $0.questionId == "reply_cta_2" }!
        XCTAssertTrue(pushed.isReplyCta)
        XCTAssertFalse(pushed.isAnswerableHere)
        XCTAssertEqual(pushed.anchorCorrelationId, "req_43_completion")
        XCTAssertEqual(pushed.anchorTimestamp, 20.5)
    }

    func testDismissAllClearableClearsQuestionsRepliesMentionsAndWithdrawnWhileKeepingPermissionsAndUsingBatchEndpoint() async throws {
        let suite = "io.ripul.tests.waiting.clearall.\(UUID().uuidString)"
        let store = PendingQuestionStore(defaults: UserDefaults(suiteName: suite)!)
        store.configure(accountId: "owner", tokenProvider: { "tok" })

        var perm = PendingAgentQuestion(chatId: "cli_perm", questionId: "owner_browser_access_1", title: "Folder",
                                        question: "Allow folder access?", blocking: 1, createdAt: 100, expiresAt: nil)
        perm.answerPolicy = "owner"
        perm.options = [PendingQuestionOption(label: "Allow once", description: nil)]
        let q1 = PendingAgentQuestion(chatId: "cli_1", questionId: "q_1", title: "Chat 1",
                                      question: "Option A or B?", blocking: 1, createdAt: 200, expiresAt: nil)
        var reply = PendingAgentQuestion(chatId: "cli_2", questionId: "reply_cta_9", title: "Chat 2",
                                         question: "Continue?", blocking: 0, createdAt: 300, expiresAt: nil)
        reply.kind = "reply"
        reply.machineId = "studio"
        var mention = PendingAgentQuestion(chatId: "cli_3", questionId: "msg_1", title: "Chat 3",
                                           question: "@owner look", blocking: 0, createdAt: 400, expiresAt: nil)
        mention.kind = "mention"
        let withdrawn = WithdrawnAgentQuestion(chatId: "cli_4", questionId: "q_old", title: "Chat 4",
                                               question: "Old?", reason: "Settled", withdrawnAt: 500)

        store.replace([perm, q1, reply, mention])
        store.receiveWithdrawn([withdrawn])
        XCTAssertEqual(store.clearableCount, 4, "3 non-permission waiting items + 1 withdrawn")

        final class Recorder: @unchecked Sendable {
            var posts: [[String: Any]] = []
            var batchStatus = 200
        }
        let recorder = Recorder()
        let prevTransport = PendingQuestionStore.standaloneApiTransport
        defer { PendingQuestionStore.standaloneApiTransport = prevTransport }
        PendingQuestionStore.standaloneApiTransport = { method, path, _, body in
            if method == "POST", path == "/v1/notifications/questions", let body,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                recorder.posts.append(json)
                if json["batchClose"] != nil || json["batchDismissWithdrawn"] != nil {
                    return (recorder.batchStatus, Data("{\"success\":true}".utf8))
                }
                return (200, Data("{\"success\":true}".utf8))
            }
            if method == "GET", path == "/v1/notifications/questions" {
                let remaining = try? JSONEncoder().encode(["questions": [perm]])
                return (200, remaining ?? Data("{\"questions\":[]}".utf8))
            }
            return (404, Data())
        }

        store.dismissAllClearable()
        XCTAssertEqual(store.waiting.map(\.questionId), ["owner_browser_access_1"], "Permission request remains")
        XCTAssertEqual(store.withdrawn, [])
        XCTAssertEqual(store.clearableCount, 0)

        // Flush the batch dismissal through refresh().
        let ok = await store.refresh()
        XCTAssertTrue(ok)
        XCTAssertEqual(recorder.posts.count, 1, "All dismissals sent in a single batch request")
        let batchClose = recorder.posts[0]["batchClose"] as? [[String: String]] ?? []
        let batchWithdrawn = recorder.posts[0]["batchDismissWithdrawn"] as? [[String: String]] ?? []
        XCTAssertEqual(Set(batchClose.compactMap { $0["questionId"] }), Set(["q_1", "reply_cta_9", "msg_1"]))
        XCTAssertEqual(batchWithdrawn.compactMap { $0["questionId"] }, ["q_old"])
        XCTAssertEqual(store.waiting.map(\.questionId), ["owner_browser_access_1"])
    }
}
