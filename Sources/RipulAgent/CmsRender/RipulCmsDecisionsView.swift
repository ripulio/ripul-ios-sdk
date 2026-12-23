import SwiftUI

/// Pure host-data adapter translating a project's `[ProjectDecision]` records and
/// expanded row ids into generic `host:*` datasets consumed by the `ripul-app`
/// CMS `decisions` page.
public enum RipulCmsDecisionsHostDataBuilder {
    public struct Inputs {
        public var decisions: [ProjectDecision]
        public var openIds: Set<String>
        public var loading: Bool
        public var failed: Bool
        public var canOpenChats: Bool
        public var embedded: Bool
        public var now: Date

        public init(
            decisions: [ProjectDecision],
            openIds: Set<String>,
            loading: Bool,
            failed: Bool,
            canOpenChats: Bool,
            embedded: Bool,
            now: Date = Date()
        ) {
            self.decisions = decisions
            self.openIds = openIds
            self.loading = loading
            self.failed = failed
            self.canOpenChats = canOpenChats
            self.embedded = embedded
            self.now = now
        }
    }

    private static let relativeFormatter = RelativeDateTimeFormatter()

    /// Strips a single optional trailing colon (`:` or full-width `：`) and surrounding whitespace
    /// without compiling or running an `NSRegularExpression` on every decision row.
    static func trimTrailingColon(_ raw: String) -> String {
        var end = raw.endIndex
        while end > raw.startIndex {
            let prev = raw.index(before: end)
            if raw[prev].isWhitespace { end = prev } else { break }
        }
        guard end > raw.startIndex else { return raw }
        let prev = raw.index(before: end)
        guard raw[prev] == ":" || raw[prev] == "：" else { return raw }
        end = prev
        while end > raw.startIndex {
            let p = raw.index(before: end)
            if raw[p].isWhitespace { end = p } else { break }
        }
        return String(raw[..<end])
    }

    @MainActor
    static func buildStateRow(
        decisionsEmpty: Bool,
        loading: Bool,
        failed: Bool,
        embedded: Bool
    ) -> [String: CmsJSON] {
        let isEmpty = decisionsEmpty && !loading && !failed
        let emptyDescription = embedded
            ? "No decisions yet. Keep an answered question as one from its menu in Questions."
            : "Keep an answered question as a decision from its row in Questions."
        return [
            "loading": .string(loading ? "true" : "false"),
            "failed": .string(failed ? "true" : "false"),
            "isEmpty": .string(isEmpty ? "true" : "false"),
            "emptyTitle": .string("No decisions yet"),
            "emptyDescription": .string(emptyDescription),
            "listSurface": .string(embedded ? "plain" : "card"),
            "isEmbedded": .string(embedded ? "true" : "false"),
        ]
    }

    @MainActor
    static func buildRow(
        _ decision: ProjectDecision,
        level: DecisionLevel,
        isOpen: Bool,
        canOpenChats: Bool,
        now: Date
    ) -> [String: CmsJSON] {
        let choices: [DecisionChoice] = {
            if let c = decision.choices, !c.isEmpty { return c }
            return [DecisionChoice(label: decision.decision, chosen: true)]
                + (decision.optionsNotTaken ?? []).map { DecisionChoice(label: $0) }
        }()
        let othersCount = choices.filter { !$0.isChosen }.count
        let othersLine: String = {
            guard othersCount > 0 else { return "" }
            return othersCount == 1 ? "1 other option weighed" : "\(othersCount) other options weighed"
        }()
        let levelLine = [
            decision.levelLabel,
            decision.level == DecisionLevel.working.rawValue ? decision.areaName : nil,
            decision.inForce ? nil : "Replaced",
        ].compactMap { $0 }.joined(separator: " · ")

        let createdDate = Date(timeIntervalSince1970: decision.createdAt / 1000)
        let createdRelative = relativeFormatter.localizedString(for: createdDate, relativeTo: now)

        let choiceRows: [CmsJSON] = choices.enumerated().map { idx, choice in
            .object([
                "id": .string("\(decision.id)-choice-\(idx)"),
                "icon": .string(choice.isChosen ? "checkmark.circle.fill" : "xmark.circle"),
                "material": .string(choice.isChosen ? "check_circle" : "cancel"),
                "iconColor": .string(choice.isChosen ? "success" : "mutedText"),
                "label": .string(choice.label),
                "labelColor": .string(choice.isChosen ? "text" : "mutedText"),
                "isChosen": .string(choice.isChosen ? "true" : "false"),
                "description": .string(choice.description ?? ""),
            ])
        }

        let decidedByLine: String = {
            guard let decidedBy = decision.decidedBy else { return "" }
            if decision.byAgent { return "Ruled by \(decidedBy), an agent" }
            return decision.answeredBy.map { "Decided by \(decidedBy), answered by \($0)" } ?? "Decided by \(decidedBy)"
        }()

        let canOpenChat = canOpenChats && decision.sourceChatId != nil
        let openChatLabel = decision.sourceQuestionId != nil ? "Open the Question in Its Chat" : "Open Its Chat"
        let cleanedTitle = trimTrailingColon(decision.title)

        return [
            "id": .string(decision.id),
            "sectionTitle": .string(level.plural),
            "numberLabel": .string("D\(decision.number)"),
            "badgeColor": .string(decision.inForce ? "success" : "mutedText"),
            "levelLine": .string(levelLine),
            "createdRelative": .string(createdRelative),
            "chevronIcon": .string(isOpen ? "chevron.down" : "chevron.right"),
            "chevronMaterial": .string(isOpen ? "expand_more" : "chevron_right"),
            "title": .string(cleanedTitle),
            "decision": .string(decision.decision),
            "othersLine": .string(othersLine),
            "isExpanded": .string(isOpen ? "true" : "false"),
            "isFolded": .string(isOpen ? "false" : "true"),
            "context": .string(decision.context ?? ""),
            "choices": .array(choiceRows),
            "reopenLine": .string(decision.reopenWhen.map { "Reopen if: \($0)" } ?? ""),
            "replacesLine": .string(decision.replaces.map { "Replaces D\($0)" } ?? ""),
            "decidedByLine": .string(decidedByLine),
            "canOpenChat": .string(canOpenChat ? "true" : "false"),
            "openChatLabel": .string(openChatLabel),
        ]
    }

