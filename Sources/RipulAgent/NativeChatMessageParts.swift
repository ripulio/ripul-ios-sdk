import SwiftUI

/// The whole message its parts share, held once (`NativeChatMessagePart.whole`).
public final class NativeChatMessagePartSource: @unchecked Sendable {
    public let message: NativeChatMessage
    init(_ message: NativeChatMessage) { self.message = message }
}

/// One part of a very tall message drawn as several rows (`splitTallMessages`).
public struct NativeChatMessagePart: Equatable {
    public let index: Int
    public let count: Int
    /// The message's own id, which its rows' ids are made from (`<id>#p<n>`).
    public let messageId: String
    let whole: NativeChatMessagePartSource

    public var isFirst: Bool { index == 0 }
    public var isLast: Bool { index == count - 1 }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index && lhs.count == rhs.count && lhs.messageId == rhs.messageId
            && (lhs.whole === rhs.whole || lhs.whole.message == rhs.whole.message)
    }
}

/// Very tall messages as several rows of about a screen each, split at their Markdown blocks
/// (`NativeChatMarkdownBlocks.split`: paragraphs, lists, quotes, code and tables stay whole), so
/// a list mounts and lays out only the parts on screen (`NativeChatPerformance.splitTallMessages`).
/// Splits tall plain-text and quoted `.user` messages (including incoming group messages and room
/// bubbles) as well as finalized non-streaming `.assistant` messages:
/// - `part 0` keeps any `replyQuote`, `thinking`, top `[Avatar + Sender]` / cut-in tab / respondent notch.
/// - `part.isLast` keeps any `deliveryStatus` and trailing room human avatar.
/// - Streaming `.assistant` messages (`isStreaming`) stay whole until finalized so live token
///   appends update in-place without row-ID churn; rich card/attachment/tool/question messages stay whole.
enum NativeChatMessageParts {
    /// Target lines per part so each split row stays ~400-600 pt (<5 ms measure/layout on 120 Hz Duo).
    static let linesPerPart = 28
    /// A message under this many estimated lines stays whole.
    static let linesToSplit = 48
    /// Characters a line of body text holds at a phone's chat width, for the estimate.
    static let charactersPerLine = 46

    private final class Cached: NSObject {
        let parts: [NativeChatMessage]
        init(_ parts: [NativeChatMessage]) { self.parts = parts }
    }

