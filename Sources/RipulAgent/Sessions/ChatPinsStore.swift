import Foundation
import Combine

/// Leaf observable store for the active chat's pinned items (messages, notes,
/// artefacts and links). Kept off `AgentBridge`'s `@Published` properties so
/// pin refreshes never re-render the WKWebView host or unrelated screens.
@MainActor
public final class ChatPinsStore: ObservableObject {
    public static let maxTitleLength = 60
    public static let maxExcerptLength = 600

    @Published public private(set) var chatId: String? = nil
    @Published public private(set) var items: [AgentBridge.ChatShortcut] = []
    @Published public private(set) var isChatMember: Bool = false
    @Published public private(set) var viewerId: String? = nil
    @Published public private(set) var pinnedMessageIds: Set<String> = []
    @Published public private(set) var pendingMessageIds: Set<String> = []

    public init() {}

    /// All pinned items for `chatId`, newest first. Empty if a late reply belongs to another chat.
    public func items(for chatId: String?) -> [AgentBridge.ChatShortcut] {
        guard let chatId, self.chatId == chatId else { return [] }
        return items
    }

    public func pinnedMessageIds(for chatId: String?) -> Set<String> {
        guard let chatId, self.chatId == chatId else { return [] }
        return pinnedMessageIds
    }

    public func isPinned(messageId: String, chatId: String?) -> Bool {
        guard let chatId, self.chatId == chatId else { return false }
        return pinnedMessageIds.contains(messageId)
    }

    public func shortcut(forMessageId messageId: String, chatId: String?) -> AgentBridge.ChatShortcut? {
        guard let chatId, self.chatId == chatId else { return nil }
        return items.first { $0.anchor?.correlationId == messageId }
    }

    public func canUnpin(_ shortcut: AgentBridge.ChatShortcut) -> Bool {
        if !isChatMember { return true }
        return shortcut.isMessage && viewerId != nil && shortcut.pinnedById == viewerId
    }

    public func canEditLinks(for chatId: String?) -> Bool {
        guard let chatId, self.chatId == chatId else { return true }
        return !isChatMember
    }

    /// Apply fetched or patched metadata for `chatId`. Only publishes properties that changed.
    public func apply(chatId: String, metadata: AgentBridge.SessionMetadata) {
        let nextItems = metadata.shortcuts
        let nextPinnedIds = Set(nextItems.compactMap { $0.anchor?.correlationId })
        if self.chatId != chatId { self.chatId = chatId }
        if self.items != nextItems { self.items = nextItems }
        if self.isChatMember != metadata.isChatMember { self.isChatMember = metadata.isChatMember }
        if self.viewerId != metadata.viewerId { self.viewerId = metadata.viewerId }
        if self.pinnedMessageIds != nextPinnedIds { self.pinnedMessageIds = nextPinnedIds }
    }

    /// Load the chat's current pinned items from session metadata.
    public func load(chatId: String, using bridge: AgentBridge) async {
        guard let metadata = await bridge.getSessionMetadata(sessionId: chatId) else { return }
        guard !Task.isCancelled else { return }
        apply(chatId: chatId, metadata: metadata)
    }

    /// Patch session metadata and broadcast `.ripulChatShortcutsChanged` so every view stays synced.
    @discardableResult
    public func patch(chatId: String, patch: [String: Any], using bridge: AgentBridge) async -> Bool {
        guard let updated = await bridge.patchSessionMetadata(sessionId: chatId, patch: patch) else {
            await load(chatId: chatId, using: bridge)
            return false
        }
        apply(chatId: chatId, metadata: updated)
        NotificationCenter.default.post(name: .ripulChatShortcutsChanged, object: chatId)
        return true
    }