    static func applyOpenState(_ isOpen: Bool, to row: inout [String: CmsJSON]) {
        row["chevronIcon"] = .string(isOpen ? "chevron.down" : "chevron.right")
        row["chevronMaterial"] = .string(isOpen ? "expand_more" : "chevron_right")
        row["isExpanded"] = .string(isOpen ? "true" : "false")
        row["isFolded"] = .string(isOpen ? "false" : "true")
    }

    @MainActor
    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        let stateRow = buildStateRow(
            decisionsEmpty: input.decisions.isEmpty,
            loading: input.loading,
            failed: input.failed,
            embedded: input.embedded
        )
        var rows: [[String: CmsJSON]] = []
        rows.reserveCapacity(input.decisions.count)
        for level in DecisionLevel.allCases {
            for decision in input.decisions where decision.level == level.rawValue {
                rows.append(buildRow(
                    decision,
                    level: level,
                    isOpen: input.openIds.contains(decision.id),
                    canOpenChats: input.canOpenChats,
                    now: input.now
                ))
            }
        }
        return [
            "host:decisions_state": [stateRow],
            "host:decisions_rows": rows,
        ]
    }
}

/// Incremental `host:*` dataset cache for `RipulCmsDecisionsListView`.
///
/// Builds row dictionaries once when the decision list reloads, mutates only the
/// toggled row in `O(1)` when `openIds` changes (preserving copy-on-write storage
/// pointers on all untouched rows), and returns the cached dictionary in `O(1)`
/// across unrelated SwiftUI `body` passes.
@MainActor
final class RipulCmsDecisionsHostDataCache {
    private var cachedDecisions: [ProjectDecision] = []
    private var cachedCanOpenChats: Bool?
    private var cachedOpenIds: Set<String> = []
    private var cachedLoading: Bool?
    private var cachedFailed: Bool?
    private var cachedEmbedded: Bool?
    private var cachedRows: [[String: CmsJSON]] = []
    private var rowIndexById: [String: Int] = [:]
    private var cachedHostData: [String: [[String: CmsJSON]]] = [:]

