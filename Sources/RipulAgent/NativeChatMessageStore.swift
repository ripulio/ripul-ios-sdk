import Foundation
import Combine
import QuartzCore

/// Structured task-notification card — mirrors the web's TaskNotificationCard.
public struct NativeTaskNotification: Equatable {
    public let taskId: String?
    public let status: String?
    public let summary: String?

    public init(taskId: String?, status: String?, summary: String?) {
        self.taskId = taskId
        self.status = status
        self.summary = summary
    }
}

public struct NativeReplyQuote: Equatable {
    public let correlationId: String
    public let senderDisplayName: String?
    public let excerpt: String

    public init(correlationId: String, senderDisplayName: String? = nil, excerpt: String) {
        self.correlationId = correlationId
        self.senderDisplayName = senderDisplayName
        self.excerpt = excerpt
    }
}

public struct NativeContextTag: Equatable, Identifiable {
    public var id: String { "\(tagName):\(label):\(content.prefix(32))" }
    public let tagName: String
    public let label: String
    public let content: String

    public init(tagName: String, label: String, content: String) {
        self.tagName = tagName
        self.label = label
        self.content = content
    }
}

/// Context picked in the composer and sent with a user message (an element, the
/// screen, saved instructions). Labelled web-side, so both chats name it alike.
public struct NativeContextAttachment: Equatable, Identifiable {
    public enum Icon: String {
        case instructions, element, screen, app

        /// The composer's own symbols for each kind (`ComposerContextViews`).
        var systemImage: String {
            switch self {
            case .instructions: return "text.badge.checkmark"
            case .element: return "scope"
            case .screen: return "rectangle.inset.filled"
            case .app: return "doc.text"
            }
        }
    }

    public let id: String
    public let title: String
    /// "Screen element · WAC Beta · Reference"
    public let source: String
    public let icon: Icon
    /// "Included with this message"
    public let scope: String
    public let capturedAt: String
    public let content: String

    public init(id: String, title: String, source: String, icon: Icon, scope: String, capturedAt: String, content: String) {
        self.id = id
        self.title = title
        self.source = source
        self.icon = icon
        self.scope = scope
        self.capturedAt = capturedAt
        self.content = content
    }

    /// When it was captured, in the reader's locale; the raw value when it is not a date.
    var capturedLabel: String {
        let date = (try? Date(capturedAt, strategy: .iso8601))
            ?? (try? Date(capturedAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        return date?.formatted(.dateTime.month(.abbreviated).day().hour().minute()) ?? capturedAt
    }
}

public struct NativeChatImageAttachment: Equatable, Identifiable {
    public let id: String
    public let mediaType: String
    public let data: String?
    public let url: String?
    public let name: String?
    public let width: Int?
    public let height: Int?

    public init(
        id: String,
        mediaType: String,
        data: String? = nil,
        url: String? = nil,
        name: String? = nil,
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.id = id
        self.mediaType = mediaType
        self.data = data
        self.url = url
        self.name = name
        self.width = width
        self.height = height
    }
}

public struct NativeChatFileAttachment: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let mediaType: String?
    public let sizeBytes: Int?

    public init(id: String, name: String, mediaType: String? = nil, sizeBytes: Int? = nil) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.sizeBytes = sizeBytes
    }
}

public struct NativeChatVideoAttachment: Equatable, Identifiable {
    public let id: String
    public let url: String
    public let posterUrl: String?
    public let name: String?
    public let width: Int?
    public let height: Int?

    public init(id: String, url: String, posterUrl: String? = nil, name: String? = nil, width: Int? = nil, height: Int? = nil) {
        self.id = id; self.url = url; self.posterUrl = posterUrl; self.name = name
        self.width = width; self.height = height
    }
}

public struct NativeMessageTab: Equatable, Identifiable {
    public var id: String { label }
    public let label: String
    public let content: String
    public let markdown: Bool

    public init(label: String, content: String, markdown: Bool = true) {
        self.label = label
        self.content = content
        self.markdown = markdown
    }
}

public struct NativeMessageTable: Equatable {
    public struct Column: Equatable, Identifiable {
        public var id: String { key }
        public let key: String
        public let label: String

        public init(key: String, label: String) {
            self.key = key
            self.label = label
        }
    }
    public let columns: [Column]
    public let rows: [[String: String]]

    public init(columns: [Column], rows: [[String: String]]) {
        self.columns = columns
        self.rows = rows
    }

    /// The same first-column label matching used by the web TableRows card.
    func matchingOption(for row: [String: String], options: [NativeAskUser.Option]) -> NativeAskUser.Option? {
        guard let key = columns.first?.key else { return nil }
        let value = (row[key] ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return options.first {
            let label = $0.label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return label == value || label.hasPrefix(value) || value.hasPrefix(label)
        }
    }
}

public struct NativeDateInput: Equatable {
    public let includeTime: Bool
    public let minDate: String?
    public let maxDate: String?
    public let defaultDate: String?

    public init(includeTime: Bool = false, minDate: String? = nil, maxDate: String? = nil, defaultDate: String? = nil) {
        self.includeTime = includeTime
        self.minDate = minDate
        self.maxDate = maxDate
        self.defaultDate = defaultDate
    }
}

/// A faithfully-mirrored askUser prompt: question + selectable options, date picker, or free-text input.
/// Mirrors the web UnifiedAgentQuestionPanel / AskUserChoiceRenderer.
public struct NativeAskUser: Equatable {
    public struct Option: Equatable, Identifiable {
        public var id: String { value.isEmpty ? label : value }
        public let label: String
        public let value: String
        public let description: String?
        public let link: String?
        public let image: String?

        public init(
            label: String,
            value: String,
            description: String? = nil,
            link: String? = nil,
            image: String? = nil
        ) {
            self.label = label
            self.value = value
            self.description = description
            self.link = link
            self.image = image
        }
    }
    public let question: String
    public let options: [Option]
    public let multiSelect: Bool
    public let severity: String?
    public var expectsResponse: Bool
    public var enableChatInput: Bool
    public var passwordInput: Bool
    public var completed: Bool
    public var submitting: Bool
    public var submissionError: String?
    public var answer: String?
    public var selectedValues: [String]
    public var responseKey: String?
    public var threadId: String?
    public var actionId: String?
    public var dateInput: NativeDateInput?
    public var tabs: [NativeMessageTab]?
    public var table: NativeMessageTable?
    public var discussionMessageCount: Int?
    /// Display names of the people this question card is addressed to.
    public var recipients: [String]?
    /// Display name of the person who answered this question card.
    public var answeredBy: String?
    /// True for an owner-only or named-person permission request card.
    public var isPermission: Bool
    /// True when the current viewer is not allowed to answer this permission card.
    public var permissionObserver: Bool
    /// Status line for permission cards ("Waiting for <approver> to approve" / "<approver>: <choice>").
    public var permissionStatus: String?

    public init(
        question: String,
        options: [Option],
        multiSelect: Bool,
        severity: String?,
        expectsResponse: Bool = true,
        enableChatInput: Bool = false,
        passwordInput: Bool = false,
        completed: Bool = false,
        submitting: Bool = false,
        submissionError: String? = nil,
        answer: String? = nil,
        selectedValues: [String] = [],
        responseKey: String? = nil,
        threadId: String? = nil,
        actionId: String? = nil,
        dateInput: NativeDateInput? = nil,
        tabs: [NativeMessageTab]? = nil,
        table: NativeMessageTable? = nil,
        discussionMessageCount: Int? = nil,
        recipients: [String]? = nil,
        answeredBy: String? = nil,
        isPermission: Bool = false,
        permissionObserver: Bool = false,
        permissionStatus: String? = nil
    ) {
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
        self.severity = severity
        self.expectsResponse = expectsResponse
        self.enableChatInput = enableChatInput
        self.passwordInput = passwordInput
        self.completed = completed
        self.submitting = submitting
        self.submissionError = submissionError
        self.answer = answer
        self.selectedValues = selectedValues
        self.responseKey = responseKey
        self.threadId = threadId
        self.actionId = actionId
        self.dateInput = dateInput
        self.tabs = tabs
        self.table = table
        self.discussionMessageCount = discussionMessageCount
        self.recipients = recipients
        self.answeredBy = answeredBy
        self.isPermission = isPermission
        self.permissionObserver = permissionObserver
        self.permissionStatus = permissionStatus
    }

    /// Answer text that is not already shown by the choices or date picker.
    public var freeTextAnswer: String? {
        guard dateInput == nil else { return nil }
        return answerSummary.text
    }
}

public struct NativeRespondentInfo: Equatable {
    public let label: String
    public let modelId: String?
    public let provider: String?
    public let family: String?
    public let color: String?
    public let icon: String?
    public let contextTokens: Int?
    public let contextWindow: Int?
    public let contextPercent: Int?
    public let durationMs: Double?
    public let costUsd: Double?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let cacheReadTokens: Int?
    public let cacheWriteTokens: Int?
    public let toolCallCount: Int?
    public let apiMessageId: String?
    public let isRewindable: Bool
    public let metaJson: String?

    public init(
        label: String,
        modelId: String? = nil,
        provider: String? = nil,
        family: String? = nil,
        color: String? = nil,
        icon: String? = nil,
        contextTokens: Int? = nil,
        contextWindow: Int? = nil,
        contextPercent: Int? = nil,
        durationMs: Double? = nil,
        costUsd: Double? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        cacheReadTokens: Int? = nil,
        cacheWriteTokens: Int? = nil,
        toolCallCount: Int? = nil,
        apiMessageId: String? = nil,
        isRewindable: Bool = false,
        metaJson: String? = nil
    ) {
        self.label = label
        self.modelId = modelId
        self.provider = provider
        self.family = family
        self.color = color
        self.icon = icon
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.contextPercent = contextPercent
        self.durationMs = durationMs
        self.costUsd = costUsd
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.toolCallCount = toolCallCount
        self.apiMessageId = apiMessageId
        self.isRewindable = isRewindable
        self.metaJson = metaJson
    }
}

public struct NativeArtefactAcceptedSelection: Equatable {
    public let label: String
    public let summary: String
    public let runId: String

    public init(label: String, summary: String, runId: String) {
        self.label = label
        self.summary = summary
        self.runId = runId
    }
}

public struct NativeArtefactReference: Equatable {
    public let kind: String
    public let artefactId: String
    public let revision: Int
    public let surface: String
    public let presentationId: String
    public let runId: String?
    public let status: String
    public let errorMessage: String?
    public let acceptedSelection: NativeArtefactAcceptedSelection?

    public init(
        kind: String = "artefact_reference/v1",
        artefactId: String,
        revision: Int,
        surface: String,
        presentationId: String,
        runId: String? = nil,
        status: String = "ready",
        errorMessage: String? = nil,
        acceptedSelection: NativeArtefactAcceptedSelection? = nil
    ) {
        self.kind = kind
        self.artefactId = artefactId
        self.revision = revision
        self.surface = surface
        self.presentationId = presentationId
        self.runId = runId
        self.status = status
        self.errorMessage = errorMessage
        self.acceptedSelection = acceptedSelection
    }
}

public struct NativeSystemStatusInfo: Equatable {
    public let severity: String
    public let title: String?
    public let message: String
    public let isSharedEvent: Bool

    public init(severity: String, title: String? = nil, message: String, isSharedEvent: Bool = false) {
        self.severity = severity
        self.title = title
        self.message = message
        self.isSharedEvent = isSharedEvent
    }
}

public struct NativeErrorInfo: Equatable {
    public let title: String
    public let message: String
    public let details: String?

    public init(title: String, message: String, details: String? = nil) {
        self.title = title
        self.message = message
        self.details = details
    }
}

public struct NativeCliEventInfo: Equatable {
    public let kind: String
    public let label: String
    public let codeLabel: Bool
    public let detail: String?
    public let content: String?
    public let chips: [String]
    public let accent: String
    public let rawJson: String?

    public init(
        kind: String,
        label: String,
        codeLabel: Bool = false,
        detail: String? = nil,
        content: String? = nil,
        chips: [String] = [],
        accent: String = "default",
        rawJson: String? = nil
    ) {
        self.kind = kind
        self.label = label
        self.codeLabel = codeLabel
        self.detail = detail
        self.content = content
        self.chips = chips
        self.accent = accent
        self.rawJson = rawJson
    }
}

struct NativeToolCallSummary: Equatable {
    let id: String
    let toolName: String
    let label: String
    let rendererName: String
    let symbol: String?
    let status: String
    let summary: String?
    let defaultAction: ToolDefaultAction?
    let taskRunKind: NativeTaskRunSnapshot.Kind?
    let taskRun: NativeTaskRunSnapshot?
    let agentComms: AgentCommsPresentation?
    let detail: ToolCallDetail?
}

public struct NativeChatMessage: Identifiable, Equatable {
    public enum Role: String {
        case user
        case assistant
    }

    /// Stable across the initial `add` and every subsequent `update`
    /// (the web action's correlationId). A part of a split message has `<id>#p<n>`
    /// (`NativeChatMessageParts`).
    public internal(set) var id: String
    /// One part of a very tall message split into rows (`splitTallMessages`), else nil.
    public internal(set) var part: NativeChatMessagePart? = nil
    /// The whole message a part belongs to, for its actions: copy, reply, share.
    public var wholeMessage: NativeChatMessage { part?.whole.message ?? self }
    public var chatId: String?
    public var role: Role
    public var content: String
    public var status: String?
    public var method: String?
    /// Short human-readable placeholder for rows without real content yet
    /// (tool calls, assistant turns pre-MessagePipeline). e.g. "Read", "Bash".
    public var label: String?
    /// One-line summary extracted web-side, if any.
    public var summary: String?
    /// Structured askUser prompt, if this row is a question.
    public var askUser: NativeAskUser?
    /// Structured task-notification card, if this row is a system task completion.
    public var taskNotification: NativeTaskNotification?
    /// Sender attribution label — user's display name or agent label (e.g. "Claude").
    public var senderLabel: String?
    /// Accumulated streaming "thinking" content, if any has arrived.
    public var thinking: String?
    public var isThinkingStreaming: Bool
    public var timestamp: Double

    // Rich fields for NativeChatView:
    public var hiddenInChat: Bool = false
    public var sidebarThreadId: String? = nil
    public var mergedIntoQuestionId: String? = nil
    public var replyQuote: NativeReplyQuote? = nil
    public var contextTags: [NativeContextTag] = []
    public var contextAttachments: [NativeContextAttachment] = []
    public var imageAttachments: [NativeChatImageAttachment] = []
    /// Explicit wire classification for tool-result screenshot cards (`true` = working
    /// screenshot from `Read`/device checks; `false` = deliberate `presentImages`/`image_gen`;
    /// `nil` = legacy wire payload, falls back to `cli_tool_images_` prefix).
    public var isWorkingImages: Bool? = nil
    /// Explicit wire marker for mid-turn CLI narration bubbles (`cli_stream_message_*`).
    public var isMidTurnUpdate: Bool = false
    /// Explicit wire marker for turn-ending completion replies (`*_completion_*`).
    public var isFinalReply: Bool = false
    public var videoAttachments: [NativeChatVideoAttachment] = []
    public var fileAttachments: [NativeChatFileAttachment] = []
    public var isVoice: Bool = false
    public var isRoom: Bool = false
    public var isGroupChat: Bool = false
    public var isOwnMessage: Bool = true
    public var avatarUrl: String? = nil
    public var senderUserId: String? = nil
    /// Incoming agent messages keep their source chat identity for icons and actions.
    public var senderAgent: NativeChatAgentSender? = nil
    public var senderNotice: NativeChatNoticeSender? = nil
    public var trainyardJob: NativeTrainyardJobNotice? = nil
    public var trainyardNotice: NativeTrainyardNotice? = nil
    public var questionAnswer: NativeQuestionAnswerNotice? = nil
    public var deliveryStatus: String? = nil
    /// In a room: a line per agent the message asked, with its buttons (drawn instead of `deliveryStatus`).
    public var roomAgents: [NativeRoomAgentLine] = []
    /// In a room: topic id/title when an agent or person filed this feed message into a topic.
    public var filedTopicId: String? = nil
    public var filedTopicTitle: String? = nil
    public var respondent: NativeRespondentInfo? = nil
    public var tabs: [NativeMessageTab] = []
    public var table: NativeMessageTable? = nil
    public var isNote: Bool = false
    public var artefactRef: NativeArtefactReference? = nil
    public var systemStatus: NativeSystemStatusInfo? = nil
    public var errorInfo: NativeErrorInfo? = nil
    public var cliEvent: NativeCliEventInfo? = nil
    var toolCall: NativeToolCallSummary? = nil
    var speech: NativeChatSpeech? = nil

