import Combine
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(iOS)
import PhotosUI
#endif

// Sidebar discussion threads anchored to a question card.
//
// Lets the user jump straight from a question card — in Waiting on You, the
// Questions list, or inside a busy chat — into a focused back-and-forth thread
// with the same agent session before (or after) committing an answer.
//
// The question card stays pinned at the top of the thread, updates live if the
// agent amends its choices via `question_card`, and supports two-step OK
// confirmation to answer right from the thread without leaving it.

public enum QuestionThreadTab: String, CaseIterable, Hashable, Sendable {
    case question
    case discussion
}

public struct QuestionThreadOpenRequest: Identifiable, Hashable, Sendable {
    public let chatId: String
    public let questionId: String
    public let threadId: String?
    public let title: String
    public let question: String
    public let machineId: String?
    public let fallbackFormThreadId: String?
    public let fallbackFormActionId: String?
    public let initialTab: QuestionThreadTab

    public var id: String { threadId ?? "\(chatId):\(questionId)" }

    public init(
        chatId: String,
        questionId: String,
        title: String,
        question: String,
        machineId: String? = nil,
        fallbackFormThreadId: String? = nil,
        fallbackFormActionId: String? = nil,
        threadId: String? = nil,
        initialTab: QuestionThreadTab = .discussion
    ) {
        self.chatId = chatId
        self.questionId = questionId
        self.threadId = threadId
        self.title = title
        self.question = question
        self.machineId = machineId
        self.fallbackFormThreadId = fallbackFormThreadId
        self.fallbackFormActionId = fallbackFormActionId
        self.initialTab = initialTab
    }

    public init(pending: PendingAgentQuestion) {
        self.init(
            chatId: pending.chatId,
            questionId: pending.questionId,
            title: pending.header ?? (pending.title.isEmpty ? "Question discussion" : pending.title),
            question: pending.question,
            machineId: pending.machineId,
            fallbackFormThreadId: pending.threadId,
            fallbackFormActionId: pending.actionId
        )
    }

    public init(history: QuestionHistoryItem) {
        self.init(
            chatId: history.chatId,
            questionId: history.questionId,
            title: history.header ?? (history.title.isEmpty ? "Question discussion" : history.title),
            question: history.question,
            machineId: history.machineId
        )
    }

    public init(record: QuestionThreadRecord) {
        self.init(
            chatId: record.chatId,
            questionId: record.anchorKind == "topic" ? "" : (record.anchorId ?? ""),
            title: record.title.isEmpty ? "Topic" : record.title,
            question: record.anchorKind == "topic" ? "" : (record.lastMessagePreview ?? ""),
            machineId: record.machineId,
            threadId: record.id
        )
    }
}

public struct QuestionThreadRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let chatId: String
    public let machineId: String?
    public let anchorKind: String
    public let anchorId: String?
    public let title: String
    public let summary: String?
    public let defaultAgentKey: String?
    public let defaultAgentTitle: String?
    public let pinned: Bool?
    public let status: String
    public let contextMode: String?
    public let workerChatId: String?
    public let forkedAt: Double?
    public let forkStrategy: String?
    public let messageCount: Int
    public let createdAt: Double
    public let updatedAt: Double
    public let closedAt: Double?
    public let lastMessagePreview: String?
    public let lastSenderKind: String?
    public let lastSenderName: String?
    public let activeState: String?
    public let activeGoal: String?

    public var isForked: Bool { contextMode == "forked" }
    public var isRoomTopic: Bool { anchorKind == "topic" && chatId.hasPrefix("room_") }
    public var isPinned: Bool { pinned == true }

    /// Extract the owning agent's chatId from `agent:<machineId>/<chatId>`.
    public var defaultAgentChatId: String? {
        guard let key = defaultAgentKey, key.hasPrefix("agent:") else { return nil }
        let rest = key.dropFirst("agent:".count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let cid = String(rest[rest.index(after: slash)...])
        return cid.isEmpty ? nil : cid
    }

    /// Chat id whose live action stream belongs to this thread: the isolated
    /// `workerChatId` once forked, the default room agent's chatId for a room topic,
    /// otherwise the owning parent `chatId`.
    public var streamChatId: String {
        if isForked, let workerChatId, !workerChatId.isEmpty {
            return workerChatId
        }
        if isRoomTopic, let agentChatId = defaultAgentChatId {
            return agentChatId
        }
        return chatId
    }

    public var forkStrategyBadge: String {
        switch forkStrategy {
        case "native-fork": return "Full copy"
        case "briefed-fresh": return "Briefed"
        default: return "Isolated"
        }
    }

    public init(
        id: String,
        chatId: String,
        machineId: String? = nil,
        anchorKind: String = "question",
        anchorId: String? = nil,
        title: String,
        summary: String? = nil,
        defaultAgentKey: String? = nil,
        defaultAgentTitle: String? = nil,
        pinned: Bool? = nil,
        status: String = "open",
        contextMode: String? = nil,
        workerChatId: String? = nil,
        forkedAt: Double? = nil,
        forkStrategy: String? = nil,
        messageCount: Int = 0,
        createdAt: Double = 0,
        updatedAt: Double = 0,
        closedAt: Double? = nil,
        lastMessagePreview: String? = nil,
        lastSenderKind: String? = nil,
        lastSenderName: String? = nil,
        activeState: String? = nil,
        activeGoal: String? = nil
    ) {
        self.id = id
        self.chatId = chatId
        self.machineId = machineId
        self.anchorKind = anchorKind
        self.anchorId = anchorId
        self.title = title
        self.summary = summary
        self.defaultAgentKey = defaultAgentKey
        self.defaultAgentTitle = defaultAgentTitle
        self.pinned = pinned
        self.status = status
        self.contextMode = contextMode
        self.workerChatId = workerChatId
        self.forkedAt = forkedAt
        self.forkStrategy = forkStrategy
        self.messageCount = messageCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.lastMessagePreview = lastMessagePreview
        self.lastSenderKind = lastSenderKind
        self.lastSenderName = lastSenderName
        self.activeState = activeState
        self.activeGoal = activeGoal
    }
}

public struct QuestionThreadListResponse: Codable, Equatable, Sendable {
    public let threads: [QuestionThreadRecord]
}

public struct QuestionThreadMessage: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let threadId: String
    public let seq: Int
    public let senderKind: String
    public let senderId: String
    public let senderName: String
    public let body: String
    public let inReplyTo: String?
    public let deliveryState: String?
    public let deliveryDetail: String?
    public let deliveryGoal: String?
    public let createdAt: Double
    public let updatedAt: Double

    public var isHuman: Bool { senderKind == "human" }
    public var isAgent: Bool { senderKind == "agent" }
    public var isSystem: Bool { senderKind == "system" }

    public var isInFlight: Bool {
        guard isHuman, let state = deliveryState else { return false }
        return QuestionThreadRules.inFlightStates.contains(state)
    }
}

public struct QuestionThreadCardSnapshot: Codable, Equatable, Sendable {
    public let questionId: String
    public let chatId: String
    public let chatTitle: String
    public let question: String
    public let header: String?
    public let options: [PendingQuestionOption]?
    public let multiSelect: Bool?
    public let allowsText: Bool?
    public let dateInput: PendingQuestionDateInput?
    public let decision: PendingQuestionDecision?
    public let project: String?
    public let formThreadId: String?
    public let formActionId: String?
    public let machineId: String?
    public let amendedAt: Double?
    public let closed: Bool
    public let outcome: String?
    public let outcomeNote: String?
    public let answer: String?
    public let answeredBy: String?
    public let answeredAt: Double?
    public let recipients: [String]?

    public func asPendingQuestion(fallbackThreadId: String? = nil, fallbackActionId: String? = nil, fallbackMachineId: String? = nil) -> PendingAgentQuestion {
        PendingAgentQuestion(
            chatId: chatId,
            questionId: questionId,
            title: chatTitle,
            question: question,
            blocking: 0,
            createdAt: amendedAt ?? Date().timeIntervalSince1970 * 1000,
            expiresAt: nil,
            kind: "question",
            options: options,
            multiSelect: multiSelect,
            allowsText: allowsText,
            dateInput: dateInput,
            header: header,
            machineId: machineId ?? fallbackMachineId,
            threadId: formThreadId ?? fallbackThreadId,
            actionId: formActionId ?? fallbackActionId,
            project: project,
            decision: decision,
            recipients: recipients
        )
    }
}

public struct QuestionThreadResponse: Codable, Equatable, Sendable {
    public let thread: QuestionThreadRecord
    public let messages: [QuestionThreadMessage]
    public let question: QuestionThreadCardSnapshot?
    public let hasOlder: Bool?
    public let olderCount: Int?

    public init(
        thread: QuestionThreadRecord,
        messages: [QuestionThreadMessage],
        question: QuestionThreadCardSnapshot?,
        hasOlder: Bool? = nil,
        olderCount: Int? = nil
    ) {
        self.thread = thread
        self.messages = messages
        self.question = question
        self.hasOlder = hasOlder
        self.olderCount = olderCount
    }
}

public enum QuestionThreadRules {
    public static let inFlightStates: Set<String> = ["sending", "delivered", "queued", "working", "steered"]

    public static let starterPrompts: [String] = [
        "Compare the trade-offs between these options",
        "What do you recommend and why?",
        "Any risks I should know before choosing?",
    ]

