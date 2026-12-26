import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Waiting on You's list view (Peter, 23 November 2026): every question, open, answered and withdrawn, searched and
/// filtered, read from GET /v1/notifications/questions/history a page at a time.
@MainActor
final class QuestionListTests: XCTestCase {
    /// As the server returns it (questionHistory.ts): one of each state, a permission request, one asked of this
    /// account in someone else's chat, and the account's project names.
    private let reply = """
    {"questions":[
      {"chatId":"cli_release","questionId":"cli_ask_user_t_0","title":"Release","question":"Submit 3.0.0?","state":"open",
       "askedAt":1700000005000,"header":"Ship","options":["Yes","No"],"project":"wac v3","machineId":"studio"},
      {"chatId":"cli_site","questionId":"ask_colour","title":"Site","question":"Which colour?","state":"answered",
       "askedAt":1700000004000,"closedAt":1700000004500,"answer":"Purple","answeredBy":"Peter Maude","answeredAt":1700000004400},
      {"chatId":"cli_sim","questionId":"cli_ask_user_s_0","title":"Sim","question":"Borrow a simulator?","state":"withdrawn",
       "askedAt":1700000003000,"closedAt":1700000003100,"reason":"A standing rule allows simulators"},
      {"chatId":"cli_old","questionId":"q_old","title":"Old","question":"Keep going?","state":"closed","askedAt":1700000002000},
      {"chatId":"cli_review","questionId":"owner_browser_access_1","title":"Review","question":"Read files?","state":"open",
       "askedAt":1700000001000,"permission":true},
      {"chatId":"cli_theirs","questionId":"q_theirs","title":"George's chat","question":"Which build?","state":"answered",
       "askedAt":1700000000000,"answer":"RC4","answeredBy":"You","askedOfYou":true}],
     "projects":["site","wac v3"],"next":1700000000000}
    """

    private func page() throws -> QuestionHistoryPage {
        try JSONDecoder().decode(QuestionHistoryPage.self, from: Data(reply.utf8))
    }