    public init(
        id: String,
        chatId: String? = nil,
        role: Role,
        content: String,
        status: String? = nil,
        method: String? = nil,
        label: String? = nil,
        summary: String? = nil,
        askUser: NativeAskUser? = nil,
        taskNotification: NativeTaskNotification? = nil,
        senderLabel: String? = nil,
        thinking: String? = nil,
        isThinkingStreaming: Bool = false,
        timestamp: Double
    ) {
        self.id = id
        self.chatId = chatId
        self.role = role
        self.content = content
        self.status = status
        self.method = method
        self.label = label
        self.summary = summary
        self.askUser = askUser
        self.taskNotification = taskNotification
        self.senderLabel = senderLabel
        self.thinking = thinking
        self.isThinkingStreaming = isThinkingStreaming
        self.timestamp = timestamp
    }

    private static let nonToolMethods: Set<String> = [
        "llmRequest", "user-message", "user-note", "user-answer",
        "askUser", "askUserChoice", "askUserMultiChoice", "respondToUser", "interactWithUser",
        "system-status", "completion",
        "cli.rawEvent", "cli.compactionStatus", "cli.rateLimitStatus",
        "cli.hookEvent", "cli.vcsState", "cli.modelRefusalFallback",
        "cli.toolInventory", "cli.shellOutput", "cli.claudeSignIn", "cli.claudeLimit",
        "cli.turnStart", "cli.turnComplete", "cli.turnInterrupted",
    ]

    /// Whether this message represents a tool invocation / sub-agent / workflow row that groups into a tool strip.
    var isToolRow: Bool {
        if artefactRef != nil || speech != nil { return false }
        if toolCall != nil { return true }
        if id.hasPrefix("cli_thinking_") { return false }
        guard role == .assistant,
              content.isEmpty,
              askUser == nil,
              taskNotification == nil,
              systemStatus == nil,
              errorInfo == nil,
              cliEvent == nil,
              !isNote else { return false }
        if let method, !Self.nonToolMethods.contains(method) {
            // Standalone CLI/completion thinking rows can arrive with storage method
            // `llmRequest.toolStatus` and no `toolCall` (e.g. from older web bundles).
            // Never turn them into phantom `llmRequest.toolStatus` tool chips.
            if method == "llmRequest.toolStatus", let thinking, !thinking.isEmpty {
                return false
            }
            return true
        }
        return false
    }
}

// MARK: - Grouped Display Rows for NativeChatView

/// Where a row starts, as the row builder made it: the index in the messages of the
/// first message it came from, and the builder's last timestamp before that message
/// (a conversation gap is measured from it). A change near the end rebuilds the rows
/// from a row's start and keeps the rows before it (`NativeChatMessageStore.rebuildRows`).
struct NativeChatRowStart: Equatable {
    let message: Int
    let previousTimestamp: Double?
}

public struct NativeChatGap: Equatable, Identifiable {
    public let id: String
    public let text: String
    public let timestamp: Double

    public init(id: String, text: String, timestamp: Double) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
    }
}

struct NativeChatTaskRunItem: Equatable, Identifiable {
    let id: String
    let kind: NativeTaskRunSnapshot.Kind
    let snapshot: NativeTaskRunSnapshot
}

struct NativeChatAgentCommsItem: Equatable, Identifiable {
    let id: String
    let timestamp: Double
    let presentation: AgentCommsPresentation
    let detail: ToolCallDetail?
}

public struct NativeChatThinkingStep: Equatable, Identifiable {
    public let id: String
    public let content: String
    public let isStreaming: Bool
    /// Short label for the activity that immediately followed this thought (e.g. "Read file"),
    /// shown as step context when a multi-step folded thinking panel expands.
    public let nextActivityLabel: String?

    public init(id: String, content: String, isStreaming: Bool, nextActivityLabel: String? = nil) {
        self.id = id
        self.content = content
        self.isStreaming = isStreaming
        self.nextActivityLabel = nextActivityLabel
    }
}

public struct NativeChatFoldedScreenshot: Equatable, Identifiable {
    public let id: String
    public let images: [NativeChatImageAttachment]
    public let timestamp: Double
    /// Short label for the tool activity that produced these working screenshots, if known.
    public let activityLabel: String?

    public init(id: String, images: [NativeChatImageAttachment], timestamp: Double, activityLabel: String? = nil) {
        self.id = id
        self.images = images
        self.timestamp = timestamp
        self.activityLabel = activityLabel
    }
}

public struct NativeChatFoldedUpdate: Equatable, Identifiable {
    public let id: String
    public let content: String
    public let timestamp: Double
    /// Short label for the activity that immediately followed this status update, if any.
    public let nextActivityLabel: String?

    public init(id: String, content: String, timestamp: Double, nextActivityLabel: String? = nil) {
        self.id = id
        self.content = content
        self.timestamp = timestamp
        self.nextActivityLabel = nextActivityLabel
    }
}

public struct NativeChatToolGroup: Equatable, Identifiable {
    public let id: String
    public let chatId: String
    public let updatedAt: Double
    let tools: [NativeToolStripItem]
    let callIdsByToolId: [String: [String]]
    let taskRuns: [NativeChatTaskRunItem]
    let agentComms: [NativeChatAgentCommsItem]
    let calls: [ToolCallDetail]
    public let allCallIds: [String]
    /// Folded thinking steps coalesced into this work burst (populated in `.folded` mode so
    /// alternating Thinking/Tool rows stay on one unified activity strip).
    public let foldedThinking: [NativeChatThinkingStep]
    /// Folded working screenshot cards coalesced into this work burst (populated when
    /// `workingImagesMode == .folded`).
    public let foldedScreenshots: [NativeChatFoldedScreenshot]
    /// Folded mid-turn status updates coalesced into this work burst (populated when
    /// `statusUpdatesMode == .folded`).
    public let foldedUpdates: [NativeChatFoldedUpdate]

    init(
        id: String,
        chatId: String,
        updatedAt: Double,
        tools: [NativeToolStripItem],
        callIdsByToolId: [String: [String]],
        taskRuns: [NativeChatTaskRunItem],
        agentComms: [NativeChatAgentCommsItem],
        calls: [ToolCallDetail],
        allCallIds: [String],
        foldedThinking: [NativeChatThinkingStep] = [],
        foldedScreenshots: [NativeChatFoldedScreenshot] = [],
        foldedUpdates: [NativeChatFoldedUpdate] = []
    ) {
        self.id = id
        self.chatId = chatId
        self.updatedAt = updatedAt
        self.tools = tools
        self.callIdsByToolId = callIdsByToolId
        self.taskRuns = taskRuns
        self.agentComms = agentComms
        self.calls = calls
        self.allCallIds = allCallIds
        self.foldedThinking = foldedThinking
        self.foldedScreenshots = foldedScreenshots
        self.foldedUpdates = foldedUpdates
    }

    public var totalToolCount: Int {
        tools.reduce(0) { $0 + $1.count } + taskRuns.count + agentComms.count
    }

    public var totalFoldedScreenshotCount: Int {
        foldedScreenshots.reduce(0) { $0 + $1.images.count }
    }

    var hasEmbeddedCards: Bool {
        !taskRuns.isEmpty || !agentComms.isEmpty
    }
}

public enum NativeChatRow: Equatable, Identifiable {
    case gap(NativeChatGap)
    case toolGroup(NativeChatToolGroup)
    case thinking(NativeChatMessage)
    case user(NativeChatMessage)
    case note(NativeChatMessage)
    case assistant(NativeChatMessage)
    case taskNotification(NativeChatMessage)
    case systemStatus(NativeChatMessage)
    case error(NativeChatMessage)
    case cliEvent(NativeChatMessage)

    public var id: String {
        switch self {
        case .gap(let gap): return "gap:\(gap.id)"
        case .toolGroup(let group): return "toolGroup:\(group.id)"
        case .thinking(let msg):
            if msg.isToolRow || msg.isNote || msg.method == "user-note" || msg.artefactRef != nil {
                return "thinking:\(msg.id)"
            }
            return msg.id
        case .user(let msg): return msg.id
        case .note(let msg): return msg.id
        case .assistant(let msg): return msg.id
        case .taskNotification(let msg): return msg.id
        case .systemStatus(let msg): return msg.id
        case .error(let msg): return msg.id
        case .cliEvent(let msg): return msg.id
        }
    }
}

public struct NativeChatScrollPosition: Equatable {
    public let chatId: String
    public let webRowId: String?
    public let offset: CGFloat
    public let following: Bool

    public init(chatId: String, webRowId: String?, offset: CGFloat, following: Bool) {
        self.chatId = chatId
        self.webRowId = webRowId
        self.offset = offset
        self.following = following
    }
}

public enum NativeChatScrollCommand: Equatable {
    /// The chat was opened: show its end, and keep it there while it settles.
    case enter
    case bottom(animated: Bool)
    case userMessage(direction: String)
    case message(id: String, highlight: Bool)
    case restore(NativeChatScrollPosition)
}

/// History readiness is independent of whether any visible messages have arrived.
public struct NativeChatLoadingState: Equatable {
    public enum Phase: String { case loading, ready, failed }
    public let phase: Phase
    public let label: String
    public let detail: String?
    public let fraction: Double?

    public static let loading = NativeChatLoadingState(phase: .loading, label: "Loading chat…", detail: nil, fraction: nil)
    public static let ready = NativeChatLoadingState(phase: .ready, label: "", detail: nil, fraction: nil)

    public init?(wire: [String: Any]) {
        guard let rawPhase = wire["phase"] as? String, let phase = Phase(rawValue: rawPhase) else { return nil }
        self.phase = phase
        label = wire["label"] as? String ?? (phase == .failed ? "Couldn’t load this chat’s messages" : "Loading chat…")
        detail = wire["detail"] as? String
        if let number = (wire["fraction"] as? NSNumber)?.doubleValue, number.isFinite {
            fraction = min(1, max(0, number))
        } else { fraction = nil }
    }

    private init(phase: Phase, label: String, detail: String?, fraction: Double?) {
        self.phase = phase
        self.label = label
        self.detail = detail
        self.fraction = fraction
    }
}

/// Leaf `ObservableObject` backing the native chat scroller.
///
/// Kept OFF `AgentBridge` on purpose: messages/streaming deltas write many times
/// per turn, and `@Published` fields on the 60+-field `AgentBridge` re-render the
/// WKWebView host on every write. Isolating them here means only the native
/// scroller observing `bridge.nativeChat` reacts — the host stays untouched.
///
/// IMPORTANT: each update announces itself once (`announce`, as `messages` is set
/// or in its place), so `objectWillChange` fires at most once per batch/update
/// (verified by `ThermalWorkTests.testHistoryBatchPublishesOnceAndIdenticalUpdatesDoNotPublish`).
/// `rows` is updated synchronously right before `messages` is assigned.
/// A page of older messages held while the chat list moved, parsed off the main thread
/// from the moment it is held, so applying it later costs no parsing
/// (`NativeChatMessageStore.releaseHeldOlderPages`). Its entries are the page's own
/// immutable dictionaries, only read.
private final class NativeChatHeldPage: @unchecked Sendable {
    let entries: [[String: Any]]
    let truncatedCount: Int
    let chatId: String?
    let historyWindowStart: Double?
    private let lock = NSLock()
    private var parsedMessages: [NativeChatMessage]?

    init(entries: [[String: Any]], truncatedCount: Int, chatId: String?, historyWindowStart: Double?) {
        self.entries = entries
        self.truncatedCount = truncatedCount
        self.chatId = chatId
        self.historyWindowStart = historyWindowStart
    }

    /// The parsed messages, or nil while the parse still runs (the page is then parsed
    /// where it is applied, as before).
    var parsed: [NativeChatMessage]? { lock.withLock { parsedMessages } }

    func store(_ messages: [NativeChatMessage]) { lock.withLock { parsedMessages = messages } }
}

@MainActor
public final class NativeChatMessageStore: ObservableObject {
    public private(set) var messages: [NativeChatMessage] = [] {
        willSet { announce() }
        didSet {
            messagesSubject.send(messages)
            rowsDidChange.send()
        }
    }
    public private(set) var rows: [NativeChatRow] = []
    /// Row IDs mutated by the most recent incremental update (`nil` when all rows were rebuilt).
    public private(set) var lastChangedRowIds: Set<String>? = nil
    public private(set) var truncatedCount: Int = 0
    public private(set) var currentChatId: String? = nil
    public private(set) var loadingState: NativeChatLoadingState = .loading

    /// Progress changes publish without rebuilding messages or their layout.
    public func applyLoadingState(_ state: NativeChatLoadingState, chatId: String) {
        guard chatId == currentChatId, state != loadingState else { return }
        loadingState = state
        announce()
        if state.phase == .ready {
            continuePendingJump()
        }
    }

    /// Each change to the rows, once it is made, for a list that takes them itself
    /// (`NativeChatView`'s owned list) rather than through a SwiftUI body.
    public let rowsDidChange = PassthroughSubject<Void, Never>()
    /// The messages after each update, as `$messages` gave them while `messages` was
    /// `@Published` (the metadata panel's message search).
    public var messagesUpdates: AnyPublisher<[NativeChatMessage], Never> { messagesSubject.eraseToAnyPublisher() }
    private let messagesSubject = CurrentValueSubject<[NativeChatMessage], Never>([])

    /// False while a list takes the rows from `rowsDidChange` (the owned list). Then
    /// a change that only touches rows announces nothing, and only a change to what the
    /// chat view draws itself does: the chat, its loading, whether there are rows at all.
    /// How many older messages are left reaches the load-more banner with the rows. Each announced change re-evaluated the
    /// whole chat view twice before the list took the row, 20-55 ms of main thread on
    /// Peter's iPhone 17 Pro Max for every streamed update (11 November 2026).
    public var announcesRowChanges = true
    private struct Announced: Equatable {
        var chatId: String?
        var loading: NativeChatLoadingState
        var empty: Bool
    }
    private var announced: Announced?

    /// `objectWillChange` for an update, unless only rows changed while a list takes
    /// them from `rowsDidChange`.
    private func announce() {
        let now = Announced(chatId: currentChatId, loading: loadingState, empty: rows.isEmpty)
        guard announcesRowChanges || now != announced else { return }
        announced = now
        objectWillChange.send()
    }

    /// The web chat's place, kept when Native Chat is turned on from it. A chat
    /// that is entered has none: it opens at its end.
    public var pendingScrollRestoration: NativeChatScrollPosition? = nil
    /// A jump-to-message command buffered in case `NativeChatView` has not yet appeared
    /// or subscribed to `scrollCommands` (e.g. navigating from Home or Waiting on You).
    public var pendingScrollToMessage: (chatId: String?, rowId: String, highlight: Bool)? = nil
    /// Latest scroll snapshot recorded by `NativeChatView` for syncing back to Web Chat.
    public var lastScrollSnapshot: NativeChatScrollPosition? = nil
    /// Where the last patch's time went: reading the page's messages, merging them with the
    /// chat's, and the rows. In the bridge's `nativeChat.patch` mark, so a late frame names it:
    /// a streamed update of one message cost 2.5-6 ms (iPhone Duo, 15 November 2026).
    public internal(set) var lastPatchTimings = (parseMs: 0.0, mergeMs: 0.0, rowsMs: 0.0)
    #if DEBUG
    /// Explains the existing older-page decision in the same retained hitch mark.
    /// Captured Duo pages parsed during coasts despite arriving above the viewport;
    /// distinguish their classification from a missing or inactive list callback.
    private(set) var lastPatchRouting = (page: "unchecked", holding: false, callback: false,
                                        held: false, beforeTimestamp: 0.0, rejectedTimestamp: 0.0)
    #endif
    /// Used inside `ChatSlideProbe.mark`'s autoclosure, so it is formatted only
    /// when a recording already needs the patch timing mark.
    var lastPatchRoutingMark: String {
        #if DEBUG
        let route = lastPatchRouting
        // Its own mark fits the list's existing 100-character limit, including
        // the compared millisecond timestamps; the timing mark stays separate.
        return String(format: "nativeChat.page %@ h=%d cb=%d held=%d before=%.0f reject=%.0f",
                      route.page, route.holding ? 1 : 0, route.callback ? 1 : 0, route.held ? 1 : 0,
                      route.beforeTimestamp, route.rejectedTimestamp)
        #else
        return ""
        #endif
    }
    /// Live callback registered by `NativeChatView` to sample the exact scroll offset on toggle-off.
    public var captureLiveScrollSnapshot: (() -> NativeChatScrollPosition?)? = nil
    private var awaitingWebToggleRestore: Bool = false

    public func markAwaitingWebToggleRestore() {
        awaitingWebToggleRestore = true
    }

