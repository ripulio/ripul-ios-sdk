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
        guard var components = URLComponents(url: AgentConfiguration.defaultBaseURL
            .appendingPathComponent("api/v1/notifications/questions/history"), resolvingAgainstBaseURL: false) else { return nil }
        var items: [URLQueryItem] = []
        if let state = filter.state { items.append(URLQueryItem(name: "state", value: state)) }
        if let project = filter.project { items.append(URLQueryItem(name: "project", value: project)) }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty { items.append(URLQueryItem(name: "q", value: String(search.prefix(200)))) }
        if let before { items.append(URLQueryItem(name: "before", value: String(Int64(before)))) }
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
final class QuestionHistoryModel {
    private(set) var items: [QuestionHistoryItem] = []
    private(set) var projects: [String] = []
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private var next: Double?
    @ObservationIgnored private var filter = QuestionHistoryFilter()
    @ObservationIgnored private var generation = 0
    private let load: (QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?

    init(load: @escaping (QuestionHistoryFilter, Double?) async -> QuestionHistoryPage? = { filter, before in
        await PendingQuestionStore.shared.questionHistory(filter, before: before)
    }) {
        self.load = load
    }

    var hasMore: Bool { next != nil }

    /// The first page for this filter. A read started for an earlier filter is dropped when it answers.
    func reload(_ filter: QuestionHistoryFilter) async {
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
    func loadMore() async {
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
        store.openQuestion?(PendingAgentQuestion(chatId: item.chatId, questionId: item.questionId, title: item.title,
                                                 question: item.question, blocking: 0, createdAt: item.askedAt, expiresAt: nil))
    }
}

/// Waiting on You's list view, and the app's Questions screen (Peter, 23 November 2026: a Questions row in More and
/// the sidebar): every question, open, answered and withdrawn, searched and filtered. The cards stay Waiting on You's
/// first view; this is the one for looking back.
public struct QuestionListView: View {
    /// A row was tapped: its card if it is still open, otherwise its chat.
    let select: (QuestionHistoryItem) -> Void
    /// The search field in the list itself, for a screen whose own bar stands in for the navigation bar.
    let searchInline: Bool
    @State private var model = QuestionHistoryModel()
    @State private var search = ""
    @State private var state: String?
    @State private var project: String?
    /// The answered question being kept as a decision (MakeDecisionSheet).
    @State private var deciding: QuestionHistoryItem?

    /// `project` starts the list filtered to that project's questions (a project's page). `load` reads another list
    /// than the account's own: a project's, as a member of its team reads it (D13 in Projects).
    public init(searchInline: Bool = false, project: String? = nil,
                load: ((QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?)? = nil,
                select: @escaping (QuestionHistoryItem) -> Void) {
        self.searchInline = searchInline
        self.select = select
        _project = State(initialValue: project)
        if let load { _model = State(initialValue: QuestionHistoryModel(load: load)) }
    }

    private var filter: QuestionHistoryFilter { QuestionHistoryFilter(state: state, project: project, search: search) }

    public var body: some View {
        List {
            Section {
                if searchInline { inlineSearch }
                Picker("Show", selection: $state) {
                    Text("All").tag(String?.none)
                    Text("Waiting").tag(String?.some("open"))
                    Text("Answered").tag(String?.some("answered"))
                    Text("Withdrawn").tag(String?.some("withdrawn"))
                }
                .pickerStyle(.segmented)
                .uiKitIdentifier("QuestionList.state")
                if !model.projects.isEmpty || project != nil {
                    projectFilter
                }
            }
            .ripulThemedListRows()
            if model.failed {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("The questions could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await model.reload(filter) } }
                            .uiKitIdentifier("QuestionList.retry")
                    }
                }
                .ripulThemedListRows()
            }
            Section {
                ForEach(model.items) { item in
                    Button { select(item) } label: { QuestionListRow(item: item) }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("QuestionList.row")
                        // Peter, 23 November 2026: "an answer becomes a decision".
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if item.canBecomeDecision {
                                Button { deciding = item } label: { Label("Make It a Decision", systemImage: "checkmark.seal") }
                                    .tint(.accentColor)
                            }
                        }
                        .contextMenu {
                            if item.permission != true && item.askedOfYou != true, let activeBridge = AgentBridge.current {
                                Button {
                                    QuestionThreadWindow.show(bridge: activeBridge, request: QuestionThreadOpenRequest(history: item))
                                } label: {
                                    Label(
                                        (item.discussionMessageCount ?? 0) > 0 ? "View Discussion" : "Discuss",
                                        systemImage: "bubble.left.and.bubble.right"
                                    )
                                }
                            }
                            if item.canBecomeDecision {
                                Button { deciding = item } label: { Label("Make It a Decision", systemImage: "checkmark.seal") }
                            }
                        }
                        .onAppear {
                            if item.id == model.items.last?.id { Task { await model.loadMore() } }
                        }
                }
                if model.loading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if model.items.isEmpty && !model.failed {
                    Text(search.isEmpty && state == nil && project == nil ? "No questions yet." : "No questions match.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                        .uiKitIdentifier("QuestionList.empty")
                }
            }
            .ripulThemedListRows()
        }
        // The theme's ground, rows and separators, as the cards and every other list have (Peter, 23 November 2026:
        // "its colours are different, is it following the theme").
        .ripulThemedList()
        .modifier(QuestionListSearch(inline: searchInline, text: $search))
        // Read when the list appears and when the filter changes; typing waits for a pause.
        .task(id: filter) {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            await model.reload(filter)
        }
        .refreshable { await model.reload(filter) }
        .ripulSheet(item: $deciding, size: .form) { item in
            MakeDecisionSheet(item: item) { kept in
                deciding = nil
                if kept != nil { Task { await model.reload(filter) } }
            }
        }
        .uiKitIdentifier("QuestionList")
    }

    private var inlineSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityHidden(true)
            TextField("Questions, answers and reasons", text: $search)
                .font(.ripul(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .uiKitIdentifier("QuestionList.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.ripul(.textSecondary))
                    .accessibilityLabel("Clear the search")
                    .uiKitIdentifier("QuestionList.search.clear")
            }
        }
    }

    private var projectFilter: some View {
        RipulMenu {
            Button { project = nil } label: {
                if project == nil { Label("Every project", systemImage: "checkmark") } else { Text("Every project") }
            }
            ForEach(model.projects, id: \.self) { name in
                Button { project = name } label: {
                    if project == name { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            Label(project ?? "Every project", systemImage: "folder")
                .font(.ripul(.subheadline))
        }
        .uiKitIdentifier("QuestionList.project")
    }
}

/// The system's search field in the navigation bar, or none when the list draws its own.
private struct QuestionListSearch: ViewModifier {
    let inline: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if inline {
            content
        } else {
            content.searchable(text: $text, prompt: "Questions, answers and reasons")
        }
    }
}

/// A question in the list: its state, the chat, when, the question, and the answer and who gave it or the reason.
struct QuestionListRow: View {
    let item: QuestionHistoryItem
    /// False inside a project's own card, where every row's project is the card's.
    var showsProject = true
    private static let relative = RelativeDateTimeFormatter()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.stateLabel)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(stateColour)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(stateColour.opacity(0.14), in: Capsule())
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(item.title.isEmpty ? "A chat" : item.title)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.relative.localizedString(for: Date(timeIntervalSince1970: item.askedAt / 1000), relativeTo: Date()))
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
            }
            Text(item.question)
                .font(.ripul(.body))
                .foregroundStyle(.ripul(.text))
                .lineLimit(3)
            if let recipients = item.recipients, !recipients.isEmpty {
                let alreadyNamedInState = item.state == "open"
                    && item.permission != true
                    && ((item.waitingOn?.isEmpty == false) || recipients.count > 1)
                if !alreadyNamedInState {
                    Label(
                        (item.state == "open" ? "For " : "Asked of ") + ListFormatter.localizedString(byJoining: recipients),
                        systemImage: "person.fill"
                    )
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                        .uiKitIdentifier("QuestionList.row.recipients")
                }
            }
            if let answer = item.answer, item.state == "answered" {
                Label {
                    Text(item.answeredBy.map { "\($0): \(answer)" } ?? answer)
                        .lineLimit(2)
                } icon: { Image(systemName: "arrowshape.turn.up.left") }
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
            }
            if item.state == "withdrawn" {
                Label {
                    Text(item.reason.map { "Withdrawn by the agent: \($0)" } ?? "Withdrawn by the agent")
                        .lineLimit(2)
                } icon: { Image(systemName: "arrow.uturn.backward") }
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if let decision = item.decision {
                Label("D\(decision.number) · \(decision.levelLabel)", systemImage: "checkmark.seal")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.success))
                    .lineLimit(1)
            }
            if let count = item.discussionMessageCount, count > 0 {
                Label("\(count) \(count == 1 ? "message" : "messages") in discussion", systemImage: "bubble.left.and.bubble.right")
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }
            if showsProject, let project = item.project {
                Label(project, systemImage: "folder")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var stateColour: Color {
        switch item.state {
        case "open":
            if item.permission == true { return Color.ripul(.warning) }
            return item.waitingOn?.isEmpty == false ? Color.ripul(.textSecondary) : Color.accentColor
        case "answered": return Color.ripul(.success)
        default: return Color.ripul(.textSecondary)
        }
    }
}
#endif