    /// Splits by id and length, so a rebuild of the rows does not split every message again.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Cached> = {
        let cache = NSCache<NSString, Cached>()
        cache.countLimit = 256
        return cache
    }()

    static func firstPartId(of messageId: String) -> String { "\(messageId)#p0" }

    static func purgeCache() {
        cache.removeAllObjects()
    }

    /// True while a message (or its thinking block) is actively streaming and must stay whole
    /// so incremental updates do not churn `#p<n>` row IDs.
    static func isStreaming(_ m: NativeChatMessage) -> Bool {
        if m.isThinkingStreaming { return true }
        guard let status = m.status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !status.isEmpty else {
            return false
        }
        switch status {
        case "streaming", "pending", "running", "in_progress", "in-progress", "generating", "active", "queued":
            return true
        default:
            return false
        }
    }

    /// Persisted LLM completions (`*_llm_*_completion`) are logged by `ThreadService` as `askUser`
    /// actions with `enableChatInput: true` (so `nativeChatMessageForwarder` also marks
    /// `expectsResponse: true`) and `responseKey: nil`, whose prose lives in `ask.question` with no
    /// options, inputs, tables, tabs, permission badges, or Discuss link. In `NativeAssistantRow`,
    /// `interactiveQuestionSection` renders nothing but `NativeChatMarkdownBody(content: ask.question)`
    /// for these, so they must split like any other tall assistant reply (otherwise a 2,585 pt
    /// completion stalls ~96 ms on Duo).
    static func isPlainProseAskUser(_ ask: NativeAskUser) -> Bool {
        !ask.hasRecordedAnswer
            && ask.options.isEmpty
            && ask.dateInput == nil
            && !ask.passwordInput
            && ask.table == nil
            && (ask.tabs?.isEmpty ?? true)
            && !ask.isPermission
            && !ask.permissionObserver
            && (ask.recipients?.isEmpty ?? true)
            && (ask.submissionError?.isEmpty ?? true)
            && !ask.submitting
            && (ask.responseKey?.isEmpty ?? true)
            && !ask.question.isEmpty
    }

    /// Markdown source to split: `askUser.question` for plain prose `askUser` completions,
    /// otherwise `message.content`.
    private static func splittableMarkdown(of m: NativeChatMessage) -> String {
        if let ask = m.askUser, isPlainProseAskUser(ask) {
            return ask.question
        }
        return m.content
    }

    /// The rows for `message`: itself, or its parts.
    static func split(_ message: NativeChatMessage) -> [NativeChatMessage] {
        guard NativeChatPerformance.isEnabled(.splitTallMessages), splittable(message) else { return [message] }
        let markdown = splittableMarkdown(of: message)
        guard markdown.utf8.count > linesToSplit * charactersPerLine / 3 else { return [message] }
        let quoteId = message.replyQuote?.correlationId ?? ""
        let status = message.status ?? ""
        let thinkingLen = message.thinking?.utf8.count ?? 0
        let delivery = message.deliveryStatus ?? ""
        let askTag = message.askUser == nil ? "0" : "1"
        let key = "\(message.id)|\(message.role.rawValue)|\(markdown.utf8.count)|\(askTag)|\(message.isOwnMessage)|\(message.isGroupChat)|\(message.isRoom)|\(quoteId)|\(status)|\(thinkingLen)|\(delivery)" as NSString
        if let hit = cache.object(forKey: key), hit.parts.first.map({ $0.wholeMessage == message }) ?? false {
            return hit.parts
        }
        let parts = makeParts(message, markdown: markdown)
        cache.setObject(Cached(parts), forKey: key)
        return parts
    }

    static func splittable(_ m: NativeChatMessage) -> Bool {
        guard m.part == nil, !isStreaming(m) else { return false }
        if let ask = m.askUser, !isPlainProseAskUser(ask) { return false }
        guard !m.isVoice, m.table == nil, m.tabs.isEmpty,
              m.imageAttachments.isEmpty, m.videoAttachments.isEmpty, m.fileAttachments.isEmpty,
              m.contextTags.isEmpty, m.contextAttachments.isEmpty, m.roomAgents.isEmpty,
              m.filedTopicId == nil,
              m.artefactRef == nil, !m.isNote, m.trainyardJob == nil, m.trainyardNotice == nil,
              m.questionAnswer == nil,
              m.speech == nil, m.toolCall == nil, m.taskNotification == nil,
              m.systemStatus == nil, m.cliEvent == nil, m.errorInfo == nil else {
            return false
        }
        switch m.role {
        case .user, .assistant:
            return true
        }
    }

    private static func makeParts(_ message: NativeChatMessage, markdown: String) -> [NativeChatMessage] {
        let blocks = NativeChatMarkdownBlocks.split(markdown)
        let lines = blocks.map(estimatedLines)
        guard lines.reduce(0, +) >= linesToSplit else { return [message] }
        var groups: [[NativeChatMarkdownBlocks.Block]] = []
        var current: [NativeChatMarkdownBlocks.Block] = []
        var currentLines = 0
        for (block, count) in zip(blocks, lines) {
            if !current.isEmpty, currentLines + count > linesPerPart {
                groups.append(current)
                current = []
                currentLines = 0
            }
            current.append(block)
            currentLines += count
        }
        if !current.isEmpty { groups.append(current) }
        guard groups.count > 1 else { return [message] }
        let source = NativeChatMessagePartSource(message)
        return groups.enumerated().map { index, group in
            var part = message
            part.id = "\(message.id)#p\(index)"
            part.content = group.map(\.source).joined(separator: "\n\n")
            // Plain completed askUser prose renders identically via `part.content`;
            // `wholeMessage` retains the original `askUser` for copy/reply/share.
            if part.askUser != nil { part.askUser = nil }
            part.part = NativeChatMessagePart(index: index, count: groups.count, messageId: message.id, whole: source)
            // Any quoted-reply banner or thinking block belongs at the top of the first part only.
            if index > 0 {
                part.replyQuote = nil
                part.thinking = nil
                part.isThinkingStreaming = false
            }
            // What follows the whole message's words (its delivery note) goes under the last part.
            if index < groups.count - 1 { part.deliveryStatus = nil }
            return part
        }
    }

    /// Lines a block takes at a phone's width: each source line wrapped, plus extra weight
    /// for Markdown tables, headings, and fenced code blocks whose vertical cell padding is taller.
    private static func estimatedLines(_ block: NativeChatMarkdownBlocks.Block) -> Int {
        let wrapped = block.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            let extra = (trimmed.first == "|" || trimmed.first == "#") ? 1 : 0
            return sum + max(1, (line.count + charactersPerLine - 1) / charactersPerLine) + extra
        }
        return wrapped + 1
    }
}