    func hostData(
        decisions: [ProjectDecision],
        openIds: Set<String>,
        loading: Bool,
        failed: Bool,
        canOpenChats: Bool,
        embedded: Bool,
        now: Date = Date()
    ) -> [String: [[String: CmsJSON]]] {
        let needsFullRowRebuild = cachedCanOpenChats != canOpenChats || cachedDecisions != decisions
        let stateChanged = cachedLoading != loading
            || cachedFailed != failed
            || cachedEmbedded != embedded
            || needsFullRowRebuild

        if needsFullRowRebuild {
            var rows: [[String: CmsJSON]] = []
            var indexMap: [String: Int] = [:]
            rows.reserveCapacity(decisions.count)
            indexMap.reserveCapacity(decisions.count)
            for level in DecisionLevel.allCases {
                for decision in decisions where decision.level == level.rawValue {
                    indexMap[decision.id] = rows.count
                    rows.append(RipulCmsDecisionsHostDataBuilder.buildRow(
                        decision,
                        level: level,
                        isOpen: openIds.contains(decision.id),
                        canOpenChats: canOpenChats,
                        now: now
                    ))
                }
            }
            cachedDecisions = decisions
            cachedCanOpenChats = canOpenChats
            cachedOpenIds = openIds
            cachedRows = rows
            rowIndexById = indexMap
            cachedHostData["host:decisions_rows"] = rows
        } else if cachedOpenIds != openIds {
            let toggled = cachedOpenIds.symmetricDifference(openIds)
            for id in toggled {
                if let idx = rowIndexById[id] {
                    RipulCmsDecisionsHostDataBuilder.applyOpenState(openIds.contains(id), to: &cachedRows[idx])
                }
            }
            cachedOpenIds = openIds
            cachedHostData["host:decisions_rows"] = cachedRows
        }

        if stateChanged || cachedHostData["host:decisions_state"] == nil {
            cachedLoading = loading
            cachedFailed = failed
            cachedEmbedded = embedded
            cachedHostData["host:decisions_state"] = [
                RipulCmsDecisionsHostDataBuilder.buildStateRow(
                    decisionsEmpty: decisions.isEmpty,
                    loading: loading,
                    failed: failed,
                    embedded: embedded
                )
            ]
        }

        return cachedHostData
    }
}

#if os(iOS)
/// Permanent CMS-backed Decisions list view powered by the `ripul-app` `decisions` page.
/// Renders fold-out decision rows, option choices (`repeat.fromColumn`), section grouping,
/// and native chat links across standalone and embedded project Decisions views.
public struct RipulCmsDecisionsListView: View {
    private let projectId: String
    private let canOpenChats: Bool
    private let embedded: Bool
    private let reloadToken: Int
    private let open: (ProjectDecision) -> Void

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @State private var decisions: [ProjectDecision] = []
    @State private var loading = true
    @State private var failed = false
    @State private var openIds: Set<String> = []
    @State private var hostDataCache = RipulCmsDecisionsHostDataCache()

    public init(
        projectId: String,
        canOpenChats: Bool = true,
        embedded: Bool = false,
        reloadToken: Int = 0,
        open: @escaping (ProjectDecision) -> Void
    ) {
        self.projectId = projectId
        self.canOpenChats = canOpenChats
        self.embedded = embedded
        self.reloadToken = reloadToken
        self.open = open
    }

    private struct ReloadKey: Equatable {
        let projectId: String
        let reloadToken: Int
    }

    public var body: some View {
        let hostData = hostDataCache.hostData(
            decisions: decisions,
            openIds: openIds,
            loading: loading,
            failed: failed,
            canOpenChats: canOpenChats,
            embedded: embedded
        )

        if let siteKey = config.siteKey, !siteKey.isEmpty {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: "decisions",
                clientConfig: config.clientConfig(),
                visitorSiteKey: siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                embeddedInScrollView: embedded,
                embeddedPadding: embedded ? EdgeInsets() : nil,
                authReady: true,
                reloadSignal: reloadToken,
                hostData: hostData,
                hostActionHandler: { name, params in
                    handleHostAction(name, params: params)
                },
                onHostRefresh: {
                    await load()
                },
                scrollPerfPath: embedded ? nil : "decisions",
                managesNavigationTitle: false,
                hidesTopEdgeEffect: embedded
            )
            .background {
                if !embedded {
                    Color.ripul(.surfaceSunken).ignoresSafeArea()
                }
            }
            .task(id: ReloadKey(projectId: projectId, reloadToken: reloadToken)) {
                await load()
            }
            .uiKitIdentifier("DecisionList.cms")
        } else {
            RipulCmsUnavailableView(
                title: "Decisions unavailable",
                message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Decisions.",
                systemImage: "checkmark.seal"
            )
        }
    }

    private func load() async {
        loading = true
        let read = await PendingQuestionStore.shared.projectDecisions(projectId)
        loading = false
        guard let read else { failed = true; return }
        failed = false
        if read != decisions { decisions = read }
    }

    private func handleHostAction(_ name: String, params: [String: CmsJSON]) {
        switch name {
        case "decisions.toggle":
            guard let id = params.string("id"), !id.isEmpty else { return }
            if openIds.contains(id) {
                openIds.remove(id)
            } else {
                openIds.insert(id)
            }
        case "decisions.openChat":
            guard canOpenChats,
                  let id = params.string("id"),
                  let decision = decisions.first(where: { $0.id == id }),
                  decision.sourceChatId != nil else { return }
            open(decision)
        case "decisions.retry":
            Task { await load() }
        default:
            break
        }
    }
}
#endif
