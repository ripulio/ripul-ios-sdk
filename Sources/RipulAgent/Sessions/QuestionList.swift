import Foundation
import Observation
import SwiftUI

/// One question in the account's list, Waiting on You's list view: what it asked, what became of it, and where.
/// Peter, 23 November 2026: "an alternative list based ux for questions … with more meta-data to help reason over
/// and review answered questions, withdrawn questions", searchable and filtered, with the cards kept as they are.
/// The server reads it from the chat's own record (GET /v1/notifications/questions/history, questionHistory.ts).
public struct QuestionHistoryItem: Codable, Equatable, Identifiable, Sendable {
    public let chatId: String
    public let questionId: String
    /// The chat's title when it was asked.
    public let title: String
    public let question: String
    /// "open", "answered", "withdrawn" or "closed" (anything else: answered on a Mac, or nothing waits for it).
    public let state: String
    public let askedAt: Double
    public var closedAt: Double? = nil
    public var answer: String? = nil
    public var answeredBy: String? = nil
    public var answeredAt: Double? = nil
    /// The agent's reason, for a withdrawn question.
    public var reason: String? = nil
    public var header: String? = nil
    /// The choices' labels, for a question in the account's own chat.
    public var options: [String]? = nil
    public var project: String? = nil
    public var permission: Bool? = nil
    public var machineId: String? = nil
    public var amendedAt: Double? = nil
    /// In someone else's chat, asked of this account.
    public var askedOfYou: Bool? = nil
    /// Waiting, but on these people, not this account: a question in its own chat asked of others.
    public var waitingOn: [String]? = nil
    /// Display names of everyone this question was addressed to (preserved across all states).
    public var recipients: [String]? = nil
    /// The decision kept from its answer (ProjectDecisions.swift).
    public var decision: QuestionDecisionRef? = nil
    /// Sidebar discussion thread anchored to this question card, when one exists.
    public var discussionThreadId: String? = nil
    public var discussionMessageCount: Int? = nil
    /// An answered question in the account's own chat, filed under a project, can be kept as a decision.
    public var canBecomeDecision: Bool {
        state == "answered" && askedOfYou != true && project != nil && decision == nil
    }
    /// The id it has while it waits, so an open one in the list is the card in Waiting on You.
    public var id: String { chatId + ":" + questionId }
    public var isOpen: Bool { state == "open" }

    /// The words its state chip shows.
    public var stateLabel: String {
        switch state {
        case "open":
            if permission == true { return "Waiting for permission" }
            if let names = waitingOn, !names.isEmpty {
                return "Waiting on " + (ListFormatter.localizedString(byJoining: names))
            }
            if let names = recipients, names.count > 1 {
                return "Waiting on " + (ListFormatter.localizedString(byJoining: names))
            }
            return "Waiting on you"
        case "answered": return "Answered"
        case "withdrawn": return "Withdrawn"
        default: return "Closed"
        }
    }
}

/// A page of the list, and the project names the account's questions are filed under.
public struct QuestionHistoryPage: Decodable, Equatable, Sendable {
    public let questions: [QuestionHistoryItem]
    public let projects: [String]
    /// The `before` for the next page; nil on the last.
    public var next: Double? = nil
}

/// What the list is asked for.
public struct QuestionHistoryFilter: Equatable, Hashable, Sendable {
    /// nil for every state.
    public var state: String? = nil
    public var project: String? = nil
    public var search: String = ""
    public init(state: String? = nil, project: String? = nil, search: String = "") {
        self.state = state
        self.project = project
        self.search = search
    }
}

extension PendingQuestionStore {
    /// A page of the account's questions, open, answered and withdrawn, newest first; nil when it could not be read.
    public func questionHistory(_ filter: QuestionHistoryFilter, before: Double? = nil) async -> QuestionHistoryPage? {
        guard let token = historyToken() else { return nil }
        return await Self.fetchQuestionHistory(filter, before: before, token: token)
    }