/// A split message's bubble, for one part: corners only where the whole bubble has them.
@available(iOS 16.0, macOS 14.0, *)
struct NativeMessagePartChrome: View {
    let first: Bool
    let last: Bool
    let stroke: Color
    let lineWidth: CGFloat
    /// An incoming group message's stripe is on its leading side; one's own, its trailing.
    var stripeLeading = false
    /// Rooms omit the outer vertical accent bar on chat bubbles (quoted messages inside keep theirs).
    var showsStripe = true
    /// Optional subtle accent tint overlay on the bubble surface.
    var showsAccentTint = true

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: first ? 10 : 0, bottomLeadingRadius: last ? 10 : 0,
                               bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: first ? 10 : 0,
                               style: .continuous)
    }

    var body: some View {
        ZStack {
            shape.fill(Color.ripul(.surface))
            if showsAccentTint {
                shape.fill(Color.ripul(.accent).opacity(0.08))
            }
            if showsStripe {
                HStack(spacing: 0) {
                    if stripeLeading {
                        Rectangle().fill(Color.ripul(.accent).opacity(0.75)).frame(width: 3)
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        Rectangle().fill(Color.ripul(.accent)).frame(width: 3)
                    }
                }
                .clipShape(shape)
            }
            // The border on the sides, and on the top or bottom only where the whole bubble has
            // that edge: drawn past an open edge and clipped there, so no line crosses a join.
            shape.strokeBorder(stroke, lineWidth: lineWidth)
                .padding(.top, first ? 0 : -2 * lineWidth)
                .padding(.bottom, last ? 0 : -2 * lineWidth)
                .clipped()
        }
    }
}

/// One part of a split `.assistant` card (`splitTallMessages`): rounded top corners on part 0,
/// rounded bottom corners on the last part, and open borders across the seamless list gap.
@available(iOS 16.0, macOS 14.0, *)
struct NativeAssistantPartChrome: View {
    let first: Bool
    let last: Bool
    let cornerRadius: CGFloat
    let fill: Color
    let stroke: Color
    let lineWidth: CGFloat

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: first ? cornerRadius : 0,
            bottomLeadingRadius: last ? cornerRadius : 0,
            bottomTrailingRadius: last ? cornerRadius : 0,
            topTrailingRadius: first ? cornerRadius : 0,
            style: .continuous
        )
    }

    var body: some View {
        ZStack {
            shape.fill(fill)
            shape.strokeBorder(stroke, lineWidth: lineWidth)
                .padding(.top, first ? 0 : -2 * lineWidth)
                .padding(.bottom, last ? 0 : -2 * lineWidth)
                .clipped()
        }
    }
}
