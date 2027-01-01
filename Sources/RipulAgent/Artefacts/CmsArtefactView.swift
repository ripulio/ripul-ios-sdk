import Foundation
import MarkdownUI
import SwiftUI
import RipulCmsCore
#if canImport(WebKit)
import WebKit
#endif

// MARK: - Live Store for Native cms/v1 Artefacts

@MainActor
public final class CmsArtefactStore: ObservableObject {
    public let artefactId: String
    @Published public private(set) var revision: Int
    @Published public private(set) var definition: CmsArtefactDefinitionData
    public let project: CmsArtefactProjectRefData?
    public let canRun: Bool
    private let baseURL: URL
    private let getToken: () async -> String?

    @Published public private(set) var bugs: [CmsArtefactBugSummary] = []
    @Published public private(set) var bugsLoading = false
    @Published public private(set) var decisions: [CmsArtefactDecisionSummary] = []
    @Published public private(set) var decisionsLoading = false
    @Published public private(set) var stancesByItemKey: [String: [CmsArtefactStanceData]] = [:]
    @Published public private(set) var checklistsByBlockId: [String: [String: CmsArtefactChecklistItemState]] = [:]
    @Published public private(set) var observations: [CmsArtefactObservationSummary] = []
    @Published public private(set) var observationsLoading = false
    @Published public private(set) var builds: [CmsArtefactBuildSummary] = []
    @Published public private(set) var buildsLoading = false
    @Published public private(set) var newerRevisionAvailable: Int?
    @Published public private(set) var reloadingLatest = false
    @Published public private(set) var threadsByItemKey: [String: QuestionThreadRecord] = [:]
    @Published public private(set) var draftAnswers: [String: CmsArtefactDraftEntryData] = [:]
    @Published public private(set) var savingDraft = false
    @Published public private(set) var submitting = false
    @Published public var activeTabByBlockId: [String: String] = [:]
    @Published public var registerFilterByBlockId: [String: CmsRegisterFilterState] = [:]
    @Published public private(set) var filedBugsByRegisterItem: [String: CmsArtefactBugSummary] = [:]
    @Published public var notice: String?
    @Published public var errorMessage: String?

    private var draftSaveTask: Task<Void, Never>?
    private var filterSeq: Int = 0

    public struct CmsRegisterFilterState: Equatable, Sendable {
        public let search: String?
        public let facets: [String: String]
        public let seq: Int

        public init(search: String?, facets: [String: String], seq: Int) {
            self.search = search
            self.facets = facets
            self.seq = seq
        }
    }

    public var effectiveProjectId: String? { project?.id ?? definition.projectId }
    public var effectiveProjectName: String? { project?.name }
    public var effectiveAgentId: String? { definition.defaultAgentId ?? project?.coordinatorChatId }

    public init(
        artefactId: String,
        revision: Int,
        definition: CmsArtefactDefinitionData,
        project: CmsArtefactProjectRefData?,
        canRun: Bool,
        baseURL: URL,
        getToken: @escaping () async -> String?
    ) {
        self.artefactId = artefactId
        self.revision = revision
        self.definition = definition
        self.project = project
        self.canRun = canRun
        self.baseURL = baseURL
        self.getToken = getToken
    }

    public func loadAll(preserveDrafts: Bool = false) async {
        async let b: Void = loadBugs()
        async let d: Void = loadDecisions()
        async let p: Void = loadProgress()
        async let s: Void = syncLiveState()
        async let t: Void = loadThreads()
        if !preserveDrafts {
            async let dr: Void = loadDraft()
            _ = await (b, d, p, s, t, dr)
        } else {
            _ = await (b, d, p, s, t)
        }
    }

    public func syncLiveState() async {
        guard let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let env: CmsArtefactStateEnvelope = try? await requestDecoded(method: "GET", path: "/v1/artefacts/\(encoded)/state")
        else { return }
        stancesByItemKey = env.stances
        checklistsByBlockId = env.checklists
        newerRevisionAvailable = env.latestRevision > revision ? env.latestRevision : nil
    }