    /// Pin or unpin a chat message / text panel directly from its bubble toolbar.
    public func toggleMessagePin(message: NativeChatMessage, chatId: String, using bridge: AgentBridge) async {
        let whole = message.wholeMessage
        let correlationId = whole.id
        guard !correlationId.isEmpty, !pendingMessageIds.contains(correlationId) else { return }

        // Ensure we have loaded metadata for this chat at least once before deciding pin vs unpin.
        if self.chatId != chatId {
            await load(chatId: chatId, using: bridge)
        }

        pendingMessageIds.insert(correlationId)
        defer { pendingMessageIds.remove(correlationId) }

        if let existing = shortcut(forMessageId: correlationId, chatId: chatId) {
            guard canUnpin(existing) else { return }
            let previous = items
            let previousIds = pinnedMessageIds
            items.removeAll { $0.id == existing.id }
            pinnedMessageIds.remove(correlationId)

            let ok = await patch(chatId: chatId, patch: ["removeShortcutId": existing.id], using: bridge)
            if !ok {
                items = previous
                pinnedMessageIds = previousIds
            }
            return
        }

        let rawText = Self.messageBodyText(for: whole)
        let title = Self.smartPinTitle(from: rawText)
        let excerpt = Self.cleanPinExcerpt(from: rawText)
        let sender = Self.senderLabel(for: whole)
        let id = Self.newShortcutId()
        let ts: Double? = whole.timestamp > 0 ? whole.timestamp : nil

        var anchorDict: [String: Any] = ["correlationId": correlationId]
        if let ts { anchorDict["ts"] = ts }
        var add: [String: Any] = [
            "id": id,
            "title": title,
            "kind": "message",
            "anchor": anchorDict,
            "key": false,
            "author": "person",
        ]
        if !excerpt.isEmpty { add["excerpt"] = excerpt }
        if let sender, !sender.isEmpty { add["sender"] = sender }

        // Optimistically insert at top so the bubble lozenge & title bar pin count update immediately.
        var components = URLComponents()
        components.scheme = AgentBridge.messageShortcutScheme
        components.path = correlationId
        if let ts { components.queryItems = [URLQueryItem(name: "ts", value: String(Int64(ts)))] }
        let optimisticURL = components.url ?? URL(string: "\(AgentBridge.messageShortcutScheme):\(correlationId)")!
        let optimistic = AgentBridge.ChatShortcut(
            id: id,
            title: title,
            url: optimisticURL,
            kind: "message",
            key: false,
            persons: true,
            anchor: AgentBridge.MessageAnchor(correlationId: correlationId, ts: ts),
            excerpt: excerpt.isEmpty ? nil : excerpt,
            sender: sender,
            pinnedBy: nil,
            pinnedById: viewerId,
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
        let previous = items
        let previousIds = pinnedMessageIds
        if self.chatId != chatId { self.chatId = chatId }
        items.insert(optimistic, at: 0)
        pinnedMessageIds.insert(correlationId)

        let ok = await patch(chatId: chatId, patch: ["addShortcut": add], using: bridge)
        if !ok {
            items = previous
            pinnedMessageIds = previousIds
        }
    }

    // MARK: - Formatting helpers

    public static func newShortcutId() -> String {
        "sc_" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + "_" + UUID().uuidString.prefix(4).lowercased()
    }

    public static func messageBodyText(for message: NativeChatMessage) -> String {
        if let q = message.askUser?.question, !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return q
        }
        return message.content
    }

    public static func senderLabel(for message: NativeChatMessage) -> String? {
        if let label = message.senderLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        if let respondent = message.respondent?.label.trimmingCharacters(in: .whitespacesAndNewlines), !respondent.isEmpty {
            return respondent
        }
        if let agent = message.senderAgent?.model?.trimmingCharacters(in: .whitespacesAndNewlines), !agent.isEmpty {
            return agent
        }
        return message.role == .assistant ? "Assistant" : nil
    }

    /// Strips `<reply-to ...>...</reply-to>` and `<context ...>...</context>` envelopes from message text.
    static func stripContextEnvelopes(_ raw: String) -> String {
        var text = raw
        let patterns = [
            "<reply-to[^>]*>[\\s\\S]*?</reply-to>",
            "<context[^>]*>[\\s\\S]*?</context>",
            "<ripul-context[^>]*>[\\s\\S]*?</ripul-context>",
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return text
    }

    /// Clean multi-line excerpt up to `maxExcerptLength` characters.
    public static func cleanPinExcerpt(from raw: String) -> String {
        let stripped = stripContextEnvelopes(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = stripped.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        var out: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 { out.append("") }
            } else {
                blankRun = 0
                out.append(line)
            }
        }
        let cleaned = out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if cleaned.count <= maxExcerptLength { return cleaned }
        let prefix = String(cleaned.prefix(maxExcerptLength - 1))
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return prefix + "…"
    }

    /// Smart default title for a pinned text panel: prefers a leading Markdown heading or clean first line.
    public static func smartPinTitle(from raw: String) -> String {
        let stripped = stripContextEnvelopes(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return "A message" }
        let firstLine = stripped
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? stripped
        var line = firstLine
        line = line.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: "^>\\s+", with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: "^(?:[-*+]|\\d+[.)])\\s+", with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "$1", options: .regularExpression)
        line = line.replacingOccurrences(of: "`([^`]+)`", with: "$1", options: .regularExpression)
        let collapsed = line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let chosen = collapsed.isEmpty
            ? stripped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            : collapsed
        guard !chosen.isEmpty else { return "A message" }
        if chosen.count <= maxTitleLength { return chosen }
        let prefix = String(chosen.prefix(maxTitleLength - 1))
            .replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return prefix + "…"
    }

    /// Hydrates full text for a pinned message from the in-memory native chat store when loaded,
    /// falling back to the stored `excerpt`.
    public static func fullText(for shortcut: AgentBridge.ChatShortcut, in store: NativeChatMessageStore?) -> String? {
        if let correlationId = shortcut.anchor?.correlationId,
           let live = store?.messages.first(where: { $0.wholeMessage.id == correlationId }) {
            let text = stripContextEnvelopes(messageBodyText(for: live.wholeMessage))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        let stored = shortcut.excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? nil : stored
    }
}