    /// The app opened a chat: it shows its end (`NativeChatScrollCommand.enter`),
    /// and a place kept from the web chat no longer applies. The app turns
    /// Native Chat on from its saved setting at launch, which marks a web-chat
    /// switch; without this the first chat opened after a launch restored the
    /// page's saved place for it instead of opening at its end.
    public func enterChat() {
        awaitingWebToggleRestore = false
        pendingScrollRestoration = nil
        pendingScrollToMessage = nil
        scrollCommands.send(.enter)
    }

    /// What this store takes from the page's forwarder, passed whenever forwarding
    /// is turned on. A page only sends a `patch` to an app that says so here: an
    /// older app logs one as malformed and drops it.
    /// Lean forwarding: while Native Chat draws, the page stops its own chat
    /// pipeline and sends coalesced changes at most every 33 ms. On by default
    /// (27 October 2026, the native chat CPU work); Settings > Debug > Native
    /// Chat Performance, or `-perfOff leanForwarding` in a debug build, asks
    /// for the old forwarding to compare.
    nonisolated public static var forwardingFeaturesJSON: String {
        PerfSwitch.isOff("leanForwarding") || !NativeChatPerformance.isEnabled(.leanForwarding)
            ? "{ patch: true, loading: true }"
            : "{ patch: true, loading: true, lean: true, flushMs: 33 }"
    }

    /// Imperative scroll commands from `AgentBridge` or in-chat interactions.
    public let scrollCommands = PassthroughSubject<NativeChatScrollCommand, Never>()

    /// Resolved view-context / site-key presentation rules for this chat
    /// (forwarded via `agent-framework:chatPresentation:config`).
    @Published public private(set) var presentation: NativeChatPresentationConfig = .default

    /// Update presentation rules when changed (rare — once per boot / context change).
    public func applyPresentation(_ config: NativeChatPresentationConfig) {
        guard presentation != config else { return }
        presentation = config
    }

    // MARK: - A jump to one message, older history paged in

    /// A jump to one message (a question's card, the message a milestone was reached at), waiting while the chat loads
    /// and older history pages in, a page at a time as each arrives. While Native Chat draws, the page stops its own chat,
    /// so its jump (`__ripulScrollToChatMessage`) moves nothing on screen: a project's question opened its chat "not
    /// getting me anywhere near where the question is" (Peter, 25 November 2026).
    private struct PendingJump {
        let id: String?
        let ts: Double?
        var chatId: String?
        /// Canonicalized chat IDs we expect to enter when jumping from outside the chat.
        /// While non-nil and `seenExpectedChat == false`, the jump waits for `currentChatId`
        /// to match one of these instead of evaluating or cancelling against the previous chat.
        let expectedChatIds: Set<String>?
        var seenExpectedChat: Bool
        let until: Date
        /// How many older messages were left and what the oldest loaded row was when the last page was asked for.
        var askedAtTruncatedCount: Int?
        var askedAtFirstMessageId: String?
    }
    private var pendingJump: PendingJump?
    /// Follows the rows only while a jump waits: no jump, no work.
    private var jumpWatch: AnyCancellable?
    /// Asks the page for this chat's next older page (`AgentBridge`: `nativeChat:action` `loadMore`).
    public var requestOlderPage: ((String) -> Void)?

    /// Show the message with this id (a web row's: a question card's is its question id), highlighted, paging older
    /// history in when it is not loaded. Gives up after 90 seconds, when all of the chat is here without it, or when
    /// another chat is opened.
    public func jump(toMessageId id: String) {
        jump(toMessageId: id, ts: nil, expectedChatIds: nil)
    }

    /// Show the message with `id`, or fall back to the row at/before `ts` once loaded history covers `ts`,
    /// paging older history in until found. When `expectedChatIds` is provided (navigating from another
    /// screen or chat), waits until `currentChatId` switches to one of those chats before searching or paging.
    public func jump(toMessageId id: String?, ts: Double? = nil, expectedChatIds: Set<String>? = nil) {
        guard id != nil || ts != nil else { return }
        let normalizedExpected: Set<String>? = expectedChatIds.flatMap { ids in
            let cleaned = Set(ids.filter { !$0.isEmpty }.flatMap { [$0, PendingQuestionStore.canonical($0)] })
            return cleaned.isEmpty ? nil : cleaned
        }
        let matchesNow = normalizedExpected.map { Self.matchesExpectedChat(currentChatId, expected: $0) } ?? true
        pendingJump = PendingJump(
            id: id,
            ts: ts,
            chatId: matchesNow ? currentChatId : nil,
            expectedChatIds: normalizedExpected,
            seenExpectedChat: matchesNow,
            until: Date().addingTimeInterval(90)
        )
        jumpWatch = rowsDidChange.sink { [weak self] in self?.continuePendingJump() }
        continuePendingJump()
    }

    private static func matchesExpectedChat(_ chatId: String?, expected: Set<String>) -> Bool {
        guard let chatId, !chatId.isEmpty else { return false }
        return expected.contains(chatId) || expected.contains(PendingQuestionStore.canonical(chatId))
    }

    /// The jump's next step, after each change of the rows: show the message, ask for an older page, wait, or stop.
    private func continuePendingJump() {
        guard var jump = pendingJump else { return }
        guard Date() < jump.until else { return endJump() }
        if let expected = jump.expectedChatIds {
            if !jump.seenExpectedChat {
                guard Self.matchesExpectedChat(currentChatId, expected: expected) else {
                    pendingJump = jump
                    return
                }
                jump.seenExpectedChat = true
                jump.chatId = currentChatId
            } else if jump.chatId != currentChatId {
                return endJump()
            }
        } else {
            if jump.chatId == nil { jump.chatId = currentChatId }
            guard jump.chatId == nil || jump.chatId == currentChatId else { return endJump() }
        }
        if let id = jump.id, let rowId = resolveNativeRowId(forWebRowId: id) {
            endJump()
            pendingScrollToMessage = (currentChatId, rowId, true)
            scrollCommands.send(.message(id: rowId, highlight: true))
            return
        }
        if let ts = jump.ts {
            let earliestTs = historyWindowStartTimestamp ?? messages.first(where: { $0.timestamp > 0 })?.timestamp
            let fullyLoaded = loadingState.phase == .ready && truncatedCount == 0
            // When we also have a correlationId, give a 5-second cushion past `ts` before falling back
            // to timestamp matching so a page boundary right next to `ts` pages one more time for the exact row.
            let thresholdTs = jump.id != nil ? ts - 5_000 : ts
            let coversTimestamp = (earliestTs != nil && earliestTs! <= thresholdTs) || fullyLoaded
            if coversTimestamp {
                if let rowId = resolveNativeRowId(forTimestamp: ts) ?? (fullyLoaded ? rows.first?.id : nil) {
                    endJump()
                    pendingScrollToMessage = (currentChatId, rowId, true)
                    scrollCommands.send(.message(id: rowId, highlight: true))
                    return
                }
            }
        }
        guard loadingState.phase == .ready, let chatId = currentChatId else { pendingJump = jump; return }
        // All of the chat is here, and the message is not.
        guard truncatedCount > 0 else { return endJump() }
        let firstId = messages.first?.id
        if jump.askedAtTruncatedCount != truncatedCount || jump.askedAtFirstMessageId != firstId {
            jump.askedAtTruncatedCount = truncatedCount
            jump.askedAtFirstMessageId = firstId
            requestOlderPage?(chatId)
        }
        pendingJump = jump
    }

    private func endJump() {
        pendingJump = nil
        jumpWatch = nil
    }

    /// id → index into `messages`, so add/update are O(1) instead of O(n).
    private var indexById: [String: Int] = [:]

    /// Native row id (`NativeChatRow.id`) → index into `rows` for O(1) in-place row updates.
    private var rowIndexById: [String: Int] = [:]

    /// Raw IDs of current `.toolGroup` rows (`group.id`), used to map `.thinking` rows to `header_` vs `thinking_`.
    private var toolGroupRawIds: Set<String> = []

    /// Native row id (`NativeChatRow.id`) → web row id (`header_…`, `thinking_…`, `gap_…`, or message id),
    /// kept in sync whenever `rows` changes so `resolveWebRowId(forNativeRowId:)` is O(1).
    private var webRowIdByNativeRowId: [String: String] = [:]

    /// Where each row starts, as the row builder made them (`NativeChatRowStart`), or nil
    /// when unknown: then the next change rebuilds every row and records them again.
    private(set) var rowStarts: [NativeChatRowStart]? = nil
    /// How many changes rebuilt only the rows near the end (for tests).
    private(set) var tailRebuildCount = 0

    /// The rows for `next` after a change to `dirtyMessageIds` (nil: rebuild every row).
    /// A change near the end, as a working agent's tool steps and replies are, rebuilds
    /// the rows from the row before the first changed message and keeps the rest: every
    /// row was rebuilt for each step, 2-4 ms of main thread in a chat of 200 rows on an
    /// iPhone 17 Pro Max (11 November 2026). The result equals a full rebuild
    /// (`NativeChatTailRebuildTests`).
    private func rebuildRows(from next: [NativeChatMessage], dirtyMessageIds: Set<String>?, incremental: Bool,
                             olderPageCount: Int = 0, unchangedHistoryFrom: Int = 0) {
        if let head = rebuildOlderPageHead(next, addedCount: olderPageCount,
                                          unchangedFrom: unchangedHistoryFrom, dirtyMessageIds: dirtyMessageIds) {
            replaceAllRows(head.rows, dirtyRowIds: incremental ? head.dirtyRowIds : nil, starts: head.starts)
            return
        }
        if let tail = tailRebuild(next, dirtyMessageIds: dirtyMessageIds) {
            tailRebuildCount += 1
            replaceAllRows(tail.rows, dirtyRowIds: incremental ? tail.dirtyRowIds : nil, starts: tail.starts)
            return
        }
        let built = Self.buildRowsAndStarts(from: next, previousRows: rows, dirtyMessageIds: dirtyMessageIds)
        replaceAllRows(built.rows, dirtyRowIds: incremental ? built.dirtyRowIds : nil, starts: built.starts)
    }

    /// `-perfOff tailRows` (Debug) or Native Chat Performance's "Update changed rows
    /// only" off: every change rebuilds every row, for an A/B.
    static var tailRebuildEnabled: Bool {
        #if DEBUG
        if PerfSwitch.isOff("tailRows") { return false }
        #endif
        return NativeChatPerformance.isEnabled(.incrementalRows)
    }

    /// A new older page may follow stray early records already in the store. Rebuild
    /// the head through the first unchanged visible non-tool message after the last
    /// insertion. Its positive timestamp and flushed tools restore the builder's old
    /// state, so the remaining rows can be kept with their message indices shifted.
    private func rebuildOlderPageHead(_ next: [NativeChatMessage], addedCount: Int,
                                     unchangedFrom: Int, dirtyMessageIds dirty: Set<String>?)
        -> (rows: [NativeChatRow], starts: [NativeChatRowStart], dirtyRowIds: Set<String>)? {
        guard addedCount > 0, Self.tailRebuildEnabled, let dirty,
              let starts = rowStarts, starts.count == rows.count,
              messages.indices.contains(unchangedFrom),
              let boundary = messages[unchangedFrom...].firstIndex(where: {
                  !$0.hiddenInChat && $0.mergedIntoQuestionId == nil && !$0.isToolRow && $0.timestamp > 0
              }),
              let keptFrom = starts.firstIndex(where: { $0.message > boundary }) else { return nil }
        let oldHead = rows[..<keptFrom]
        let headMessages = Array(next.prefix(addedCount + boundary + 1))
        let run = Self.buildRowRun(headMessages, previousRows: oldHead, dirtyMessageIds: dirty)

        // Unusual IDs can collide with a kept row's generated ID (toolGroup:, gap:,
        // thinking:). Let the full builder handle its existing deduplication rule.
        var seen = Set<String>(minimumCapacity: run.rows.count)
        for row in run.rows {
            guard seen.insert(row.id).inserted,
                  (rowIndexById[row.id].map { $0 < keptFrom } ?? true) else { return nil }
        }
        var oldById: [String: NativeChatRow] = [:]
        for row in oldHead { oldById[row.id] = row }
        var dirtyRows = Set(run.rows.filter { oldById[$0.id] != $0 }.map(\.id))
        for row in oldHead where !seen.contains(row.id) { dirtyRows.insert(row.id) }

        var result = run.rows
        result.append(contentsOf: rows[keptFrom...])
        var resultStarts = run.starts
        resultStarts.append(contentsOf: starts[keptFrom...].map {
            NativeChatRowStart(message: $0.message + addedCount, previousTimestamp: $0.previousTimestamp)
        })
        return (result, resultStarts, dirtyRows)
    }

    private func tailRebuild(_ next: [NativeChatMessage], dirtyMessageIds dirty: Set<String>?)
        -> (rows: [NativeChatRow], starts: [NativeChatRowStart], dirtyRowIds: Set<String>)? {
        guard Self.tailRebuildEnabled, let dirty, !dirty.isEmpty,
              let starts = rowStarts, starts.count == rows.count, !rows.isEmpty else { return nil }
        // The first changed message, looked for from the end, where changes are.
        var first = next.count
        var left = dirty.count
        var index = next.count - 1
        while index >= 0, left > 0 {
            if dirty.contains(next[index].id) {
                first = index
                left -= 1
            }
            index -= 1
        }
        // A changed message that is not here (one removed): rebuild everything.
        guard left == 0 else { return nil }
        // The last row that starts before it, and with it any row its message also starts.
        var from = starts.count - 1
        while from >= 0, starts[from].message >= first { from -= 1 }
        while from > 0, starts[from - 1].message == starts[from].message { from -= 1 }
        // From the first row it is a full rebuild.
        guard from > 0, starts[from].message <= next.count else { return nil }
        let oldTail = rows[from...]
        let run = Self.buildRowRun(next, from: starts[from].message, previousTimestamp: starts[from].previousTimestamp,
                                   previousRows: oldTail, dirtyMessageIds: dirty)
        // No row id twice, within the rebuilt rows or with a kept one.
        var seen = Set<String>(minimumCapacity: run.rows.count)
        for row in run.rows {
            guard seen.insert(row.id).inserted, (rowIndexById[row.id].map { $0 >= from } ?? true) else { return nil }
        }
        // The rows that changed, found as a full rebuild finds them, over the rebuilt rows.
        var dirtyRows: Set<String> = []
        if run.rows.count != oldTail.count {
            var oldById: [String: NativeChatRow] = [:]
            oldById.reserveCapacity(oldTail.count)
            for row in oldTail { oldById[row.id] = row }
            for row in run.rows where oldById[row.id] != row { dirtyRows.insert(row.id) }
            for old in oldTail where !seen.contains(old.id) { dirtyRows.insert(old.id) }
        } else {
            for (old, new) in zip(oldTail, run.rows) {
                if old.id != new.id {
                    dirtyRows.insert(old.id)
                    dirtyRows.insert(new.id)
                } else if old != new {
                    dirtyRows.insert(new.id)
                }
            }
        }
        var kept = Array(rows[..<from])
        kept.append(contentsOf: run.rows)
        var keptStarts = Array(starts[..<from])
        keptStarts.append(contentsOf: run.starts)
        return (kept, keptStarts, dirtyRows)
    }

    /// Accumulated dirty row IDs since the window coordinator last consumed them.
    private var accumulatedDirtyRowIds: Set<String> = []
    private var dirtyRowsRequireFullScan: Bool = true

    private var parkedHostObserver: NSObjectProtocol?