    public static func deliveryStatusText(for message: QuestionThreadMessage) -> String? {
        guard message.isHuman, let state = message.deliveryState else { return nil }
        switch state {
        case "sending": return "Sending…"
        case "delivered": return "Sent to agent…"
        case "queued": return "Queued behind current task…"
        case "working":
            if let goal = message.deliveryGoal, !goal.isEmpty { return "Working: \(goal)" }
            return "Working on it…"
        case "steered": return "Steered into current task…"
        case "paused": return "Waiting — agent is paused"
        case "waiting": return "Waiting for input in its chat"
        case "not-delivered": return message.deliveryDetail ?? "Could not reach the Mac"
        case "failed": return message.deliveryDetail ?? "Turn failed"
        case "stopped": return message.deliveryDetail ?? "Stopped"
        default: return nil
        }
    }

    public static func isErrorState(_ state: String?) -> Bool {
        state == "not-delivered" || state == "failed"
    }

    /// Button label on a question card: "Discuss" when empty, "Discuss · N" once messages exist.
    public static func discussButtonLabel(count: Int?) -> String {
        guard let count, count > 0 else { return "Discuss" }
        return "Discuss · \(count)"
    }

    /// Button label on an in-chat question card (main timeline, where sidebar turns are folded away).
    public static func inChatDiscussLabel(count: Int?, completed: Bool) -> String {
        if let count, count > 0 {
            return completed ? "Discussion · \(count)" : "Discuss · \(count)"
        }
        return completed ? "Discussion thread" : "Discuss before answering"
    }

    public static func questionTabTitle(updated: Bool, answered: Bool, withdrawn: Bool) -> String {
        if updated { return "Question •" }
        if answered { return "Question ✓" }
        if withdrawn { return "Question" }
        return "Question"
    }

    public static func discussionTabTitle(messageCount: Int) -> String {
        messageCount > 0 ? "Discussion · \(messageCount)" : "Discussion"
    }

    public nonisolated static func decodeResponse(_ data: Data) -> QuestionThreadResponse? {
        try? JSONDecoder().decode(QuestionThreadResponse.self, from: data)
    }

    public nonisolated static func decodeListResponse(_ data: Data) -> [QuestionThreadRecord]? {
        (try? JSONDecoder().decode(QuestionThreadListResponse.self, from: data))?.threads
    }

    /// Filter and order active threads for the single bottom-of-chat Active Thread Bar.
    /// Excludes closed threads and 0-message drafts; surfaces in-flight live turns first,
    /// then most recently updated.
    public static func activeThreads(from threads: [QuestionThreadRecord]) -> [QuestionThreadRecord] {
        threads
            .filter { $0.status == "open" && $0.messageCount > 0 }
            .sorted { a, b in
                let aLive = a.activeState != nil
                let bLive = b.activeState != nil
                if aLive != bLive { return aLive }
                return a.updatedAt > b.updatedAt
            }
    }

    /// Filter and order room topics for the Topics-first room view.
    /// Open before closed, pinned first, live working turns next, then most recently updated.
    public static func roomTopics(from threads: [QuestionThreadRecord], includeClosed: Bool = false) -> [QuestionThreadRecord] {
        threads
            .filter { $0.anchorKind == "topic" && (includeClosed || $0.status == "open") }
            .sorted { a, b in
                let aOpen = a.status == "open"
                let bOpen = b.status == "open"
                if aOpen != bOpen { return aOpen }
                if a.isPinned != b.isPinned { return a.isPinned }
                let aLive = a.activeState != nil
                let bLive = b.activeState != nil
                if aLive != bLive { return aLive }
                return a.updatedAt > b.updatedAt
            }
    }

    public static func activeThreadStatusText(state: String?, goal: String?) -> String? {
        guard let state, !state.isEmpty else { return nil }
        switch state {
        case "working":
            if let goal, !goal.isEmpty { return "Working: \(goal)" }
            return "Working…"
        case "queued": return "Queued behind current task…"
        case "steered": return "Steered into current task…"
        case "paused": return "Waiting — agent is paused"
        case "waiting": return "Waiting for input"
        default: return nil
        }
    }

    public static func activeThreadSubtitle(for thread: QuestionThreadRecord) -> String {
        if let live = activeThreadStatusText(state: thread.activeState, goal: thread.activeGoal) {
            return live
        }
        let collapsed = thread.lastMessagePreview?
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ") ?? ""
        if collapsed.isEmpty {
            return "\(thread.messageCount) \(thread.messageCount == 1 ? "message" : "messages")"
        }
        return thread.lastSenderKind == "human" ? "You: \(collapsed)" : collapsed
    }

    /// Shimmering working status for `NativeChatInput`'s `waitingPlaceholder` while a
    /// thread turn is in flight (or nil when idle).
    public static func activeWorkingStatus(for messages: [QuestionThreadMessage], sending: Bool = false) -> String? {
        if let inFlight = messages.last(where: \.isInFlight) {
            return deliveryStatusText(for: inFlight) ?? "Working on it…"
        }
        return sending ? "Sending…" : nil
    }

    /// Merges a refreshed newest-tail page into already-loaded thread messages without
    /// discarding earlier pages the user loaded via `beforeSeq`.
    public static func mergeLatestWindow(
        existing: [QuestionThreadMessage],
        incoming: [QuestionThreadMessage],
        existingOlderCount: Int,
        incomingOlderCount: Int
    ) -> (messages: [QuestionThreadMessage], olderCount: Int) {
        guard !existing.isEmpty,
              let firstExistingSeq = existing.first?.seq,
              let lastExistingSeq = existing.last?.seq,
              let firstIncomingSeq = incoming.first?.seq,
              firstExistingSeq < firstIncomingSeq,
              lastExistingSeq + 1 >= firstIncomingSeq else {
            return (incoming, max(0, incomingOlderCount))
        }
        let incomingIds = Set(incoming.map(\.id))
        let preservedPrefix = existing.filter { $0.seq < firstIncomingSeq && !incomingIds.contains($0.id) }
        if preservedPrefix.isEmpty {
            return (incoming, max(0, incomingOlderCount))
        }
        let combined = (preservedPrefix + incoming).sorted { a, b in
            if a.seq != b.seq { return a.seq < b.seq }
            return a.createdAt < b.createdAt
        }
        return (combined, max(0, existingOlderCount))
    }

    /// Prepends an older page fetched with `beforeSeq` ahead of the currently loaded messages.
    public static func prependOlderPage(
        existing: [QuestionThreadMessage],
        olderPage: [QuestionThreadMessage]
    ) -> [QuestionThreadMessage] {
        guard !olderPage.isEmpty else { return existing }
        var seen = Set<String>()
        var combined: [QuestionThreadMessage] = []
        combined.reserveCapacity(olderPage.count + existing.count)
        for msg in olderPage + existing {
            if seen.insert(msg.id).inserted {
                combined.append(msg)
            }
        }
        return combined.sorted { a, b in
            if a.seq != b.seq { return a.seq < b.seq }
            return a.createdAt < b.createdAt
        }
    }

    /// Projects thread messages into `NativeChatMessage` values so `QuestionThreadView`
    /// renders through the exact same `NativeChatView` / `NativeChatList` / `NativeChatMarkdownBody`
    /// pipeline as regular chats and rooms.
    public static func nativeChatMessages(
        from messages: [QuestionThreadMessage],
        chatId: String,
        agentName: String? = nil,
        currentUserId: String? = nil
    ) -> [NativeChatMessage] {
        messages.map { msg in
            if msg.isSystem {
                var item = NativeChatMessage(
                    id: msg.id,
                    chatId: chatId,
                    role: .assistant,
                    content: msg.body,
                    status: "completed",
                    method: "system-status",
                    timestamp: msg.createdAt
                )
                item.systemStatus = NativeSystemStatusInfo(
                    severity: "info",
                    title: nil,
                    message: msg.body,
                    isSharedEvent: true
                )
                return item
            }
            if msg.isHuman {
                let isOwn = currentUserId.map { $0 == msg.senderId } ?? true
                var item = NativeChatMessage(
                    id: msg.id,
                    chatId: chatId,
                    role: .user,
                    content: msg.body,
                    status: "completed",
                    method: "user-message",
                    senderLabel: msg.senderName.isEmpty ? nil : msg.senderName,
                    timestamp: msg.createdAt
                )
                item.isOwnMessage = isOwn
                item.isGroupChat = !isOwn
                item.deliveryStatus = deliveryStatusText(for: msg)
                return item
            }
            let fallbackName = (agentName?.isEmpty == false) ? agentName : nil
            let label = msg.senderName.isEmpty ? fallbackName : msg.senderName
            return NativeChatMessage(
                id: msg.id,
                chatId: chatId,
                role: .assistant,
                content: msg.body,
                status: "completed",
                method: "llmRequest",
                senderLabel: label,
                timestamp: msg.createdAt
            )
        }
    }
}

/// Real-time WebSocket/APNs push payload indicating a sidebar thread changed.
public struct ThreadLivePushEvent: Equatable, Sendable {
    public let chatId: String
    public let threadId: String
    public let anchorKind: String?
    public let anchorId: String?
    public let kind: String
    public let messageId: String?
    public let messageCount: Int?
    public let seq: Int?
    public let deliveryState: String?
    public let deliveryGoal: String?

