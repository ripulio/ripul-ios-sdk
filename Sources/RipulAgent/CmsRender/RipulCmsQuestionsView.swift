import SwiftUI

/// Pure host-data adapter translating Ripul's live `QuestionHistoryModel` into generic
/// `host:*` datasets consumed by the `ripul-app` CMS `questions` page.
public enum RipulCmsQuestionsHostDataBuilder {
    public struct Inputs {
        public var items: [QuestionHistoryItem]
        public var projects: [String]
        public var loading: Bool
        public var failed: Bool
        public var hasMore: Bool
        public var hasActiveFilter: Bool
        public var showFilterBar: Bool
        public var showsProject: Bool
        public var isMember: Bool
        public var canDiscuss: Bool
        public var embedded: Bool
        public var now: Date

        public init(
            items: [QuestionHistoryItem],
            projects: [String],
            loading: Bool,
            failed: Bool,
            hasMore: Bool,
            hasActiveFilter: Bool,
            showFilterBar: Bool,
            showsProject: Bool,
            isMember: Bool,
            canDiscuss: Bool,
            embedded: Bool,
            now: Date = Date()
        ) {
            self.items = items
            self.projects = projects
            self.loading = loading
            self.failed = failed
            self.hasMore = hasMore
            self.hasActiveFilter = hasActiveFilter
            self.showFilterBar = showFilterBar
            self.showsProject = showsProject
            self.isMember = isMember
            self.canDiscuss = canDiscuss
            self.embedded = embedded
            self.now = now
        }
    }

    private static let relativeFormatter = RelativeDateTimeFormatter()

    @MainActor
    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        let emptyText: String = {
            if input.failed { return "" }
            if input.embedded { return "No questions in this project yet." }
            return input.hasActiveFilter ? "No questions match." : "No questions yet."
        }()
        let stateRow: [String: CmsJSON] = [
            "loading": .string(input.loading ? "true" : "false"),
            "failed": .string(input.failed ? "true" : "false"),
            "hasMore": .string(input.hasMore ? "true" : "false"),
            "emptyText": .string(emptyText),
            "showFilterBar": .string(input.showFilterBar ? "true" : "false"),
            "listSurface": .string(input.embedded ? "plain" : "card"),
            "isEmbedded": .string(input.embedded ? "true" : "false"),
        ]

        let projectRows: [[String: CmsJSON]] = input.projects.map { name in
            ["id": .string(name), "label": .string(name)]
        }

        let itemRows: [[String: CmsJSON]] = input.items.map { item in
            let stateColor: String = {
                switch item.state {
                case "open":
                    if item.permission == true { return "warning" }
                    return item.waitingOn?.isEmpty == false ? "mutedText" : "primary"
                case "answered": return "success"
                default: return "mutedText"
                }
            }()
            let askedDate = Date(timeIntervalSince1970: item.askedAt / 1000)
            let askedRelative = relativeFormatter.localizedString(for: askedDate, relativeTo: input.now)

            let recipientsLine: String = {
                guard let recipients = item.recipients, !recipients.isEmpty else { return "" }
                let alreadyNamedInState = item.state == "open"
                    && item.permission != true
                    && ((item.waitingOn?.isEmpty == false) || recipients.count > 1)
                if alreadyNamedInState { return "" }
                return (item.state == "open" ? "For " : "Asked of ") + ListFormatter.localizedString(byJoining: recipients)
            }()

            let answerLine: String = {
                guard item.state == "answered", let answer = item.answer, !answer.isEmpty else { return "" }
                return item.answeredBy.map { "\($0): \(answer)" } ?? answer
            }()

            let withdrawnLine: String = {
                guard item.state == "withdrawn" else { return "" }
                return item.reason.map { "Withdrawn by the agent: \($0)" } ?? "Withdrawn by the agent"
            }()

            let decisionLine: String = {
                guard let decision = item.decision else { return "" }
                return "D\(decision.number) · \(decision.levelLabel)"
            }()

            let discussionLine: String = {
                guard let count = item.discussionMessageCount, count > 0 else { return "" }
                return "\(count) \(count == 1 ? "message" : "messages") in discussion"
            }()

            let projectLine = (input.showsProject ? item.project : nil) ?? ""
            let canDiscussRow = input.canDiscuss && !input.embedded && item.permission != true
            let discussLabel = (item.discussionMessageCount ?? 0) > 0 ? "View Discussion" : "Discuss"
            let canBecomeDecision = item.canBecomeDecision && !input.isMember

            return [
                "id": .string(item.id),
                "chatId": .string(item.chatId),
                "questionId": .string(item.questionId),
                "state": .string(item.state),
                "stateLabel": .string(item.stateLabel),
                "stateColor": .string(stateColor),
                "chatTitle": .string(item.title.isEmpty ? "A chat" : item.title),
                "askedRelative": .string(askedRelative),
                "question": .string(item.question),
                "recipientsLine": .string(recipientsLine),
                "answerLine": .string(answerLine),
                "withdrawnLine": .string(withdrawnLine),
                "decisionLine": .string(decisionLine),
                "discussionLine": .string(discussionLine),
                "projectLine": .string(projectLine),
                "canDiscuss": .string(canDiscussRow ? "true" : "false"),
                "discussLabel": .string(discussLabel),
                "canBecomeDecision": .string(canBecomeDecision ? "true" : "false"),
            ]
        }

        return [
            "host:questions_state": [stateRow],
            "host:questions_projects": projectRows,
            "host:questions_rows": itemRows,
        ]
    }
}