    public func reloadLatestPreservingDrafts() async {
        guard !reloadingLatest else { return }
        reloadingLatest = true
        errorMessage = nil
        defer { reloadingLatest = false }
        let preserved = draftAnswers
        do {
            let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? artefactId
            let env: CmsArtefactDetailReloadEnvelope = try await requestDecoded(method: "GET", path: "/v1/artefacts/\(encoded)")
            revision = env.revision.revision
            definition = env.revision.definition
            newerRevisionAvailable = nil
            draftAnswers = preserved
            if canRun && !preserved.isEmpty {
                await persistDraft(preserved)
            }
            await loadAll(preserveDrafts: true)
            let draftSuffix = preserved.isEmpty ? "" : " · unsaved drafts preserved"
            notice = "Updated to revision r\(revision)\(draftSuffix)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleChecklist(blockId: String, itemId: String, checked: Bool) async {
        guard canRun else { return }
        let previous = checklistsByBlockId
        var blockMap = checklistsByBlockId[blockId] ?? [:]
        let prior = blockMap[itemId]
        blockMap[itemId] = CmsArtefactChecklistItemState(
            blockId: blockId,
            itemId: itemId,
            checked: checked,
            checkedById: prior?.checkedById,
            checkedByName: prior?.checkedByName,
            checkedByKind: prior?.checkedByKind,
            note: prior?.note,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        checklistsByBlockId[blockId] = blockMap
        do {
            let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? artefactId
            let env: CmsArtefactChecklistMutationEnvelope = try await requestDecoded(
                method: "POST",
                path: "/v1/artefacts/\(encoded)/checklists",
                body: ["blockId": blockId, "itemId": itemId, "checked": checked]
            )
            checklistsByBlockId = env.checklists
        } catch {
            checklistsByBlockId = previous
            errorMessage = error.localizedDescription
        }
    }

    public func updateObservation(id: String, status: String) async {
        guard canRun else { return }
        var body: [String: Any] = ["status": status]
        if status == "done" {
            body["resolution"] = "Completed from triage artefact"
        }
        do {
            let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            _ = try await requestJSON(method: "PATCH", path: "/v1/observations/\(encoded)", body: body)
            if status == "done" || status == "dropped" {
                observations.removeAll { $0.id == id }
            } else {
                await loadProgress()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func resolveBug(_ ref: String) -> CmsArtefactBugSummary? {
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("bug_") {
            return bugs.first { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame }
        }
        let numStr = trimmed.lowercased().hasPrefix("b") ? String(trimmed.dropFirst()) : trimmed
        if let num = Int(numStr) {
            return bugs.first { $0.number == num }
        }
        return bugs.first { $0.id == trimmed }
    }

    public func resolveDecision(decisionId: String? = nil, decisionNumber: Int? = nil, questionId: String? = nil, itemKey: String? = nil) -> CmsArtefactDecisionSummary? {
        let inForce = decisions.filter { $0.state == "in_force" }
        if let decisionId, !decisionId.isEmpty {
            return inForce.first { $0.id == decisionId } ?? decisions.first { $0.id == decisionId }
        }
        if let decisionNumber, decisionNumber > 0 {
            return inForce.first { $0.number == decisionNumber } ?? decisions.first { $0.number == decisionNumber }
        }
        if let questionId, !questionId.isEmpty, let hit = inForce.first(where: { $0.sourceQuestionId == questionId }) {
            return hit
        }
        if let itemKey, !itemKey.isEmpty {
            let key = "artefact:\(artefactId):\(itemKey)"
            return inForce.first { $0.sourceQuestionId == key }
        }
        return nil
    }

    public struct StagedAnswer: Identifiable, Equatable {
        public let itemKey: String
        public let title: String
        public let choice: String
        public let choices: [String]
        public let note: String?
        public let level: String
        public let bugId: String?
        public let questionId: String?
        public let chatId: String?
        public let reopenWhen: String?
        public let context: String?
        public var id: String { itemKey }
    }

    public var stagedAnswers: [StagedAnswer] {
        let questions = collectCmsArtefactQuestionBlocks(from: definition.blocks)
        let byKey = Dictionary(uniqueKeysWithValues: questions.compactMap { b -> (String, [String: CmsJSON])? in
            guard let k = b.props.string("itemKey"), !k.isEmpty else { return nil }
            return (k, b.props)
        })
        return draftAnswers.keys.sorted().compactMap { key in
            guard let entry = draftAnswers[key] else { return nil }
            let choices = entry.choices?.filter { !$0.isEmpty } ?? (entry.choice.map { [$0] } ?? [])
            let choice = entry.choice?.trimmingCharacters(in: .whitespacesAndNewlines) ?? choices.joined(separator: ", ")
            guard !choice.isEmpty else { return nil }
            let props = byKey[key]
            return StagedAnswer(
                itemKey: key,
                title: props?.string("title") ?? key,
                choice: choice,
                choices: choices,
                note: entry.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                level: props?.string("level") ?? "release",
                bugId: props?.string("bugId")?.nilIfEmpty,
                questionId: props?.string("questionId")?.nilIfEmpty,
                chatId: props?.string("chatId")?.nilIfEmpty,
                reopenWhen: props?.string("reopenWhen")?.nilIfEmpty,
                context: props?.string("prompt")?.nilIfEmpty
            )
        }
    }

    public func setDraft(itemKey: String, choice: String?, choices: [String]?, note: String?) {
        guard canRun else { return }
        let trimmedChoice = choice?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanChoices = (choices ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if trimmedChoice == nil && cleanChoices.isEmpty && trimmedNote == nil {
            draftAnswers.removeValue(forKey: itemKey)
        } else {
            draftAnswers[itemKey] = CmsArtefactDraftEntryData(
                choice: trimmedChoice,
                choices: cleanChoices.isEmpty ? nil : cleanChoices,
                note: trimmedNote,
                updatedAt: ISO8601DateFormatter().string(from: Date())
            )
        }
        scheduleDraftSave()
    }

    public func clearAllDrafts() {
        draftAnswers = [:]
        scheduleDraftSave(immediate: true)
    }

    private func scheduleDraftSave(immediate: Bool = false) {
        draftSaveTask?.cancel()
        let snapshot = draftAnswers
        draftSaveTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled, let self else { return }
            await self.persistDraft(snapshot)
        }
    }

    private func persistDraft(_ answers: [String: CmsArtefactDraftEntryData]) async {
        guard canRun else { return }
        savingDraft = true
        defer { savingDraft = false }
        var serialized: [String: Any] = [:]
        for (k, v) in answers {
            var entry: [String: Any] = [:]
            if let c = v.choice { entry["choice"] = c }
            if let cs = v.choices { entry["choices"] = cs }
            if let n = v.note { entry["note"] = n }
            serialized[k] = entry
        }
        _ = try? await requestJSON(
            method: "PUT",
            path: "/v1/artefacts/\(artefactId)/draft",
            body: ["revision": revision, "answers": serialized]
        )
    }

    public func commit(items: [StagedAnswer]) async -> Bool {
        guard canRun, !items.isEmpty, !submitting else { return false }
        draftSaveTask?.cancel()
        submitting = true
        errorMessage = nil
        defer { submitting = false }
        let payloadItems: [[String: Any]] = items.map { item in
            var dict: [String: Any] = [
                "itemKey": item.itemKey,
                "choice": item.choice,
                "title": item.title,
                "level": item.level,
            ]
            if !item.choices.isEmpty { dict["choices"] = item.choices }
            if let note = item.note { dict["note"] = note }
            if let bugId = item.bugId { dict["bugId"] = bugId }
            if let questionId = item.questionId { dict["questionId"] = questionId }
            if let chatId = item.chatId { dict["chatId"] = chatId }
            if let reopenWhen = item.reopenWhen { dict["reopenWhen"] = reopenWhen }
            if let context = item.context { dict["context"] = context }
            return dict
        }
        do {
            let decoded: CmsArtefactCommitResultData = try await requestDecoded(
                method: "POST",
                path: "/v1/artefacts/\(artefactId)/commit-answers",
                body: ["revision": revision, "items": payloadItems]
            )
            draftAnswers = decoded.remainingDraft.answers
            let locked = decoded.committed.filter { $0.awaitingSignOff != true }
            let awaiting = decoded.committed.filter { $0.awaitingSignOff == true }
            var parts: [String] = []
            if !locked.isEmpty {
                let tags = locked.compactMap { $0.decisionNumber.map { "D\($0)" } }.joined(separator: ", ")
                let suffix = tags.isEmpty ? "" : " (\(tags))"
                parts.append("Recorded \(locked.count) \(locked.count == 1 ? "decision" : "decisions")\(suffix)")
            }
            if !awaiting.isEmpty {
                let anySplit = awaiting.contains { $0.conflicting == true }
                parts.append(
                    anySplit
                        ? "\(awaiting.count) stance recorded — split with teammate (open Discuss)"
                        : "\(awaiting.count) stance recorded — awaiting co-signer"
                )
            }
            let notifiedNote = decoded.notified == true ? " · agent notified" : ""
            notice = "\(parts.joined(separator: " · "))\(notifiedNote)."
            await loadAll()
            Task { _ = await PendingQuestionStore.shared.refresh() }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func openOrCreateItemThread(itemKey: String, title: String, bugId: String?, chatId: String?, summary: String?) async throws -> QuestionThreadRecord {
        var body: [String: Any] = [
            "artefactId": artefactId,
            "itemKey": itemKey,
            "title": title,
        ]
        if let bugId, !bugId.isEmpty { body["bugId"] = bugId }
        if let chat = chatId?.nilIfEmpty ?? effectiveAgentId?.nilIfEmpty { body["chatId"] = chat }
        if let summary, !summary.isEmpty { body["summary"] = summary }
        struct Envelope: Decodable { let thread: QuestionThreadRecord }
        let env: Envelope = try await requestDecoded(method: "POST", path: "/v1/threads/for-artefact-item", body: body)
        threadsByItemKey[itemKey] = env.thread
        return env.thread
    }

    public enum QuestionFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case open
        case decided
        case discussed
        public var id: String { rawValue }
    }

    public struct QuestionStats: Equatable, Sendable {
        public let total: Int
        public let decided: Int
        public let drafted: Int
        public let open: Int
        public let discussed: Int
    }

    public var questionStats: QuestionStats {
        let questions = collectCmsArtefactQuestionBlocks(from: definition.blocks)
        var decided = 0
        var drafted = 0
        var discussed = 0
        for q in questions {
            let itemKey = q.props.string("itemKey") ?? q.id
            let questionId = q.props.string("questionId")
            let isSettled = resolveDecision(questionId: questionId, itemKey: itemKey) != nil
            if isSettled {
                decided += 1
            } else if let entry = draftAnswers[itemKey] {
                let choices = entry.choices?.filter { !$0.isEmpty } ?? (entry.choice.map { [$0] } ?? [])
                if !choices.isEmpty { drafted += 1 }
            }
            if (threadsByItemKey[itemKey]?.messageCount ?? 0) > 0 {
                discussed += 1
            }
        }
        return QuestionStats(
            total: questions.count,
            decided: decided,
            drafted: drafted,
            open: max(0, questions.count - decided),
            discussed: discussed
        )
    }

    public func filteredBlocks(for mode: QuestionFilter) -> [CmsArtefactBlockData] {
        guard mode != .all else { return definition.blocks }
        return filterTree(definition.blocks, mode: mode)
    }

    private func filterTree(_ blocks: [CmsArtefactBlockData], mode: QuestionFilter) -> [CmsArtefactBlockData] {
        var out: [CmsArtefactBlockData] = []
        for block in blocks {
            if block.type == "ripulQuestion" {
                let itemKey = block.props.string("itemKey") ?? block.id
                let questionId = block.props.string("questionId")
                let isSettled = resolveDecision(questionId: questionId, itemKey: itemKey) != nil
                let hasDiscussion = (threadsByItemKey[itemKey]?.messageCount ?? 0) > 0
                let matches: Bool = {
                    switch mode {
                    case .all: return true
                    case .open: return !isSettled
                    case .decided: return isSettled
                    case .discussed: return hasDiscussion
                    }
                }()
                if matches { out.append(block) }
            } else if let children = block.children, !children.isEmpty {
                let kept = filterTree(children, mode: mode)
                if !kept.isEmpty {
                    out.append(CmsArtefactBlockData(
                        id: block.id,
                        type: block.type,
                        props: block.props,
                        children: kept,
                        tabKey: block.tabKey
                    ))
                }
            }
        }
        return out
    }

    public func fetchBugDetail(_ bugRef: String) async throws -> CmsArtefactBugDetailEnvelope {
        let resolved = resolveBug(bugRef)?.id ?? bugRef
        let encoded = resolved.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? resolved
        return try await requestDecoded(method: "GET", path: "/v1/bugs/\(encoded)")
    }

    public func patchBug(bugId: String, status: String?, priority: String?, targetRelease: String?) async throws -> CmsArtefactBugSummary {
        var body: [String: Any] = [:]
        if let status, !status.isEmpty { body["status"] = status }
        if let priority { body["priority"] = priority.isEmpty ? "none" : priority }
        if let targetRelease { body["targetRelease"] = targetRelease.trimmingCharacters(in: .whitespacesAndNewlines) }
        let encoded = bugId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bugId
        let env: CmsArtefactBugEnvelope = try await requestDecoded(method: "PATCH", path: "/v1/bugs/\(encoded)", body: body)
        if let idx = bugs.firstIndex(where: { $0.id == env.bug.id }) {
            bugs[idx] = env.bug
        } else {
            await loadBugs()
        }
        return env.bug
    }

    public func postBugComment(bugId: String, body: String) async throws {
        let encoded = bugId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bugId
        _ = try await requestJSON(method: "POST", path: "/v1/bugs/\(encoded)/comments", body: ["body": body])
        await loadBugs()
    }

    public func setActiveTab(blockId: String, tabKey: String) {
        guard activeTabByBlockId[blockId] != tabKey else { return }
        activeTabByBlockId[blockId] = tabKey
    }

    public func navigateAndFilter(
        targetTab: String? = nil,
        targetBlockId: String? = nil,
        filterFacet: String? = nil,
        filterValue: String? = nil,
        filterSearch: String? = nil
    ) {
        if let targetTab, !targetTab.isEmpty,
           let ownerId = Self.findPageTabsOwner(in: definition.blocks, tabKey: targetTab)
        {
            activeTabByBlockId[ownerId] = targetTab
        }
        if filterFacet != nil || filterValue != nil || filterSearch != nil {
            filterSeq += 1
            var facets: [String: String] = [:]
            if let fk = filterFacet, !fk.isEmpty, let fv = filterValue, !fv.isEmpty {
                facets[fk] = fv
            }
            let key = targetBlockId?.nilIfEmpty ?? "*"
            registerFilterByBlockId[key] = CmsRegisterFilterState(
                search: filterSearch,
                facets: facets,
                seq: filterSeq
            )
        }
    }

    private static func findPageTabsOwner(in blocks: [CmsArtefactBlockData], tabKey: String) -> String? {
        for block in blocks {
            if block.type == "pageTabs", let tabs = block.props["tabs"]?.arrayValue {
                let hasTab = tabs.contains { $0.objectValue?.string("key") == tabKey }
                if hasTab { return block.id }
            }
            if let children = block.children, !children.isEmpty,
               let hit = findPageTabsOwner(in: children, tabKey: tabKey)
            {
                return hit
            }
        }
        return nil
    }

    public func createBugFromRegisterItem(
        blockId: String,
        itemId: String,
        code: String?,
        title: String,
        summary: String?,
        severity: String?,
        area: String?,
        fields: [(label: String, value: String)]
    ) async -> CmsArtefactBugSummary? {
        guard canRun else { return nil }
        let rawTitle = (code?.nilIfEmpty.map { "[\($0)] \(title)" } ?? title)
        let fullTitle = String(rawTitle.prefix(200))
        var descParts: [String] = []
        if let summary = summary?.nilIfEmpty { descParts.append(summary) }
        if !fields.isEmpty {
            descParts.append(fields.map { "- **\($0.label):** \($0.value)" }.joined(separator: "\n"))
        }
        descParts.append("Filed from CMS artefact `\(artefactId)` (\(definition.title)).")
        let normalizedSeverity: String = {
            let s = (severity ?? "").lowercased()
            if s.contains("critical") || s.contains("blocker") || s.contains("p0") { return "critical" }
            if s.contains("high") || s.contains("major") || s.contains("p1") { return "high" }
            if s.contains("low") || s.contains("minor") || s.contains("p3") { return "low" }
            return "medium"
        }()
        var body: [String: Any] = [
            "title": fullTitle,
            "description": descParts.joined(separator: "\n\n"),
            "severity": normalizedSeverity,
            "force": true,
        ]
        if let proj = effectiveProjectId?.nilIfEmpty { body["projectId"] = proj }
        if let area = area?.nilIfEmpty { body["component"] = area }
        do {
            let env: CmsArtefactBugEnvelope = try await requestDecoded(method: "POST", path: "/v1/bugs", body: body)
            let compositeKey = "\(blockId):\(itemId)"
            filedBugsByRegisterItem[compositeKey] = env.bug
            if !bugs.contains(where: { $0.id == env.bug.id }) {
                bugs.insert(env.bug, at: 0)
            }
            notice = "Filed B\(env.bug.number) — \(env.bug.title)"
            return env.bug
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func loadBugs() async {
        bugsLoading = true
        defer { bugsLoading = false }
        var query = "limit=100"
        if let proj = effectiveProjectId?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), !proj.isEmpty {
            query = "project=\(proj)&limit=100"
        }
        guard let env: CmsArtefactBugsEnvelope = try? await requestDecoded(method: "GET", path: "/v1/bugs?\(query)") else { return }
        bugs = env.bugs
    }

    private func loadDecisions() async {
        guard let proj = effectiveProjectId?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !proj.isEmpty else { return }
        decisionsLoading = true
        defer { decisionsLoading = false }
        guard let env: CmsArtefactDecisionsEnvelope = try? await requestDecoded(method: "GET", path: "/v1/projects/\(proj)/decisions") else { return }
        decisions = env.decisions
    }

    private func loadProgress() async {
        guard let proj = effectiveProjectId?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !proj.isEmpty else { return }
        observationsLoading = true
        buildsLoading = true
        defer {
            observationsLoading = false
            buildsLoading = false
        }
        guard let env: CmsArtefactProjectProgressEnvelope = try? await requestDecoded(
            method: "GET",
            path: "/v1/projects/\(proj)/progress?observations=50&builds=30"
        ) else { return }
        observations = env.observations ?? []
        builds = env.builds ?? []
    }

    public func loadThreads() async {
        guard let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let env: QuestionThreadListResponse = try? await requestDecoded(method: "GET", path: "/v1/threads?artefactId=\(encoded)") else { return }
        var map: [String: QuestionThreadRecord] = [:]
        for t in env.threads {
            if let anchor = t.anchorId, let colon = anchor.firstIndex(of: ":") {
                let key = String(anchor[anchor.index(after: colon)...])
                map[key] = t
            }
        }
        threadsByItemKey = map
    }

    private func loadDraft() async {
        guard canRun else { return }
        guard let env: CmsArtefactDraftEnvelope = try? await requestDecoded(method: "GET", path: "/v1/artefacts/\(artefactId)/draft") else { return }
        draftAnswers = env.draft.answers
    }

    private func requestDecoded<T: Decodable>(method: String, path: String, body: [String: Any]? = nil) async throws -> T {
        let data = try await requestJSON(method: method, path: path, body: body)
        return try await Self.decodeOffMain(T.self, from: data)
    }

    nonisolated private static func decodeOffMain<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(type, from: data)
        }.value
    }

    nonisolated private static func encodeBodyOffMain(_ body: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: body)
    }

    nonisolated private static func parseErrorOffMain(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }

    private func requestJSON(method: String, path: String, body: [String: Any]? = nil) async throws -> Data {
        guard let token = await getToken(), !token.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let url = URL(string: "\(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(trimmed)") else {
            throw URLError(.badURL)
        }
        let bodyData = try body.map { try Self.encodeBodyOffMain($0) }
        return try await Task.detached(priority: .userInitiated) {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let bodyData {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.parseErrorOffMain(data) ?? "Request failed (\(http.statusCode))"
                throw NSError(domain: "CmsArtefact", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            return data
        }.value
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Native cms/v1 Artefact View (Cell-Reusing List, Non-Clipping Surfaces)

public struct CmsArtefactView: View {
    @StoredDefault(CmsArtefactFeature.defaultsKey) private var cmsEnabled = true
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: CmsArtefactStore
    private let bridge: AgentBridge?

    @State private var showingReviewSheet = false
    @State private var activeBugRef: String?
    @State private var lightboxGallery: NativeChatImageGallery?
    @State private var openingThreadKey: String?
    @State private var questionFilter: CmsArtefactStore.QuestionFilter = .all

    public init(
        artefactId: String,
        revision: Int,
        definition: CmsArtefactDefinitionData,
        project: CmsArtefactProjectRefData?,
        canRun: Bool,
        baseURL: URL,
        getToken: @escaping () async -> String?,
        bridge: AgentBridge? = nil
    ) {
        self.bridge = bridge
        _store = StateObject(wrappedValue: CmsArtefactStore(
            artefactId: artefactId,
            revision: revision,
            definition: definition,
            project: project,
            canRun: canRun,
            baseURL: baseURL,
            getToken: getToken
        ))
    }

    public var body: some View {
        Group {
            if !cmsEnabled {
                switchGateView
            } else {
                contentListView
            }
        }
        .task(id: cmsEnabled) {
            guard cmsEnabled else { return }
            await store.loadAll()
        }
        .onChange(of: scenePhase) { _, phase in
            guard cmsEnabled, phase == .active else { return }
            Task { await store.syncLiveState() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadEvent)) { _ in // perf-ok: fires only on live WebSocket/APNs thread events
            guard cmsEnabled else { return }
            Task {
                await store.loadThreads()
                await store.syncLiveState()
            }
        }
        .ripulSheet(isPresented: $showingReviewSheet) {
            CmsArtefactReviewSheet(store: store)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .ripulSheet(item: Binding(
            get: { activeBugRef.map { BugSheetID(id: $0) } },
            set: { activeBugRef = $0?.id }
        )) { sheet in
            CmsArtefactBugDetailSheet(store: store, bugRef: sheet.id)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .ripulSheet(item: $lightboxGallery) { gallery in
            NativeChatImageZoomSheet(gallery: gallery) {
                lightboxGallery = nil
            }
        }
    }

    private struct BugSheetID: Identifiable { let id: String }

    private var switchGateView: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("cms/v1 Preview")
                            .font(.ripul(.caption).weight(.semibold))
                            .foregroundStyle(.ripul(.accent))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                        Text("r\(store.revision)")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    Text(store.definition.title)
                        .font(.ripul(.headline))
                    if !store.definition.description.isEmpty {
                        Text(store.definition.description)
                            .font(.ripul(.body))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    Text("CMS Artefacts connect live to Ripul Bugs, Decisions, server-saved drafts, and item mini-chats. Enable the preview switch to open this page natively.")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                    Button {
                        cmsEnabled = true
                    } label: {
                        Label("Enable CMS Artefacts preview", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .ripulProminentButtonStyle()
                    .uiKitIdentifier("CmsArtefact.enableSwitch")
                }
                .padding(.vertical, 8)
            }
            .ripulThemedListRows()
        }
        .ripulThemedList()
    }

    private var contentListView: some View {
        let stats = store.questionStats
        let visibleBlocks = store.filteredBlocks(for: questionFilter)
        return List {
            // Editorial Hero Header, progress/filter strip & status messages
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            if let projName = store.effectiveProjectName {
                                Label(projName, systemImage: "folder.fill")
                                    .font(.ripul(.caption2).weight(.semibold))
                                    .foregroundStyle(.ripul(.accent))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
                            } else {
                                Label("Native CMS", systemImage: "sparkles")
                                    .font(.ripul(.caption2).weight(.semibold))
                                    .foregroundStyle(.ripul(.accent))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
                            }
                            Text("Rev \(store.revision)")
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.ripul(.surface).opacity(0.85), in: Capsule())
                                .overlay(Capsule().stroke(Color.ripul(.separator), lineWidth: 0.75))
                            Spacer(minLength: 4)
                        }
                        Text(store.definition.title)
                            .font(.ripul(.title3).weight(.bold))
                            .foregroundStyle(.ripul(.text))
                            .fixedSize(horizontal: false, vertical: true)
                        if !store.definition.description.isEmpty {
                            Text(CmsArtefactInlineMarkdown.attributed(store.definition.description))
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.textSecondary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(
                            colors: [Color.ripul(.accent).opacity(0.13), Color.ripul(.surface)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.ripul(.accent).opacity(0.28), lineWidth: 1)
                    )
                    if stats.total > 0 {
                        decisionProgressStrip(stats: stats)
                    }
                    if let newerRev = store.newerRevisionAvailable, newerRev > store.revision {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.ripul(.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Updated to revision r\(newerRev)")
                                    .font(.ripul(.caption).weight(.semibold))
                                    .foregroundStyle(.ripul(.text))
                                Text("Reload to view the latest changes (keeps your drafts).")
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                            Spacer(minLength: 6)
                            Button {
                                Task { await store.reloadLatestPreservingDrafts() }
                            } label: {
                                if store.reloadingLatest {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Reload")
                                        .font(.ripul(.caption).weight(.semibold))
                                }
                            }
                            .ripulProminentButtonStyle()
                            .controlSize(.small)
                            .disabled(store.reloadingLatest)
                            .uiKitIdentifier("CmsArtefact.reloadLatest")
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.ripul(.accent).opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.ripul(.accent).opacity(0.35), lineWidth: 1)
                        )
                        .uiKitIdentifier("CmsArtefact.revisionUpdateBanner")
                    }
                    if let notice = store.notice {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.ripul(.success))
                            Text(notice)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.text))
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.ripul(.success).opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if let err = store.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.danger))
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)

            // Cell-reusing list of top-level blocks (zero eager ScrollView+VStack)
            if questionFilter != .all && visibleBlocks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("No decisions match this filter.")
                        .font(.ripul(.subheadline).weight(.semibold))
                        .foregroundStyle(.ripul(.text))
                    Button("Show all items") {
                        questionFilter = .all
                    }
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.accent))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.ripul(.separator), lineWidth: 1)
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(visibleBlocks) { block in
                    CmsArtefactBlockView(
                        block: block,
                        store: store,
                        openingThreadKey: openingThreadKey,
                        onOpenBug: { ref in activeBugRef = ref },
                        onOpenThread: { key, title, bugId, chatId, summary in
                            openThread(itemKey: key, title: title, bugId: bugId, chatId: chatId, summary: summary)
                        },
                        onOpenImage: { gallery in
                            lightboxGallery = gallery
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .ripulThemedList(.customChrome)
        .background(Color.ripul(.surfaceSunken))
        .refreshable {
            await store.loadAll()
        }
        // D1: Ripul-owned sticky bottom Submit Bar
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if store.canRun && !store.definition.isInstantSubmit && !store.stagedAnswers.isEmpty {
                stickySubmitBar
            }
        }
    }

    @ViewBuilder
    private func decisionProgressStrip(stats: CmsArtefactStore.QuestionStats) -> some View {
        if stats.total == 1 && questionFilter == .all {
            let isSettled = stats.decided == 1
            let isDrafted = !isSettled && stats.drafted == 1
            let tint: Color = isSettled ? .ripul(.success) : isDrafted ? .ripul(.accent) : .ripul(.warning)
            let label: String = isSettled
                ? "Decision recorded"
                : isDrafted
                    ? "1 decision drafted — ready to submit"
                    : "1 decision awaiting review"
            let badge: String = isSettled ? "Settled" : isDrafted ? "Draft" : "Open"
            HStack(spacing: 8) {
                Image(systemName: isSettled ? "checkmark.circle.fill" : isDrafted ? "pencil.circle.fill" : "circle.inset.filled")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.text))
                Spacer(minLength: 6)
                if stats.discussed > 0 {
                    Text("Discussed")
                        .font(.ripul(.caption2).weight(.semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.ripul(.surfaceSunken), in: Capsule())
                }
                Text(badge)
                    .font(.ripul(.caption2).weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.ripul(.separator), lineWidth: 1)
            )
            .uiKitIdentifier("CmsArtefact.progressStrip")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(stats.decided) of \(stats.total) decided")
                        .font(.ripul(.subheadline).weight(.semibold))
                        .foregroundStyle(.ripul(.text))
                    Spacer()
                    let parts: [String] = [
                        stats.drafted > 0 ? "\(stats.drafted) drafted" : nil,
                        stats.open > 0 ? "\(stats.open) open" : nil,
                        stats.discussed > 0 ? "\(stats.discussed) discussed" : nil,
                    ].compactMap { $0 }
                    if !parts.isEmpty {
                        Text(parts.joined(separator: " · "))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                    }
                }
                ProgressView(value: Double(stats.decided), total: Double(max(1, stats.total)))
                    .tint(.ripul(.success))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(.all, label: "All (\(stats.total))")
                        filterChip(.open, label: "Open (\(stats.open))")
                        filterChip(.decided, label: "Decided (\(stats.decided))")
                        if stats.discussed > 0 || questionFilter == .discussed {
                            filterChip(.discussed, label: "Discussed (\(stats.discussed))")
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.ripul(.separator), lineWidth: 1)
            )
            .uiKitIdentifier("CmsArtefact.progressStrip")
        }
    }

    private func filterChip(_ mode: CmsArtefactStore.QuestionFilter, label: String) -> some View {
        let active = questionFilter == mode
        return Button {
            questionFilter = mode
        } label: {
            Text(label)
                .font(.ripul(.caption).weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Color.ripul(.onAccent) : Color.ripul(.text))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? Color.ripul(.accent) : Color.ripul(.surfaceSunken), in: Capsule())
                .overlay(
                    Capsule().stroke(active ? Color.clear : Color.ripul(.separator), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("CmsArtefact.filter.\(mode.rawValue)")
    }

    private var stickySubmitBar: some View {
        let count = store.stagedAnswers.count
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count) \(count == 1 ? "answer" : "answers") drafted")
                    .font(.ripul(.subheadline).weight(.semibold))
                    .foregroundStyle(.ripul(.text))
                Text(store.savingDraft ? "Saving…" : "Saved across devices")
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            Spacer(minLength: 8)
            Button("Review & Submit") {
                showingReviewSheet = true
            }
            .ripulProminentButtonStyle()
            .uiKitIdentifier("CmsArtefact.reviewSubmit")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.ripul(.surface))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func openThread(itemKey: String, title: String, bugId: String?, chatId: String?, summary: String?) {
        guard let bridge else {
            store.errorMessage = "Open this artefact from the signed-in Ripul app to launch mini-chats."
            return
        }
        if let existing = store.threadsByItemKey[itemKey] {
            let req = QuestionThreadOpenRequest(
                chatId: existing.chatId,
                questionId: "",
                title: existing.title,
                question: "",
                machineId: existing.machineId,
                threadId: existing.id,
                initialTab: .discussion
            )
            #if canImport(UIKit)
            QuestionThreadWindow.show(bridge: bridge, request: req)
            #endif
            return
        }
        openingThreadKey = itemKey
        Task {
            defer { openingThreadKey = nil }
            do {
                let thread = try await store.openOrCreateItemThread(
                    itemKey: itemKey,
                    title: title,
                    bugId: bugId,
                    chatId: chatId,
                    summary: summary
                )
                let req = QuestionThreadOpenRequest(
                    chatId: thread.chatId,
                    questionId: "",
                    title: thread.title,
                    question: "",
                    machineId: thread.machineId,
                    threadId: thread.id,
                    initialTab: .discussion
                )
                #if canImport(UIKit)
                QuestionThreadWindow.show(bridge: bridge, request: req)
                #endif
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Editorial Markdown Helpers for CMS Artefacts

enum CmsArtefactMarkdown {
    /// Short heading-only (or heading + brief 1-line subtitle) markdown blocks act as
    /// section lead-ins above an embed or comparison and read better unboxed than inside
    /// a stubby bordered card.
    static func isShortLeadInHeading(_ markdown: String) -> Bool {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 140 else { return false }
        let lines = trimmed
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty, lines.count <= 2, lines[0].hasPrefix("#") else { return false }
        for line in lines {
            if line.hasPrefix("-") || line.hasPrefix("*") || line.hasPrefix("+")
                || line.hasPrefix("|") || line.hasPrefix("```") || line.hasPrefix(">")
            {
                return false
            }
            if let dotIdx = line.firstIndex(of: "."),
               dotIdx > line.startIndex,
               line[..<dotIdx].allSatisfy(\.isNumber)
            {
                return false
            }
        }
        return true
    }
}

/// Lightweight inline Markdown parser for compact card fields (summaries,
/// structured register values, comparison cells, checklist labels, and option
/// descriptions) — supports **bold**, *italic*, `code`, ~~strikethrough~~,
/// and links without mounting a full MarkdownUI block tree inside `ForEach`.
enum CmsArtefactInlineMarkdown {
    static func attributed(_ raw: String) -> AttributedString {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AttributedString() }
        let hasSyntax = trimmed.contains("*")
            || trimmed.contains("`")
            || trimmed.contains("_")
            || trimmed.contains("[")
            || trimmed.contains("~")
        guard hasSyntax else { return AttributedString(trimmed) }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: trimmed, options: options)) ?? AttributedString(trimmed)
    }
}

/// Zero-`GeometryReader`, zero-`.clipShape` proportional bar layout for chunky
/// editorial progress meters and checklist tracks.
private struct CmsArtefactBarLayout: Layout {
    let fraction: CGFloat
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 120, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let track = subviews.first else { return }
        track.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: height))
        if subviews.count > 1 {
            let clamped = max(0, min(1, fraction))
            let fillWidth = clamped <= 0 ? 0 : max(height, bounds.width * clamped)
            subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: fillWidth, height: height))
        }
    }
}