    public init(
        chatId: String,
        threadId: String,
        anchorKind: String? = nil,
        anchorId: String? = nil,
        kind: String = "message",
        messageId: String? = nil,
        messageCount: Int? = nil,
        seq: Int? = nil,
        deliveryState: String? = nil,
        deliveryGoal: String? = nil
    ) {
        self.chatId = chatId
        self.threadId = threadId
        self.anchorKind = anchorKind
        self.anchorId = anchorId
        self.kind = kind
        self.messageId = messageId
        self.messageCount = messageCount
        self.seq = seq
        self.deliveryState = deliveryState
        self.deliveryGoal = deliveryGoal
    }
}

public extension Notification.Name {
    static let ripulThreadEvent = Notification.Name("ripulThreadEvent")
    static let ripulThreadWindowDidClose = Notification.Name("ripulThreadWindowDidClose")
}

/// Main-actor bus carrying live in-flight `NativeChatMessage` rows (tool calls,
/// thinking blocks, streaming prose) for open sidebar thread views.
@MainActor
public final class ThreadLiveStreamBus {
    public static let shared = ThreadLiveStreamBus()
    private var latestByThread: [String: [NativeChatMessage]] = [:]
    private var listeners: [UUID: (String, [NativeChatMessage]) -> Void] = [:]

    private init() {}

    public func publish(threadId: String, messages: [NativeChatMessage]) {
        guard !threadId.isEmpty else { return }
        if messages.isEmpty {
            latestByThread.removeValue(forKey: threadId)
        } else {
            latestByThread[threadId] = messages
        }
        for handler in listeners.values {
            handler(threadId, messages)
        }
    }

    public func messages(for threadId: String) -> [NativeChatMessage] {
        latestByThread[threadId] ?? []
    }

    public func subscribe(_ handler: @escaping (String, [NativeChatMessage]) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        return id
    }

    public func unsubscribe(_ id: UUID) {
        listeners.removeValue(forKey: id)
    }

    public func clear(threadId: String) {
        latestByThread.removeValue(forKey: threadId)
    }
}