    public init() {
        #if os(iOS)
        // perf-ok: event-driven tab visibility change; flushes parked chat patches on return to chat
        parkedHostObserver = NotificationCenter.default.addObserver(
            forName: RipulChatLayerState.chatHostHiddenChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !RipulChatLayerState.isChatHostHidden else { return }
                self.flushPendingParkedPatches()
            }
        }
        #endif
    }

    deinit {
        if let parkedHostObserver {
            NotificationCenter.default.removeObserver(parkedHostObserver)
        }
    }

    /// Consumes the union of row IDs that changed since the last call, or returns `nil`
    /// if a full rebuild/backfill occurred and all rows must be re-evaluated.
    public func consumeDirtyRowIds() -> Set<String>? {
        guard NativeChatPerformance.isEnabled(.incrementalRows) else {
            dirtyRowsRequireFullScan = true
            accumulatedDirtyRowIds.removeAll(keepingCapacity: true)
            return nil
        }
        if dirtyRowsRequireFullScan {
            dirtyRowsRequireFullScan = false
            accumulatedDirtyRowIds.removeAll(keepingCapacity: true)
            return nil
        }
        let dirty = accumulatedDirtyRowIds
        accumulatedDirtyRowIds.removeAll(keepingCapacity: true)
        return dirty
    }

    /// Marks dirty-row tracking as requiring a full scan on the next consumption
    /// (for example when a view holds intermediate row publications during a scroll coast).
    public func invalidateDirtyRowTracking() {
        dirtyRowsRequireFullScan = true
        accumulatedDirtyRowIds.removeAll(keepingCapacity: true)
    }

    private func replaceAllRows(_ newRows: [NativeChatRow], dirtyRowIds: Set<String>? = nil,
                                starts: [NativeChatRowStart]? = nil) {
        rows = newRows
        rowStarts = starts.flatMap { $0.count == newRows.count ? $0 : nil }
        var nextRowIndex: [String: Int] = [:]
        nextRowIndex.reserveCapacity(newRows.count)
        var nextToolGroupRawIds = Set<String>()
        for (idx, row) in newRows.enumerated() {
            nextRowIndex[row.id] = idx
            if case .toolGroup(let group) = row {
                nextToolGroupRawIds.insert(group.id)
            }
        }
        rowIndexById = nextRowIndex
        toolGroupRawIds = nextToolGroupRawIds
        webRowIdByNativeRowId = Self.buildWebRowIdMap(for: newRows, toolGroupRawIds: nextToolGroupRawIds)
        if let dirtyRowIds {
            lastChangedRowIds = dirtyRowIds
            if !dirtyRowsRequireFullScan {
                accumulatedDirtyRowIds.formUnion(dirtyRowIds)
            }
        } else {
            lastChangedRowIds = nil
            dirtyRowsRequireFullScan = true
            accumulatedDirtyRowIds.removeAll(keepingCapacity: true)
        }
    }

    private func updateWebRowIdEntry(for row: NativeChatRow) {
        switch row {
        case .toolGroup(let group):
            webRowIdByNativeRowId[row.id] = "header_\(group.id)"
        case .thinking(let msg):
            let webId = toolGroupRawIds.contains(msg.id) ? "header_\(msg.id)" : "thinking_\(msg.id)"
            webRowIdByNativeRowId[row.id] = webId
            webRowIdByNativeRowId[msg.id] = webId
        case .gap(let gap):
            webRowIdByNativeRowId[row.id] = "gap_\(gap.id)"
        case .user(let msg), .assistant(let msg):
            webRowIdByNativeRowId[row.id] = msg.part?.messageId ?? row.id
        case .note, .taskNotification, .systemStatus, .error, .cliEvent:
            webRowIdByNativeRowId[row.id] = row.id
        }
    }

    private static func buildWebRowIdMap(
        for rows: [NativeChatRow],
        toolGroupRawIds: Set<String>? = nil
    ) -> [String: String] {
        let resolvedToolGroupIds: Set<String>
        if let toolGroupRawIds {
            resolvedToolGroupIds = toolGroupRawIds
        } else {
            var set = Set<String>()
            for row in rows {
                if case .toolGroup(let group) = row {
                    set.insert(group.id)
                }
            }
            resolvedToolGroupIds = set
        }
        var map: [String: String] = [:]
        map.reserveCapacity(rows.count * 2)
        for row in rows {
            switch row {
            case .toolGroup(let group):
                map[row.id] = "header_\(group.id)"
            case .thinking(let msg):
                let webId = resolvedToolGroupIds.contains(msg.id) ? "header_\(msg.id)" : "thinking_\(msg.id)"
                map[row.id] = webId
                map[msg.id] = webId
            case .gap(let gap):
                map[row.id] = "gap_\(gap.id)"
            case .user(let msg), .assistant(let msg):
                map[row.id] = msg.part?.messageId ?? row.id
            case .note, .taskNotification, .systemStatus, .error, .cliEvent:
                map[row.id] = row.id
            }
        }
        return map
    }

    public func resolveNativeRowId(forWebRowId webRowId: String) -> String? {
        if rows.contains(where: { $0.id == webRowId }) {
            return webRowId
        }
        // A split message (`splitTallMessages`) starts at its first part.
        let firstPart = NativeChatMessageParts.firstPartId(of: webRowId)
        if rows.contains(where: { $0.id == firstPart }) {
            return firstPart
        }
        let rawId: String
        if webRowId.hasPrefix("header_") {
            rawId = String(webRowId.dropFirst("header_".count))
        } else if webRowId.hasPrefix("thinking_") {
            rawId = String(webRowId.dropFirst("thinking_".count))
        } else if webRowId.hasPrefix("gap_") {
            rawId = String(webRowId.dropFirst("gap_".count))
        } else {
            rawId = webRowId
        }
        if webRowId.hasPrefix("header_") || webRowId.hasPrefix("thinking_") {
            if rows.contains(where: { $0.id == "thinking:\(rawId)" }) {
                return "thinking:\(rawId)"
            }
            if rows.contains(where: { $0.id == "toolGroup:\(rawId)" }) {
                return "toolGroup:\(rawId)"
            }
        }
        if webRowId.hasPrefix("gap_") {
            if rows.contains(where: { $0.id == "gap:\(rawId)" }) {
                return "gap:\(rawId)"
            }
        }
        for row in rows {
            if case .toolGroup(let group) = row {
                if group.id == rawId || group.allCallIds.contains(where: { rawId == $0 || rawId.hasPrefix($0 + "_") }) {
                    return "toolGroup:\(group.id)"
                }
            }
        }
        if rows.contains(where: { $0.id == rawId }) {
            return rawId
        }
        return nil
    }

    public func resolveNativeRowId(forTimestamp ts: Double) -> String? {
        var bestUserMatch: (id: String, delta: Double)?
        for row in rows {
            if case .user(let msg) = row {
                let delta = abs(msg.timestamp - ts)
                if delta <= 2_000, bestUserMatch.map({ delta < $0.delta }) ?? true {
                    bestUserMatch = (row.id, delta)
                }
            }
        }
        if let bestUserMatch { return bestUserMatch.id }

        var found: String?
        for row in rows {
            guard let rowTs = Self.timestamp(of: row) else { continue }
            if rowTs <= ts {
                found = row.id
            } else if found != nil {
                break
            }
        }
        return found
    }

    private static func timestamp(of row: NativeChatRow) -> Double? {
        switch row {
        case .user(let msg), .note(let msg), .assistant(let msg), .thinking(let msg),
             .taskNotification(let msg), .systemStatus(let msg), .error(let msg), .cliEvent(let msg):
            return msg.timestamp
        case .toolGroup(let group):
            return group.updatedAt
        case .gap(let gap):
            return gap.timestamp
        }
    }

    public func containsNativeRowId(_ nativeRowId: String) -> Bool {
        webRowIdByNativeRowId[nativeRowId] != nil
    }

    public func resolveWebRowId(forNativeRowId nativeRowId: String) -> String {
        if let mapped = webRowIdByNativeRowId[nativeRowId] {
            return mapped
        }
        // A part of a split message (`splitTallMessages`) is its message to the page.
        if let mark = nativeRowId.range(of: "#p", options: .backwards),
           nativeRowId[mark.upperBound...].allSatisfy(\.isNumber) {
            return resolveWebRowId(forNativeRowId: String(nativeRowId[..<mark.lowerBound]))
        }
        if nativeRowId.hasPrefix("toolGroup:") {
            return "header_" + nativeRowId.dropFirst("toolGroup:".count)
        }
        if nativeRowId.hasPrefix("thinking:") {
            let rawId = String(nativeRowId.dropFirst("thinking:".count))
            if webRowIdByNativeRowId["toolGroup:\(rawId)"] != nil {
                return "header_\(rawId)"
            }
            return "thinking_\(rawId)"
        }
        if nativeRowId.hasPrefix("gap:") {
            return "gap_" + nativeRowId.dropFirst("gap:".count)
        }
        return nativeRowId
    }

    /// Handle an `add` wire message (`message` dict from the bridge).
    public func applyAdd(_ msg: [String: Any]) {
        guard let incoming = Self.parseMessage(msg) else { return }
        upsert(incoming)
    }

    /// One publication for history, rather than one per historical action.
    public func applyBackfill(
        _ entries: [[String: Any]],
        truncatedCount newTruncatedCount: Int = 0,
        chatId: String? = nil,
        scrollPosition: [String: Any]? = nil,
        loadingState newLoadingState: NativeChatLoadingState = .ready,
        historyWindowStart: Double? = nil
    ) {
        // The page's whole state anew: pages held for the list's rest are stale.
        dropHeldOlderPages()
        historyWindowStartTimestamp = nil
        noteHistoryWindow(historyWindowStart, truncatedCount: newTruncatedCount)
        #if DEBUG
        // Where a first window's main thread goes: 100 ms on a room's open on Peter's Duo
        // (18 November 2026), with this method on top of the stack.
        let timedFrom = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        let incoming = entries.compactMap(Self.parseMessage)
        var dedupById: [String: Int] = [:]
        var unique: [NativeChatMessage] = []
        for message in incoming {
            if let index = dedupById[message.id] {
                unique[index] = message
            } else {
                dedupById[message.id] = unique.count
                unique.append(message)
            }
        }
        // Sort chronologically by timestamp, preserving insertion order on ties (mirrors MessagePipeline.ts:776-783)
        let sorted = unique.enumerated().sorted { lhs, rhs in
            if lhs.element.timestamp != rhs.element.timestamp {
                return lhs.element.timestamp < rhs.element.timestamp
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let chatChanged = (chatId != nil && chatId != currentChatId)
        let wasEmpty = rows.isEmpty
        let isToggleRestore = awaitingWebToggleRestore
        awaitingWebToggleRestore = false
        let resolvedChatId = chatId ?? currentChatId ?? sorted.last?.chatId
        // A chat that is entered opens at its end (Peter, 27 Oct 2026), so the
        // place the page saved for it is not restored. Only turning Native Chat
        // on from the web chat keeps the reader's place.
        if chatChanged && !isToggleRestore {
            pendingScrollRestoration = nil
            if let cid = resolvedChatId, !cid.isEmpty {
                lastScrollSnapshot = NativeChatScrollPosition(chatId: cid, webRowId: nil, offset: 0, following: true)
            }
        }
        var parsedScroll: NativeChatScrollPosition? = nil
        if isToggleRestore, let scrollPosition, let cid = resolvedChatId, !cid.isEmpty {
            let following = (scrollPosition["following"] as? Bool) ?? true
            let rawRowId = scrollPosition["rowId"] as? String
            let rowId = (rawRowId?.isEmpty == false) ? rawRowId : nil
            let offset = (scrollPosition["offset"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let pos = NativeChatScrollPosition(chatId: cid, webRowId: rowId, offset: offset, following: following)
            lastScrollSnapshot = pos
            pendingScrollRestoration = pos
            parsedScroll = pos
        } else if wasEmpty, let pending = pendingScrollRestoration, pending.chatId == resolvedChatId {
            // A switch whose first rows arrived empty (the chat was still loading).
            parsedScroll = pending
        }

        let loadingChanged = newLoadingState != loadingState
        guard sorted != messages || newTruncatedCount != truncatedCount || chatChanged || loadingChanged else {
            if isToggleRestore, let parsedScroll, !rows.isEmpty {
                scrollCommands.send(.restore(parsedScroll))
            }
            return
        }
        indexById = [:]
        for (idx, msg) in sorted.enumerated() {
            indexById[msg.id] = idx
        }
        truncatedCount = newTruncatedCount
        loadingState = newLoadingState
        if let chatId { currentChatId = chatId }
        #if DEBUG
        let parsedAt = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        let backfilled = Self.buildRowsAndStarts(from: sorted, previousRows: chatChanged ? [] : rows, dirtyMessageIds: nil)
        replaceAllRows(backfilled.rows, dirtyRowIds: nil, starts: backfilled.starts)
        #if DEBUG
        let rowsAt = DebugProbes.off ? nil : CACurrentMediaTime()
        defer {
            if let timedFrom, let parsedAt, let rowsAt {
                let done = CACurrentMediaTime()
                PerfJournal.append(String(format: "[BACKFILL] %d entries, %d rows: parse %.1f ms, rows %.1f ms, publish %.1f ms%@",
                                          entries.count, rows.count, (parsedAt - timedFrom) * 1000, (rowsAt - parsedAt) * 1000,
                                          (done - rowsAt) * 1000, chatChanged ? ", new chat" : ""))
            }
        }
        #endif
        if #available(iOS 16.0, macOS 14.0, *) {
            NativeChatImagePreloader.shared.preload(messages: sorted)
        }
        if sorted == messages {
            announce()
            rowsDidChange.send()
        } else {
            messages = sorted
        }
        if let parsedScroll, !rows.isEmpty {
            scrollCommands.send(.restore(parsedScroll))
        }
    }

    /// Directly populates the store from typed `NativeChatMessage` values (used by
    /// native-backed views such as question discussion threads that share `NativeChatView`
    /// without going through JSON dictionary serialization).
    public func applyMessages(
        _ incoming: [NativeChatMessage],
        chatId: String,
        loadingState newLoadingState: NativeChatLoadingState = .ready,
        truncatedCount newTruncatedCount: Int = 0
    ) {
        dropHeldOlderPages()
        historyWindowStartTimestamp = nil
        var dedupById: [String: Int] = [:]
        var unique: [NativeChatMessage] = []
        unique.reserveCapacity(incoming.count)
        for message in incoming {
            if let index = dedupById[message.id] {
                unique[index] = message
            } else {
                dedupById[message.id] = unique.count
                unique.append(message)
            }
        }
        let sorted = unique.enumerated().sorted { lhs, rhs in
            if lhs.element.timestamp != rhs.element.timestamp {
                return lhs.element.timestamp < rhs.element.timestamp
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let clampedTruncated = max(0, newTruncatedCount)
        let chatChanged = (chatId != currentChatId)
        let loadingChanged = (newLoadingState != loadingState)
        guard sorted != messages || clampedTruncated != truncatedCount || chatChanged || loadingChanged else { return }

        indexById = [:]
        indexById.reserveCapacity(sorted.count)
        for (idx, msg) in sorted.enumerated() {
            indexById[msg.id] = idx
        }
        truncatedCount = clampedTruncated
        loadingState = newLoadingState
        currentChatId = chatId

        let built = Self.buildRowsAndStarts(from: sorted, previousRows: chatChanged ? [] : rows, dirtyMessageIds: nil)
        replaceAllRows(built.rows, dirtyRowIds: nil, starts: built.starts)
        if sorted == messages {
            announce()
            rowsDidChange.send()
        } else {
            messages = sorted
        }
    }

    nonisolated private static func isTerminalStatus(_ status: String?) -> Bool {
        guard let lower = status?.lowercased() else { return false }
        switch lower {
        case "complete", "completed", "success", "error", "failed", "cancelled", "canceled", "stopped", "done", "killed", "ended", "orphaned":
            return true
        default:
            return false
        }
    }

    /// What one store change did to the chat (chat sync plan, step 3): the rows
    /// it changed or added, the rows to drop, and the count above the window.
    /// Applied in one pass with one rebuild and one publication, where a batch
    /// used to come as the whole chat. Rows merge as `applyAdd` merges one:
    /// streaming thinking and content are never cleared by a copy without them.
    /// Into an empty store, or with no chat yet, it is the chat's first window
    /// and goes through `applyBackfill`, which restores the reading position.
    /// A patch for another chat than the one shown is not applied.
    /// Asked when a page of older messages arrives (every one new and older than the
    /// first held): true keeps it until `releaseHeldOlderPages`. The chat sets it to its
    /// list moving with more than a screen of rows above the reader: a page applied then
    /// cost the frame it landed in, the patch 11-13 ms on Peter's Duo (12 November 2026),
    /// for rows the reader could not reach before the coast ended. Nil holds nothing.
    public var holdsOlderPages: (() -> Bool)?
    /// The server's loaded window can start long after a stray live record. On
    /// Duo a chat's `start` record retained yesterday's timestamp, so comparing
    /// pages with `messages.first` bypassed every hold (15 December 2026).
    private var historyWindowStartTimestamp: Double?
    private var heldOlderPages: [NativeChatHeldPage] = []
    /// Parses held pages while they wait: released as the reader neared them, a page was
    /// parsed in the frame it landed in, a 54 ms frame mid-scroll on an iPhone 17 Pro Max
    /// (15 November 2026), nearly all of it `parseMessage` and its tool calls.
    private static let heldPageParsing = DispatchQueue(label: "io.ripul.nativeChat.heldPages", qos: .userInitiated)
    /// Ends a hold nothing released, in case the list never says it rested.
    private var heldOlderPagesFallback: DispatchWorkItem?
    /// How long a page waits at most.
    static let olderPageHoldLimit: TimeInterval = 4

    public var hasHeldOlderPages: Bool { !heldOlderPages.isEmpty }

    /// Applies the pages of older messages held while the list moved, oldest last.
    public func releaseHeldOlderPages() {
        heldOlderPagesFallback?.cancel()
        heldOlderPagesFallback = nil
        guard !heldOlderPages.isEmpty else { return }
        let pages = heldOlderPages
        heldOlderPages = []
        for page in pages {
            applyPatch(page.entries, truncatedCount: page.truncatedCount, chatId: page.chatId, holding: false,
                       parsed: page.parsed, historyWindowStart: page.historyWindowStart)
        }
    }

    private struct PendingParkedPatch {
        let entries: [[String: Any]]
        let removedIds: [String]
        let truncatedCount: Int
        let chatId: String?
        let historyWindowStart: Double?
    }

    private var pendingParkedPatches: [PendingParkedPatch] = []

    /// Test seam overriding the parked-chat scroll-deferral predicate on macOS/iOS.
    var parkedPatchDeferralCheck: (() -> Bool)? = nil

    var pendingParkedPatchCount: Int { pendingParkedPatches.count }

    private func shouldDeferParkedPatch() -> Bool {
        if let override = parkedPatchDeferralCheck {
            return override()
        }
        #if os(iOS)
        return (RipulChatLayerState.isChatHostHidden && ChatSlideProbe.isHolding)
            || ChatSlideProbe.isHoldingScroll(otherThan: "owned")
        #else
        return false
        #endif
    }

    /// Applies patches queued while the chat host was parked behind another tab
    /// (such as Home) during active scrolling.
    public func flushPendingParkedPatches() {
        guard !pendingParkedPatches.isEmpty else { return }
        let queued = pendingParkedPatches
        pendingParkedPatches.removeAll(keepingCapacity: true)
        for patch in queued {
            applyPatch(
                patch.entries,
                removedIds: patch.removedIds,
                truncatedCount: patch.truncatedCount,
                chatId: patch.chatId,
                holding: false,
                historyWindowStart: patch.historyWindowStart
            )
        }
    }

    private func dropHeldOlderPages() {
        heldOlderPagesFallback?.cancel()
        heldOlderPagesFallback = nil
        heldOlderPages = []
        pendingParkedPatches.removeAll(keepingCapacity: true)
    }

    private func noteHistoryWindow(_ before: Double?, truncatedCount: Int) {
        guard truncatedCount > 0 else {
            historyWindowStartTimestamp = nil
            return
        }
        guard let before, before.isFinite else { return }
        // A delayed held page must not move the known window forward again.
        // Backfills/reset replace the window; live records do not redefine it.
        historyWindowStartTimestamp = historyWindowStartTimestamp.map { min($0, before) } ?? before
    }

    /// A new page above the loaded history may follow stray old live records.
    /// Holding it is safe while the list asks. Only pages before every existing
    /// message can use direct prepending; other older pages need a stable merge.
    private func olderPageRoute(_ entries: [[String: Any]]) -> (holdable: Bool, prepend: Bool) {
        guard !entries.isEmpty, let first = messages.first?.timestamp else {
            #if DEBUG
            lastPatchRouting.page = "empty"
            #endif
            return (false, false)
        }
        let before = historyWindowStartTimestamp ?? first
        var prepend = true
        for entry in entries {
            guard let id = entry["messageId"] as? String, !id.isEmpty, indexById[id] == nil else {
                #if DEBUG
                let id = entry["messageId"] as? String ?? ""
                lastPatchRouting.page = id.isEmpty ? "missing-id" : "existing-id"
                lastPatchRouting.rejectedTimestamp = (entry["timestamp"] as? NSNumber)?.doubleValue ?? 0
                #endif
                return (false, false)
            }
            guard let timestamp = (entry["timestamp"] as? NSNumber)?.doubleValue, timestamp < before else {
                #if DEBUG
                lastPatchRouting.page = "not-strictly-older"
                lastPatchRouting.rejectedTimestamp = (entry["timestamp"] as? NSNumber)?.doubleValue ?? 0
                #endif
                return (false, false)
            }
            prepend = prepend && timestamp < first
        }
        #if DEBUG
        lastPatchRouting.page = "older"
        #endif
        return (true, prepend)
    }

    public func applyPatch(
        _ entries: [[String: Any]],
        removedIds: [String] = [],
        truncatedCount newTruncatedCount: Int = 0,
        chatId: String? = nil,
        historyWindowStart: Double? = nil
    ) {
        applyPatch(entries, removedIds: removedIds, truncatedCount: newTruncatedCount, chatId: chatId,
                   holding: true, historyWindowStart: historyWindowStart)
    }

    /// `parsed`: `entries` already parsed (a held page's, off the main thread).
    private func applyPatch(
        _ entries: [[String: Any]],
        removedIds: [String] = [],
        truncatedCount newTruncatedCount: Int,
        chatId: String?,
        holding: Bool,
        parsed: [NativeChatMessage]? = nil,
        historyWindowStart: Double? = nil
    ) {
        lastPatchTimings = (0, 0, 0)
        #if DEBUG
        lastPatchRouting = ("unchecked", holding, holdsOlderPages != nil, false,
                            historyWindowStartTimestamp ?? messages.first?.timestamp ?? 0, 0)
        #endif
        if let chatId, let currentChatId, chatId != currentChatId {
            #if DEBUG
            lastPatchRouting.page = "other-chat"
            #endif
            return
        }
        // While the chat host is parked behind another tab (e.g. Home) and that
        // screen is actively scrolling, queue live streaming patches instead of
        // parsing/diffing NativeChatMessage arrays on the main thread mid-fling.
        if holding && shouldDeferParkedPatch() {
            #if DEBUG
            lastPatchRouting.page = "parked-scroll-held"
            lastPatchRouting.held = true
            #endif
            pendingParkedPatches.append(PendingParkedPatch(
                entries: entries,
                removedIds: removedIds,
                truncatedCount: newTruncatedCount,
                chatId: chatId,
                historyWindowStart: historyWindowStart
            ))
            #if os(iOS)
            ChatSlideProbe.afterSlide("nativeChat.parkedPatches.\(ObjectIdentifier(self).hashValue)") { [weak self] in
                self?.flushPendingParkedPatches()
            }
            #endif
            return
        }
        if holding && !pendingParkedPatches.isEmpty {
            flushPendingParkedPatches()
        }
        if messages.isEmpty || currentChatId == nil {
            #if DEBUG
            lastPatchRouting.page = "initial-backfill"
            #endif
            applyBackfill(entries, truncatedCount: newTruncatedCount, chatId: chatId, loadingState: loadingState,
                          historyWindowStart: historyWindowStart)
            return
        }
        #if DEBUG
        if !removedIds.isEmpty { lastPatchRouting.page = "removals" }
        #endif
        let route = removedIds.isEmpty ? olderPageRoute(entries) : (holdable: false, prepend: false)
        let holdPage = holding && route.holdable && (holdsOlderPages?() ?? false)
        #if DEBUG
        lastPatchRouting.held = holdPage
        #endif
        if holdPage {
            let page = NativeChatHeldPage(entries: entries, truncatedCount: newTruncatedCount,
                                         chatId: chatId ?? currentChatId, historyWindowStart: historyWindowStart)
            heldOlderPages.append(page)
            Self.heldPageParsing.async { page.store(page.entries.compactMap(Self.parseMessage)) }
            if heldOlderPagesFallback == nil {
                let fallback = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.releaseHeldOlderPages() }
                }
                heldOlderPagesFallback = fallback
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.olderPageHoldLimit, execute: fallback)
            }
            return
        }
        noteHistoryWindow(historyWindowStart, truncatedCount: newTruncatedCount)
        let parseStarted = CACurrentMediaTime()
        let incoming = parsed ?? entries.compactMap(Self.parseMessage)
        let mergeStarted = CACurrentMediaTime()
        lastPatchTimings = ((mergeStarted - parseStarted) * 1000, 0, 0)
        defer {
            let ended = CACurrentMediaTime()
            if lastPatchTimings.mergeMs == 0 { lastPatchTimings.mergeMs = (ended - mergeStarted) * 1000 }
            else { lastPatchTimings.rowsMs = (ended - mergeStarted) * 1000 - lastPatchTimings.mergeMs }
        }
        var next = messages
        var changed = false
        var addedAny = false
        var removedAny = false
        var timestampChanged = false
        var appendedOutOfOrder = false
        var changedIndices: [Int] = []
        var dirtyMessageIds: Set<String> = []

        if !removedIds.isEmpty {
            let removed = Set(removedIds)
            let before = next.count
            next.removeAll { removed.contains($0.id) }
            if next.count != before {
                changed = true
                removedAny = true
                dirtyMessageIds.formUnion(removed)
            }
        }

        let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
        // The loaded history window can follow an older session-start/live record.
        // Such a page is not a strict prepend, but still only inserts new messages:
        // merge it into the old order and rebuild through the last insertion.
        let canMergeOlderPage = route.holdable && (route.prepend || (
            messages.allSatisfy { $0.timestamp.isFinite } && incoming.allSatisfy { $0.timestamp.isFinite }
        ))
        #if DEBUG
        let reuseOlderRows = incremental && canMergeOlderPage && NativeChatPerformance.debugReuseOlderPageRows
        #else
        let reuseOlderRows = incremental && canMergeOlderPage
        #endif
        let canUseExistingIndex = incremental && !removedAny
        var fallbackPosition: [String: Int] = [:]
        if !canUseExistingIndex {
            for (idx, msg) in next.enumerated() { fallbackPosition[msg.id] = idx }
        }

        for msg in incoming {
            if let idx = canUseExistingIndex ? indexById[msg.id] : fallbackPosition[msg.id] {
                let existing = next[idx]
                var merged = msg
                merged.thinking = msg.thinking ?? existing.thinking
                if msg.status == nil { merged.status = existing.status }
                if Self.isTerminalStatus(merged.status) {
                    merged.isThinkingStreaming = false
                } else if msg.thinking == nil {
                    merged.isThinkingStreaming = existing.isThinkingStreaming
                }
                if msg.content.isEmpty { merged.content = existing.content }
                if merged != existing {
                    if merged.timestamp != existing.timestamp {
                        timestampChanged = true
                    }
                    next[idx] = merged
                    changed = true
                    changedIndices.append(idx)
                    dirtyMessageIds.insert(merged.id)
                }
            } else {
                var inserted = msg
                if Self.isTerminalStatus(inserted.status) {
                    inserted.isThinkingStreaming = false
                }
                if let lastTs = next.last?.timestamp, inserted.timestamp < lastTs {
                    appendedOutOfOrder = true
                }
                let newIdx = next.count
                if canUseExistingIndex {
                    indexById[inserted.id] = newIdx
                } else {
                    fallbackPosition[inserted.id] = newIdx
                }
                next.append(inserted)
                changed = true
                addedAny = true
                dirtyMessageIds.insert(inserted.id)
            }
        }
        let countChanged = newTruncatedCount != truncatedCount
        guard changed || countChanged else { return }

        let needsSortAndReindex = !incremental || removedAny || timestampChanged || appendedOutOfOrder
            || (reuseOlderRows && addedAny)
        var unchangedHistoryFrom = 0
        if needsSortAndReindex {
            // Chronological, ties in the order held (a new row after its equals), as a backfill sorts.
            // A new older page cannot reorder existing messages. Sort only its new
            // entries, then merge with the already ordered history. Existing equal
            // timestamps come first, matching the full stable sort.
            let sortStart = reuseOlderRows ? messages.count : 0
            var ordered = next[sortStart...].enumerated().sorted { lhs, rhs in
                if lhs.element.timestamp != rhs.element.timestamp {
                    return lhs.element.timestamp < rhs.element.timestamp
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
            if reuseOlderRows {
                if route.prepend {
                    ordered.append(contentsOf: messages)
                } else {
                    var merged: [NativeChatMessage] = []
                    merged.reserveCapacity(next.count)
                    for message in ordered {
                        while unchangedHistoryFrom < messages.count,
                              messages[unchangedHistoryFrom].timestamp <= message.timestamp {
                            merged.append(messages[unchangedHistoryFrom])
                            unchangedHistoryFrom += 1
                        }
                        merged.append(message)
                    }
                    merged.append(contentsOf: messages[unchangedHistoryFrom...])
                    ordered = merged
                }
            }
            next = ordered
            indexById = [:]
            for (idx, msg) in next.enumerated() { indexById[msg.id] = idx }
        }

        truncatedCount = newTruncatedCount
        lastPatchTimings.mergeMs = max(0.001, (CACurrentMediaTime() - mergeStarted) * 1000)

        if incremental, !needsSortAndReindex, !addedAny, !changedIndices.isEmpty,
           tryInPlaceRowUpdate(from: messages, to: next, changedIndices: changedIndices) {
            if #available(iOS 16.0, macOS 14.0, *) {
                NativeChatImagePreloader.shared.preload(messages: incoming)
            }
            if next == messages {
                announce()
                rowsDidChange.send()
            } else {
                messages = next
            }
            return
        }

        // An older page can merge boundary tool groups, but leaves the remaining
        // history unchanged. Rebuild the head through a stable boundary, or retain
        // dirty IDs for the full builder when the boundary is not safe to reuse.
        rebuildRows(from: next, dirtyMessageIds: (!incremental || (needsSortAndReindex && !reuseOlderRows)) ? nil : dirtyMessageIds,
                    incremental: incremental, olderPageCount: reuseOlderRows ? next.count - messages.count : 0,
                    unchangedHistoryFrom: unchangedHistoryFrom)
        if #available(iOS 16.0, macOS 14.0, *) {
            NativeChatImagePreloader.shared.preload(messages: incoming)
        }
        if next == messages {
            announce()
            rowsDidChange.send()
        } else {
            messages = next
        }
    }

    /// Handle an `update` wire message — currently streaming `thinking` deltas.
    public func applyUpdate(_ msg: [String: Any]) {
        guard let id = msg["messageId"] as? String, !id.isEmpty else { return }
        let thinking = msg["thinking"] as? [String: Any]
        let content = thinking?["content"] as? String
        let streaming = thinking?["isStreaming"] as? Bool ?? false

        if let idx = indexById[id] {
            let existing = messages[idx]
            var updated = existing
            if let content, !content.isEmpty || existing.thinking == nil {
                updated.thinking = content
            }
            updated.isThinkingStreaming = streaming && !Self.isTerminalStatus(updated.status)
            if updated != existing {
                let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
                var next = messages
                next[idx] = updated
                if !incremental || !tryInPlaceRowUpdate(from: messages, to: next, changedIndices: [idx]) {
                    rebuildRows(from: next, dirtyMessageIds: incremental ? [id] : nil, incremental: incremental)
                }
                messages = next
            }
        } else {
            // Update before add — materialise a placeholder so streaming is visible.
            let status = msg["status"] as? String
            let placeholder = NativeChatMessage(
                id: id,
                chatId: msg["chatId"] as? String,
                role: .assistant,
                content: "",
                status: status,
                thinking: content,
                isThinkingStreaming: streaming && !Self.isTerminalStatus(status),
                timestamp: (msg["timestamp"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000
            )
            upsert(placeholder)
        }
    }

    /// Record an acknowledged answer (live cards wait for the web transport snapshot).
    public func markQuestionAnswered(messageId: String, answer: String, selectedValues: [String] = []) {
        guard let idx = indexById[messageId], var ask = messages[idx].askUser else { return }
        ask.completed = true
        ask.submitting = false
        ask.submissionError = nil
        ask.answer = answer
        if !selectedValues.isEmpty {
            ask.selectedValues = selectedValues
        } else {
            ask.selectedValues = [answer]
        }
        var updated = messages[idx]
        updated.askUser = ask
        updated.status = "complete"
        updated.isThinkingStreaming = false
        if updated != messages[idx] {
            let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
            var next = messages
            next[idx] = updated
            if !incremental || !tryInPlaceRowUpdate(from: messages, to: next, changedIndices: [idx]) {
                rebuildRows(from: next, dirtyMessageIds: incremental ? [messageId] : nil, incremental: incremental)
            }
            messages = next
        }
    }

    /// Settle any remaining `isThinkingStreaming` flags when a chat's turn ends,
    /// preserving accumulated `thinking` text.
    public func settleStreaming(chatId: String? = nil) {
        if let chatId, let currentChatId, chatId != currentChatId { return }
        var changedIndices: [Int] = []
        var next = messages
        for idx in next.indices where next[idx].isThinkingStreaming {
            if let chatId, let msgChatId = next[idx].chatId, msgChatId != chatId {
                continue
            }
            next[idx].isThinkingStreaming = false
            changedIndices.append(idx)
        }
        guard !changedIndices.isEmpty else { return }
        let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
        if !incremental || !tryInPlaceRowUpdate(from: messages, to: next, changedIndices: changedIndices) {
            let dirtyIds = Set(changedIndices.map { next[$0].id })
            rebuildRows(from: next, dirtyMessageIds: incremental ? dirtyIds : nil, incremental: incremental)
        }
        messages = next
    }

    public func clear() {
        dropHeldOlderPages()
        historyWindowStartTimestamp = nil
        guard !messages.isEmpty || truncatedCount != 0 || loadingState != .loading else { return }
        loadingState = .loading
        replaceAllRows([], dirtyRowIds: nil)
        truncatedCount = 0
        indexById.removeAll()
        messages.removeAll()
    }

    private func upsert(_ msg: NativeChatMessage) {
        if #available(iOS 16.0, macOS 14.0, *) {
            NativeChatImagePreloader.shared.preload(messages: [msg])
        }
        if let idx = indexById[msg.id] {
            // Merge — never clobber accumulated streaming state with an empty add.
            let existing = messages[idx]
            var merged = msg
            merged.thinking = msg.thinking ?? existing.thinking
            if msg.status == nil { merged.status = existing.status }
            if Self.isTerminalStatus(merged.status) {
                merged.isThinkingStreaming = false
            } else if msg.thinking == nil {
                merged.isThinkingStreaming = existing.isThinkingStreaming
            }
            if msg.content.isEmpty { merged.content = existing.content }
            if merged != existing {
                let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
                var next = messages
                next[idx] = merged
                if incremental,
                   merged.timestamp == existing.timestamp,
                   tryInPlaceRowUpdate(from: messages, to: next, changedIndices: [idx]) {
                    messages = next
                    return
                }
                let timestampChanged = merged.timestamp != existing.timestamp
                if timestampChanged {
                    // An update-before-add placeholder uses arrival time. The
                    // persisted add must restore transcript order, as patches do.
                    next = next.enumerated().sorted { lhs, rhs in
                        if lhs.element.timestamp != rhs.element.timestamp {
                            return lhs.element.timestamp < rhs.element.timestamp
                        }
                        return lhs.offset < rhs.offset
                    }.map(\.element)
                    indexById = [:]
                    for (i, item) in next.enumerated() {
                        indexById[item.id] = i
                    }
                }
                rebuildRows(from: next, dirtyMessageIds: (!incremental || timestampChanged) ? nil : [merged.id],
                            incremental: incremental)
                messages = next
            }
        } else {
            let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
            var inserted = msg
            if Self.isTerminalStatus(inserted.status) {
                inserted.isThinkingStreaming = false
            }
            var next = messages
            var insertedOutOfOrder = false
            if inserted.timestamp > 0, let insertIdx = next.firstIndex(where: { $0.timestamp > inserted.timestamp }) {
                next.insert(inserted, at: insertIdx)
                insertedOutOfOrder = true
                indexById = [:]
                for (i, item) in next.enumerated() {
                    indexById[item.id] = i
                }
            } else {
                indexById[inserted.id] = next.count
                next.append(inserted)
            }
            rebuildRows(from: next, dirtyMessageIds: (!incremental || insertedOutOfOrder) ? nil : [inserted.id],
                        incremental: incremental)
            messages = next
        }
    }

    // MARK: - In-Place Content / Thinking Row Fast Path

    /// Computes the non-tool row(s) produced by a single message in isolation (excluding conversation gap rows).
    /// Returns `nil` if the message is a tool row or would change visibility.
    private static func singleNonToolRows(for msg: NativeChatMessage) -> [NativeChatRow]? {
        if msg.hiddenInChat || msg.mergedIntoQuestionId != nil || msg.isToolRow {
            return nil
        }
        if msg.taskNotification != nil {
            return [.taskNotification(msg)]
        } else if msg.isNote || msg.method == "user-note" || msg.artefactRef != nil {
            var out: [NativeChatRow] = []
            if let thinking = msg.thinking, !thinking.isEmpty {
                out.append(.thinking(msg))
            }
            out.append(.note(msg))
            return out
        } else if msg.role == .user {
            return NativeChatMessageParts.split(msg).map { .user($0) }
        } else if msg.systemStatus != nil || msg.method == "system-status" {
            return [.systemStatus(msg)]
        } else if let cliEvent = msg.cliEvent {
            if cliEvent.kind == "rate_limit" && !UserDefaults.standard.bool(forKey: "ripul.showNativeHiddenPanels") {
                return []
            }
            return [.cliEvent(msg)]
        } else if (msg.method ?? "").hasPrefix("cli.") {
            return []
        } else if msg.errorInfo != nil || (msg.status == "error" && msg.askUser == nil && msg.content.isEmpty) {
            return [.error(msg)]
        } else if msg.content.isEmpty && msg.askUser == nil && msg.table == nil && msg.tabs.isEmpty && msg.imageAttachments.isEmpty && msg.videoAttachments.isEmpty {
            if let thinking = msg.thinking, !thinking.isEmpty {
                return [.thinking(msg)]
            } else if msg.id.hasPrefix("cli_thinking_") {
                return []
            } else {
                return [.assistant(msg)]
            }
        } else {
            return NativeChatMessageParts.split(msg).map { .assistant($0) }
        }
    }

    /// Attempts to update `rows` in-place when only existing messages changed content/thinking/status
    /// without altering row IDs, row count, timestamps, or tool-group structure.
    private func tryInPlaceRowUpdate(
        from oldMessages: [NativeChatMessage],
        to newMessages: [NativeChatMessage],
        changedIndices: [Int]
    ) -> Bool {
        guard NativeChatPerformance.isEnabled(.incrementalRows) else { return false }
        var pendingRowUpdates: [(rowIdx: Int, newRow: NativeChatRow)] = []
        var dirtyRowIds: Set<String> = []

        for idx in changedIndices {
            let oldMsg = oldMessages[idx]
            let newMsg = newMessages[idx]
            guard oldMsg.timestamp == newMsg.timestamp,
                  oldMsg.role == newMsg.role,
                  oldMsg.isNote == newMsg.isNote,
                  oldMsg.hiddenInChat == newMsg.hiddenInChat,
                  oldMsg.mergedIntoQuestionId == newMsg.mergedIntoQuestionId,
                  oldMsg.isToolRow == newMsg.isToolRow else {
                return false
            }

            if newMsg.isToolRow {
                // Fast path for streaming thinking updates on a tool row when tool fields didn't change
                let oldHasThinking = !(oldMsg.thinking ?? "").isEmpty
                let newHasThinking = !(newMsg.thinking ?? "").isEmpty
                guard oldHasThinking && newHasThinking,
                      oldMsg.chatId == newMsg.chatId,
                      oldMsg.toolCall == newMsg.toolCall,
                      oldMsg.status == newMsg.status,
                      oldMsg.label == newMsg.label,
                      oldMsg.method == newMsg.method,
                      oldMsg.summary == newMsg.summary else {
                    return false
                }
                let updatedRow = NativeChatRow.thinking(newMsg)
                let thinkingRowId = updatedRow.id
                guard let rowIdx = rowIndexById[thinkingRowId] else { return false }
                pendingRowUpdates.append((rowIdx, updatedRow))
                dirtyRowIds.insert(thinkingRowId)
                continue
            }

            guard let oldMessageRows = Self.singleNonToolRows(for: oldMsg),
                  let newMessageRows = Self.singleNonToolRows(for: newMsg),
                  oldMessageRows.count == newMessageRows.count else {
                return false
            }

            for (oldRow, newRow) in zip(oldMessageRows, newMessageRows) {
                guard oldRow.id == newRow.id,
                      let rowIdx = rowIndexById[newRow.id] else {
                    return false
                }
                if oldRow != newRow {
                    pendingRowUpdates.append((rowIdx, newRow))
                    dirtyRowIds.insert(newRow.id)
                }
            }
        }

        var nextRows = rows
        for (rowIdx, newRow) in pendingRowUpdates {
            nextRows[rowIdx] = newRow
            updateWebRowIdEntry(for: newRow)
        }
        lastChangedRowIds = dirtyRowIds
        if !dirtyRowsRequireFullScan {
            accumulatedDirtyRowIds.formUnion(dirtyRowIds)
        }
        rows = nextRows
        return true
    }

    // MARK: - Row Builder (Conversations Gaps + Tool Strip Grouping)

    static func buildRows(from messages: [NativeChatMessage], previousRows: [NativeChatRow] = []) -> [NativeChatRow] {
        buildRowsWithDirtyIds(from: messages, previousRows: previousRows, dirtyMessageIds: nil).rows
    }

    static func buildRowsWithDirtyIds(
        from messages: [NativeChatMessage],
        previousRows: [NativeChatRow] = [],
        dirtyMessageIds: Set<String>? = nil
    ) -> (rows: [NativeChatRow], dirtyRowIds: Set<String>?) {
        let built = buildRowsAndStarts(from: messages, previousRows: previousRows, dirtyMessageIds: dirtyMessageIds)
        return (built.rows, built.dirtyRowIds)
    }

    /// Every row for `messages`, where each starts (nil when rows with the same id were
    /// dropped, which leaves starts that no longer line up), and the rows that changed
    /// from `previousRows` when `dirtyMessageIds` says which messages did.
    static func buildRowsAndStarts(
        from messages: [NativeChatMessage],
        previousRows: [NativeChatRow] = [],
        dirtyMessageIds: Set<String>? = nil
    ) -> (rows: [NativeChatRow], starts: [NativeChatRowStart]?, dirtyRowIds: Set<String>?) {
        let effectiveDirtyMessageIds = NativeChatPerformance.isEnabled(.incrementalRows) ? dirtyMessageIds : nil
        let run = buildRowRun(messages, previousRows: previousRows[...], dirtyMessageIds: effectiveDirtyMessageIds)
        var result = run.rows

        var seenRowIds = Set<String>(minimumCapacity: result.count)
        var hasDuplicateRowId = false
        for row in result {
            if !seenRowIds.insert(row.id).inserted {
                hasDuplicateRowId = true
                break
            }
        }
        if hasDuplicateRowId {
            seenRowIds.removeAll(keepingCapacity: true)
            result = result.filter { seenRowIds.insert($0.id).inserted }
            return (result, nil, nil)
        }

        guard effectiveDirtyMessageIds != nil, !previousRows.isEmpty else {
            return (result, run.starts, nil)
        }
        var dirtyRowIds: Set<String> = []
        if result.count != previousRows.count {
            var previousRowById: [String: NativeChatRow] = [:]
            previousRowById.reserveCapacity(previousRows.count)
            for row in previousRows { previousRowById[row.id] = row }
            for row in result {
                if previousRowById[row.id] != row {
                    dirtyRowIds.insert(row.id)
                }
            }
            for oldRow in previousRows where !seenRowIds.contains(oldRow.id) {
                dirtyRowIds.insert(oldRow.id)
            }
        } else {
            for (oldRow, newRow) in zip(previousRows, result) {
                if oldRow.id != newRow.id {
                    dirtyRowIds.insert(oldRow.id)
                    dirtyRowIds.insert(newRow.id)
                } else if oldRow != newRow {
                    dirtyRowIds.insert(newRow.id)
                }
            }
        }
        return (result, run.starts, dirtyRowIds)
    }

    /// The rows for `messages` from `start` on, with the builder's state at `start` (no
    /// tool waiting to be grouped, and `previousTimestamp`), and where each row starts.
    /// `previousRows` are the rows these replace, whose tool groups keep their ids (and,
    /// when `dirtyMessageIds` says their tools are unchanged, are used as they are).
    static func buildRowRun(
        _ messages: [NativeChatMessage],
        from start: Int = 0,
        previousTimestamp initialTimestamp: Double? = nil,
        previousRows: ArraySlice<NativeChatRow>,
        dirtyMessageIds effectiveDirtyMessageIds: Set<String>?
    ) -> (rows: [NativeChatRow], starts: [NativeChatRowStart]) {
        var result: [NativeChatRow] = []
        var starts: [NativeChatRowStart] = []
        result.reserveCapacity(previousRows.count + 4)
        starts.reserveCapacity(previousRows.count + 4)
        var pendingTools: [NativeChatMessage] = []
        var pendingStart: NativeChatRowStart? = nil
        var previousTimestamp: Double? = initialTimestamp
        var existingGroupIdByCallId: [String: String] = [:]
        var existingGroupByCallIds: [[String]: NativeChatToolGroup] = [:]
        var usedGroupIds: Set<String> = []
        for row in previousRows {
            if case .toolGroup(let group) = row {
                for callId in group.allCallIds {
                    existingGroupIdByCallId[callId] = group.id
                }
                if effectiveDirtyMessageIds != nil {
                    existingGroupByCallIds[group.allCallIds] = group
                }
            }
        }

        func flushTools() {
            guard !pendingTools.isEmpty else { return }
            if let effectiveDirtyMessageIds,
               pendingTools.allSatisfy({ !effectiveDirtyMessageIds.contains($0.id) }),
               let reusable = existingGroupByCallIds[pendingTools.map(\.id)],
               pendingTools.contains(where: { $0.id == reusable.id }),
               !usedGroupIds.contains(reusable.id) {
                usedGroupIds.insert(reusable.id)
                result.append(.toolGroup(reusable))
                if let pendingStart { starts.append(pendingStart) }
            } else if let group = buildToolGroup(
                from: pendingTools,
                existingGroupIdByCallId: existingGroupIdByCallId,
                usedGroupIds: &usedGroupIds
            ) {
                result.append(.toolGroup(group))
                if let pendingStart { starts.append(pendingStart) }
            }
            if let lastTs = pendingTools.last?.timestamp, lastTs > 0 {
                previousTimestamp = lastTs
            }
            pendingTools.removeAll()
            pendingStart = nil
        }

        var index = start
        while index < messages.count {
            let msg = messages[index]
            let messageIndex = index
            index += 1
            if msg.hiddenInChat || msg.mergedIntoQuestionId != nil {
                continue
            }

            if msg.isToolRow {
                // If this tool row also carries streaming/settled thinking, surface the thinking peer before the tool group
                if let thinking = msg.thinking, !thinking.isEmpty {
                    flushTools()
                    result.append(.thinking(msg))
                    starts.append(NativeChatRowStart(message: messageIndex, previousTimestamp: previousTimestamp))
                }
                if pendingTools.isEmpty {
                    pendingStart = NativeChatRowStart(message: messageIndex, previousTimestamp: previousTimestamp)
                }
                pendingTools.append(msg)
                continue
            }

            flushTools()
            // Every row this message makes starts here, before its own timestamp counts.
            let here = NativeChatRowStart(message: messageIndex, previousTimestamp: previousTimestamp)
            let rowsBefore = result.count
            defer { for _ in rowsBefore..<result.count { starts.append(here) } }

            // Insert conversation gap before user messages/notes when >= 1 hour or day changed
            if (msg.role == .user || msg.isNote), msg.timestamp > 0 {
                if let prev = previousTimestamp, prev > 0, let gapText = conversationGapText(previousMs: prev, currentMs: msg.timestamp) {
                    result.append(.gap(NativeChatGap(id: msg.id, text: gapText, timestamp: msg.timestamp)))
                }
            }
            if msg.timestamp > 0 {
                previousTimestamp = msg.timestamp
            }

            if msg.taskNotification != nil {
                result.append(.taskNotification(msg))
            } else if msg.isNote || msg.method == "user-note" || msg.artefactRef != nil {
                if let thinking = msg.thinking, !thinking.isEmpty {
                    result.append(.thinking(msg))
                }
                result.append(.note(msg))
            } else if msg.role == .user {
                // A very tall message as several rows (`splitTallMessages`): one, unless it is.
                for part in NativeChatMessageParts.split(msg) { result.append(.user(part)) }
            } else if msg.systemStatus != nil || msg.method == "system-status" {
                result.append(.systemStatus(msg))
            } else if let cliEvent = msg.cliEvent {
                if cliEvent.kind == "rate_limit" && !UserDefaults.standard.bool(forKey: "ripul.showNativeHiddenPanels") {
                    continue
                }
                result.append(.cliEvent(msg))
            } else if (msg.method ?? "").hasPrefix("cli.") {
                continue
            } else if msg.errorInfo != nil || (msg.status == "error" && msg.askUser == nil && msg.content.isEmpty) {
                result.append(.error(msg))
            } else if msg.content.isEmpty && msg.askUser == nil && msg.table == nil && msg.tabs.isEmpty && msg.imageAttachments.isEmpty && msg.videoAttachments.isEmpty {
                if let thinking = msg.thinking, !thinking.isEmpty {
                    result.append(.thinking(msg))
                } else if msg.id.hasPrefix("cli_thinking_") {
                    continue
                } else {
                    result.append(.assistant(msg))
                }
            } else {
                // Split finalized tall `.assistant` messages into ~screen-sized parts (`splitTallMessages`).
                for part in NativeChatMessageParts.split(msg) { result.append(.assistant(part)) }
            }
        }

        flushTools()
        return (result, starts)
    }

    private static func buildToolGroup(
        from messages: [NativeChatMessage],
        existingGroupIdByCallId: [String: String] = [:],
        usedGroupIds: inout Set<String>
    ) -> NativeChatToolGroup? {
        guard let first = messages.first else { return nil }
        let chatId = first.chatId ?? "chat"
        let updatedAt = messages.map(\.timestamp).max() ?? first.timestamp

        var taskRuns: [NativeChatTaskRunItem] = []
        var agentComms: [NativeChatAgentCommsItem] = []
        var calls: [ToolCallDetail] = []
        var allCallIds: [String] = []

        struct RawCallItem {
            let id: String
            let label: String
            let rendererName: String
            let symbol: String?
            let status: String?
            let defaultAction: ToolDefaultAction?
        }
        var stripCandidates: [RawCallItem] = []

        for msg in messages {
            allCallIds.append(msg.id)
            if let tc = msg.toolCall {
                let resolvedDetail = tc.detail ?? Self.FallbackToolDetail(for: msg)
                calls.append(resolvedDetail)
                if let run = tc.taskRun, let kind = tc.taskRunKind {
                    taskRuns.append(NativeChatTaskRunItem(id: resolvedDetail.id, kind: kind, snapshot: run))
                } else if let comms = tc.agentComms {
                    agentComms.append(
                        NativeChatAgentCommsItem(
                            id: resolvedDetail.id,
                            timestamp: msg.timestamp,
                            presentation: comms,
                            detail: resolvedDetail
                        )
                    )
                } else {
                    stripCandidates.append(
                        RawCallItem(
                            id: resolvedDetail.id,
                            label: tc.label,
                            rendererName: tc.rendererName,
                            symbol: tc.symbol,
                            status: Self.stripStatus(for: tc.status, taskStatus: resolvedDetail.task?.status),
                            defaultAction: tc.defaultAction
                        )
                    )
                }
            } else {
                let rawName = msg.label ?? msg.method ?? "Tool"
                calls.append(Self.FallbackToolDetail(for: msg))
                stripCandidates.append(
                    RawCallItem(
                        id: msg.id,
                        label: rawName,
                        rendererName: rawName,
                        symbol: nil,
                        status: Self.stripStatus(for: msg.status, taskStatus: nil),
                        defaultAction: nil
                    )
                )
            }
        }

        // Group display identities in reverse-recent order (matching `buildToolGroupSummary` in `toolGroupSummary.ts`)
        let compact = Set(stripCandidates.map(\.label)).count > 5
        var orderedKeys: [String] = []
        var groupedByKey: [String: (label: String, count: Int, callIds: [String], rendererName: String, symbol: String?, status: String?, defaultAction: ToolDefaultAction?)] = [:]

        for call in stripCandidates {
            let compactedLabel: String
            let compactedRenderer: String
            if compact, call.rendererName.hasPrefix("Bash:"), let firstExec = call.rendererName.dropFirst(5).components(separatedBy: " + ").first, !firstExec.isEmpty {
                compactedRenderer = "Bash:\(firstExec)"
                compactedLabel = call.label.components(separatedBy: " + ").first ?? call.label
            } else {
                compactedRenderer = call.rendererName
                compactedLabel = call.label
            }
            let key = "tool:\(compactedLabel)"
            var entry = groupedByKey[key] ?? (
                label: compactedLabel,
                count: 0,
                callIds: [],
                rendererName: compactedRenderer,
                symbol: call.symbol,
                status: nil,
                defaultAction: call.defaultAction
            )
            entry.count += 1
            entry.callIds.append(call.id)
            entry.status = Self.mergeStripStatus(existing: entry.status, incoming: call.status)
            entry.defaultAction = call.defaultAction ?? entry.defaultAction
            groupedByKey[key] = entry
            orderedKeys.removeAll { $0 == key }
            orderedKeys.append(key)
        }

        var stripTools: [NativeToolStripItem] = []
        var callIdsByToolId: [String: [String]] = [:]
        for key in orderedKeys.reversed() {
            guard let entry = groupedByKey[key], let firstId = entry.callIds.first else { continue }
            stripTools.append(
                NativeToolStripItem(
                    id: firstId,
                    label: entry.label,
                    count: entry.count,
                    rendererName: entry.rendererName,
                    symbol: entry.symbol,
                    defaultAction: entry.defaultAction,
                    status: entry.status
                )
            )
            callIdsByToolId[firstId] = entry.callIds
        }

        // Only reuse an existing group ID if that ID is actually a member of THIS
        // group's `allCallIds`. Otherwise, when a group `[call-1, call-2]` (whose ID
        // was `"call-2"`) splits into `[call-1]` and `[call-2]` (or when `[call-1, call-2]`
        // reorders across a thinking peer), the first subgroup would steal `"call-2"`
        // via `existingGroupIdByCallId` and force the second subgroup `["call-2"]` to
        // fall back to `first.id == "call-2"`, producing duplicate `"toolGroup:call-2"` row IDs.
        let callIdSet = Set(allCallIds)
        var stableGroupId = allCallIds
            .compactMap { existingGroupIdByCallId[$0] }
            .first(where: { callIdSet.contains($0) && !usedGroupIds.contains($0) })
            ?? allCallIds.first(where: { !usedGroupIds.contains($0) })
            ?? first.id
        if usedGroupIds.contains(stableGroupId) {
            var suffix = 2
            while usedGroupIds.contains("\(first.id)#\(suffix)") {
                suffix += 1
            }
            stableGroupId = "\(first.id)#\(suffix)"
        }
        usedGroupIds.insert(stableGroupId)

        return NativeChatToolGroup(
            id: stableGroupId,
            chatId: chatId,
            updatedAt: updatedAt,
            tools: stripTools,
            callIdsByToolId: callIdsByToolId,
            taskRuns: taskRuns,
            agentComms: agentComms,
            calls: calls,
            allCallIds: allCallIds
        )
    }

    /// Only background tasks (`detail.task`), actively running/pending calls, and failed calls
    /// carry a status indicator on a tool lozenge. Completed mundane calls stay monochrome so
    /// status colour signals active work or failure, matching web `toolGroupSummary.ts`.
    nonisolated static func stripStatus(for callStatus: String?, taskStatus: String?) -> String? {
        if let taskStatus, !taskStatus.isEmpty {
            return taskStatus
        }
        guard let raw = callStatus?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower == "running" || lower == "pending" || lower == "streaming" || lower == "in_progress" {
            return lower == "in_progress" ? "running" : lower
        }
        if lower == "failed" || lower == "error" {
            return lower
        }
        return nil
    }

    /// Preserves active > error > task status when combining repeated tool calls under one pill.
    nonisolated static func mergeStripStatus(existing: String?, incoming: String?) -> String? {
        func rank(_ status: String?) -> Int {
            guard let s = status?.lowercased(), !s.isEmpty else { return 0 }
            if s == "running" || s == "pending" || s == "streaming" || s == "in_progress" { return 3 }
            if s == "failed" || s == "error" { return 2 }
            return 1
        }
        let incomingRank = rank(incoming)
        let existingRank = rank(existing)
        if incomingRank == 0 && existingRank == 0 { return nil }
        return incomingRank >= existingRank ? (incoming ?? existing) : existing
    }

    /// Merges consecutive `NativeChatToolGroup`s (and any interleaved folded thinking steps,
    /// working screenshots, or status updates) into a single chronologically faithful work burst,
    /// summing repeated tools and keeping a stable ID.
    nonisolated static func mergeToolGroups(
        _ groups: [NativeChatToolGroup],
        foldedThinking: [NativeChatThinkingStep] = [],
        foldedScreenshots: [NativeChatFoldedScreenshot] = [],
        foldedUpdates: [NativeChatFoldedUpdate] = []
    ) -> NativeChatToolGroup {
        precondition(!groups.isEmpty)
        if groups.count == 1 && foldedThinking.isEmpty && foldedScreenshots.isEmpty && foldedUpdates.isEmpty {
            return groups[0]
        }
        let first = groups[0]
        if groups.count == 1 {
            return NativeChatToolGroup(
                id: first.id,
                chatId: first.chatId,
                updatedAt: first.updatedAt,
                tools: first.tools,
                callIdsByToolId: first.callIdsByToolId,
                taskRuns: first.taskRuns,
                agentComms: first.agentComms,
                calls: first.calls,
                allCallIds: first.allCallIds,
                foldedThinking: foldedThinking,
                foldedScreenshots: foldedScreenshots,
                foldedUpdates: foldedUpdates
            )
        }

        let updatedAt = groups.map(\.updatedAt).max() ?? first.updatedAt
        var distinctLabels = Set<String>()
        for group in groups {
            for item in group.tools { distinctLabels.insert(item.label) }
        }
        let compact = distinctLabels.count > 5

        var orderedKeys: [String] = []
        var groupedByKey: [String: (
            label: String,
            count: Int,
            callIds: [String],
            rendererName: String?,
            symbol: String?,
            status: String?,
            defaultAction: ToolDefaultAction?
        )] = [:]

        var taskRuns: [NativeChatTaskRunItem] = []
        var agentComms: [NativeChatAgentCommsItem] = []
        var calls: [ToolCallDetail] = []
        var allCallIds: [String] = []

        for group in groups {
            // `group.tools` is stored newest-first; walk reversed to preserve chronological order.
            for item in group.tools.reversed() {
                let renderer = item.rendererName ?? ""
                let compactedLabel: String
                let compactedRenderer: String?
                if compact, renderer.hasPrefix("Bash:"),
                   let firstExec = renderer.dropFirst(5).components(separatedBy: " + ").first,
                   !firstExec.isEmpty {
                    compactedRenderer = "Bash:\(firstExec)"
                    compactedLabel = item.label.components(separatedBy: " + ").first ?? item.label
                } else {
                    compactedRenderer = item.rendererName
                    compactedLabel = item.label
                }
                let key = "tool:\(compactedLabel)"
                var entry = groupedByKey[key] ?? (
                    label: compactedLabel,
                    count: 0,
                    callIds: [],
                    rendererName: compactedRenderer,
                    symbol: item.symbol,
                    status: nil,
                    defaultAction: item.defaultAction
                )
                entry.count += item.count
                let ids = group.callIdsByToolId[item.id] ?? [item.id]
                entry.callIds.append(contentsOf: ids)
                entry.status = mergeStripStatus(existing: entry.status, incoming: item.status)
                entry.defaultAction = item.defaultAction ?? entry.defaultAction
                if entry.symbol == nil { entry.symbol = item.symbol }
                groupedByKey[key] = entry
                orderedKeys.removeAll { $0 == key }
                orderedKeys.append(key)
            }
            taskRuns.append(contentsOf: group.taskRuns)
            agentComms.append(contentsOf: group.agentComms)
            calls.append(contentsOf: group.calls)
            allCallIds.append(contentsOf: group.allCallIds)
        }

        var mergedTools: [NativeToolStripItem] = []
        var mergedCallIdsByToolId: [String: [String]] = [:]
        for key in orderedKeys.reversed() {
            guard let entry = groupedByKey[key], let firstId = entry.callIds.first else { continue }
            mergedTools.append(
                NativeToolStripItem(
                    id: firstId,
                    label: entry.label,
                    count: entry.count,
                    rendererName: entry.rendererName,
                    symbol: entry.symbol,
                    defaultAction: entry.defaultAction,
                    status: entry.status
                )
            )
            mergedCallIdsByToolId[firstId] = entry.callIds
        }

        return NativeChatToolGroup(
            id: first.id,
            chatId: first.chatId,
            updatedAt: updatedAt,
            tools: mergedTools,
            callIdsByToolId: mergedCallIdsByToolId,
            taskRuns: taskRuns,
            agentComms: agentComms,
            calls: calls,
            allCallIds: allCallIds,
            foldedThinking: foldedThinking,
            foldedScreenshots: foldedScreenshots,
            foldedUpdates: foldedUpdates
        )
    }

    private static func FallbackToolDetail(for msg: NativeChatMessage) -> ToolCallDetail {
        let toolName = msg.toolCall?.toolName ?? msg.method ?? msg.label ?? "Tool"
        let rendererName = msg.toolCall?.rendererName ?? toolName
        let status = msg.toolCall?.status ?? msg.status ?? "completed"
        let summaryText = msg.toolCall?.summary ?? msg.summary
        return ToolCallDetail(
            id: msg.id,
            toolName: toolName,
            status: status,
            timestamp: msg.timestamp,
            arguments: "{}",
            result: summaryText,
            error: status == "error" ? (summaryText ?? "Tool execution failed") : nil,
            diagnostics: "{}",
            rendererName: rendererName,
            renderArguments: nil,
            commandPresentation: nil
        )
    }

    private static let sameYearGapFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, d MMM · HH:mm"
        return formatter
    }()

    private static let differentYearGapFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, d MMM yyyy · HH:mm"
        return formatter
    }()

    /// Mirrors `conversationGaps.ts`: returns a formatted separator string if the day changed
    /// or at least 1 hour passed between `previousMs` and `currentMs`.
    static func conversationGapText(previousMs: Double, currentMs: Double) -> String? {
        let elapsedMs = currentMs - previousMs
        guard elapsedMs > 0 else { return nil }
        let prevDate = Date(timeIntervalSince1970: previousMs / 1000)
        let currDate = Date(timeIntervalSince1970: currentMs / 1000)
        let calendar = Calendar.current
        let sameDay = calendar.isDate(prevDate, inSameDayAs: currDate)
        let hourMs: Double = 3_600_000
        guard !sameDay || elapsedMs >= hourMs else { return nil }

        if sameDay {
            let hours = Int((elapsedMs / hourMs).rounded())
            return hours <= 1 ? "1 hour later" : "\(hours) hours later"
        }

        let sameYear = calendar.component(.year, from: prevDate) == calendar.component(.year, from: currDate)
        let formatter = sameYear ? sameYearGapFormatter : differentYearGapFormatter
        return formatter.string(from: currDate)
    }

    // MARK: - Wire Parsing

    nonisolated static func parseMessage(_ msg: [String: Any]) -> NativeChatMessage? {
        guard let id = msg["messageId"] as? String, !id.isEmpty else { return nil }
        let role = NativeChatMessage.Role(rawValue: msg["role"] as? String ?? "") ?? .assistant
        let status = msg["status"] as? String
        let rawStreaming = (msg["thinking"] as? [String: Any])?["isStreaming"] as? Bool ?? false
        var incoming = NativeChatMessage(
            id: id,
            chatId: msg["chatId"] as? String,
            role: role,
            content: msg["content"] as? String ?? "",
            status: status,
            method: msg["method"] as? String,
            label: msg["label"] as? String,
            summary: msg["summary"] as? String,
            askUser: Self.parseAskUser(msg["askUser"]),
            taskNotification: Self.parseTaskNotification(msg["taskNotification"]),
            senderLabel: msg["senderLabel"] as? String,
            thinking: (msg["thinking"] as? [String: Any])?["content"] as? String,
            isThinkingStreaming: rawStreaming && !Self.isTerminalStatus(status),
            timestamp: (msg["timestamp"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970 * 1000
        )

        incoming.hiddenInChat = msg["hiddenInChat"] as? Bool ?? false
        incoming.sidebarThreadId = msg["sidebarThreadId"] as? String
        incoming.mergedIntoQuestionId = msg["mergedIntoQuestionId"] as? String
        incoming.replyQuote = Self.parseReplyQuote(msg["replyQuote"])
        incoming.contextTags = Self.parseContextTags(msg["contextTags"])
        incoming.contextAttachments = Self.parseContextAttachments(msg["contextAttachments"])
        incoming.imageAttachments = Self.parseImageAttachments(msg["imageAttachments"])
        incoming.isWorkingImages = msg["isWorkingImages"] as? Bool
        incoming.isMidTurnUpdate = msg["isMidTurnUpdate"] as? Bool ?? false
        incoming.isFinalReply = msg["isFinalReply"] as? Bool ?? false
        incoming.videoAttachments = (msg["videoAttachments"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let url = item["url"] as? String, !id.isEmpty, !url.isEmpty else { return nil }
            return NativeChatVideoAttachment(id: id, url: url, posterUrl: item["posterUrl"] as? String,
                                             name: item["name"] as? String, width: item["width"] as? Int, height: item["height"] as? Int)
        }
        incoming.fileAttachments = Self.parseFileAttachments(msg["fileAttachments"])
        incoming.isVoice = msg["isVoice"] as? Bool ?? false
        incoming.isRoom = (msg["isRoom"] as? Bool) ?? (incoming.chatId?.hasPrefix("room_") ?? false)
        incoming.isGroupChat = msg["isGroupChat"] as? Bool ?? false
        if let own = msg["isOwnMessage"] as? Bool {
            incoming.isOwnMessage = own
        }
        incoming.avatarUrl = msg["avatarUrl"] as? String
        incoming.senderUserId = msg["senderUserId"] as? String
        incoming.senderAgent = (msg["senderAgent"] as? [String: Any]).flatMap(NativeChatAgentSender.init)
        incoming.senderNotice = (msg["senderNotice"] as? String).flatMap(NativeChatNoticeSender.init(rawValue:))
        incoming.trainyardJob = (msg["trainyardJob"] as? [String: Any]).flatMap(NativeTrainyardJobNotice.init(dict:))
        incoming.trainyardNotice = (msg["trainyardNotice"] as? [String: Any]).flatMap(NativeTrainyardNotice.init(dict:))
        incoming.questionAnswer = (msg["questionAnswer"] as? [String: Any]).flatMap(NativeQuestionAnswerNotice.init(dict:))
        incoming.deliveryStatus = msg["deliveryStatus"] as? String
        incoming.roomAgents = NativeRoomAgentLine.parse(msg["roomAgents"])
        if let filed = msg["filedTopic"] as? [String: Any],
           let tid = filed["threadId"] as? String, !tid.isEmpty,
           let ttitle = filed["title"] as? String, !ttitle.isEmpty {
            incoming.filedTopicId = tid
            incoming.filedTopicTitle = ttitle
        }
        incoming.respondent = Self.parseRespondent(msg["respondent"])
        incoming.tabs = Self.parseTabs(msg["tabs"])
        incoming.table = Self.parseTable(msg["table"])
        incoming.isNote = msg["isNote"] as? Bool ?? (msg["type"] as? String == "user-note" || incoming.method == "user-note")
        incoming.artefactRef = Self.parseArtefactRef(msg["artefactRef"])
        incoming.systemStatus = Self.parseSystemStatus(msg["systemStatus"])
        incoming.errorInfo = Self.parseErrorInfo(msg["errorInfo"])
        incoming.cliEvent = Self.parseCliEvent(msg["cliEvent"])
        incoming.toolCall = Self.parseToolCall(msg["toolCall"])
        if role == .assistant, let call = incoming.toolCall?.detail, let speech = NativeChatSpeech(call) {
            incoming.speech = speech
            incoming.content = speech.text
        }
        return incoming
    }

    nonisolated private static func parseTaskNotification(_ raw: Any?) -> NativeTaskNotification? {
        guard let dict = raw as? [String: Any] else { return nil }
        return NativeTaskNotification(
            taskId: dict["taskId"] as? String,
            status: dict["status"] as? String,
            summary: dict["summary"] as? String
        )
    }

    nonisolated private static func parseAskUser(_ raw: Any?) -> NativeAskUser? {
        guard let dict = raw as? [String: Any] else { return nil }
        let question = dict["question"] as? String ?? ""
        let rawOptions = dict["options"] as? [[String: Any]] ?? []
        let options = rawOptions.map {
            NativeAskUser.Option(
                label: $0["label"] as? String ?? "",
                value: $0["value"] as? String ?? "",
                description: $0["description"] as? String,
                link: $0["link"] as? String,
                image: $0["image"] as? String
            )
        }
        var answerString: String? = nil
        var selectedValues: [String] = []
        if let ans = dict["answer"] as? String {
            answerString = ans
            selectedValues = [ans]
        } else if let arr = dict["answer"] as? [Any] {
            let strs = arr.map { String(describing: $0) }
            selectedValues = strs
            answerString = strs.joined(separator: ", ")
        }
        var dateInput: NativeDateInput? = nil
        if let di = dict["dateInput"] as? [String: Any] {
            dateInput = NativeDateInput(
                includeTime: di["includeTime"] as? Bool ?? false,
                minDate: di["minDate"] as? String,
                maxDate: di["maxDate"] as? String,
                defaultDate: di["defaultDate"] as? String
            )
        }
        let tabs = parseTabs(dict["tabs"])
        let table = parseTable(dict["table"])
        let responseKey = dict["responseKey"] as? String
        let passwordInput = (dict["passwordInput"] as? Bool ?? false) || (responseKey?.hasPrefix("owner_browser_access_secret_") ?? false)
        let recipients = (dict["recipients"] as? [String])?.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let answeredBy = (dict["answeredBy"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let isPermission = dict["isPermission"] as? Bool ?? false
        let permissionObserver = dict["permissionObserver"] as? Bool ?? false
        let permissionStatus = (dict["permissionStatus"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        return NativeAskUser(
            question: question,
            options: options,
            multiSelect: dict["multiSelect"] as? Bool ?? false,
            severity: dict["severity"] as? String,
            expectsResponse: dict["expectsResponse"] as? Bool ?? (!options.isEmpty || dateInput != nil || passwordInput),
            enableChatInput: dict["enableChatInput"] as? Bool ?? false,
            passwordInput: passwordInput,
            completed: dict["completed"] as? Bool ?? (answerString != nil),
            submitting: dict["submitting"] as? Bool ?? false,
            submissionError: dict["submissionError"] as? String,
            answer: answerString,
            selectedValues: selectedValues,
            responseKey: responseKey,
            threadId: dict["threadId"] as? String,
            actionId: dict["actionId"] as? String,
            dateInput: dateInput,
            tabs: tabs.isEmpty ? nil : tabs,
            table: table,
            discussionMessageCount: dict["discussionMessageCount"] as? Int,
            recipients: recipients?.isEmpty == false ? recipients : nil,
            answeredBy: answeredBy,
            isPermission: isPermission,
            permissionObserver: permissionObserver,
            permissionStatus: permissionStatus
        )
    }

    nonisolated private static func parseReplyQuote(_ raw: Any?) -> NativeReplyQuote? {
        guard let dict = raw as? [String: Any],
              let correlationId = dict["correlationId"] as? String,
              !correlationId.isEmpty else { return nil }
        return NativeReplyQuote(
            correlationId: correlationId,
            senderDisplayName: dict["senderDisplayName"] as? String,
            excerpt: dict["excerpt"] as? String ?? ""
        )
    }

    nonisolated private static func parseContextTags(_ raw: Any?) -> [NativeContextTag] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let tagName = item["tagName"] as? String else { return nil }
            let label = item["label"] as? String ?? tagName
            let content = item["content"] as? String ?? ""
            return NativeContextTag(tagName: tagName, label: label, content: content)
        }
    }

    nonisolated private static func parseContextAttachments(_ raw: Any?) -> [NativeContextAttachment] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.enumerated().compactMap { index, item in
            guard let title = item["title"] as? String else { return nil }
            return NativeContextAttachment(
                id: "\(index)",
                title: title,
                source: item["source"] as? String ?? "",
                icon: NativeContextAttachment.Icon(rawValue: item["icon"] as? String ?? "") ?? .app,
                scope: item["scope"] as? String ?? "",
                capturedAt: item["capturedAt"] as? String ?? "",
                content: item["content"] as? String ?? ""
            )
        }
    }

    nonisolated private static func parseImageAttachments(_ raw: Any?) -> [NativeChatImageAttachment] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return NativeChatImageAttachment(
                id: id,
                mediaType: item["mediaType"] as? String ?? "image/png",
                data: item["data"] as? String,
                url: item["url"] as? String,
                name: item["name"] as? String,
                width: (item["width"] as? NSNumber)?.intValue,
                height: (item["height"] as? NSNumber)?.intValue
            )
        }
    }

    nonisolated private static func parseFileAttachments(_ raw: Any?) -> [NativeChatFileAttachment] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return NativeChatFileAttachment(
                id: id,
                name: item["name"] as? String ?? "Attachment",
                mediaType: item["mediaType"] as? String,
                sizeBytes: (item["sizeBytes"] as? NSNumber)?.intValue
            )
        }
    }

    nonisolated private static func parseRespondent(_ raw: Any?) -> NativeRespondentInfo? {
        guard let dict = raw as? [String: Any],
              let label = dict["label"] as? String,
              !label.isEmpty else { return nil }
        return NativeRespondentInfo(
            label: label,
            modelId: dict["modelId"] as? String,
            provider: dict["provider"] as? String,
            family: dict["family"] as? String,
            color: dict["color"] as? String,
            icon: dict["icon"] as? String,
            contextTokens: (dict["contextTokens"] as? NSNumber)?.intValue,
            contextWindow: (dict["contextWindow"] as? NSNumber)?.intValue,
            contextPercent: (dict["contextPercent"] as? NSNumber)?.intValue,
            durationMs: (dict["durationMs"] as? NSNumber)?.doubleValue,
            costUsd: (dict["costUsd"] as? NSNumber)?.doubleValue,
            inputTokens: (dict["inputTokens"] as? NSNumber)?.intValue,
            outputTokens: (dict["outputTokens"] as? NSNumber)?.intValue,
            cacheReadTokens: (dict["cacheReadTokens"] as? NSNumber)?.intValue,
            cacheWriteTokens: (dict["cacheWriteTokens"] as? NSNumber)?.intValue,
            toolCallCount: (dict["toolCallCount"] as? NSNumber)?.intValue,
            apiMessageId: dict["apiMessageId"] as? String,
            isRewindable: dict["isRewindable"] as? Bool ?? false,
            metaJson: dict["metaJson"] as? String
        )
    }

    nonisolated private static func parseTabs(_ raw: Any?) -> [NativeMessageTab] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let label = item["label"] as? String else { return nil }
            let content = item["content"] as? String ?? ""
            let markdown = item["markdown"] as? Bool ?? true
            return NativeMessageTab(label: label, content: content, markdown: markdown)
        }
    }

    nonisolated private static func parseTable(_ raw: Any?) -> NativeMessageTable? {
        guard let dict = raw as? [String: Any],
              let rawCols = dict["columns"] as? [[String: Any]],
              let rawRows = dict["rows"] as? [[String: Any]] else { return nil }
        let columns = rawCols.compactMap { col -> NativeMessageTable.Column? in
            guard let key = col["key"] as? String else { return nil }
            let label = col["label"] as? String ?? key
            return NativeMessageTable.Column(key: key, label: label)
        }
        guard !columns.isEmpty else { return nil }
        let rows: [[String: String]] = rawRows.map { row in
            var mapped: [String: String] = [:]
            for (k, v) in row {
                if v is NSNull { continue }
                mapped[k] = String(describing: v)
            }
            return mapped
        }
        return NativeMessageTable(columns: columns, rows: rows)
    }

    nonisolated private static func parseArtefactRef(_ raw: Any?) -> NativeArtefactReference? {
        guard let dict = raw as? [String: Any],
              let artefactId = dict["artefactId"] as? String else { return nil }
        let kind = dict["kind"] as? String ?? "artefact_reference/v1"
        let revision = (dict["revision"] as? NSNumber)?.intValue ?? 1
        let surface = dict["surface"] as? String ?? "widget"
        let presentationId = dict["presentationId"] as? String ?? artefactId
        let runId = dict["runId"] as? String
        let status = dict["status"] as? String ?? "ready"
        let errorMessage = dict["errorMessage"] as? String
        var accepted: NativeArtefactAcceptedSelection? = nil
        if let accDict = dict["acceptedSelection"] as? [String: Any],
           let label = accDict["label"] as? String,
           let runIdVal = accDict["runId"] as? String {
            let summary = accDict["summary"] as? String ?? ""
            accepted = NativeArtefactAcceptedSelection(label: label, summary: summary, runId: runIdVal)
        }
        return NativeArtefactReference(
            kind: kind,
            artefactId: artefactId,
            revision: revision,
            surface: surface,
            presentationId: presentationId,
            runId: runId,
            status: status,
            errorMessage: errorMessage,
            acceptedSelection: accepted
        )
    }

    nonisolated private static func parseSystemStatus(_ raw: Any?) -> NativeSystemStatusInfo? {
        guard let dict = raw as? [String: Any],
              let message = dict["message"] as? String else { return nil }
        return NativeSystemStatusInfo(
            severity: dict["severity"] as? String ?? "info",
            title: dict["title"] as? String,
            message: message,
            isSharedEvent: dict["isSharedEvent"] as? Bool ?? false
        )
    }

    nonisolated private static func parseErrorInfo(_ raw: Any?) -> NativeErrorInfo? {
        guard let dict = raw as? [String: Any],
              let message = dict["message"] as? String else { return nil }
        return NativeErrorInfo(
            title: dict["title"] as? String ?? "Error",
            message: message,
            details: dict["details"] as? String
        )
    }

    nonisolated private static func parseCliEvent(_ raw: Any?) -> NativeCliEventInfo? {
        guard let dict = raw as? [String: Any],
              let label = dict["label"] as? String else { return nil }
        return NativeCliEventInfo(
            kind: dict["kind"] as? String ?? "raw_event",
            label: label,
            codeLabel: dict["codeLabel"] as? Bool ?? false,
            detail: dict["detail"] as? String,
            content: dict["content"] as? String,
            chips: dict["chips"] as? [String] ?? [],
            accent: dict["accent"] as? String ?? "default",
            rawJson: dict["rawJson"] as? String
        )
    }

    nonisolated private static func parseToolCall(_ raw: Any?) -> NativeToolCallSummary? {
        guard let dict = raw as? [String: Any],
              let id = dict["id"] as? String else { return nil }
        let toolName = dict["toolName"] as? String ?? "Tool"
        let label = dict["label"] as? String ?? toolName
        let rendererName = dict["rendererName"] as? String ?? toolName
        let symbol = dict["symbol"] as? String
        let status = dict["status"] as? String ?? "pending"
        let summary = dict["summary"] as? String

        var defaultAction: ToolDefaultAction? = nil
        if let da = dict["defaultAction"] as? [String: Any],
           let daId = da["id"] as? String,
           let daTitle = da["title"] as? String {
            defaultAction = ToolDefaultAction(id: daId, title: daTitle)
        }

        var taskRunKind: NativeTaskRunSnapshot.Kind? = nil
        var taskRun: NativeTaskRunSnapshot? = nil
        if let tr = dict["taskRun"] as? [String: Any],
           let snapshot = try? NativeTaskRunSnapshot.decode(tr) {
            let kindStr = tr["kind"] as? String ?? "agent"
            taskRunKind = kindStr == "workflow" ? .workflow : .agent
            taskRun = snapshot
        } else if let taskDict = dict["task"] as? [String: Any],
                  let taskId = taskDict["id"] as? String,
                  let taskTitle = taskDict["title"] as? String {
            let typeStr = taskDict["type"] as? String ?? "local_agent"
            taskRunKind = typeStr.contains("workflow") ? .workflow : .agent
            let statusStr = taskDict["status"] as? String ?? "completed"
            let mappedState: String
            switch statusStr {
            case "running", "in_progress": mappedState = "running"
            case "failed", "error": mappedState = "failed"
            case "killed", "stopped": mappedState = "stopped"
            default: mappedState = "done"
            }
            let detailStr = (taskDict["usage"] as? String) ?? (taskDict["variant"] as? String) ?? "Sub-agent"
            let rawEntries = (taskDict["entries"] as? [[String: Any]]) ?? []
            let liveEntries: [[String: Any]] = rawEntries.enumerated().map { idx, entry in
                [
                    "id": "\(taskId)-\(idx)",
                    "label": (entry["label"] as? String) ?? "",
                    "detail": (entry["detail"] as? String) ?? "",
                ]
            }
            let synthesized: [String: Any] = [
                "id": id,
                "title": taskTitle,
                "detail": detailStr,
                "state": mappedState,
                "live": liveEntries,
            ]
            taskRun = try? NativeTaskRunSnapshot.decode(synthesized)
        }

        var agentComms: AgentCommsPresentation? = nil
        if let ac = dict["agentComms"],
           let data = try? JSONSerialization.data(withJSONObject: ac),
           let decoded = try? JSONDecoder().decode(AgentCommsPresentation.self, from: data) {
            agentComms = decoded
        }

        var detail: ToolCallDetail? = nil
        if let det = dict["detail"],
           let data = try? JSONSerialization.data(withJSONObject: det),
           let decoded = try? JSONDecoder().decode(ToolCallDetail.self, from: data) {
            detail = decoded
        } else if let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ToolCallDetail.self, from: data) {
            detail = decoded
        }

        return NativeToolCallSummary(
            id: id,
            toolName: toolName,
            label: label,
            rendererName: rendererName,
            symbol: symbol,
            status: status,
            summary: summary,
            defaultAction: defaultAction,
            taskRunKind: taskRunKind,
            taskRun: taskRun,
            agentComms: agentComms,
            detail: detail
        )
    }
}