#if os(iOS)
/// Permanent CMS-backed Questions list view powered by the `ripul-app` `questions` page.
/// Powers full-screen Questions, Waiting on You list mode, and embedded Project Questions
/// tabs with zero `hostSlot`s.
public struct RipulCmsQuestionsListView: View {
    private let select: (QuestionHistoryItem) -> Void
    private let showFilterBar: Bool
    private let lockedProject: String?
    private let isMember: Bool
    private let embedded: Bool
    private let hasSystemNavBar: Bool
    private let reloadToken: Int
    private let onChanged: (() -> Void)?

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @State private var model: QuestionHistoryModel
    @State private var search = ""
    @State private var stateFilter: String?
    @State private var projectFilter: String?
    @State private var deciding: QuestionHistoryItem?

    public init(
        showFilterBar: Bool = true,
        project: String? = nil,
        isMember: Bool = false,
        embedded: Bool = false,
        hasSystemNavBar: Bool = false,
        reloadToken: Int = 0,
        load: ((QuestionHistoryFilter, Double?) async -> QuestionHistoryPage?)? = nil,
        onChanged: (() -> Void)? = nil,
        select: @escaping (QuestionHistoryItem) -> Void
    ) {
        self.showFilterBar = showFilterBar
        self.lockedProject = project
        self.isMember = isMember
        self.embedded = embedded
        self.hasSystemNavBar = hasSystemNavBar
        self.reloadToken = reloadToken
        self.onChanged = onChanged
        self.select = select
        _projectFilter = State(initialValue: project)
        if let load {
            _model = State(initialValue: QuestionHistoryModel(load: load))
        } else {
            _model = State(initialValue: QuestionHistoryModel())
        }
    }

    private struct ReloadKey: Equatable {
        let filter: QuestionHistoryFilter
        let reloadToken: Int
    }

    private var activeFilter: QuestionHistoryFilter {
        QuestionHistoryFilter(
            state: showFilterBar ? stateFilter : nil,
            project: lockedProject ?? projectFilter,
            search: showFilterBar ? search : ""
        )
    }

    private var initialFilterSelections: [String: [[String: CmsJSON]]] {
        guard let lockedProject, !lockedProject.isEmpty else { return [:] }
        return ["questions_filters": [["project": .string(lockedProject)]]]
    }

    public var body: some View {
        let filter = activeFilter
        let hostData = RipulCmsQuestionsHostDataBuilder.build(.init(
            items: model.items,
            projects: lockedProject == nil ? model.projects : [],
            loading: model.loading,
            failed: model.failed,
            hasMore: model.hasMore,
            hasActiveFilter: !search.isEmpty || stateFilter != nil || projectFilter != nil,
            showFilterBar: showFilterBar,
            showsProject: lockedProject == nil,
            isMember: isMember,
            canDiscuss: AgentBridge.current != nil,
            embedded: embedded
        ))

        if let siteKey = config.siteKey, !siteKey.isEmpty {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: "questions",
                clientConfig: config.clientConfig(),
                visitorSiteKey: siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                initialSelections: initialFilterSelections,
                embeddedInScrollView: embedded,
                embeddedPadding: embedded ? EdgeInsets() : nil,
                authReady: true,
                reloadSignal: reloadToken,
                hostData: hostData,
                hostActionHandler: { name, params in
                    handleHostAction(name, params: params)
                },
                onHostRefresh: {
                    await model.reload(filter)
                },
                scrollPerfPath: embedded ? nil : "questions",
                managesNavigationTitle: false,
                hidesTopEdgeEffect: embedded || !hasSystemNavBar
            )
            .background {
                if !embedded {
                    Color.ripul(.surfaceSunken).ignoresSafeArea()
                }
            }
            .task(id: ReloadKey(filter: filter, reloadToken: reloadToken)) {
                if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return }
                await model.reload(filter)
            }
            .ripulSheet(item: $deciding, size: .form) { item in
                MakeDecisionSheet(item: item) { kept in
                    deciding = nil
                    if kept != nil {
                        Task { await model.reload(activeFilter) }
                        onChanged?()
                    }
                }
            }
            .uiKitIdentifier("QuestionList.cms")
        } else {
            RipulCmsUnavailableView(
                title: "Questions unavailable",
                message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Questions.",
                systemImage: "questionmark.bubble"
            )
        }
    }

    private func handleHostAction(_ name: String, params: [String: CmsJSON]) {
        switch name {
        case "questions.filter":
            let nextSearch = params.string("q") ?? ""
            let rawState = params.string("state") ?? ""
            let nextState: String? = rawState.isEmpty ? nil : rawState
            let rawProject = params.string("project") ?? ""
            let nextProject: String? = lockedProject ?? (rawProject.isEmpty ? nil : rawProject)
            if search != nextSearch { search = nextSearch }
            if stateFilter != nextState { stateFilter = nextState }
            if projectFilter != nextProject { projectFilter = nextProject }
        case "questions.retry":
            Task { await model.reload(activeFilter) }
        case "questions.loadMore":
            Task { await model.loadMore() }
        case "questions.open":
            guard let id = params.string("id"),
                  let item = model.items.first(where: { $0.id == id }) else { return }
            if !isMember || (item.isOpen && item.askedOfYou == true) {
                select(item)
            }
        case "questions.discuss":
            guard let id = params.string("id"),
                  let item = model.items.first(where: { $0.id == id }),
                  item.permission != true,
                  let activeBridge = AgentBridge.current else { return }
            QuestionThreadWindow.show(bridge: activeBridge, request: QuestionThreadOpenRequest(history: item))
        case "questions.makeDecision":
            guard !isMember,
                  let id = params.string("id"),
                  let item = model.items.first(where: { $0.id == id }),
                  item.canBecomeDecision else { return }
            deciding = item
        default:
            break
        }
    }
}
#endif