/// Off-main REST client for `/api/v1/threads/*` using the same Clerk token as PendingQuestionStore.
package actor QuestionThreadAPI {
    package static let shared = QuestionThreadAPI()

    func open(_ request: QuestionThreadOpenRequest, token: String) async throws -> QuestionThreadResponse {
        if let threadId = request.threadId, !threadId.isEmpty {
            return try await fetch(threadId: threadId, token: token)
        }
        return try await openForQuestion(request, token: token)
    }

    func openForQuestion(_ request: QuestionThreadOpenRequest, token: String) async throws -> QuestionThreadResponse {
        let url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads/for-question")
        var payload: [String: Any] = [
            "chatId": request.chatId,
            "questionId": request.questionId,
            "title": request.title,
        ]
        if let machineId = request.machineId, !machineId.isEmpty {
            payload["machineId"] = machineId
        }
        return try await post(url: url, payload: payload, token: token)
    }

    package func fetch(threadId: String, beforeSeq: Int? = nil, token: String) async throws -> QuestionThreadResponse {
        let encoded = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let baseURL = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads/\(encoded)")
        let url: URL
        if let beforeSeq, beforeSeq > 0 {
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "beforeSeq", value: String(beforeSeq))]
            url = components?.url ?? baseURL
        } else {
            url = baseURL
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response: response, data: data)
        guard let decoded = QuestionThreadRules.decodeResponse(data) else {
            throw NSError(domain: "QuestionThreadAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unexpected thread response."])
        }
        return decoded
    }

    func listOpenThreads(chatId: String, token: String) async throws -> [QuestionThreadRecord] {
        var components = URLComponents(
            url: AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "chatId", value: chatId),
            URLQueryItem(name: "status", value: "open"),
        ]
        guard let url = components?.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response: response, data: data)
        return QuestionThreadRules.decodeListResponse(data) ?? []
    }

    package func listTopics(chatId: String, token: String) async throws -> [QuestionThreadRecord] {
        var components = URLComponents(
            url: AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "chatId", value: chatId),
            URLQueryItem(name: "anchorKind", value: "topic"),
        ]
        guard let url = components?.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response: response, data: data)
        return QuestionThreadRules.decodeListResponse(data) ?? []
    }

    package func createTopic(chatId: String, title: String, summary: String? = nil, token: String) async throws -> QuestionThreadResponse {
        let url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads")
        var payload: [String: Any] = ["chatId": chatId, "title": title]
        if let summary, !summary.isEmpty { payload["summary"] = summary }
        return try await post(url: url, payload: payload, token: token)
    }

    package func updateTopic(threadId: String, payload: [String: Any], token: String) async throws -> QuestionThreadResponse {
        let encoded = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads/\(encoded)/update")
        return try await post(url: url, payload: payload, token: token)
    }

    func sendMessage(
        threadId: String,
        text: String,
        clientMessageId: String,
        machineId: String?,
        mode: String? = nil,
        addressedTo: [String] = [],
        token: String
    ) async throws -> QuestionThreadResponse {
        let encoded = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads/\(encoded)/messages")
        var payload: [String: Any] = ["text": text, "clientMessageId": clientMessageId]
        if let machineId, !machineId.isEmpty { payload["machineId"] = machineId }
        if let mode, !mode.isEmpty { payload["mode"] = mode }
        if !addressedTo.isEmpty { payload["addressedTo"] = addressedTo }
        return try await post(url: url, payload: payload, token: token)
    }

    func fork(threadId: String, token: String) async throws -> QuestionThreadResponse {
        let encoded = threadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threadId
        let url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/threads/\(encoded)/fork")
        return try await post(url: url, payload: [:], token: token)
    }

    private func post(url: URL, payload: [String: Any], token: String) async throws -> QuestionThreadResponse {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 30
        req.httpBody = try JSONSerialization.data(withJSONObject: payload) // main-thread-ok: runs inside QuestionThreadAPI actor off the main thread
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response: response, data: data)
        guard let decoded = QuestionThreadRules.decodeResponse(data) else {
            throw NSError(domain: "QuestionThreadAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unexpected thread response."])
        }
        return decoded
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] // main-thread-ok: runs inside QuestionThreadAPI actor off the main thread
            let errObj = parsed?["error"] as? [String: Any]
            let message = (errObj?["message"] as? String) ?? (parsed?["error"] as? String) ?? "Request failed (HTTP \(http.statusCode))"
            throw NSError(domain: "QuestionThreadAPI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}

#if os(iOS)
/// Live state for a single open Question Thread screen, backed by a dedicated
/// `NativeChatMessageStore` so messages render through `NativeChatView`.
@MainActor @Observable
final class QuestionThreadModel {
    let request: QuestionThreadOpenRequest
    @ObservationIgnored let chatStore = NativeChatMessageStore()
    private(set) var thread: QuestionThreadRecord?
    private(set) var messages: [QuestionThreadMessage] = []
    private(set) var question: QuestionThreadCardSnapshot?
    private(set) var loading = false
    private(set) var loadingOlder = false
    private(set) var olderCount = 0
    private(set) var sending = false
    private(set) var forking = false
    private(set) var updatingStatus = false
    var roomTopicMode: String = "agent"
    private(set) var error: String?
    private(set) var justUpdatedCard = false

    @ObservationIgnored private var pendingLocalMessages: [QuestionThreadMessage] = []
    @ObservationIgnored private var liveStreamMessages: [NativeChatMessage] = []
    @ObservationIgnored private var lastAmendedAt: Double?
    @ObservationIgnored let hasSeededMessages: Bool
    @ObservationIgnored let initialFetchedAt: TimeInterval?
    @ObservationIgnored var onResponseApplied: ((QuestionThreadResponse) -> Void)?

    init(
        request: QuestionThreadOpenRequest,
        initialRecord: QuestionThreadRecord? = nil,
        initialMessages: [QuestionThreadMessage]? = nil,
        initialOlderCount: Int? = nil,
        initialFetchedAt: TimeInterval? = nil,
        onResponseApplied: ((QuestionThreadResponse) -> Void)? = nil
    ) {
        self.request = request
        self.thread = initialRecord
        self.olderCount = max(0, initialOlderCount ?? 0)
        self.initialFetchedAt = initialFetchedAt
        self.onResponseApplied = onResponseApplied
        if let initialMessages {
            self.messages = initialMessages
            self.hasSeededMessages = true
            self.syncChatStore(loadingState: .ready)
        } else {
            self.hasSeededMessages = false
            if initialRecord?.isRoomTopic == true {
                self.chatStore.applyLoadingState(.loading, chatId: request.chatId)
            }
        }
    }

    var nonSystemMessageCount: Int {
        combinedMessages.filter { !$0.isSystem }.count
    }

    func clearCardUpdatedBadge() {
        justUpdatedCard = false
    }

    var latestInFlightMessageId: String? {
        combinedMessages.last(where: \.isInFlight)?.id
    }

    var hasInFlight: Bool {
        messages.contains(where: \.isInFlight) || !pendingLocalMessages.isEmpty
    }

    var activeWorkingStatus: String? {
        let combined = combinedMessages
        return QuestionThreadRules.activeWorkingStatus(for: combined, sending: sending)
    }

    func updateLiveStream(_ rows: [NativeChatMessage]) {
        guard hasInFlight else {
            if !liveStreamMessages.isEmpty {
                liveStreamMessages = []
                syncChatStore(loadingState: .ready)
            }
            return
        }
        guard rows != liveStreamMessages else { return }
        liveStreamMessages = rows
        syncChatStore(loadingState: .ready)
    }

    private var combinedMessages: [QuestionThreadMessage] {
        guard !pendingLocalMessages.isEmpty else { return messages }
        let serverIds = Set(messages.map(\.id))
        let extras = pendingLocalMessages.filter { !serverIds.contains($0.id) }
        return extras.isEmpty ? messages : (messages + extras)
    }

    private func syncChatStore(loadingState: NativeChatLoadingState = .ready) {
        var projected = QuestionThreadRules.nativeChatMessages(
            from: combinedMessages,
            chatId: request.chatId,
            agentName: question?.chatTitle,
            currentUserId: PendingQuestionStore.shared.accountId
        )
        if hasInFlight, !liveStreamMessages.isEmpty {
            let existingIds = Set(projected.map(\.id))
            let extras = liveStreamMessages.compactMap { row -> NativeChatMessage? in
                guard !existingIds.contains(row.id) else { return nil }
                var copy = row
                copy.hiddenInChat = false
                return copy
            }
            projected.append(contentsOf: extras)
        }
        chatStore.applyMessages(projected, chatId: request.chatId, loadingState: loadingState, truncatedCount: olderCount)
    }

    func open(waitBeforeApply: (@MainActor () async -> Void)? = nil) async {
        guard let token = PendingQuestionStore.shared.historyToken() else {
            await waitBeforeApply?()
            error = "Sign in to Ripul to open discussion threads."
            syncChatStore(loadingState: .ready)
            return
        }
        let showSpinner = messages.isEmpty
        if showSpinner {
            loading = true
            chatStore.applyLoadingState(.loading, chatId: request.chatId)
        }
        error = nil
        defer { loading = false }
        do {
            let res = try await QuestionThreadAPI.shared.open(request, token: token)
            await waitBeforeApply?()
            guard !Task.isCancelled else { return }
            apply(res)
        } catch {
            await waitBeforeApply?()
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            syncChatStore(loadingState: .ready)
        }
    }

    func refresh() async {
        guard let threadId = thread?.id, let token = PendingQuestionStore.shared.historyToken() else { return }
        if let res = try? await QuestionThreadAPI.shared.fetch(threadId: threadId, token: token) {
            apply(res)
        }
    }

    func loadOlder() async {
        guard !loadingOlder,
              olderCount > 0,
              let threadId = thread?.id ?? request.threadId,
              let earliestSeq = messages.first?.seq,
              earliestSeq > 1,
              let token = PendingQuestionStore.shared.historyToken() else {
            return
        }
        loadingOlder = true
        defer { loadingOlder = false }
        if let res = try? await QuestionThreadAPI.shared.fetch(threadId: threadId, beforeSeq: earliestSeq, token: token) {
            thread = res.thread
            messages = QuestionThreadRules.prependOlderPage(existing: messages, olderPage: res.messages)
            olderCount = max(0, res.olderCount ?? 0)
            syncChatStore(loadingState: .ready)
            onResponseApplied?(QuestionThreadResponse(
                thread: res.thread,
                messages: messages,
                question: question ?? res.question,
                hasOlder: olderCount > 0,
                olderCount: olderCount
            ))
        }
    }

    func forkContext() async -> Bool {
        guard !forking else { return false }
        if thread == nil {
            await open()
        }
        guard let thread, !thread.isForked else { return true }
        guard let token = PendingQuestionStore.shared.historyToken() else {
            error = "Sign in to Ripul to fork this thread."
            return false
        }
        forking = true
        error = nil
        defer { forking = false }
        do {
            let res = try await QuestionThreadAPI.shared.fork(threadId: thread.id, token: token)
            apply(res)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func toggleStatus() async -> Bool {
        guard !updatingStatus, let thread else { return false }
        guard let token = PendingQuestionStore.shared.historyToken() else {
            error = "Sign in to Ripul to update this topic."
            return false
        }
        updatingStatus = true
        error = nil
        defer { updatingStatus = false }
        let nextStatus = thread.status == "closed" ? "open" : "closed"
        var payload: [String: Any] = ["status": nextStatus]
        if nextStatus == "closed", thread.isRoomTopic, let summary = thread.summary, !summary.isEmpty {
            payload["postOutcomeToFeed"] = true
        }
        do {
            let res = try await QuestionThreadAPI.shared.updateTopic(threadId: thread.id, payload: payload, token: token)
            apply(res)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func send(_ rawText: String, addressedTo: [String] = []) async -> Bool {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sending else { return false }
        if thread == nil {
            await open()
        }
        guard let threadId = thread?.id else { return false }
        guard let token = PendingQuestionStore.shared.historyToken() else {
            error = "Sign in to Ripul to send a message."
            return false
        }
        sending = true
        error = nil
        justUpdatedCard = false
        let isRoomTopic = thread?.isRoomTopic == true
        let activeMode = isRoomTopic ? roomTopicMode : nil
        let clientMessageId = "tm_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))"
        let nowMs = Date().timeIntervalSince1970 * 1000
        let optimistic = QuestionThreadMessage(
            id: clientMessageId,
            threadId: threadId,
            seq: (messages.last?.seq ?? 0) + pendingLocalMessages.count + 1,
            senderKind: "human",
            senderId: "local",
            senderName: "You",
            body: trimmed,
            inReplyTo: nil,
            deliveryState: (isRoomTopic && activeMode == "group") ? nil : "sending",
            deliveryDetail: nil,
            deliveryGoal: nil,
            createdAt: nowMs,
            updatedAt: nowMs
        )
        pendingLocalMessages.append(optimistic)
        syncChatStore(loadingState: .ready)
        defer { sending = false }
        do {
            let res = try await QuestionThreadAPI.shared.sendMessage(
                threadId: threadId,
                text: trimmed,
                clientMessageId: clientMessageId,
                machineId: question?.machineId ?? request.machineId,
                mode: activeMode,
                addressedTo: addressedTo,
                token: token
            )
            pendingLocalMessages.removeAll { $0.id == clientMessageId }
            apply(res)
            return true
        } catch {
            pendingLocalMessages.removeAll { $0.id == clientMessageId }
            syncChatStore(loadingState: .ready)
            self.error = error.localizedDescription
            return false
        }
    }

    private func apply(_ res: QuestionThreadResponse) {
        thread = res.thread
        let merged = QuestionThreadRules.mergeLatestWindow(
            existing: messages,
            incoming: res.messages,
            existingOlderCount: olderCount,
            incomingOlderCount: res.olderCount ?? 0
        )
        messages = merged.messages
        olderCount = merged.olderCount
        if !messages.contains(where: \.isInFlight) && pendingLocalMessages.isEmpty {
            liveStreamMessages = []
        }
        if let snapshot = res.question {
            if let prev = lastAmendedAt, let amended = snapshot.amendedAt, amended > prev {
                justUpdatedCard = true
            }
            if let amended = snapshot.amendedAt { lastAmendedAt = amended }
            question = snapshot
        }
        syncChatStore(loadingState: .ready)
        onResponseApplied?(QuestionThreadResponse(
            thread: res.thread,
            messages: messages,
            question: question ?? res.question,
            hasOlder: olderCount > 0,
            olderCount: olderCount
        ))
    }
}

/// Native presentation over whatever screen is active (used from in-chat question cards and Questions list).
@MainActor
public enum QuestionThreadWindow {
    private static weak var shown: UIViewController?
    /// Currently visible sidebar thread id (modal or pushed from Waiting on You),
    /// used to suppress redundant foreground push banners for the open thread.
    public private(set) static var activeThreadId: String?

    public static func setActiveThreadId(_ threadId: String?) {
        activeThreadId = threadId
    }

    public static func show(bridge: AgentBridge, request: QuestionThreadOpenRequest, onAnswered: (() -> Void)? = nil) {
        guard let top = topViewController() else { return }
        if let existing = shown {
            existing.dismiss(animated: false)
            shown = nil
        }
        let view = NavigationStack {
            QuestionThreadView(bridge: bridge, request: request, onAnswered: onAnswered)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { hide() }
                    }
                }
        }
        let host = UIHostingController(rootView: view.ripulThemeRoot())
        #if targetEnvironment(macCatalyst)
        host.modalPresentationStyle = .formSheet
        host.preferredContentSize = CGSize(width: 600, height: 760)
        #else
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        #endif
        host.view.accessibilityIdentifier = "QuestionThread.sheet"
        shown = host
        top.present(host, animated: true)
    }

    public static func hide() {
        guard let host = shown else { return }
        shown = nil
        host.dismiss(animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.filter { $0.activationState == .foregroundActive }.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

/// How `QuestionThreadView` is presented: inside its own modal sheet
/// (`QuestionThreadWindow`) or push-navigated inside `RipulAgentScreen`'s
/// `SlidePanelOverlay` (where `GlassTopBar` owns the title, back button,
/// Topics navigator, and overflow menu).
public enum QuestionThreadPresentation: Equatable, Sendable {
    case modal
    case pushed(topInset: CGFloat = 0)

    var isPushed: Bool {
        if case .pushed = self { return true }
        return false
    }

    var pushedTopInset: CGFloat {
        if case .pushed(let topInset) = self { return topInset }
        return 0
    }
}

/// Focused sidebar discussion view anchored to a question card or room topic.
/// Unified on `NativeChatView` + `NativeChatInput` so thread bubbles, Markdown,
/// code blocks, links, dictation, and Liquid Glass composer match regular chats.
public struct QuestionThreadView: View {
    let bridge: AgentBridge
    let request: QuestionThreadOpenRequest
    let presentation: QuestionThreadPresentation
    var onAnswered: (() -> Void)? = nil

    @State private var model: QuestionThreadModel
    @State private var selectedTab: QuestionThreadTab
    @State private var draft = ""
    @State private var customAnswerText = ""
    @State private var emptyAttachments: [NativeImageAttachment] = []
    @State private var emptyPhotos: [PhotosPickerItem] = []
    @State private var addressedParticipants: [String] = []
    @State private var composerHeight: CGFloat
    @State private var navigationBottomInset: CGFloat = 0
    @State private var composerCollapsed = false
    @State private var composerRestingDrop: CGFloat = 0
    @State private var composerRestingLift: CGFloat = 0
    @State private var speechProvider: Any? = nil
    @StoredDefault(SpeechPreferences.dictationProviderKey, store: SpeechPreferences.store) private var dictationProviderPreference = "apple"
    @State private var selectedIndices: Set<Int> = []
    @State private var sendingAnswer = false
    @State private var answerError: String?
    @State private var answeredBanner: String?
    @State private var showingForkConfirm = false
    @State private var liveStreamToken: UUID?
    @State private var subscribedThreadId: String?

    public init(
        bridge: AgentBridge,
        request: QuestionThreadOpenRequest,
        presentation: QuestionThreadPresentation = .modal,
        initialRecord: QuestionThreadRecord? = nil,
        initialMessages: [QuestionThreadMessage]? = nil,
        initialOlderCount: Int? = nil,
        initialFetchedAt: TimeInterval? = nil,
        onResponseApplied: ((QuestionThreadResponse) -> Void)? = nil,
        onAnswered: (() -> Void)? = nil
    ) {
        self.bridge = bridge
        self.request = request
        self.presentation = presentation
        self.onAnswered = onAnswered
        self._model = State(initialValue: QuestionThreadModel(
            request: request,
            initialRecord: initialRecord,
            initialMessages: initialMessages,
            initialOlderCount: initialOlderCount,
            initialFetchedAt: initialFetchedAt,
            onResponseApplied: onResponseApplied
        ))
        self._selectedTab = State(initialValue: request.initialTab)
        let hasModeToggle = (initialRecord?.isRoomTopic == true) && !(initialRecord?.defaultAgentTitle?.isEmpty ?? true)
        self._composerHeight = State(initialValue: hasModeToggle ? 116 : 88)
    }

    private var activeSnapshot: QuestionThreadCardSnapshot? { model.question }
    private var isRoomTopic: Bool { model.thread?.isRoomTopic == true }
    private var hasQuestionTab: Bool {
        if model.thread?.anchorKind == "topic" { return false }
        if model.thread?.anchorKind == "artefact_item" && request.questionId.isEmpty { return false }
        return activeSnapshot != nil || !request.questionId.isEmpty || !request.question.isEmpty
    }
    private var displayQuestion: String { activeSnapshot?.question ?? request.question }
    private var displayOptions: [PendingQuestionOption] { activeSnapshot?.options ?? [] }
    private var discussionCount: Int { max(model.thread?.messageCount ?? 0, model.nonSystemMessageCount) }
    private var isForked: Bool { model.thread?.isForked == true }
    private var streamChatId: String { model.thread?.streamChatId ?? request.chatId }

    public var body: some View {
        Group {
            if presentation == .modal {
                coreBody
                    .navigationTitle(hasQuestionTab ? "" : (model.thread?.title ?? request.title))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if hasQuestionTab {
                            ToolbarItem(placement: .principal) {
                                tabSwitcher
                            }
                        } else if let thread = model.thread {
                            ToolbarItem(placement: .topBarTrailing) {
                                Menu {
                                    Button {
                                        Task { _ = await model.toggleStatus() }
                                    } label: {
                                        Label(
                                            thread.status == "closed" ? "Reopen topic" : "Resolve topic",
                                            systemImage: thread.status == "closed" ? "arrow.uturn.backward.circle" : "checkmark.circle"
                                        )
                                    }
                                    .disabled(model.updatingStatus)

                                    if thread.isForked {
                                        Label("Forked · Isolated context", systemImage: "arrow.triangle.branch")
                                    } else if thread.defaultAgentKey != nil {
                                        Button {
                                            showingForkConfirm = true
                                        } label: {
                                            Label(
                                                model.forking ? "Forking…" : "Fork into own chat",
                                                systemImage: "arrow.triangle.branch"
                                            )
                                        }
                                        .disabled(model.forking || model.sending)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .accessibilityLabel("Topic actions")
                                }
                                .uiKitIdentifier("QuestionThread.topicActions")
                            }
                        }
                    }
            } else {
                coreBody
            }
        }
    }

    private var coreBody: some View {
        VStack(spacing: 0) {
            if hasQuestionTab && selectedTab == .question {
                questionTab
            } else {
                discussionTab
            }
        }
        .background(Color.ripul(.canvas).ignoresSafeArea())
        .onChange(of: selectedTab) { _, nextTab in
            if nextTab == .question {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .onAppear {
            if let activeId = model.thread?.id ?? request.threadId {
                QuestionThreadWindow.setActiveThreadId(activeId)
            }
            if presentation.isPushed {
                bridge.roomTopics.onToggleActiveTopicStatus = { [model] in
                    Task { @MainActor in _ = await model.toggleStatus() }
                }
                bridge.roomTopics.onRequestForkActiveTopic = {
                    showingForkConfirm = true
                }
                // Defer speech provider init, live-stream subscription, and bar sync
                // until the GPU slide-in settles (handled in `.task(id: request.id)`).
            } else {
                if speechProvider == nil { speechProvider = makeSpeechProvider() }
                attachLiveStreamListenerIfNeeded()
            }
        }
        .onDisappear {
            if let token = liveStreamToken {
                ThreadLiveStreamBus.shared.unsubscribe(token)
                liveStreamToken = nil
            }
            if let subId = subscribedThreadId {
                bridge.unsubscribeThreadStream(threadId: subId)
                ThreadLiveStreamBus.shared.clear(threadId: subId)
                subscribedThreadId = nil
            }
            if let current = model.thread?.id ?? request.threadId,
               QuestionThreadWindow.activeThreadId == current {
                QuestionThreadWindow.setActiveThreadId(nil)
            }
            if presentation.isPushed,
               bridge.roomTopics.activeTopic?.id == request.id {
                bridge.roomTopics.onToggleActiveTopicStatus = nil
                bridge.roomTopics.onRequestForkActiveTopic = nil
            }
            NotificationCenter.default.post(name: .ripulThreadWindowDidClose, object: model.thread?.chatId ?? request.chatId)
        }
        .onChange(of: model.thread) { _, updated in
            if presentation.isPushed, !bridge.roomTopics.isTopicSlidingIn {
                bridge.roomTopics.syncActiveTopicRecord(updated)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeviceSpeechCredentials.changed)) { _ in // perf-ok: reacts only when the user updates speech credentials
            speechProvider = makeSpeechProvider()
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadEvent)) { note in // perf-ok: fires only on live WebSocket/APNs thread events
            guard let event = note.object as? ThreadLivePushEvent else { return }
            let currentId = model.thread?.id ?? request.threadId
            guard currentId == event.threadId || (currentId == nil && event.anchorId == request.questionId) else { return }
            Task { await model.refresh() }
        }
        .onChange(of: model.thread?.id) { _, newId in
            if let newId {
                QuestionThreadWindow.setActiveThreadId(newId)
                guard !presentation.isPushed || !bridge.roomTopics.isTopicSlidingIn else { return }
                subscribeActiveThreadStream(threadId: newId)
            }
        }
        .onChange(of: model.thread?.workerChatId) { _, _ in
            guard !presentation.isPushed || !bridge.roomTopics.isTopicSlidingIn else { return }
            guard let activeId = model.thread?.id ?? request.threadId else { return }
            subscribeActiveThreadStream(threadId: activeId)
        }
        .onChange(of: model.latestInFlightMessageId) { _, inFlightId in
            guard !presentation.isPushed || !bridge.roomTopics.isTopicSlidingIn else { return }
            guard let activeId = model.thread?.id ?? request.threadId else { return }
            bridge.subscribeThreadStream(
                chatId: streamChatId,
                threadId: activeId,
                inFlightMessageId: inFlightId
            )
            if inFlightId == nil {
                model.updateLiveStream([])
            }
        }
        .onChange(of: dictationProviderPreference) { _, _ in
            speechProvider = makeSpeechProvider()
        }
        .task(id: request.id) {
            if presentation.isPushed {
                let isFreshlyPrefetched: Bool = {
                    guard model.hasSeededMessages, let fetchedAt = model.initialFetchedAt else { return false }
                    return ProcessInfo.processInfo.systemUptime - fetchedAt < 2.5
                }()
                if isFreshlyPrefetched {
                    await bridge.roomTopics.waitForSlideSettle()
                } else {
                    await model.open(waitBeforeApply: {
                        await bridge.roomTopics.waitForSlideSettle()
                    })
                }
                guard !Task.isCancelled else { return }
                bridge.roomTopics.syncActiveTopicRecord(model.thread)
                if speechProvider == nil { speechProvider = makeSpeechProvider() }
                attachLiveStreamListenerIfNeeded()
                if let activeId = model.thread?.id ?? request.threadId {
                    QuestionThreadWindow.setActiveThreadId(activeId)
                    subscribeActiveThreadStream(threadId: activeId)
                }
            } else {
                await model.open()
                guard !Task.isCancelled else { return }
                if let activeId = model.thread?.id {
                    QuestionThreadWindow.setActiveThreadId(activeId)
                    subscribeActiveThreadStream(threadId: activeId)
                }
            }
            while !Task.isCancelled { // perf-ok: low-frequency safety-net poll behind instant session.threadEvent WebSocket pushes; cancelled on disappear
                let waitSeconds: UInt64 = model.hasInFlight ? 15 : 30
                try? await Task.sleep(for: .seconds(waitSeconds))
                if Task.isCancelled { break }
                await model.refresh()
            }
        }
        .onChange(of: activeSnapshot?.amendedAt) { _, _ in
            selectedIndices = []
            answerError = nil
        }
        .alert("Fork into isolated context?", isPresented: $showingForkConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Fork context") {
                Task { @MainActor in
                    _ = await model.forkContext()
                }
            }
        } message: {
            Text(
                isRoomTopic
                    ? "Future messages in this topic will run in a separate forked session so long follow-ups don't block or crowd the main agent. Once forked, this topic stays isolated."
                    : "Future messages in this thread will run in a separate forked session — they won't block or crowd the main chat, and can still update the question card. Once forked, this thread stays isolated."
            )
        }
        .uiKitIdentifier("QuestionThread.view")
    }

    private func attachLiveStreamListenerIfNeeded() {
        guard liveStreamToken == nil else { return }
        liveStreamToken = ThreadLiveStreamBus.shared.subscribe { threadId, rows in
            guard threadId == (model.thread?.id ?? request.threadId) else { return }
            model.updateLiveStream(rows)
        }
    }

    private func subscribeActiveThreadStream(threadId: String) {
        if let prev = subscribedThreadId, prev != threadId {
            bridge.unsubscribeThreadStream(threadId: prev)
        }
        subscribedThreadId = threadId
        bridge.subscribeThreadStream(
            chatId: streamChatId,
            threadId: threadId,
            inFlightMessageId: model.latestInFlightMessageId
        )
        model.updateLiveStream(ThreadLiveStreamBus.shared.messages(for: threadId))
    }

    private func makeSpeechProvider() -> Any? {
        if #available(iOS 26.0, macOS 26.0, *) {
            return NativeSpeechProviderFactory.dictation(tokenProvider: {
                PendingQuestionStore.shared.historyToken() ?? (BundledAgentRuntime.isEnabled ? nil : MachineTokenStore.token)
            })
        }
        return nil
    }

    // MARK: - Nav Bar Segmented Switcher (Question | Discussion)

    private var tabSwitcher: some View {
        Picker("View", selection: $selectedTab) {
            Text(QuestionThreadRules.questionTabTitle(
                updated: model.justUpdatedCard,
                answered: answeredBanner != nil || activeSnapshot?.answer != nil,
                withdrawn: activeSnapshot?.outcome == "withdrawn"
            ))
            .tag(QuestionThreadTab.question)
            Text(QuestionThreadRules.discussionTabTitle(messageCount: discussionCount))
                .tag(QuestionThreadTab.discussion)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
        .uiKitIdentifier("QuestionThread.tabPicker")
    }

    // MARK: - Discussion Tab (full-height NativeChatView + NativeChatInput)

    private var discussionBottomInset: CGFloat {
        guard presentation.isPushed else { return composerHeight + 12 }
        let navInset = composerCollapsed ? 0 : max(0, navigationBottomInset)
        return max(0, composerHeight + navInset - composerRestingDrop + composerRestingLift + 12)
    }

    private var discussionTab: some View {
        VStack(spacing: 0) {
            if let thread = model.thread, thread.isRoomTopic {
                if !presentation.isPushed, let summary = thread.summary, !summary.isEmpty {
                    modalTopicSummaryStrip(summary, thread: thread)
                }
            } else if let thread = model.thread {
                contextModeBanner(thread)
            }
            if model.justUpdatedCard {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedTab = .question
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.ripulIcon(.caption))
                            .foregroundStyle(.ripul(.success))
                        Text("Question card updated by agent")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                        Spacer(minLength: 4)
                        Text("View Question")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.accent))
                        Image(systemName: "chevron.right")
                            .font(.ripulIcon(.caption2, weight: .semibold))
                            .foregroundStyle(.ripul(.accent))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.ripul(.success).opacity(0.12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("QuestionThread.updatedBanner")
                Divider()
            }
            NativeChatView(
                store: model.chatStore,
                bridge: bridge,
                topInset: presentation.pushedTopInset,
                bottomInset: discussionBottomInset,
                foldedBottomInset: nil,
                fold: nil,
                syncsMainChat: false,
                emptyStateView: AnyView(emptyState),
                onInsertPrompt: { prompt in
                    if !draft.isEmpty, let last = draft.last, !last.isWhitespace {
                        draft += " " + prompt
                    } else {
                        draft += prompt
                    }
                },
                onLoadMore: {
                    await model.loadOlder()
                }
            )
            .overlay(alignment: .bottom) {
                if presentation.isPushed {
                    composerOverlay
                        .modifier(KeyboardAttachedOverlayModifier(
                            onHeightChange: { height in
                                if height > 0, abs(composerHeight - height) > 1 {
                                    composerHeight = height
                                }
                            },
                            onRestingDropChange: { drop in
                                if composerRestingDrop != drop { composerRestingDrop = drop }
                            },
                            onRestingLiftChange: { lift in
                                if composerRestingLift != lift { composerRestingLift = lift }
                            },
                            reachesBottomEdge: composerRestingDrop > 0,
                            reservesTopScrollButtonStrip: false
                        ))
                } else {
                    composerOverlay
                }
            }
            .modifier(TopicComposerClearanceObserver(
                active: presentation.isPushed,
                onClearance: { inset in
                    if navigationBottomInset != inset { navigationBottomInset = inset }
                },
                onCollapsed: { collapsed in
                    if composerCollapsed != collapsed { composerCollapsed = collapsed }
                }
            ))
        }
        .uiKitIdentifier("QuestionThread.discussionTab")
    }

    @ViewBuilder
    private func modalTopicSummaryStrip(_ summary: String, thread: QuestionThreadRecord) -> some View {
        HStack(spacing: 8) {
            Text(summary)
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if thread.isForked {
                Label("Forked", systemImage: "arrow.triangle.branch")
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.warning))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.ripul(.warning).opacity(0.16), in: Capsule())
            }
            if thread.status == "closed" {
                Text("Resolved")
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.success))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.ripul(.success).opacity(0.14), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .railGutters(14)
        .padding(.vertical, 7)
        .background(Color.ripul(.surface).ignoresSafeArea(edges: .horizontal))
        .overlay(alignment: .bottom) {
            Divider().ignoresSafeArea(edges: .horizontal)
        }
        .uiKitIdentifier("QuestionThread.roomTopicStrip")
    }

    @ViewBuilder
    private func contextModeBanner(_ thread: QuestionThreadRecord) -> some View {
        if thread.isForked {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.ripulIcon(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.warning))
                Text("Forked · Isolated context")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.warning))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(thread.forkStrategyBadge)
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.warning))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.ripul(.warning).opacity(0.18), in: Capsule())
            }
            .railGutters(14)
            .padding(.vertical, 8)
            .background(Color.ripul(.warning).opacity(0.13).ignoresSafeArea(edges: .horizontal))
            .overlay(alignment: .bottom) {
                Divider().ignoresSafeArea(edges: .horizontal)
            }
            .uiKitIdentifier("QuestionThread.contextBanner.forked")
        } else {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.ripulIcon(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                Text("Shared with main chat")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    showingForkConfirm = true
                } label: {
                    HStack(spacing: 5) {
                        if model.forking {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.ripulIcon(.caption2, weight: .semibold))
                        }
                        Text("Fork context")
                            .font(.ripul(.caption, weight: .semibold))
                    }
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.forking || model.sending)
                .uiKitIdentifier("QuestionThread.forkButton")
            }
            .railGutters(14)
            .padding(.vertical, 7)
            .background(Color.ripul(.surface).ignoresSafeArea(edges: .horizontal))
            .overlay(alignment: .bottom) {
                Divider().ignoresSafeArea(edges: .horizontal)
            }
            .uiKitIdentifier("QuestionThread.contextBanner.shared")
        }
    }

    // MARK: - Question Tab (spacious full-screen question card)

    private var trimmedCustomAnswer: String {
        customAnswerText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var allowsFreeText: Bool {
        !isCardClosed && (activeSnapshot?.allowsText == true || displayOptions.isEmpty)
    }

    private var pickedSortedIndices: [Int] {
        selectedIndices.sorted().filter(displayOptions.indices.contains)
    }

    private var hasPendingConfirmation: Bool {
        !isCardClosed && (!pickedSortedIndices.isEmpty || !trimmedCustomAnswer.isEmpty)
    }

    private var questionTab: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    // Metadata & status badges
                    HStack(spacing: 8) {
                        cardChip
                        if let recipients = activeSnapshot?.recipients, !recipients.isEmpty {
                            Label("For \(ListFormatter.localizedString(byJoining: recipients))", systemImage: "person.fill")
                                .font(.ripul(.caption, weight: .medium))
                                .foregroundStyle(.ripul(.textSecondary))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.ripul(.surface), in: Capsule())
                                .lineLimit(1)
                                .uiKitIdentifier("QuestionThread.recipientsChip")
                        }
                        if let project = activeSnapshot?.project, !project.isEmpty {
                            Text(project)
                                .font(.ripul(.caption, weight: .medium))
                                .foregroundStyle(.ripul(.textSecondary))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.ripul(.surface), in: Capsule())
                                .lineLimit(1)
                        }
                        if isForked {
                            Label("Forked thread", systemImage: "arrow.triangle.branch")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.warning))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.ripul(.warning).opacity(0.14), in: Capsule())
                                .lineLimit(1)
                                .uiKitIdentifier("QuestionThread.questionForkChip")
                        }
                        if model.justUpdatedCard {
                            Text("Updated")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.success))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.ripul(.success).opacity(0.14), in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }

                    // Decision heading & context when this question is a recorded decision
                    if let decision = activeSnapshot?.decision,
                       (decision.title?.isEmpty == false || decision.context?.isEmpty == false) {
                        VStack(alignment: .leading, spacing: 6) {
                            if let title = decision.title, !title.isEmpty {
                                Text(title)
                                    .font(.ripul(.headline))
                                    .foregroundStyle(.ripul(.text))
                            }
                            if let context = decision.context, !context.isEmpty {
                                Text(QuestionCardMarkdown.inlineAttributed(context))
                                    .font(.ripul(.footnote))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // Full question body card
                    VStack(alignment: .leading, spacing: 10) {
                        if let chatTitle = activeSnapshot?.chatTitle, !chatTitle.isEmpty {
                            Text(chatTitle)
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        NativeChatMarkdownBody(content: displayQuestion)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .uiKitIdentifier("QuestionThread.questionCard")

                    // Answer / choices / status area
                    questionCardBody

                    // Jump straight to Discussion from the bottom of the question card
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            selectedTab = .discussion
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isForked ? "arrow.triangle.branch" : "bubble.left.and.text.bubble.right")
                                .font(.ripulIcon(.subheadline))
                                .foregroundStyle(.ripul(isForked ? .warning : .accent))
                            Text(
                                isForked
                                    ? (discussionCount > 0 ? "Continue forked discussion (\(discussionCount))" : "Open forked discussion")
                                    : (discussionCount > 0 ? "Continue discussion (\(discussionCount))" : "Discuss before answering")
                            )
                                .font(.ripul(.subheadline, weight: .semibold))
                                .foregroundStyle(.ripul(isForked ? .warning : .accent))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.ripulIcon(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("QuestionThread.switchToDiscussion")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            }
            .ripulHideScrollEdgeEffects()

            if hasPendingConfirmation {
                Divider()
                questionConfirmBar
            }
        }
        .onAppear {
            if model.justUpdatedCard {
                model.clearCardUpdatedBadge()
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if let chatLink = RipulChatLink.parse(url) {
                NotificationCenter.default.post(name: .ripulOpenAppURL, object: chatLink.openChatURL)
                return .handled
            }
            if let artefactLink = RipulArtefactLink.parse(url) {
                NotificationCenter.default.post(name: .ripulOpenAppURL, object: artefactLink.openArtefactURL)
                return .handled
            }
            if RipulSecureConnection.open(url) { return .handled }
            if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
                UIApplication.shared.open(url)
                return .handled
            }
            return .discarded
        })
        .uiKitIdentifier("QuestionThread.questionTab")
    }

    private var isCardClosed: Bool {
        answeredBanner != nil || activeSnapshot?.closed == true
    }

    private var cardChip: some View {
        let (icon, label): (String, String) = {
            if let decision = activeSnapshot?.decision {
                return ("arrow.triangle.branch", "Decision · \(decision.levelName)")
            }
            if activeSnapshot?.outcome == "withdrawn" {
                return ("arrow.uturn.backward", "Withdrawn")
            }
            if answeredBanner != nil || activeSnapshot?.answer != nil {
                return ("checkmark.circle.fill", "Answered")
            }
            return ("questionmark.bubble", activeSnapshot?.header ?? "Open question")
        }()
        let tint: Color = (answeredBanner != nil || activeSnapshot?.answer != nil)
            ? Color.ripul(.success)
            : activeSnapshot?.outcome == "withdrawn"
                ? Color.ripul(.textSecondary)
                : Color.ripul(.accent)
        return Label(label, systemImage: icon)
            .font(.ripul(.caption, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
            .lineLimit(1)
    }

    @ViewBuilder
    private var questionCardBody: some View {
        if let outcome = activeSnapshot?.outcome, outcome == "withdrawn" {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.ripulIcon(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Withdrawn")
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    Text(QuestionCardMarkdown.inlineAttributed(activeSnapshot?.outcomeNote ?? "Withdrawn by the agent."))
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if let ans = answeredBanner ?? activeSnapshot?.answer, !ans.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.ripulIcon(.subheadline))
                    .foregroundStyle(.ripul(.success))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Answered")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.success))
                    Text(ans)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    if let by = activeSnapshot?.answeredBy, !by.isEmpty {
                        Text("by \(by)")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color.ripul(.success).opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .uiKitIdentifier("QuestionThread.answeredBanner")
        } else {
            if !displayOptions.isEmpty {
                LazyVStack(alignment: .leading, spacing: 10) {
                    let multiple = activeSnapshot?.multiSelect == true
                    Text(multiple ? "Choose one or more" : "Choose an option")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 2)

                    ForEach(Array(displayOptions.enumerated()), id: \.offset) { idx, option in
                        let picked = selectedIndices.contains(idx)
                        Button {
                            customAnswerText = ""
                            if multiple {
                                if picked { selectedIndices.remove(idx) } else { selectedIndices.insert(idx) }
                            } else {
                                selectedIndices = picked ? [] : [idx]
                            }
                            answerError = nil
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: multiple
                                    ? (picked ? "checkmark.square.fill" : "square")
                                    : (picked ? "checkmark.circle.fill" : "circle"))
                                    .font(.ripulIcon(.body))
                                    .foregroundStyle(.ripul(picked ? .accent : .textTertiary))
                                    .padding(.top, 1)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(option.label)
                                        .font(.ripul(.subheadline, weight: .semibold))
                                        .foregroundStyle(.ripul(.text))
                                        .multilineTextAlignment(.leading)
                                    if let desc = option.description, !desc.isEmpty {
                                        Text(QuestionCardMarkdown.inlineAttributed(desc))
                                            .font(.ripul(.footnote))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                picked ? Color.ripul(.accent).opacity(0.10) : Color.ripul(.surface),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        picked ? Color.ripul(.accent) : Color.ripul(.separator).opacity(0.6),
                                        lineWidth: picked ? 1.5 : 0.75
                                    )
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(sendingAnswer)
                        .uiKitIdentifier("QuestionThread.option.\(idx)")
                    }
                }
            }

            if allowsFreeText {
                VStack(alignment: .leading, spacing: 8) {
                    Text(displayOptions.isEmpty ? "Your answer" : "Or type a custom answer")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 2)
                    TextField(
                        displayOptions.isEmpty ? "Type your answer…" : "Write a custom answer…",
                        text: $customAnswerText,
                        axis: .vertical
                    )
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(2...5)
                    .padding(12)
                    .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                trimmedCustomAnswer.isEmpty ? Color.ripul(.separator).opacity(0.6) : Color.ripul(.accent),
                                lineWidth: trimmedCustomAnswer.isEmpty ? 0.75 : 1.5
                            )
                    }
                    .onChange(of: customAnswerText) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selectedIndices.isEmpty {
                            selectedIndices = []
                        }
                        answerError = nil
                    }
                    .disabled(sendingAnswer)
                    .uiKitIdentifier("QuestionThread.customAnswer")
                }
            }

            if let answerError {
                Label(answerError, systemImage: "exclamationmark.triangle")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.warning))
            }
        }
    }

    private var questionConfirmBar: some View {
        let labels = pickedSortedIndices.map { displayOptions[$0].label }
        let previewSummary = labels.isEmpty ? trimmedCustomAnswer : labels.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(activeSnapshot?.decision == nil ? "Send this answer?" : "Keep this as your decision?")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                Text(previewSummary)
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(3)
                if let decision = activeSnapshot?.decision {
                    Text(decision.keptNote(project: activeSnapshot?.project))
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }
            HStack(spacing: 10) {
                Button {
                    selectedIndices = []
                    customAnswerText = ""
                    answerError = nil
                } label: {
                    Text("Cancel")
                        .frame(maxWidth: .infinity)
                }
                .modifier(ThreadChoiceButtonStyle(selected: false))
                .disabled(sendingAnswer)

                Button {
                    if !pickedSortedIndices.isEmpty {
                        commitPickedAnswer(indices: pickedSortedIndices, labels: labels)
                    } else if !trimmedCustomAnswer.isEmpty {
                        commitFreeTextAnswer(trimmedCustomAnswer)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("OK")
                        if sendingAnswer { ProgressView().controlSize(.small).ripulEvenIcon() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .modifier(ThreadProminentButtonStyle())
                .disabled(sendingAnswer)
                .uiKitIdentifier("QuestionThread.confirmOk")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ripul(.surface))
        .uiKitIdentifier("QuestionThread.confirmBar")
    }

    private func commitPickedAnswer(indices: [Int], labels: [String]) {
        guard let snapshot = activeSnapshot, !sendingAnswer else { return }
        let pending = snapshot.asPendingQuestion(
            fallbackThreadId: request.fallbackFormThreadId,
            fallbackActionId: request.fallbackFormActionId,
            fallbackMachineId: request.machineId
        )
        guard let value = WaitingOnYouRules.answer(choosing: indices, of: pending) else { return }
        submitAnswer(pending: pending, value: value, displayLabel: labels.joined(separator: ", "))
    }

    private func commitFreeTextAnswer(_ text: String) {
        guard let snapshot = activeSnapshot, !sendingAnswer else { return }
        let pending = snapshot.asPendingQuestion(
            fallbackThreadId: request.fallbackFormThreadId,
            fallbackActionId: request.fallbackFormActionId,
            fallbackMachineId: request.machineId
        )
        submitAnswer(pending: pending, value: text, displayLabel: text)
    }

    private func submitAnswer(pending: PendingAgentQuestion, value: String, displayLabel: String) {
        sendingAnswer = true
        answerError = nil
        Task { @MainActor in
            let result = await bridge.answerPendingQuestion(pending, value: value)
            sendingAnswer = false
            if result.ok {
                answeredBanner = displayLabel
                selectedIndices = []
                customAnswerText = ""
                PendingQuestionStore.shared.settle(pending)
                onAnswered?()
                await model.refresh()
            } else if result.closed == true {
                PendingQuestionStore.shared.settle(pending)
                await model.refresh()
            } else {
                answerError = result.error ?? "Your answer could not be sent."
            }
        }
    }

    // MARK: - Empty State (rendered inside NativeChatView)

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasQuestionTab {
                Text("Talk this through before you answer")
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                Text("Your question stays open on the Question tab. The agent can check code or update the choices while you discuss.")
                    .font(.ripul(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(QuestionThreadRules.starterPrompts, id: \.self) { prompt in
                        Button {
                            sendText(prompt)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.ripulIcon(.caption))
                                    .foregroundStyle(Color.accentColor)
                                Text(prompt)
                                    .font(.ripul(.subheadline))
                                    .foregroundStyle(.ripul(.text))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.sending)
                    }
                }
                .padding(.top, 4)
            } else {
                Text(model.thread?.title ?? request.title)
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                Text(
                    model.thread?.defaultAgentTitle.map {
                        "Messages here go to \($0) with only this topic's context. Switch to Group below to talk without waking the agent."
                    } ?? "Mention an agent with @ to ask it, or talk with the room here."
                )
                    .font(.ripul(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.vertical, 12)
        .uiKitIdentifier("QuestionThread.emptyState")
    }

    // MARK: - Shared NativeChatInput Composer

    private var topicConversationModeControl: RipulComposerConversationMode? {
        guard isRoomTopic,
              let agentTitle = model.thread?.defaultAgentTitle,
              !agentTitle.isEmpty else {
            return nil
        }
        return RipulComposerConversationMode(
            mode: model.roomTopicMode,
            pending: false,
            agentLabel: agentTitle,
            onChange: { nextMode in
                model.roomTopicMode = nextMode
            }
        )
    }

    private var topicChatId: String {
        model.thread?.chatId ?? request.chatId
    }

    private var topicRepoChatId: String {
        model.thread?.defaultAgentChatId ?? topicChatId
    }

    private var composerOverlay: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.warning))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ripul(.surface), in: Capsule())
            }
            NativeChatInput(
                text: $draft,
                imageAttachments: $emptyAttachments,
                selectedPhotos: $emptyPhotos,
                isAgentRunning: model.hasInFlight || model.sending,
                isAgentPaused: false,
                isAwaitingQuestion: false,
                waitingPlaceholder: model.activeWorkingStatus,
                onSubmit: { submitted in
                    sendText(submitted)
                },
                conversationMode: isRoomTopic ? model.roomTopicMode : "agent",
                conversationModeControl: topicConversationModeControl,
                chatInputGlassStyle: bridge.chatInputGlassStyle,
                chatInputLayout: bridge.chatInputLayout,
                onQueryFiles: { query in
                    let results = await bridge.queryAutocomplete(category: "files", query: query, chatId: topicRepoChatId)
                    return results.compactMap { dict in
                        guard let path = dict["path"] as? String else { return nil }
                        let isDir = dict["isDirectory"] as? Bool ?? false
                        return FileSuggestion(path: path, isDirectory: isDir)
                    }
                },
                onQueryParticipants: {
                    let dicts = await bridge.queryAutocomplete(category: "people", query: "", chatId: topicChatId)
                    return dicts.compactMap { dict in
                        guard let id = dict["id"] as? String,
                              let name = dict["name"] as? String else { return nil }
                        let group = dict["group"] as? String
                        return ParticipantSuggestion(id: id, name: name, group: group)
                    }
                },
                onQueryTeammates: {
                    let dicts = await bridge.queryAutocomplete(category: "team", query: "", chatId: topicChatId)
                    return dicts.compactMap { dict in
                        guard let id = dict["id"] as? String,
                              let name = dict["name"] as? String,
                              let email = dict["email"] as? String else { return nil }
                        return TeammateSuggestion(id: id, name: name, email: email, description: dict["description"] as? String)
                    }
                },
                onInviteTeammate: { teammate in
                    await bridge.inviteTeammate(email: teammate.email, chatId: topicChatId)
                },
                onQueryChats: { query in
                    let dicts = await bridge.queryAutocomplete(category: "chats", query: query, chatId: topicChatId)
                    return dicts.compactMap { dict in
                        guard let name = dict["name"] as? String,
                              let token = dict["token"] as? String else { return nil }
                        return ChatSuggestion(
                            id: token,
                            name: name,
                            description: dict["description"] as? String,
                            token: token,
                            icon: bridge.chatSuggestionIcon(dict),
                            chatId: dict["chatId"] as? String,
                            sessionId: dict["sessionId"] as? String,
                            machineId: dict["machineId"] as? String,
                            pinnable: false,
                            pinned: false
                        )
                    }
                },
                onQueryBranches: { query in
                    let dicts = await bridge.queryAutocomplete(category: "branches", query: query, chatId: topicRepoChatId)
                    return dicts.compactMap { dict in
                        guard let name = dict["name"] as? String,
                              let token = dict["token"] as? String else { return nil }
                        return BranchSuggestion(
                            id: token,
                            name: name,
                            description: dict["description"] as? String,
                            remote: dict["remote"] as? Bool ?? false,
                            token: token
                        )
                    }
                },
                addressedParticipants: $addressedParticipants,
                speechProvider: speechProvider,
                idlePlaceholderText: isForked
                    ? "Ask in forked context…"
                    : isRoomTopic
                        ? (model.roomTopicMode == "group"
                            ? "Message people in this topic…"
                            : (model.thread?.defaultAgentTitle.map { "Message \($0) in this topic…" } ?? "Message this topic…"))
                        : (isCardClosed ? "Continue the discussion…" : "Ask about this question…"),
                allowsAttachments: false,
                showsContextPicker: false,
                showsRecentAtShortcuts: false,
                contextSessionID: topicChatId
            )
            .uiKitIdentifier("QuestionThread.composer")
        }
        .railGutters(12)
        .padding(.bottom, presentation.isPushed ? 0 : 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if height > 0, abs(composerHeight - height) > 1 {
                composerHeight = height
            }
        }
    }

    private func sendText(_ text: String) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let savedDraft = draft
        let savedAddressed = addressedParticipants
        draft = ""
        addressedParticipants = []
        Task { @MainActor in
            let ok = await model.send(body, addressedTo: savedAddressed)
            if !ok {
                if draft.isEmpty { draft = savedDraft }
                if addressedParticipants.isEmpty { addressedParticipants = savedAddressed }
            }
        }
    }
}