    nonisolated static func fetchQuestionHistory(_ filter: QuestionHistoryFilter, before: Double?, token: String) async -> QuestionHistoryPage? {
        var items: [URLQueryItem] = []
        if let state = filter.state { items.append(URLQueryItem(name: "state", value: state)) }
        if let project = filter.project { items.append(URLQueryItem(name: "project", value: project)) }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty { items.append(URLQueryItem(name: "q", value: String(search.prefix(200)))) }
        if let before { items.append(URLQueryItem(name: "before", value: String(Int64(before)))) }
        if let transport = Self.standaloneApiTransport {
            var comps = URLComponents()
            comps.path = "/v1/notifications/questions/history"
            comps.queryItems = items.isEmpty ? nil : items
            guard let path = comps.string,
                  let (status, data) = await transport("GET", path, [:], nil),
                  status == 200 else { return nil }
            return decodeQuestionHistory(data)
        }
        guard var components = URLComponents(url: AgentConfiguration.defaultBaseURL
            .appendingPathComponent("api/v1/notifications/questions/history"), resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return decodeQuestionHistory(data)
    }

    nonisolated static func decodeQuestionHistory(_ data: Data) -> QuestionHistoryPage? {
        try? JSONDecoder().decode(QuestionHistoryPage.self, from: data)
    }
}

/// The list's questions as they are read, a page at a time. Read when the list appears and when its filter changes;
/// nothing is read in the background.
@MainActor @Observable
package final class QuestionHistoryModel {
    package private(set) var items: [QuestionHistoryItem] = []
    package private(set) var projects: [String] = []
    package private(set) var loading = false
    package private(set) var failed = false
    @ObservationIgnored private var next: Double?
    @ObservationIgnored private var filter = QuestionHistoryFilter()
    @ObservationIgnored private var generation = 0
    private let load: (QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?

    package init(load: @escaping (QuestionHistoryFilter, Double?) async -> QuestionHistoryPage? = { filter, before in
        await PendingQuestionStore.shared.questionHistory(filter, before: before)
    }) {
        self.load = load
    }

    package var hasMore: Bool { next != nil }

    /// The first page for this filter. A read started for an earlier filter is dropped when it answers.
    package func reload(_ filter: QuestionHistoryFilter) async {
        self.filter = filter
        generation &+= 1
        let mine = generation
        loading = true
        let page = await load(filter, nil)
        guard mine == generation else { return }
        loading = false
        guard let page else { failed = true; return }
        failed = false
        if page.questions != items { items = page.questions }
        if page.projects != projects { projects = page.projects }
        next = page.next
    }

    /// The next page, once, when the last row shows.
    package func loadMore() async {
        guard let before = next, !loading else { return }
        let mine = generation
        loading = true
        let page = await load(filter, before)
        guard mine == generation else { return }
        loading = false
        guard let page else { failed = true; return }
        failed = false
        let known = Set(items.map(\.id))
        items += page.questions.filter { !known.contains($0.id) }
        next = page.next
    }
}

#if os(iOS)
extension WaitingOnYouCentre {
    /// A question chosen in a list away from Waiting on You (the app's Questions screen): one still waiting on the
    /// person opens as its card, to be answered there; any other opens its chat at the question.
    public func openListed(_ item: QuestionHistoryItem) {
        let store = PendingQuestionStore.shared
        if item.isOpen, store.waiting.contains(where: { $0.id == item.id }) {
            open(focusing: item.id)
            return
        }
        if let artefactId = RipulArtefactLink.artefactId(fromReviewQuestionId: item.questionId) {
            NotificationCenter.default.post(name: .ripulOpenAppURL, object: RipulArtefactLink(artefactId: artefactId).openArtefactURL)
            return
        }
        store.openQuestion?(PendingAgentQuestion(chatId: item.chatId, questionId: item.questionId, title: item.title,
                                                 question: item.question, blocking: 0, createdAt: item.askedAt, expiresAt: nil))
    }
}

/// Waiting on You's list view and pushed project Questions list, powered by the
/// `ripul-app` CMS `questions` page (`RipulCmsQuestionsListView`).
public struct QuestionListView: View {
    let select: (QuestionHistoryItem) -> Void
    let searchInline: Bool
    let project: String?
    let isMember: Bool
    let reloadToken: Int
    let load: ((QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?)?

    public init(searchInline: Bool = false, project: String? = nil, isMember: Bool = false,
                reloadToken: Int = 0,
                load: ((QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?)? = nil,
                select: @escaping (QuestionHistoryItem) -> Void) {
        self.searchInline = searchInline
        self.project = project
        self.isMember = isMember
        self.reloadToken = reloadToken
        self.load = load
        self.select = select
    }

    public var body: some View {
        RipulCmsQuestionsListView(
            showFilterBar: true,
            project: project,
            isMember: isMember,
            hasSystemNavBar: !searchInline,
            reloadToken: reloadToken,
            load: load,
            select: select
        )
    }
}
#endif