private struct CmsArtefactProgressTrack: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 8

    var body: some View {
        CmsArtefactBarLayout(fraction: CGFloat(fraction), height: height) {
            Capsule().fill(tint.opacity(0.16))
            Capsule().fill(tint)
        }
    }
}

/// Document-styled Markdown view safe for use inside `SwiftUI.List` (avoids
/// `MarkdownUI`'s `BulletedListLayout` `minHeight: 100` `Label` probe explosion
/// on iOS, enables Ripul's horizontal-scrolling adaptive tables and editorial
/// heading rhythm).
struct CmsArtefactMarkdownView: View, Equatable {
    let content: String
    private let document: MarkdownContent
    private let themeVersion: Int
    @ScaledMetric(relativeTo: .body) private var mathFontSize: CGFloat = 15

    init(content: String) {
        self.content = content
        self.document = NativeChatMarkdownDocument.parse(content, contextMentions: false)
        self.themeVersion = RipulTheme.version
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content && lhs.themeVersion == rhs.themeVersion
    }

    var body: some View {
        Markdown(document)
            .markdownTheme(NativeChatMarkdownTheme.documentTheme)
            .markdownBlockMargins(NativeChatMarkdownBlocks.documentBlockMargins)
            .markdownSoftBreakMode(.lineBreak)
            .markdownImageProvider(NativeChatMarkdownTheme.mathImageProvider(fontSize: mathFontSize))
            .markdownInlineImageFlow()
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Block Views (Non-Clipping Rounded Surfaces)

private struct CmsArtefactBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore
    let openingThreadKey: String?
    var inCard: Bool = false
    let onOpenBug: (String) -> Void
    let onOpenThread: (String, String, String?, String?, String?) -> Void
    let onOpenImage: (NativeChatImageGallery) -> Void

    var body: some View {
        switch block.type {
        case "markdown":
            let content = block.props.string("content") ?? block.props.string("markdown") ?? ""
            if inCard || CmsArtefactMarkdown.isShortLeadInHeading(content) {
                CmsArtefactMarkdownView(content: content)
                    .equatable()
                    .padding(.top, inCard ? 0 : 4)
            } else {
                CmsArtefactMarkdownView(content: content)
                    .equatable()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.ripul(.separator), lineWidth: 1)
                    )
            }
        case "callout":
            calloutView
        case "kpiStrip":
            kpiStripView
        case "gallery":
            galleryView
        case "divider":
            Divider().padding(.vertical, 4)
        case "section":
            CmsArtefactSectionBlockView(
                block: block,
                store: store,
                openingThreadKey: openingThreadKey,
                onOpenBug: onOpenBug,
                onOpenThread: onOpenThread,
                onOpenImage: onOpenImage
            )
        case "pageTabs":
            CmsArtefactPageTabsBlockView(
                block: block,
                store: store,
                openingThreadKey: openingThreadKey,
                onOpenBug: onOpenBug,
                onOpenThread: onOpenThread,
                onOpenImage: onOpenImage
            )
        case "layout":
            VStack(alignment: .leading, spacing: 12) {
                ForEach(block.children ?? []) { child in
                    CmsArtefactBlockView(
                        block: child,
                        store: store,
                        openingThreadKey: openingThreadKey,
                        inCard: inCard,
                        onOpenBug: onOpenBug,
                        onOpenThread: onOpenThread,
                        onOpenImage: onOpenImage
                    )
                }
            }
        case "ripulBug":
            ripulBugView
        case "ripulBugList":
            ripulBugListView
        case "ripulQuestion":
            CmsArtefactQuestionBlockView(
                block: block,
                store: store,
                openingThreadKey: openingThreadKey,
                onOpenBug: onOpenBug,
                onOpenThread: onOpenThread
            )
        case "ripulDecision":
            ripulDecisionView
        case "ripulThread":
            ripulThreadView
        case "ripulChecklist":
            CmsArtefactChecklistBlockView(block: block, store: store)
        case "ripulComparison":
            CmsArtefactComparisonBlockView(block: block, onOpenImage: onOpenImage)
        case "ripulObservation":
            ripulObservationView
        case "ripulObservationList":
            ripulObservationListView
        case "ripulBuild":
            ripulBuildView
        case "ripulMeters":
            CmsArtefactMetersBlockView(block: block, store: store)
        case "ripulRegister":
            CmsArtefactRegisterBlockView(
                block: block,
                store: store,
                openingThreadKey: openingThreadKey,
                onOpenBug: onOpenBug,
                onOpenThread: onOpenThread,
                onOpenImage: onOpenImage
            )
        case "htmlEmbed":
            CmsArtefactHtmlEmbedView(
                title: block.props.string("title"),
                caption: block.props.string("caption"),
                html: block.props.string("html") ?? "",
                height: CGFloat(block.props.double("height") ?? 320)
            )
        default:
            EmptyView()
        }
    }

    private var calloutView: some View {
        let tone = block.props.string("tone") ?? "info"
        let accent: Color = {
            switch tone {
            case "success": return .ripul(.success)
            case "warning": return .ripul(.warning)
            case "danger": return .ripul(.danger)
            default: return .ripul(.accent)
            }
        }()
        let iconName: String = {
            switch tone {
            case "success": return "checkmark.seal.fill"
            case "warning": return "exclamationmark.triangle.fill"
            case "danger": return "xmark.octagon.fill"
            default: return "info.circle.fill"
            }
        }()
        let title = block.props.string("title")
        let bodyText = block.props.string("body") ?? block.props.string("content") ?? ""
        return HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(accent)
                .frame(width: 3.5)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 6) {
                if let title, !title.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: iconName)
                            .font(.ripul(.subheadline))
                            .foregroundStyle(accent)
                            .padding(.top, 1)
                        Text(CmsArtefactInlineMarkdown.attributed(title))
                            .font(.ripul(.subheadline).weight(.bold))
                            .foregroundStyle(.ripul(.text))
                    }
                }
                CmsArtefactMarkdownView(content: bodyText)
                    .equatable()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [accent.opacity(0.11), accent.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(0.32), lineWidth: 1)
        )
    }

    private struct KpiTileItem {
        let label: String
        let value: String
        let subtitle: String?
        let tone: String?
        let targetTab: String?
        let targetBlockId: String?
        let filterFacet: String?
        let filterValue: String?
        let filterSearch: String?

        var isClickable: Bool {
            targetTab != nil || targetBlockId != nil || filterFacet != nil || filterValue != nil || filterSearch != nil
        }
    }

    private var kpiStripView: some View {
        let items: [KpiTileItem] = (block.props["items"]?.arrayValue ?? []).compactMap { entry in
            guard let obj = entry.objectValue,
                  let label = obj.string("label"),
                  let val = obj["value"]?.displayString else { return nil }
            return KpiTileItem(
                label: label,
                value: val,
                subtitle: obj.string("subtitle")?.nilIfEmpty,
                tone: obj.string("tone")?.nilIfEmpty,
                targetTab: obj.string("targetTab")?.nilIfEmpty,
                targetBlockId: obj.string("targetBlockId")?.nilIfEmpty,
                filterFacet: obj.string("filterFacet")?.nilIfEmpty,
                filterValue: obj.string("filterValue")?.nilIfEmpty,
                filterSearch: obj.string("filterSearch")?.nilIfEmpty
            )
        }
        let isColumn = block.props.string("direction") == "column"
        let columns = isColumn ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 145), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let hasTone = item.tone != nil && item.tone != "default" && item.tone != "neutral"
                let accent = cmsArtefactToneColor(item.tone)
                let tileBody = VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(hasTone ? accent : Color.ripul(.separator))
                        .frame(height: 3)
                    HStack(spacing: 4) {
                        Text(item.label.uppercased())
                            .font(.ripul(.caption2).weight(.bold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if item.isClickable {
                            Image(systemName: "arrow.up.right")
                                .font(.ripulIcon(size: 10, weight: .bold))
                                .foregroundStyle(hasTone ? accent : Color.ripul(.textSecondary))
                                .padding(4)
                                .background((hasTone ? accent : Color.ripul(.textSecondary)).opacity(0.12), in: Circle())
                        }
                    }
                    Text(item.value)
                        .font(.ripul(.title2).weight(.heavy).monospacedDigit())
                        .foregroundStyle(hasTone ? accent : Color.ripul(.text))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                    if let sub = item.subtitle {
                        Text(CmsArtefactInlineMarkdown.attributed(sub))
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(2)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(
                        colors: [
                            hasTone ? accent.opacity(0.11) : Color.ripul(.surface),
                            Color.ripul(.surface),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(hasTone ? accent.opacity(0.35) : Color.ripul(.separator), lineWidth: 1)
                )

                if item.isClickable {
                    Button {
                        store.navigateAndFilter(
                            targetTab: item.targetTab,
                            targetBlockId: item.targetBlockId,
                            filterFacet: item.filterFacet,
                            filterValue: item.filterValue,
                            filterSearch: item.filterSearch
                        )
                    } label: {
                        tileBody
                    }
                    .buttonStyle(.plain)
                } else {
                    tileBody
                }
            }
        }
    }

    private var galleryView: some View {
        let items = (block.props["items"]?.arrayValue ?? []).compactMap { entry -> (URL, URL, String?)? in
            guard let obj = entry.objectValue,
                  let urlStr = obj.string("url"),
                  let url = URL(string: urlStr) else { return nil }
            let thumb = obj.string("thumbUrl").flatMap(URL.init(string:)) ?? url
            return (url, thumb, obj.string("caption"))
        }
        let attachments: [NativeChatImageAttachment] = items.enumerated().map { idx, item in
            NativeChatImageAttachment(
                id: "\(block.id)-img-\(idx)",
                mediaType: "image/jpeg",
                url: item.0.absoluteString,
                name: item.2
            )
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    Button {
                        onOpenImage(NativeChatImageGallery(attachments: attachments, initialIndex: idx))
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            AsyncImage(url: item.1) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    Color.ripul(.surfaceSunken)
                                        .overlay(ProgressView())
                                }
                            }
                            .frame(width: 190, height: 140)
                            .clipped()
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.ripulIcon(size: 10, weight: .semibold))
                                    .foregroundStyle(.ripul(.text))
                                    .padding(5)
                                    .background(Color.ripul(.surface).opacity(0.85), in: Capsule())
                                    .overlay(Capsule().stroke(Color.ripul(.separator), lineWidth: 0.5))
                                    .padding(6)
                            }
                            if let caption = item.2, !caption.isEmpty {
                                Text(caption)
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 6)
                            }
                        }
                        .frame(width: 190, alignment: .leading)
                        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.ripul(.separator), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var ripulBugView: some View {
        let bugRef = block.props.string("bugId") ?? ""
        let compact = block.props.bool("compact") ?? false
        let showSummary = block.props.bool("showSummary") ?? true
        let bug = store.resolveBug(bugRef)
        let badge = bug.map { "B\($0.number)" } ?? (bugRef.isEmpty ? "Bug" : bugRef)
        return Button {
            onOpenBug(bug?.id ?? bugRef)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "ladybug")
                        .foregroundStyle(.ripul(.accent))
                    Text(badge)
                        .font(.ripul(.caption).weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.ripul(.accent).opacity(0.14), in: Capsule())
                    if let bug {
                        Text(bug.status.replacingOccurrences(of: "_", with: " "))
                            .font(.ripul(.caption2).weight(.semibold))
                            .foregroundStyle(statusColor(bug.status))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(statusColor(bug.status).opacity(0.14), in: Capsule())
                        if let prio = bug.priority, prio == "urgent" || prio == "high" {
                            Text(prio.capitalized)
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(prio == "urgent" ? Color.ripul(.danger) : Color.ripul(.warning))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((prio == "urgent" ? Color.ripul(.danger) : Color.ripul(.warning)).opacity(0.14), in: Capsule())
                        }
                        if let rel = bug.targetRelease, !rel.isEmpty {
                            Text(rel)
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        if let count = bug.attachmentCount, count > 0 {
                            Label("\(count)", systemImage: "paperclip")
                                .font(.ripul(.caption2).weight(.medium))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Text(bug?.title ?? "Bug \(bugRef)")
                    .font(compact ? .ripul(.subheadline).weight(.semibold) : .ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                if !compact && showSummary, let desc = bug?.description, !desc.isEmpty {
                    Text(CmsArtefactInlineMarkdown.attributed(desc))
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.ripul(.separator), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var ripulBugListView: some View {
        let title = block.props.string("title") ?? "Live bugs"
        let wantedIds = Set((block.props["bugIds"]?.arrayValue ?? []).compactMap { $0.stringValue?.lowercased() })
        let targetRel = block.props.string("targetRelease")?.lowercased() ?? ""
        let statusFilter = block.props.string("statusFilter") ?? "active"
        let filtered = store.bugs.filter { b in
            if !wantedIds.isEmpty {
                let ok = wantedIds.contains(b.id.lowercased()) || wantedIds.contains("b\(b.number)") || wantedIds.contains("\(b.number)")
                if !ok { return false }
            }
            if !targetRel.isEmpty && (b.targetRelease?.lowercased() ?? "") != targetRel { return false }
            if statusFilter == "open" && b.status != "open" { return false }
            if statusFilter == "active" && !["open", "in_progress", "fixed"].contains(b.status) { return false }
            return true
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: "ladybug")
                    .font(.ripul(.subheadline).weight(.bold))
                Spacer()
                Text("\(filtered.count)")
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if filtered.isEmpty {
                Text("No matching bugs right now.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                ForEach(filtered) { bug in
                    Button {
                        onOpenBug(bug.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text("B\(bug.number)")
                                .font(.ripul(.caption).weight(.bold))
                                .foregroundStyle(.ripul(.accent))
                            Text(bug.title)
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            Spacer()
                            Text(bug.status.replacingOccurrences(of: "_", with: " "))
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(statusColor(bug.status))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.ripul(.separator), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var ripulDecisionView: some View {
        let decId = block.props.string("decisionId")
        let decNum = block.props.double("decisionNumber").map { Int($0) }
        let fallbackTitle = block.props.string("title") ?? "Recorded decision"
        let decision = store.resolveDecision(decisionId: decId, decisionNumber: decNum)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.ripul(.success))
                Text(decision.map { "D\($0.number)" } ?? decNum.map { "D\($0)" } ?? "Decision")
                    .font(.ripul(.caption).weight(.bold))
                    .foregroundStyle(.ripul(.success))
                if let by = decision?.decidedBy {
                    Text("by \(by)")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            Text(decision?.title ?? fallbackTitle)
                .font(.ripul(.subheadline).weight(.bold))
            Text(CmsArtefactInlineMarkdown.attributed(decision?.decision ?? "Decision not found in this project."))
                .font(.ripul(.body))
                .foregroundStyle(.ripul(.text))
            if let notTaken = decision?.optionsNotTaken, !notTaken.isEmpty {
                Text("Not taken: \(notTaken.joined(separator: " · "))")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.success).opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.success).opacity(0.35), lineWidth: 1)
        )
    }

    private var ripulThreadView: some View {
        let itemKey = block.props.string("itemKey") ?? block.id
        let title = block.props.string("title") ?? "Discuss"
        let label = block.props.string("label") ?? "Discuss"
        let summary = block.props.string("summary")
        let bugId = block.props.string("bugId")
        let chatId = block.props.string("chatId")
        let thread = store.threadsByItemKey[itemKey]
        let count = thread?.messageCount ?? 0
        let pillLabel = count > 0 ? "\(label) · \(count)" : label
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ripul(.subheadline).weight(.semibold))
                Text(thread?.lastMessagePreview ?? summary ?? "Open a focused mini-chat")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                onOpenThread(itemKey, title, bugId, chatId, summary)
            } label: {
                if openingThreadKey == itemKey {
                    ProgressView().controlSize(.small)
                } else {
                    Label(pillLabel, systemImage: "bubble.left.and.bubble.right")
                        .font(.ripul(.caption).weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private var ripulObservationView: some View {
        let obsId = block.props.string("observationId") ?? ""
        let compact = block.props.bool("compact") ?? false
        let obs = store.observations.first { $0.id == obsId }
        return Group {
            if let obs {
                observationRowCard(obs, compact: compact)
            } else {
                Text("Observation \(obsId.isEmpty ? "" : obsId) is resolved or unavailable in this project.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.ripul(.separator), lineWidth: 1)
                    )
            }
        }
    }

    private var ripulObservationListView: some View {
        let title = block.props.string("title") ?? "Open observations"
        let sevFilter = block.props.string("severity")?.lowercased() ?? ""
        let catFilter = block.props.string("category")?.lowercased() ?? ""
        let limit = Int(block.props.double("limit") ?? 20)
        let filtered = Array(
            store.observations.filter { o in
                (sevFilter.isEmpty || o.severity.lowercased() == sevFilter)
                    && (catFilter.isEmpty || o.category.lowercased() == catFilter)
            }.prefix(max(1, limit))
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: "eye")
                    .font(.ripul(.subheadline).weight(.bold))
                    .foregroundStyle(.ripul(.text))
                Spacer()
                Text("\(filtered.count)")
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if filtered.isEmpty {
                Text("No open observations in this project.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                ForEach(filtered) { obs in
                    observationRowCard(obs, compact: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private func observationRowCard(_ obs: CmsArtefactObservationSummary, compact: Bool) -> some View {
        let sevTint = severityColor(obs.severity)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(obs.severity.capitalized)
                    .font(.ripul(.caption2).weight(.semibold))
                    .foregroundStyle(sevTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(sevTint.opacity(0.14), in: Capsule())
                Text(obs.category)
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.ripul(.surfaceSunken), in: Capsule())
                if obs.status == "doing" {
                    Text("Doing")
                        .font(.ripul(.caption2).weight(.semibold))
                        .foregroundStyle(.ripul(.accent))
                }
                Spacer()
                if store.canRun && obs.status != "done" {
                    HStack(spacing: 6) {
                        if obs.status != "doing" {
                            Button("Doing") {
                                Task { await store.updateObservation(id: obs.id, status: "doing") }
                            }
                            .font(.ripul(.caption2).weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        Button("Done") {
                            Task { await store.updateObservation(id: obs.id, status: "done") }
                        }
                        .font(.ripul(.caption2).weight(.semibold))
                        .ripulProminentButtonStyle()
                        .controlSize(.mini)
                    }
                }
            }
            Text(obs.title)
                .font(.ripul(.subheadline).weight(.semibold))
                .foregroundStyle(.ripul(.text))
            if !compact, let detail = obs.detail, !detail.isEmpty {
                Text(detail)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(compact ? Color.ripul(.surfaceSunken) : Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private var ripulBuildView: some View {
        let title = block.props.string("title") ?? "Recent builds"
        let trackFilter = block.props.string("track")?.lowercased() ?? ""
        let limit = Int(block.props.double("limit") ?? 8)
        let filtered = Array(
            store.builds.filter { b in
                trackFilter.isEmpty || (b.detail?.track?.lowercased() ?? "") == trackFilter
            }.prefix(max(1, limit))
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: "tram.fill")
                    .font(.ripul(.subheadline).weight(.bold))
                    .foregroundStyle(.ripul(.text))
                Spacer()
                Text("\(filtered.count)")
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if filtered.isEmpty {
                Text("No recent builds recorded for this project.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                ForEach(filtered) { b in
                    let outcome = b.detail?.outcome ?? "shipped"
                    let outcomeTint: Color = outcome == "shipped" ? .ripul(.success) : outcome == "failed" ? .ripul(.danger) : .ripul(.warning)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if let track = b.detail?.track, !track.isEmpty {
                                Text(track)
                                    .font(.ripul(.caption2).weight(.bold))
                                    .foregroundStyle(.ripul(.accent))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                            }
                            Text(outcome.capitalized)
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(outcomeTint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(outcomeTint.opacity(0.14), in: Capsule())
                            if let commit = b.detail?.commit, !commit.isEmpty {
                                Text(String(commit.prefix(8)))
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                            Spacer()
                            if b.at > 0 {
                                Text(Date(timeIntervalSince1970: b.at / 1000), style: .relative)
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        Text(b.title)
                            .font(.ripul(.subheadline).weight(.medium))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(2)
                        if outcome == "failed", let err = b.detail?.error, !err.isEmpty {
                            Text(err)
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.danger))
                                .lineLimit(2)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.ripul(.separator), lineWidth: 1)
                    )
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private func severityColor(_ sev: String) -> Color {
        switch sev.lowercased() {
        case "critical": return .ripul(.danger)
        case "high": return .ripul(.warning)
        case "medium": return .ripul(.accent)
        default: return .ripul(.textSecondary)
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "open": return .ripul(.danger)
        case "in_progress": return .ripul(.warning)
        case "fixed": return .ripul(.accent)
        case "verified": return .ripul(.success)
        default: return .ripul(.textSecondary)
        }
    }
}

private struct CmsArtefactSectionBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore
    let openingThreadKey: String?
    let onOpenBug: (String) -> Void
    let onOpenThread: (String, String, String?, String?, String?) -> Void
    let onOpenImage: (NativeChatImageGallery) -> Void

    @State private var expanded: Bool

    init(
        block: CmsArtefactBlockData,
        store: CmsArtefactStore,
        openingThreadKey: String?,
        onOpenBug: @escaping (String) -> Void,
        onOpenThread: @escaping (String, String, String?, String?, String?) -> Void,
        onOpenImage: @escaping (NativeChatImageGallery) -> Void
    ) {
        self.block = block
        self.store = store
        self.openingThreadKey = openingThreadKey
        self.onOpenBug = onOpenBug
        self.onOpenThread = onOpenThread
        self.onOpenImage = onOpenImage
        _expanded = State(initialValue: block.props.bool("collapsed") != true)
    }

    var body: some View {
        let title = block.props.string("title") ?? ""
        let subtitle = block.props.string("subtitle")
        let collapsible = block.props.bool("collapsible") == true
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty {
                Button {
                    if collapsible { withAnimation { expanded.toggle() } }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.ripul(.headline)).foregroundStyle(.ripul(.text))
                            if let subtitle, !subtitle.isEmpty {
                                Text(subtitle).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        Spacer()
                        if collapsible {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            if expanded {
                ForEach(block.children ?? []) { child in
                    CmsArtefactBlockView(
                        block: child,
                        store: store,
                        openingThreadKey: openingThreadKey,
                        inCard: true,
                        onOpenBug: onOpenBug,
                        onOpenThread: onOpenThread,
                        onOpenImage: onOpenImage
                    )
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }
}

private struct CmsArtefactPageTabsBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore
    let openingThreadKey: String?
    let onOpenBug: (String) -> Void
    let onOpenThread: (String, String, String?, String?, String?) -> Void
    let onOpenImage: (NativeChatImageGallery) -> Void

    @State private var selectedTab: String = ""

    private var tabs: [(key: String, label: String, badge: String?)] {
        (block.props["tabs"]?.arrayValue ?? []).compactMap { entry in
            guard let obj = entry.objectValue,
                  let key = obj.string("key"),
                  let label = obj.string("label") else { return nil }
            return (key, label, obj["badge"]?.displayString.nilIfEmpty)
        }
    }

    var body: some View {
        let controlled = store.activeTabByBlockId[block.id]
        let candidate = controlled ?? selectedTab
        let current = tabs.contains(where: { $0.key == candidate }) ? candidate : (tabs.first?.key ?? "")
        let visible = (block.children ?? []).filter { $0.tabKey == nil || $0.tabKey == current }
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tabs, id: \.key) { tab in
                        let active = tab.key == current
                        Button {
                            selectedTab = tab.key
                            store.setActiveTab(blockId: block.id, tabKey: tab.key)
                        } label: {
                            HStack(spacing: 6) {
                                Text(tab.label)
                                    .font(.ripul(.subheadline).weight(active ? .semibold : .medium))
                                if let badge = tab.badge {
                                    Text(badge)
                                        .font(.ripul(.caption2).weight(.bold).monospacedDigit())
                                        .foregroundStyle(active ? Color.ripul(.onAccent) : Color.ripul(.textSecondary))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            active ? Color.ripul(.onAccent).opacity(0.22) : Color.ripul(.surfaceSunken),
                                            in: Capsule()
                                        )
                                }
                            }
                            .foregroundStyle(active ? Color.ripul(.onAccent) : Color.ripul(.text))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(active ? Color.ripul(.accent) : Color.ripul(.surface), in: Capsule())
                            .overlay(
                                Capsule().stroke(active ? Color.clear : Color.ripul(.separator), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ForEach(visible) { child in
                CmsArtefactBlockView(
                    block: child,
                    store: store,
                    openingThreadKey: openingThreadKey,
                    onOpenBug: onOpenBug,
                    onOpenThread: onOpenThread,
                    onOpenImage: onOpenImage
                )
            }
        }
    }
}

private struct CmsArtefactQuestionBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore
    let openingThreadKey: String?
    let onOpenBug: (String) -> Void
    let onOpenThread: (String, String, String?, String?, String?) -> Void

    @State private var editingSuperseded = false

    private struct OptionItem: Identifiable {
        let label: String
        let value: String
        let description: String?
        let recommended: Bool
        var id: String { label }
    }

    var body: some View {
        let itemKey = block.props.string("itemKey") ?? block.id
        let title = block.props.string("title") ?? "Decision needed"
        let prompt = block.props.string("prompt") ?? ""
        let level = block.props.string("level") ?? "release"
        let multiSelect = block.props.bool("multiSelect") ?? false
        let allowNote = block.props.bool("allowNote") ?? true
        let showDiscuss = block.props.bool("showDiscuss") ?? true
        let discussLabel = block.props.string("discussLabel") ?? "Discuss"
        let bugId = block.props.string("bugId")
        let questionId = block.props.string("questionId")
        let chatId = block.props.string("chatId")
        let signOffMode = block.props.string("signOff") ?? "any"
        let isDualSignOff = signOffMode == "all"
        let configuredReviewers = (block.props["reviewers"]?.arrayValue ?? []).compactMap { $0.stringValue }.filter { !$0.isEmpty }
        let requiredApprovals = Int(block.props.double("requiredApprovals") ?? 0)
        let requiredCount = requiredApprovals > 0 ? requiredApprovals : (configuredReviewers.isEmpty ? 2 : configuredReviewers.count)
        let stances = store.stancesByItemKey[itemKey] ?? []
        let distinctChoices = Set(stances.map { $0.choice.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let isSplitStance = distinctChoices.count > 1
        let options: [OptionItem] = (block.props["options"]?.arrayValue ?? []).compactMap { raw in
            guard let obj = raw.objectValue, let label = obj.string("label") else { return nil }
            return OptionItem(
                label: label,
                value: obj.string("value") ?? label,
                description: obj.string("description"),
                recommended: obj.bool("recommended") ?? false
            )
        }

        let liveDecision = store.resolveDecision(questionId: questionId, itemKey: itemKey)
        let isSettled = liveDecision != nil && !editingSuperseded
        let draft = store.draftAnswers[itemKey]
        let selected = draft?.choices ?? (draft?.choice.map { [$0] } ?? [])
        let thread = store.threadsByItemKey[itemKey]
        let msgCount = thread?.messageCount ?? 0
        let discussText = msgCount > 0 ? "\(discussLabel) · \(msgCount)" : discussLabel

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(level == "strategic" ? "Strategic" : level == "working" ? "Working" : "Release call")
                            .font(.ripul(.caption2).weight(.semibold))
                            .foregroundStyle(isSettled ? .ripul(.success) : .ripul(.accent))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((isSettled ? Color.ripul(.success) : Color.ripul(.accent)).opacity(0.12), in: Capsule())
                        if let bugId, !bugId.isEmpty {
                            let bug = store.resolveBug(bugId)
                            Button {
                                onOpenBug(bug?.id ?? bugId)
                            } label: {
                                Text(bug.map { "B\($0.number)" } ?? bugId)
                                    .font(.ripul(.caption2).weight(.semibold))
                                    .foregroundStyle(.ripul(.text))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.ripul(.surfaceSunken), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if isDualSignOff {
                            Text("Dual sign-off (\(requiredCount))")
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(.ripul(.accent))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                        }
                        if !selected.isEmpty && !isSettled {
                            Text("Draft saved")
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(.ripul(.accent))
                        }
                    }
                    Text(title)
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                }
                Spacer(minLength: 6)
                if showDiscuss {
                    Button {
                        onOpenThread(itemKey, title, bugId, chatId, prompt)
                    } label: {
                        if openingThreadKey == itemKey {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(discussText, systemImage: "bubble.left.and.bubble.right")
                                .font(.ripul(.caption).weight(.semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if !prompt.isEmpty {
                CmsArtefactMarkdownView(content: prompt)
                    .equatable()
            }

            if !stances.isEmpty && !isSettled {
                let bannerTint: Color = isSplitStance ? .ripul(.warning) : .ripul(.accent)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: isSplitStance ? "exclamationmark.triangle.fill" : "person.2.fill")
                            .font(.ripul(.caption))
                            .foregroundStyle(bannerTint)
                        Text(
                            isSplitStance
                                ? "Split stances — teammates chose differently"
                                : isDualSignOff
                                    ? "Waiting on co-signer (\(stances.count)/\(requiredCount) agreed)"
                                    : "Team stances"
                        )
                        .font(.ripul(.caption).weight(.semibold))
                        .foregroundStyle(bannerTint)
                        Spacer(minLength: 4)
                        if isSplitStance && showDiscuss {
                            Button("Discuss split") {
                                onOpenThread(itemKey, title, bugId, chatId, prompt)
                            }
                            .font(.ripul(.caption2).weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(stances) { st in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(st.userName):")
                                    .font(.ripul(.caption).weight(.semibold))
                                    .foregroundStyle(.ripul(.text))
                                Text(st.note.map { "\($0.isEmpty ? st.choice : "\(st.choice) — \"\($0)\"")" } ?? st.choice)
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(bannerTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(bannerTint.opacity(0.35), lineWidth: 1)
                )
                .uiKitIdentifier("CmsArtefactQuestion.stances")
            }

            if isSettled, let dec = liveDecision {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("D\(dec.number) · Decided\(dec.decidedBy.map { " by \($0)" } ?? "")")
                            .font(.ripul(.caption).weight(.bold))
                            .foregroundStyle(.ripul(.success))
                        Text(dec.decision)
                            .font(.ripul(.subheadline).weight(.semibold))
                    }
                    Spacer()
                    if store.canRun {
                        Button("Change") { editingSuperseded = true }
                            .font(.ripul(.caption).weight(.semibold))
                    }
                }
                .padding(12)
                .background(Color.ripul(.success).opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    ForEach(options) { opt in
                        let picked = selected.contains(opt.value) || selected.contains(opt.label)
                        Button {
                            guard store.canRun else { return }
                            if multiSelect {
                                var next = selected
                                if let idx = next.firstIndex(of: opt.value) { next.remove(at: idx) }
                                else { next.append(opt.value) }
                                store.setDraft(itemKey: itemKey, choice: next.joined(separator: ", "), choices: next, note: draft?.note)
                            } else {
                                if picked {
                                    store.setDraft(itemKey: itemKey, choice: nil, choices: nil, note: draft?.note)
                                } else {
                                    store.setDraft(itemKey: itemKey, choice: opt.value, choices: [opt.value], note: draft?.note)
                                }
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked ? .ripul(.accent) : .ripul(.textSecondary))
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(opt.label)
                                            .font(.ripul(.subheadline).weight(picked ? .semibold : .regular))
                                            .foregroundStyle(.ripul(.text))
                                        if opt.recommended {
                                            Text("Recommended")
                                                .font(.ripul(.caption2))
                                                .foregroundStyle(.ripul(.accent))
                                        }
                                    }
                                    if let desc = opt.description, !desc.isEmpty {
                                        Text(CmsArtefactInlineMarkdown.attributed(desc))
                                            .font(.ripul(.caption))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer()
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                picked ? Color.ripul(.accent).opacity(0.10) : Color.ripul(.surfaceSunken),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(picked ? Color.ripul(.accent) : Color.ripul(.separator), lineWidth: picked ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!store.canRun)
                    }
                }

                if allowNote && store.canRun {
                    TextField(
                        "Optional note or rationale…",
                        text: Binding(
                            get: { draft?.note ?? "" },
                            set: { newText in
                                store.setDraft(
                                    itemKey: itemKey,
                                    choice: selected.isEmpty ? nil : selected.joined(separator: ", "),
                                    choices: selected.isEmpty ? nil : selected,
                                    note: newText
                                )
                            }
                        ),
                        axis: .vertical
                    )
                    .lineLimit(1...4)
                    .font(.ripul(.subheadline))
                    .padding(10)
                    .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if store.definition.isInstantSubmit && !selected.isEmpty && store.canRun {
                    HStack {
                        Spacer()
                        Button("Confirm decision") {
                            if let item = store.stagedAnswers.first(where: { $0.itemKey == itemKey }) {
                                Task {
                                    if await store.commit(items: [item]) {
                                        editingSuperseded = false
                                    }
                                }
                            }
                        }
                        .ripulProminentButtonStyle()
                        .disabled(store.submitting)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isSettled ? Color.ripul(.success).opacity(0.45)
                        : !selected.isEmpty ? Color.ripul(.accent) : Color.ripul(.separator),
                    lineWidth: 1
                )
        )
    }
}

// MARK: - v1.3 Readiness Meters & Searchable Multi-Facet Register

private func cmsArtefactToneColor(_ tone: String?) -> Color {
    switch (tone ?? "").lowercased() {
    case "success": return .ripul(.success)
    case "warning": return .ripul(.warning)
    case "danger": return .ripul(.danger)
    case "info", "primary": return .ripul(.accent)
    default: return .ripul(.text)
    }
}

private func cmsRegisterChipTint(_ label: String) -> Color {
    let v = label.lowercased()
    if v.contains("blocker") || v.contains("critical") || v.contains("p0") || v.contains("broken") || v.contains("missing") {
        return .ripul(.danger)
    }
    if v.contains("high") || v.contains("major") || v.contains("p1") || v.contains("partial") || v.contains("still open") {
        return .ripul(.warning)
    }
    if v.contains("medium") || v.contains("moderate") || v.contains("p2") || v.contains("progress") || v.contains("review") || v.contains("not checked") {
        return .ripul(.accent)
    }
    if v.contains("done") || v.contains("fixed") || v.contains("verified") || v.contains("cleared") || v.contains("parity") || v.contains("match") || v.contains("low") {
        return .ripul(.success)
    }
    return .ripul(.textSecondary)
}

private struct CmsArtefactMetersBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore

    private struct MeterItem: Identifiable {
        let id: Int
        let label: String
        let value: Double
        let max: Double
        let displayValue: String?
        let detail: String?
        let tone: String?
        let targetTab: String?
        let targetBlockId: String?
        let filterFacet: String?
        let filterValue: String?
        let filterSearch: String?

        var isClickable: Bool {
            targetTab != nil || targetBlockId != nil || filterFacet != nil || filterValue != nil || filterSearch != nil
        }
    }

    var body: some View {
        let title = block.props.string("title")?.nilIfEmpty
        let subtitle = block.props.string("subtitle")?.nilIfEmpty
        let heroValue = block.props.string("heroValue")?.nilIfEmpty
        let heroLabel = block.props.string("heroLabel")?.nilIfEmpty
        let heroTone = block.props.string("heroTone") ?? "primary"
        let heroColor = cmsArtefactToneColor(heroTone)
        let items: [MeterItem] = (block.props["items"]?.arrayValue ?? []).enumerated().compactMap { idx, raw in
            guard let obj = raw.objectValue,
                  let label = obj.string("label"), !label.isEmpty,
                  let val = obj.double("value") else { return nil }
            let maxVal = obj.double("max").flatMap { $0 > 0 ? $0 : nil } ?? 100
            return MeterItem(
                id: idx,
                label: label,
                value: max(0, val),
                max: maxVal,
                displayValue: obj.string("displayValue")?.nilIfEmpty,
                detail: obj.string("detail")?.nilIfEmpty,
                tone: obj.string("tone")?.nilIfEmpty,
                targetTab: obj.string("targetTab")?.nilIfEmpty,
                targetBlockId: obj.string("targetBlockId")?.nilIfEmpty,
                filterFacet: obj.string("filterFacet")?.nilIfEmpty,
                filterValue: obj.string("filterValue")?.nilIfEmpty,
                filterSearch: obj.string("filterSearch")?.nilIfEmpty
            )
        }

        VStack(alignment: .leading, spacing: 12) {
            if title != nil || subtitle != nil || heroValue != nil {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let title {
                            Label(title, systemImage: "gauge.with.dots.needle.67percent")
                                .font(.ripul(.headline))
                                .foregroundStyle(.ripul(.text))
                        }
                        if let subtitle {
                            Text(CmsArtefactInlineMarkdown.attributed(subtitle))
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    Spacer(minLength: 8)
                    if let heroValue {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(heroValue)
                                .font(.ripul(.title2).weight(.heavy).monospacedDigit())
                                .foregroundStyle(heroColor)
                            if let heroLabel {
                                Text(heroLabel.uppercased())
                                    .font(.ripul(.caption2).weight(.bold))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(
                            LinearGradient(
                                colors: [heroColor.opacity(0.16), heroColor.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(heroColor.opacity(0.36), lineWidth: 1)
                        )
                    }
                }
            }

            VStack(spacing: 10) {
                ForEach(items) { item in
                    let pct = min(100, max(0, (item.value / item.max) * 100))
                    let effectiveTone: String = {
                        if let t = item.tone, t != "default" { return t }
                        if pct >= 80 { return "success" }
                        if pct >= 50 { return "warning" }
                        return "danger"
                    }()
                    let barColor = cmsArtefactToneColor(effectiveTone)
                    let badge = item.displayValue ?? (item.max == 100 ? "\(Int(pct.rounded()))%" : "\(Int(item.value.rounded()))/\(Int(item.max.rounded()))")

                    let rowContent = VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(item.label)
                                .font(.ripul(.subheadline).weight(.bold))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(2)
                            Spacer(minLength: 6)
                            Text(badge)
                                .font(.ripul(.caption2).weight(.bold).monospacedDigit())
                                .foregroundStyle(barColor)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(barColor.opacity(0.14), in: Capsule())
                            if item.isClickable {
                                Image(systemName: "chevron.right")
                                    .font(.ripulIcon(size: 10, weight: .semibold))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        CmsArtefactProgressTrack(fraction: pct / 100.0, tint: barColor, height: 8)
                        if let detail = item.detail {
                            Text(CmsArtefactInlineMarkdown.attributed(detail))
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(barColor.opacity(0.24), lineWidth: 1)
                    )

                    if item.isClickable {
                        Button {
                            store.navigateAndFilter(
                                targetTab: item.targetTab,
                                targetBlockId: item.targetBlockId,
                                filterFacet: item.filterFacet,
                                filterValue: item.filterValue,
                                filterSearch: item.filterSearch
                            )
                        } label: {
                            rowContent
                        }
                        .buttonStyle(.plain)
                    } else {
                        rowContent
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
        .uiKitIdentifier("CmsArtefact.meters")
    }
}

private struct CmsArtefactRegisterBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore
    let openingThreadKey: String?
    let onOpenBug: (String) -> Void
    let onOpenThread: (String, String, String?, String?, String?) -> Void
    let onOpenImage: (NativeChatImageGallery) -> Void

    @State private var search: String = ""
    @State private var selectedFacets: [String: String] = [:]
    @State private var visibleCount: Int = 25
    @State private var expandedIds: Set<String> = []
    @State private var filingItemId: String?
    @State private var lastAppliedSeq: Int = 0

    private struct FacetDef: Identifiable {
        let key: String
        let label: String
        let options: [(value: String, count: Int)]
        var id: String { key }
    }

    private struct RegisterItem: Identifiable {
        let id: String
        let code: String?
        let title: String
        let summary: String?
        let status: String?
        let severity: String?
        let tone: String?
        let bugId: String?
        let imageUrl: URL?
        let imageCaption: String?
        let facets: [String: String]
        let fields: [(label: String, value: String)]

        func facetValue(for key: String) -> String {
            if let v = facets[key], !v.isEmpty { return v }
            if key == "severity", let s = severity, !s.isEmpty { return s }
            if key == "status", let s = status, !s.isEmpty { return s }
            return ""
        }
    }

    private var pageSize: Int {
        let raw = Int(block.props.double("pageSize") ?? 25)
        return max(5, min(100, raw))
    }

    private var parsedItems: [RegisterItem] {
        (block.props["items"]?.arrayValue ?? []).compactMap { raw in
            guard let obj = raw.objectValue,
                  let id = obj.string("id"), !id.isEmpty,
                  let title = obj.string("title"), !title.isEmpty else { return nil }
            var facets: [String: String] = [:]
            if let fObj = obj["facets"]?.objectValue {
                for (k, v) in fObj {
                    if let str = v.displayString.nilIfEmpty { facets[k] = str }
                }
            }
            let fields: [(label: String, value: String)] = (obj["fields"]?.arrayValue ?? []).compactMap { entry in
                guard let f = entry.objectValue,
                      let label = f.string("label")?.nilIfEmpty,
                      let value = f["value"]?.displayString.nilIfEmpty else { return nil }
                return (label, value)
            }
            return RegisterItem(
                id: id,
                code: obj.string("code")?.nilIfEmpty,
                title: title,
                summary: obj.string("summary")?.nilIfEmpty,
                status: obj.string("status")?.nilIfEmpty,
                severity: obj.string("severity")?.nilIfEmpty,
                tone: obj.string("tone")?.nilIfEmpty,
                bugId: obj.string("bugId")?.nilIfEmpty,
                imageUrl: obj.string("imageUrl")?.nilIfEmpty.flatMap(URL.init(string:)),
                imageCaption: obj.string("imageCaption")?.nilIfEmpty,
                facets: facets,
                fields: fields
            )
        }
    }

    private func buildFacets(from items: [RegisterItem]) -> [FacetDef] {
        var declared: [(key: String, label: String)] = []
        if let rawFacets = block.props["facets"]?.arrayValue, !rawFacets.isEmpty {
            for raw in rawFacets {
                guard let obj = raw.objectValue, let key = obj.string("key")?.nilIfEmpty else { continue }
                if !declared.contains(where: { $0.key == key }) {
                    let label = obj.string("label")?.nilIfEmpty ?? key.replacingOccurrences(of: "_", with: " ").capitalized
                    declared.append((key, label))
                }
            }
        } else {
            var seen: Set<String> = []
            for item in items {
                for k in item.facets.keys.sorted() where !seen.contains(k) && declared.count < 4 {
                    seen.insert(k)
                    declared.append((k, k.replacingOccurrences(of: "_", with: " ").capitalized))
                }
            }
            if !seen.contains("severity") && declared.count < 4 && items.contains(where: { $0.severity != nil }) {
                declared.append(("severity", "Severity"))
            }
            if !seen.contains("status") && declared.count < 4 && items.contains(where: { $0.status != nil }) {
                declared.append(("status", "Status"))
            }
        }

        return declared.compactMap { def in
            var counts: [String: Int] = [:]
            for item in items {
                let v = item.facetValue(for: def.key)
                if !v.isEmpty { counts[v, default: 0] += 1 }
            }
            guard !counts.isEmpty else { return nil }
            let sorted = counts
                .sorted { lhs, rhs in lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value }
                .map { (value: $0.key, count: $0.value) }
            return FacetDef(key: def.key, label: def.label, options: sorted)
        }
    }

    private var externalFilter: CmsArtefactStore.CmsRegisterFilterState? {
        store.registerFilterByBlockId[block.id] ?? store.registerFilterByBlockId["*"]
    }

    private func applyExternalFilterIfNeeded(_ filter: CmsArtefactStore.CmsRegisterFilterState?) {
        guard let filter, filter.seq > lastAppliedSeq else { return }
        lastAppliedSeq = filter.seq
        search = filter.search ?? ""
        selectedFacets = filter.facets
        visibleCount = pageSize
    }

    var body: some View {
        let title = block.props.string("title")?.nilIfEmpty ?? "Register"
        let subtitle = block.props.string("subtitle")?.nilIfEmpty
        let searchPlaceholder = block.props.string("searchPlaceholder")?.nilIfEmpty ?? "Search items…"
        let allowDiscuss = block.props.bool("allowDiscuss") ?? true
        let allowFileBug = block.props.bool("allowFileBug") ?? true
        let allItems = parsedItems
        let facetDefs = buildFacets(from: allItems)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeFacets = selectedFacets.filter { !$0.value.isEmpty }
        let filtered = allItems.filter { item in
            for (fk, fv) in activeFacets {
                if item.facetValue(for: fk).caseInsensitiveCompare(fv) != .orderedSame { return false }
            }
            guard !query.isEmpty else { return true }
            if item.title.lowercased().contains(query) { return true }
            if item.code?.lowercased().contains(query) == true { return true }
            if item.summary?.lowercased().contains(query) == true { return true }
            if item.status?.lowercased().contains(query) == true { return true }
            if item.severity?.lowercased().contains(query) == true { return true }
            if item.bugId?.lowercased().contains(query) == true { return true }
            if item.facets.values.contains(where: { $0.lowercased().contains(query) }) { return true }
            if item.fields.contains(where: { $0.label.lowercased().contains(query) || $0.value.lowercased().contains(query) }) { return true }
            return false
        }
        let hasActiveFilters = !query.isEmpty || !activeFacets.isEmpty
        let shown = Array(filtered.prefix(max(visibleCount, pageSize)))
        let remaining = max(0, filtered.count - shown.count)

        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(alignment: .center, spacing: 8) {
                Label(title, systemImage: "list.bullet.rectangle.portrait")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                Text(hasActiveFilters ? "\(filtered.count) of \(allItems.count)" : "\(allItems.count)")
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.ripul(.surfaceSunken), in: Capsule())
                Spacer(minLength: 6)
                if hasActiveFilters {
                    Button("Clear") {
                        search = ""
                        selectedFacets = [:]
                        visibleCount = pageSize
                    }
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(.ripul(.accent))
                }
            }

            if let subtitle {
                Text(CmsArtefactInlineMarkdown.attributed(subtitle))
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }

            // Search input
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                TextField(searchPlaceholder, text: $search)
                    .font(.ripul(.subheadline))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.ripul(.separator), lineWidth: 1)
            )

            // Facet filter pills (skip horizontal ScrollView when there is only 1 facet)
            if facetDefs.count == 1, let onlyFacet = facetDefs.first {
                facetMenuPill(onlyFacet)
            } else if facetDefs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(facetDefs) { facet in
                            facetMenuPill(facet)
                        }
                    }
                }
            }

            // Rows
            if filtered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No items match the current search and filters.")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                    if hasActiveFilters {
                        Button("Reset filters") {
                            search = ""
                            selectedFacets = [:]
                            visibleCount = pageSize
                        }
                        .font(.ripul(.caption).weight(.semibold))
                        .foregroundStyle(.ripul(.accent))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    ForEach(shown) { item in
                        registerItemRow(item, allowDiscuss: allowDiscuss, allowFileBug: allowFileBug)
                    }
                }
                if remaining > 0 {
                    Button {
                        visibleCount += pageSize
                    } label: {
                        Text("Show more (\(remaining) remaining)")
                            .font(.ripul(.caption).weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
        .uiKitIdentifier("CmsArtefact.register")
        .onAppear {
            visibleCount = pageSize
            applyExternalFilterIfNeeded(externalFilter)
        }
        .onChange(of: externalFilter) { _, next in
            applyExternalFilterIfNeeded(next)
        }
        .onChange(of: search) { _, _ in
            visibleCount = pageSize
        }
    }

    private func facetMenuPill(_ facet: FacetDef) -> some View {
        let activeValue = selectedFacets[facet.key]
        let isActive = activeValue != nil && !(activeValue ?? "").isEmpty
        return Menu {
            Button {
                selectedFacets.removeValue(forKey: facet.key)
                visibleCount = pageSize
            } label: {
                if !isActive {
                    Label("All \(facet.label.lowercased())", systemImage: "checkmark")
                } else {
                    Text("All \(facet.label.lowercased())")
                }
            }
            ForEach(facet.options, id: \.value) { opt in
                Button {
                    selectedFacets[facet.key] = opt.value
                    visibleCount = pageSize
                } label: {
                    if activeValue == opt.value {
                        Label("\(opt.value) (\(opt.count))", systemImage: "checkmark")
                    } else {
                        Text("\(opt.value) (\(opt.count))")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(isActive ? "\(facet.label): \(activeValue ?? "")" : facet.label)
                    .font(.ripul(.caption).weight(isActive ? .semibold : .regular))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.ripulIcon(size: 9, weight: .semibold))
            }
            .foregroundStyle(isActive ? Color.ripul(.onAccent) : Color.ripul(.text))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(isActive ? Color.ripul(.accent) : Color.ripul(.surfaceSunken), in: Capsule())
            .overlay(
                Capsule().stroke(isActive ? Color.clear : Color.ripul(.separator), lineWidth: 1)
            )
        }
    }

    private func registerItemRow(_ item: RegisterItem, allowDiscuss: Bool, allowFileBug: Bool) -> some View {
        let isExpanded = expandedIds.contains(item.id)
        let compositeKey = "\(block.id):\(item.id)"
        let regItemKey = "reg:\(compositeKey)"
        let filedBug = store.filedBugsByRegisterItem[compositeKey]
        let resolvedBug = filedBug ?? item.bugId.flatMap { store.resolveBug($0) }
        let bugBadge = resolvedBug.map { "B\($0.number)" } ?? item.bugId
        let thread = store.threadsByItemKey[regItemKey]
        let msgCount = thread?.messageCount ?? 0
        let accent: Color = {
            if let t = item.tone, t != "default" { return cmsArtefactToneColor(t) }
            if let sev = item.severity { return cmsRegisterChipTint(sev) }
            return .ripul(.separator)
        }()
        let canDiscuss = store.canRun && allowDiscuss
        let canFileBug = store.canRun && allowFileBug && resolvedBug == nil && item.bugId == nil
        let isFiling = filingItemId == item.id

        return HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(accent)
                .frame(width: 3)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if isExpanded { expandedIds.remove(item.id) }
                    else { expandedIds.insert(item.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            if let code = item.code {
                                Text(code)
                                    .font(.ripul(.caption2).monospaced().weight(.bold))
                                    .foregroundStyle(.ripul(.text))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .stroke(Color.ripul(.separator), lineWidth: 1)
                                    )
                            }
                            Text(item.title)
                                .font(.ripul(.subheadline).weight(.semibold))
                                .foregroundStyle(.ripul(.text))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            if item.imageUrl != nil {
                                Image(systemName: "photo")
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                        }

                        if let summary = item.summary {
                            Text(CmsArtefactInlineMarkdown.attributed(summary))
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .buttonStyle(.plain)

                // Metadata chips & live bug/thread pills
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if let sev = item.severity {
                            let tint = cmsRegisterChipTint(sev)
                            Text(sev)
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(tint.opacity(0.14), in: Capsule())
                        }
                        if let status = item.status {
                            let tint = cmsRegisterChipTint(status)
                            Text(status)
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(tint.opacity(0.10), in: Capsule())
                                .overlay(Capsule().stroke(tint.opacity(0.30), lineWidth: 0.75))
                        }
                        if let bugBadge {
                            Button {
                                onOpenBug(resolvedBug?.id ?? item.bugId ?? bugBadge)
                            } label: {
                                Label(bugBadge, systemImage: "ladybug")
                                    .font(.ripul(.caption2).weight(.bold))
                                    .foregroundStyle(.ripul(.accent))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        if msgCount > 0 {
                            Label("\(msgCount)", systemImage: "bubble.left")
                                .font(.ripul(.caption2).weight(.semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    if let area = item.facets["area"] ?? item.facets["domain"] ?? item.facets.values.first {
                        HStack(spacing: 6) {
                            Text(area)
                                .font(.ripul(.caption2).weight(.medium))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.ripul(.surface), in: Capsule())
                                .overlay(Capsule().stroke(Color.ripul(.separator), lineWidth: 0.5))
                            if let owner = item.facets["owner"], owner != area {
                                Text(owner)
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .lineLimit(1)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.ripul(.surface), in: Capsule())
                            }
                        }
                    }
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 10) {
                        Divider()
                        if !item.fields.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(Array(item.fields.enumerated()), id: \.offset) { _, field in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(field.label.uppercased())
                                            .font(.ripul(.caption2).weight(.bold))
                                            .foregroundStyle(.ripul(.textSecondary))
                                        Text(CmsArtefactInlineMarkdown.attributed(field.value))
                                            .font(.ripul(.caption))
                                            .foregroundStyle(.ripul(.text))
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(Color.ripul(.separator).opacity(0.75), lineWidth: 0.75)
                                    )
                                }
                            }
                        }

                        if let imageUrl = item.imageUrl {
                            let attachment = NativeChatImageAttachment(
                                id: "\(block.id)-\(item.id)-img",
                                mediaType: "image/jpeg",
                                url: imageUrl.absoluteString,
                                name: item.imageCaption ?? item.title
                            )
                            Button {
                                onOpenImage(NativeChatImageGallery(attachments: [attachment], initialIndex: 0))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    AsyncImage(url: imageUrl) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image.resizable().scaledToFit()
                                        default:
                                            Color.ripul(.surface).overlay(ProgressView())
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 200)
                                    .background(Color.ripul(.surface))
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .font(.ripulIcon(size: 10, weight: .semibold))
                                            .foregroundStyle(.ripul(.text))
                                            .padding(5)
                                            .background(Color.ripul(.surface).opacity(0.85), in: Capsule())
                                            .padding(6)
                                    }
                                    if let cap = item.imageCaption {
                                        Text(cap)
                                            .font(.ripul(.caption2))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .padding(.horizontal, 6)
                                            .padding(.bottom, 4)
                                    }
                                }
                                .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.ripul(.separator), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if canDiscuss || canFileBug {
                            HStack(spacing: 8) {
                                if canDiscuss {
                                    let discussTitle = item.code.map { "\($0): \(item.title)" } ?? item.title
                                    Button {
                                        onOpenThread(regItemKey, discussTitle, resolvedBug?.id ?? item.bugId, nil, item.summary)
                                    } label: {
                                        if openingThreadKey == regItemKey {
                                            ProgressView().controlSize(.small).ripulEvenLoneIcon(.ripul(.caption).weight(.semibold))
                                        } else {
                                            Label(msgCount > 0 ? "Discuss (\(msgCount))" : "Discuss", systemImage: "bubble.left.and.bubble.right")
                                                .font(.ripul(.caption).weight(.semibold))
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                if canFileBug {
                                    Button {
                                        guard !isFiling else { return }
                                        filingItemId = item.id
                                        Task {
                                            defer { filingItemId = nil }
                                            _ = await store.createBugFromRegisterItem(
                                                blockId: block.id,
                                                itemId: item.id,
                                                code: item.code,
                                                title: item.title,
                                                summary: item.summary,
                                                severity: item.severity,
                                                area: item.facets["area"] ?? item.facets["domain"] ?? item.facets["module"],
                                                fields: item.fields
                                            )
                                        }
                                    } label: {
                                        if isFiling {
                                            ProgressView().controlSize(.small).ripulEvenLoneIcon(.ripul(.caption).weight(.semibold))
                                        } else {
                                            Label("File as bug", systemImage: "ladybug")
                                                .font(.ripul(.caption).weight(.semibold))
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(isFiling)
                                }
                            }
                            .ripulEvenButtons()
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
    }
}

// MARK: - v1.2 Shared Checklist & Side-by-Side Comparison Blocks

private struct CmsArtefactChecklistBlockView: View {
    let block: CmsArtefactBlockData
    @ObservedObject var store: CmsArtefactStore

    private struct ItemDef: Identifiable {
        let id: String
        let label: String
        let detail: String?
    }

    var body: some View {
        let title = block.props.string("title") ?? "Release checklist"
        let items: [ItemDef] = (block.props["items"]?.arrayValue ?? []).compactMap { entry in
            guard let obj = entry.objectValue,
                  let id = obj.string("id"), !id.isEmpty,
                  let label = obj.string("label"), !label.isEmpty
            else { return nil }
            return ItemDef(id: id, label: label, detail: obj.string("detail"))
        }
        let saved = store.checklistsByBlockId[block.id] ?? [:]
        let doneCount = items.filter { saved[$0.id]?.checked == true }.count
        let allDone = !items.isEmpty && doneCount == items.count

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checklist")
                    .foregroundStyle(allDone ? .ripul(.success) : .ripul(.accent))
                Text(title)
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                Spacer()
                Text("\(doneCount) of \(items.count)")
                    .font(.ripul(.caption).weight(.semibold))
                    .foregroundStyle(allDone ? Color.ripul(.success) : Color.ripul(.textSecondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((allDone ? Color.ripul(.success) : Color.ripul(.surfaceSunken)).opacity(allDone ? 0.14 : 1), in: Capsule())
            }

            if !items.isEmpty {
                CmsArtefactProgressTrack(
                    fraction: Double(doneCount) / Double(items.count),
                    tint: allDone ? .ripul(.success) : .ripul(.accent),
                    height: 7
                )
            }

            VStack(spacing: 8) {
                ForEach(items) { item in
                    let state = saved[item.id]
                    let isChecked = state?.checked == true
                    Button {
                        guard store.canRun else { return }
                        Task { await store.toggleChecklist(blockId: block.id, itemId: item.id, checked: !isChecked) }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isChecked ? .ripul(.success) : .ripul(.textSecondary))
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(CmsArtefactInlineMarkdown.attributed(item.label))
                                    .font(.ripul(.subheadline).weight(.medium))
                                    .foregroundStyle(isChecked ? .ripul(.textSecondary) : .ripul(.text))
                                    .strikethrough(isChecked)
                                    .multilineTextAlignment(.leading)
                                if let detail = item.detail, !detail.isEmpty {
                                    Text(CmsArtefactInlineMarkdown.attributed(detail))
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                        .multilineTextAlignment(.leading)
                                }
                                if let state, let by = state.checkedByName, !by.isEmpty {
                                    HStack(spacing: 4) {
                                        if state.checkedByKind == "agent" {
                                            Image(systemName: "sparkles")
                                                .font(.ripul(.caption2))
                                                .foregroundStyle(.ripul(.accent))
                                        }
                                        Text("\(isChecked ? "Checked" : "Unchecked") by \(by)\(state.note.map { " · \($0)" } ?? "")")
                                            .font(.ripul(.caption2))
                                            .foregroundStyle(.ripul(.textSecondary))
                                    }
                                }
                            }
                            Spacer()
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isChecked ? Color.ripul(.success).opacity(0.08) : Color.ripul(.surfaceSunken),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(isChecked ? Color.ripul(.success).opacity(0.35) : Color.ripul(.separator), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canRun)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(allDone ? Color.ripul(.success).opacity(0.45) : Color.ripul(.separator), lineWidth: 1)
        )
        .uiKitIdentifier("CmsArtefact.checklist")
    }
}

private struct CmsArtefactComparisonBlockView: View {
    let block: CmsArtefactBlockData
    let onOpenImage: (NativeChatImageGallery) -> Void

    private struct RowItem: Identifiable {
        let id: Int
        let label: String
        let left: String
        let right: String
        let winner: String?
    }

    var body: some View {
        let title = block.props.string("title") ?? ""
        let leftLabel = block.props.string("leftLabel") ?? "Before"
        let rightLabel = block.props.string("rightLabel") ?? "After"
        let leftUrl = block.props.string("leftImageUrl").flatMap(URL.init(string:))
        let rightUrl = block.props.string("rightImageUrl").flatMap(URL.init(string:))
        let leftCaption = block.props.string("leftCaption")
        let rightCaption = block.props.string("rightCaption")
        let rows: [RowItem] = (block.props["rows"]?.arrayValue ?? []).enumerated().compactMap { idx, raw in
            guard let obj = raw.objectValue,
                  let label = obj.string("label"),
                  let left = obj.string("left"),
                  let right = obj.string("right")
            else { return nil }
            return RowItem(id: idx, label: label, left: left, right: right, winner: obj.string("winner"))
        }

        let zoomAttachments: [NativeChatImageAttachment] = [
            leftUrl.map { NativeChatImageAttachment(id: "\(block.id)-left", mediaType: "image/jpeg", url: $0.absoluteString, name: leftCaption ?? leftLabel) },
            rightUrl.map { NativeChatImageAttachment(id: "\(block.id)-right", mediaType: "image/jpeg", url: $0.absoluteString, name: rightCaption ?? rightLabel) },
        ].compactMap { $0 }

        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left.arrow.right")
                        .foregroundStyle(.ripul(.accent))
                    Text(title)
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                }
            }

            if leftUrl != nil || rightUrl != nil {
                HStack(alignment: .top, spacing: 10) {
                    if let leftUrl {
                        comparisonImageCard(
                            label: leftLabel,
                            url: leftUrl,
                            caption: leftCaption,
                            index: 0,
                            attachments: zoomAttachments
                        )
                    }
                    if let rightUrl {
                        comparisonImageCard(
                            label: rightLabel,
                            url: rightUrl,
                            caption: rightCaption,
                            index: leftUrl != nil ? 1 : 0,
                            attachments: zoomAttachments
                        )
                    }
                }
            }

            if !rows.isEmpty {
                VStack(spacing: 10) {
                    ForEach(rows) { row in
                        let isTie = row.winner == "tie"
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(CmsArtefactInlineMarkdown.attributed(row.label))
                                    .font(.ripul(.caption).weight(.bold))
                                    .foregroundStyle(.ripul(.text))
                                Spacer(minLength: 4)
                                if isTie {
                                    Label("Match", systemImage: "checkmark.circle.fill")
                                        .font(.ripul(.caption2).weight(.semibold))
                                        .foregroundStyle(.ripul(.success))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.ripul(.success).opacity(0.12), in: Capsule())
                                }
                            }
                            HStack(alignment: .top, spacing: 8) {
                                comparisonCell(label: leftLabel, value: row.left, isWinner: row.winner == "left", isTie: isTie)
                                comparisonCell(label: rightLabel, value: row.right, isWinner: row.winner == "right", isTie: isTie)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator), lineWidth: 1)
        )
        .uiKitIdentifier("CmsArtefact.comparison")
    }

    private func comparisonImageCard(
        label: String,
        url: URL,
        caption: String?,
        index: Int,
        attachments: [NativeChatImageAttachment]
    ) -> some View {
        Button {
            onOpenImage(NativeChatImageGallery(attachments: attachments, initialIndex: index))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.ripul(.caption2).weight(.bold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                    default:
                        Color.ripul(.surfaceSunken).overlay(ProgressView())
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 240)
                .background(Color.ripul(.surfaceSunken))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .padding(5)
                        .background(Color.ripul(.surface).opacity(0.85), in: Capsule())
                        .overlay(Capsule().stroke(Color.ripul(.separator), lineWidth: 0.5))
                        .padding(6)
                }
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(2)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.ripul(.separator), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func comparisonCell(label: String, value: String, isWinner: Bool, isTie: Bool) -> some View {
        let highlight = isWinner || isTie
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label.uppercased())
                    .font(.ripul(.caption2).weight(.bold))
                    .foregroundStyle(isWinner ? .ripul(.success) : .ripul(.textSecondary))
                Spacer()
                if isWinner {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.success))
                }
            }
            Text(CmsArtefactInlineMarkdown.attributed(value))
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.text))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isWinner
                ? Color.ripul(.success).opacity(0.10)
                : isTie
                    ? Color.ripul(.success).opacity(0.05)
                    : Color.ripul(.surfaceSunken),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(highlight ? Color.ripul(.success).opacity(isWinner ? 0.42 : 0.25) : Color.ripul(.separator), lineWidth: 1)
        )
    }
}

// MARK: - D5: Contained Sandboxed htmlEmbed Block (Zero Auth, Zero Network)

public struct CmsArtefactHtmlEmbedView: View {
    public let title: String?
    public let caption: String?
    public let html: String
    public let height: CGFloat

    public init(title: String? = nil, caption: String? = nil, html: String, height: CGFloat = 320) {
        self.title = title
        self.caption = caption
        self.html = html
        self.height = min(1200, max(80, height))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title).font(.ripul(.subheadline).weight(.bold))
            }
            #if canImport(WebKit) && canImport(UIKit)
            SandboxedHtmlWebView(html: html)
                .frame(height: height)
                .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.ripul(.separator), lineWidth: 1)
                )
            #else
            Text("HTML embed preview unavailable on this platform.")
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
            #endif
            if let caption, !caption.isEmpty {
                Text(caption).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
            }
        }
    }
}

#if canImport(WebKit) && canImport(UIKit)
private struct SandboxedHtmlWebView: UIViewRepresentable {
    let html: String

    private static let csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; script-src 'unsafe-inline'; connect-src 'none'; form-action 'none'; base-uri 'none';"

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastHtml != html else { return }
        context.coordinator.lastHtml = html
        let safe = String(html.prefix(65_536))
        let doc = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="\(Self.csp)"><style>html,body{margin:0;padding:0;box-sizing:border-box;font-family:-apple-system,BlinkMacSystemFont,sans-serif;overflow-x:hidden;}*,*::before,*::after{box-sizing:inherit;}</style></head><body>\(safe)</body></html>
        """
        webView.loadHTMLString(doc, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHtml: String?
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Allow only the initial about:blank / srcdoc load; refuse all outbound navigations.
            if navigationAction.navigationType == .other, navigationAction.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
#endif

// MARK: - D1: Trusted Review & Submit Sheet

private struct CmsArtefactReviewSheet: View {
    @ObservedObject var store: CmsArtefactStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(
                        store.effectiveProjectName.map {
                            "Recording official decisions in “\($0)”, clearing linked Waiting on You cards, commenting on linked bugs, and notifying the owning agent once."
                        } ?? "Committing your drafted answers and notifying the owning agent once."
                    )
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                }
                .ripulThemedListRows()

                Section(themed: "Drafted decisions (\(store.stagedAnswers.count))") {
                    ForEach(store.stagedAnswers) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.title).font(.ripul(.subheadline).weight(.semibold))
                                if let bug = item.bugId {
                                    Text(bug).font(.ripul(.caption2)).foregroundStyle(.ripul(.textSecondary))
                                }
                            }
                            Text(item.choice).font(.ripul(.body)).foregroundStyle(.ripul(.accent))
                            if let note = item.note {
                                Text("Note: \(note)").font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .ripulThemedListRows()
            }
            .ripulThemedList()
            .navigationTitle("Review & Submit")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(store.submitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.submitting ? "Submitting…" : "Submit") {
                        Task {
                            if await store.commit(items: store.stagedAnswers) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(store.submitting || store.stagedAnswers.isEmpty)
                    .uiKitIdentifier("CmsArtefact.confirmSubmit")
                }
            }
        }
    }
}

// MARK: - Live Bug Detail Sheet

private struct CmsArtefactBugDetailSheet: View {
    @ObservedObject var store: CmsArtefactStore
    let bugRef: String
    @Environment(\.dismiss) private var dismiss

    @State private var detail: CmsArtefactBugDetailEnvelope?
    @State private var loading = true
    @State private var error: String?
    @State private var commentText = ""
    @State private var posting = false

    @State private var triageStatus = "open"
    @State private var triagePriority = ""
    @State private var triageRelease = ""
    @State private var savingTriage = false
    @State private var triageNotice: String?
    @State private var triageError: String?
    @State private var lightboxGallery: NativeChatImageGallery?

    private static let statusChoices: [(value: String, label: String)] = [
        ("open", "Open"),
        ("in_progress", "In progress"),
        ("fixed", "Fixed"),
        ("verified", "Verified"),
        ("wont_fix", "Won't fix"),
    ]

    private static let priorityChoices: [(value: String, label: String)] = [
        ("", "No priority"),
        ("urgent", "Urgent"),
        ("high", "High"),
        ("normal", "Normal"),
        ("low", "Low"),
    ]

    private var triageDirty: Bool {
        guard let bug = detail?.bug else { return false }
        let origPriority = bug.priority ?? ""
        let origRelease = bug.targetRelease ?? ""
        return triageStatus != bug.status
            || triagePriority != origPriority
            || triageRelease.trimmingCharacters(in: .whitespacesAndNewlines) != origRelease
    }

    private func syncTriageFields(from bug: CmsArtefactBugSummary) {
        triageStatus = bug.status
        triagePriority = bug.priority ?? ""
        triageRelease = bug.targetRelease ?? ""
    }

    var body: some View {
        NavigationStack {
            List {
                if loading && detail == nil {
                    ProgressView("Loading bug…")
                } else if let error {
                    Text(error).foregroundStyle(.ripul(.danger))
                } else if let detail {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("B\(detail.bug.number)")
                                    .font(.ripul(.caption).weight(.bold))
                                    .foregroundStyle(.ripul(.accent))
                                Text(detail.bug.status.replacingOccurrences(of: "_", with: " "))
                                    .font(.ripul(.caption).weight(.semibold))
                                Text(detail.bug.severity)
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.textSecondary))
                                if let prio = detail.bug.priority, !prio.isEmpty {
                                    Text("· \(prio)")
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                if let rel = detail.bug.targetRelease, !rel.isEmpty {
                                    Text("· \(rel)")
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                            }
                            Text(detail.bug.title).font(.ripul(.headline))
                            if let desc = detail.bug.description, !desc.isEmpty {
                                CmsArtefactMarkdownView(content: desc)
                                    .equatable()
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .ripulThemedListRows()

                    if store.canRun {
                        Section(themed: "Triage") {
                            RipulPicker("Status", selection: $triageStatus) {
                                ForEach(Self.statusChoices, id: \.value) { opt in
                                    Text(opt.label).tag(opt.value)
                                }
                            }
                            .uiKitIdentifier("CmsArtefact.bug.status")

                            RipulPicker("Priority", selection: $triagePriority) {
                                ForEach(Self.priorityChoices, id: \.value) { opt in
                                    Text(opt.label).tag(opt.value)
                                }
                            }
                            .uiKitIdentifier("CmsArtefact.bug.priority")

                            TextField("Target release (e.g. 3.1, 3.2)", text: $triageRelease)
                                .font(.ripul(.body))
                                .uiKitIdentifier("CmsArtefact.bug.targetRelease")

                            Button(savingTriage ? "Saving…" : "Save triage") {
                                guard !savingTriage, triageDirty else { return }
                                savingTriage = true
                                triageNotice = nil
                                triageError = nil
                                Task {
                                    defer { savingTriage = false }
                                    do {
                                        let updated = try await store.patchBug(
                                            bugId: detail.bug.id,
                                            status: triageStatus,
                                            priority: triagePriority,
                                            targetRelease: triageRelease
                                        )
                                        self.detail = CmsArtefactBugDetailEnvelope(
                                            bug: updated,
                                            comments: detail.comments,
                                            attachments: detail.attachments
                                        )
                                        syncTriageFields(from: updated)
                                        triageNotice = "Saved triage changes."
                                    } catch {
                                        triageError = error.localizedDescription
                                    }
                                }
                            }
                            .disabled(!triageDirty || savingTriage)
                            .uiKitIdentifier("CmsArtefact.bug.saveTriage")

                            if let triageNotice {
                                Label(triageNotice, systemImage: "checkmark.circle.fill")
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.success))
                            }
                            if let triageError {
                                Label(triageError, systemImage: "exclamationmark.triangle")
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.danger))
                            }
                        }
                        .ripulThemedListRows()
                    }

                    if let attachments = detail.attachments, !attachments.isEmpty {
                        Section(themed: "Attachments (\(attachments.count))") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(attachments) { att in
                                        if let url = URL(string: att.url) {
                                            if att.isVideo {
                                                Link(destination: url) {
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        ZStack {
                                                            Color.ripul(.surfaceSunken)
                                                            VStack(spacing: 6) {
                                                                Image(systemName: "play.circle.fill")
                                                                    .font(.ripulIcon(size: 32, weight: .regular))
                                                                    .foregroundStyle(.ripul(.accent))
                                                                Text(att.filename ?? "Play video")
                                                                    .font(.ripul(.caption2))
                                                                    .foregroundStyle(.ripul(.textSecondary))
                                                                    .lineLimit(1)
                                                                    .padding(.horizontal, 8)
                                                            }
                                                        }
                                                        .frame(width: 164, height: 118)
                                                        if let cap = att.caption, !cap.isEmpty {
                                                            Text(cap)
                                                                .font(.ripul(.caption2))
                                                                .foregroundStyle(.ripul(.textSecondary))
                                                                .lineLimit(1)
                                                                .padding(.horizontal, 8)
                                                                .padding(.bottom, 6)
                                                        }
                                                    }
                                                    .frame(width: 164, alignment: .leading)
                                                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .stroke(Color.ripul(.separator), lineWidth: 1)
                                                    )
                                                }
                                            } else {
                                                Button {
                                                    let imageAttachments = attachments
                                                        .filter { !$0.isVideo && URL(string: $0.url) != nil }
                                                        .map { imgAtt in
                                                            NativeChatImageAttachment(
                                                                id: imgAtt.id,
                                                                mediaType: imgAtt.mediaType ?? "image/jpeg",
                                                                url: imgAtt.url,
                                                                name: imgAtt.caption ?? imgAtt.filename,
                                                                width: imgAtt.width,
                                                                height: imgAtt.height
                                                            )
                                                        }
                                                    let startIndex = imageAttachments.firstIndex(where: { $0.id == att.id }) ?? 0
                                                    lightboxGallery = NativeChatImageGallery(
                                                        attachments: imageAttachments,
                                                        initialIndex: startIndex
                                                    )
                                                } label: {
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        AsyncImage(url: url) { phase in
                                                            switch phase {
                                                            case .success(let image):
                                                                image.resizable().scaledToFill()
                                                            case .failure:
                                                                Color.ripul(.surfaceSunken)
                                                                    .overlay(
                                                                        Image(systemName: "photo")
                                                                            .foregroundStyle(.ripul(.textSecondary))
                                                                    )
                                                            default:
                                                                Color.ripul(.surfaceSunken)
                                                                    .overlay(ProgressView())
                                                            }
                                                        }
                                                        .frame(width: 164, height: 118)
                                                        .clipped()
                                                        if let cap = att.caption ?? att.filename, !cap.isEmpty {
                                                            Text(cap)
                                                                .font(.ripul(.caption2))
                                                                .foregroundStyle(.ripul(.textSecondary))
                                                                .lineLimit(1)
                                                                .padding(.horizontal, 8)
                                                                .padding(.bottom, 6)
                                                        }
                                                    }
                                                    .frame(width: 164, alignment: .leading)
                                                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .stroke(Color.ripul(.separator), lineWidth: 1)
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .uiKitIdentifier("CmsArtefact.bug.attachments")
                        }
                        .ripulThemedListRows()
                    }

                    if let comments = detail.comments, !comments.isEmpty {
                        Section(themed: "Comments (\(comments.count))") {
                            ForEach(comments) { c in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(c.authorName ?? "Someone")
                                        .font(.ripul(.caption).weight(.semibold))
                                        .foregroundStyle(.ripul(.textSecondary))
                                    CmsArtefactMarkdownView(content: c.body)
                                        .equatable()
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .ripulThemedListRows()
                    }

                    Section(themed: "Add comment") {
                        TextField("Write a comment…", text: $commentText, axis: .vertical)
                            .lineLimit(2...5)
                        Button(posting ? "Posting…" : "Post comment") {
                            let body = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !body.isEmpty, !posting else { return }
                            posting = true
                            Task {
                                defer { posting = false }
                                do {
                                    try await store.postBugComment(bugId: detail.bug.id, body: body)
                                    commentText = ""
                                    let refreshed = try await store.fetchBugDetail(detail.bug.id)
                                    self.detail = refreshed
                                    syncTriageFields(from: refreshed.bug)
                                } catch {
                                    self.error = error.localizedDescription
                                }
                            }
                        }
                        .disabled(commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || posting)
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .navigationTitle(detail.map { "B\($0.bug.number)" } ?? bugRef)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .ripulSheet(item: $lightboxGallery) { gallery in
                NativeChatImageZoomSheet(gallery: gallery) {
                    lightboxGallery = nil
                }
            }
            .task {
                loading = true
                defer { loading = false }
                do {
                    let loaded = try await store.fetchBugDetail(bugRef)
                    detail = loaded
                    syncTriageFields(from: loaded.bug)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }
}