private struct TopicComposerClearanceObserver: ViewModifier {
    let active: Bool
    let onClearance: (CGFloat) -> Void
    let onCollapsed: (Bool) -> Void
    @Environment(\.ripulComposerChrome) private var composerChrome
    @Environment(\.composerClearanceChrome) private var clearanceChrome

    private var clearancePublisher: AnyPublisher<CGFloat, Never> {
        guard active else { return Just(CGFloat.zero).eraseToAnyPublisher() }
        return (clearanceChrome ?? composerChrome)?.$contentBottomInset.removeDuplicates().eraseToAnyPublisher()
            ?? Just(CGFloat.zero).eraseToAnyPublisher()
    }

    private var collapsedPublisher: AnyPublisher<Bool, Never> {
        guard active else { return Just(false).eraseToAnyPublisher() }
        return (clearanceChrome ?? composerChrome)?.$isCollapsed.removeDuplicates().eraseToAnyPublisher()
            ?? Just(false).eraseToAnyPublisher()
    }

    func body(content: Content) -> some View {
        content
            .onReceive(clearancePublisher, perform: onClearance)
            .onReceive(collapsedPublisher, perform: onCollapsed)
    }
}

private struct ThreadChoiceButtonStyle: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if selected { content.ripulGlassProminentButtonStyle().buttonBorderShape(.roundedRectangle(radius: 12)) }
            else { content.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12)) }
        } else {
            if selected { content.ripulProminentButtonStyle().buttonBorderShape(.roundedRectangle(radius: 12)) }
            else { content.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: 12)) }
        }
    }
}

private struct ThreadProminentButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.ripulGlassProminentButtonStyle()
        } else {
            content.ripulProminentButtonStyle()
        }
    }
}
#endif