    func testTheServersPageDecodesWithEachQuestionsState() throws {
        let page = try page()
        XCTAssertEqual(page.questions.map(\.stateLabel), ["Waiting on you", "Answered", "Withdrawn", "Closed", "Waiting for permission", "Answered"])
        XCTAssertEqual(page.projects, ["site", "wac v3"])
        XCTAssertEqual(page.next, 1700000000000)
        let open = page.questions[0]
        XCTAssertEqual(open.id, "cli_release:cli_ask_user_t_0", "an open one is the card with the same id")
        XCTAssertTrue(open.isOpen)
        XCTAssertEqual(open.options, ["Yes", "No"])
        XCTAssertEqual(page.questions[2].reason, "A standing rule allows simulators")
        XCTAssertEqual(page.questions[5].askedOfYou, true)
        XCTAssertNil(page.questions[5].options)
        // The last page has no `next`.
        let last = try JSONDecoder().decode(QuestionHistoryPage.self, from: Data(#"{"questions":[],"projects":[]}"#.utf8))
        XCTAssertNil(last.next)
    }

    /// A question in the account's own chat asked of others is waiting on them, not on this account (the cards list
    /// only those): the server names them (23 November 2026).
    func testAQuestionAskedOfOthersSaysWhoItWaitsOn() throws {
        let json = """
        {"questions":[
          {"chatId":"c","questionId":"one","title":"B2B","question":"Holiday first?","state":"open","askedAt":1,"waitingOn":["Sam Rivers"],"recipients":["Sam Rivers"]},
          {"chatId":"c","questionId":"two","title":"B2B","question":"Ship it?","state":"open","askedAt":2,"waitingOn":["Sam Rivers","Eden Heath"],"recipients":["Sam Rivers","Eden Heath"]},
          {"chatId":"c","questionId":"shared","title":"B2B","question":"Agree?","state":"open","askedAt":3,"recipients":["Peter Maude","Sam Rivers"]},
          {"chatId":"c","questionId":"three","title":"B2B","question":"Done?","state":"answered","askedAt":4,"recipients":["Sam Rivers"],"answeredBy":"Peter Maude"}],
         "projects":[]}
        """
        let page = try JSONDecoder().decode(QuestionHistoryPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.questions[0].stateLabel, "Waiting on Sam Rivers")
        XCTAssertTrue(page.questions[1].stateLabel.hasPrefix("Waiting on Sam Rivers"))
        XCTAssertTrue(page.questions[1].stateLabel.hasSuffix("Eden Heath"))
        XCTAssertTrue(page.questions[0].isOpen, "still waiting, so the Waiting filter keeps it")
        XCTAssertTrue(page.questions[2].stateLabel.hasPrefix("Waiting on Peter Maude"))
        XCTAssertTrue(page.questions[2].stateLabel.hasSuffix("Sam Rivers"))
        XCTAssertEqual(page.questions[3].stateLabel, "Answered")
        XCTAssertEqual(page.questions[3].recipients, ["Sam Rivers"])
    }

    /// Peter, 23 November 2026: "an answer becomes a decision". Only an answered question in the account's own chat,
    /// filed under a project and not yet kept, offers it; a kept one shows its number and level.
    func testAnAnsweredQuestionInAProjectCanBecomeADecisionOnce() throws {
        let json = """
        {"questions":[
          {"chatId":"c","questionId":"kept","title":"Projects","question":"Way in?","state":"answered","askedAt":1,
           "answer":"Questions in More","project":"Projects","decision":{"id":"dec_1","number":3,"level":"strategic"}},
          {"chatId":"c","questionId":"keepable","title":"Projects","question":"First slice?","state":"answered","askedAt":2,
           "answer":"Build it","project":"Projects"},
          {"chatId":"c","questionId":"loose","title":"Other","question":"Install?","state":"answered","askedAt":3,"answer":"Yes"},
          {"chatId":"c","questionId":"open","title":"Projects","question":"Next?","state":"open","askedAt":4,"project":"Projects"},
          {"chatId":"t","questionId":"theirs","title":"George's","question":"Which?","state":"answered","askedAt":5,
           "answer":"RC4","project":"wac v3","askedOfYou":true}],
         "projects":["Projects"]}
        """
        let items = try JSONDecoder().decode(QuestionHistoryPage.self, from: Data(json.utf8)).questions
        XCTAssertEqual(items.map(\.canBecomeDecision), [false, true, false, false, false])
        XCTAssertEqual(items[0].decision?.number, 3)
        XCTAssertEqual(items[0].decision?.levelLabel, "Strategic")
    }

    func testADecisionDecodesAsTheServerSendsIt() throws {
        let json = """
        {"decisions":[{"id":"dec_1","projectId":"prj_1","projectName":"Projects","number":1,"level":"release",
          "title":"How should you reach the question list?","decision":"Questions in More",
          "optionsNotTaken":["Button always there","Leave it as is"],"reopenWhen":"If More fills up",
          "decidedBy":"Peter Maude","sourceChatId":"cli_x","sourceQuestionId":"q","state":"in_force","createdAt":1700000000000}]}
        """
        let decision = try XCTUnwrap(PendingQuestionStore.decodeDecisionsReply(Data(json.utf8))?.decisions.first)
        XCTAssertEqual(decision.levelLabel, "Release call")
        XCTAssertEqual(decision.optionsNotTaken, ["Button always there", "Leave it as is"])
        XCTAssertNil(PendingQuestionStore.decodeErrorReply(Data(json.utf8)))
        XCTAssertEqual(PendingQuestionStore.decodeErrorReply(Data(#"{"error":{"type":"error","message":"The question is in no project"}}"#.utf8)),
                       "The question is in no project")
    }

    func testTheListReadsAPageAtATimeAndKeepsTheFilterItWasAskedFor() async throws {
        let first = try page()
        let second = QuestionHistoryPage(questions: [first.questions[3], QuestionHistoryItem(chatId: "cli_more", questionId: "q_more",
            title: "More", question: "One more?", state: "closed", askedAt: 1699999999000)], projects: first.projects, next: nil)
        var asked: [(QuestionHistoryFilter, Double?)] = []
        let model = QuestionHistoryModel { filter, before in
            asked.append((filter, before))
            return before == nil ? first : second
        }
        let filter = QuestionHistoryFilter(state: nil, project: "wac v3", search: "build")
        await model.reload(filter)
        XCTAssertEqual(model.items.count, 6)
        XCTAssertTrue(model.hasMore)
        await model.loadMore()
        XCTAssertEqual(Array(model.items.map(\.questionId).suffix(2)), ["q_theirs", "q_more"],
                       "a question the next page repeats (q_old) is listed once")
        XCTAssertEqual(model.items.count, 7)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(asked.map(\.0), [filter, filter])
        XCTAssertEqual(asked.map(\.1), [nil, 1700000000000])
        await model.loadMore()
        XCTAssertEqual(asked.count, 2, "nothing more is read after the last page")
    }

    func testAFailedReadSaysSoAndKeepsWhatWasShown() async throws {
        let first = try page()
        var fail = false
        let model = QuestionHistoryModel { _, _ in fail ? nil : first }
        await model.reload(QuestionHistoryFilter())
        fail = true
        await model.reload(QuestionHistoryFilter(state: "answered"))
        XCTAssertTrue(model.failed)
        XCTAssertEqual(model.items.count, 6)
        XCTAssertFalse(model.loading)
        fail = false
        await model.reload(QuestionHistoryFilter())
        XCTAssertFalse(model.failed)
    }

    func testAReadForAnEarlierFilterThatAnswersLateIsDropped() async throws {
        let first = try page()
        let stale = QuestionHistoryPage(questions: [first.questions[3]], projects: [], next: nil)
        let model = QuestionHistoryModel { filter, _ in
            if filter.search == "slow" { try? await Task.sleep(for: .milliseconds(80)); return stale }
            return first
        }
        async let slow: Void = model.reload(QuestionHistoryFilter(search: "slow"))
        try await Task.sleep(for: .milliseconds(10))
        await model.reload(QuestionHistoryFilter(search: "fast"))
        await slow
        XCTAssertEqual(model.items.count, 6, "the slow read for the old words does not replace the new list")
    }
}
