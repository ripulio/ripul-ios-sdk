import SwiftUI

// MARK: - Site-Key / View-Context Presentation Model

public enum NativeRespondentLabelMode: String, Equatable, Sendable {
    case model
    case custom
    case hidden
}

public enum NativeWelcomePromptStyle: String, Equatable, Sendable {
    case cards
    case compact
    case starter
}

public enum NativeReadAloudMode: String, Equatable, Sendable {
    case menu
    case quick
    case detailed
}

/// Shared allowlist semantics matching web `bubbleActions` and `plusMenuItems`:
/// `true` / absent → `.all`, `false` → `.none`, `[String]` → `.only([...])`.
public enum NativeAllowlist: Equatable, Sendable {
    case all
    case none
    case only([String])

    public func allows(_ id: String) -> Bool {
        switch self {
        case .all:
            return true
        case .none:
            return false
        case .only(let list):
            return list.contains { $0.caseInsensitiveCompare(id) == .orderedSame }
        }
    }

    public var allowsAny: Bool {
        switch self {
        case .all: return true
        case .none: return false
        case .only(let list): return !list.isEmpty
        }
    }

    public static func parse(_ raw: Any?) -> NativeAllowlist {
        if let flag = raw as? Bool {
            return flag ? .all : .none
        }
        if let list = raw as? [String] {
            let cleaned = list
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return .only(cleaned)
        }
        return .all
    }
}

/// Resolved composer configuration forwarded from the web app via
/// `agent-framework:chatInput:config` (and built directly from `ViewContext.features`
/// inside the native WYSIWYG View Context editor).
public struct NativeChatInputConfig: Equatable, Sendable {
    public static let `default` = NativeChatInputConfig()

    public static let allPlusMenuItemIDs: [String] = [
        "camera", "photos", "files", "artefact", "sendLater", "quickCommands", "newChat"
    ]

    public var glassStyle: String? = nil
    public var layout: String = "twoRow"
    public var showQuickCommands: Bool = true
    public var hideAddButton: Bool = false
    public var hidePromptHistoryButton: Bool = false
    public var hideMicButton: Bool = false
    public var hideSendButton: Bool = false
    public var hideContextPickerButton: Bool = false
    public var hideNoteButton: Bool = false
    public var imageAttachments: Bool = true
    public var plusMenuItems: NativeAllowlist = .all
    public var conversationModes: Bool = false
    public var backgroundColor: String? = nil
    public var borderColor: String? = nil
    public var buttonColor: String? = nil
    public var buttonBackgroundColor: String? = nil

    public init() {}

    public func allowsPlusItem(_ id: String) -> Bool {
        guard plusMenuItems.allows(id) else { return false }
        switch id.lowercased() {
        case "camera", "photos":
            return imageAttachments
        case "quickcommands":
            return showQuickCommands
        default:
            return true
        }
    }

    public var hasAnyPlusItem: Bool {
        Self.allPlusMenuItemIDs.contains { allowsPlusItem($0) }
    }

    public static func parse(_ dict: [String: Any]) -> NativeChatInputConfig {
        func str(_ key: String) -> String? {
            guard let raw = dict[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        var config = NativeChatInputConfig()
        config.glassStyle = str("glassStyle")
        config.layout = str("layout") ?? "twoRow"
        config.showQuickCommands = dict["showQuickCommands"] as? Bool ?? true
        config.hideAddButton = dict["hideAddButton"] as? Bool ?? false
        config.hidePromptHistoryButton = dict["hidePromptHistoryButton"] as? Bool ?? false
        config.hideMicButton = dict["hideMicButton"] as? Bool ?? false
        config.hideSendButton = dict["hideSendButton"] as? Bool ?? false
        config.hideContextPickerButton = dict["hideContextPickerButton"] as? Bool ?? false
        config.hideNoteButton = dict["hideNoteButton"] as? Bool ?? false
        config.imageAttachments = dict["imageAttachments"] as? Bool ?? true
        config.plusMenuItems = NativeAllowlist.parse(dict["plusMenuItems"])
        config.conversationModes = dict["conversationModes"] as? Bool ?? false
        config.backgroundColor = str("backgroundColor")
        config.borderColor = str("borderColor")
        config.buttonColor = str("buttonColor")
        config.buttonBackgroundColor = str("buttonBackgroundColor")
        return config
    }

    /// Builds a live `NativeChatInputConfig` directly from a `ViewContext.features`
    /// dictionary (used by the native WYSIWYG View Context editor).
    public static func fromViewContextFeatures(_ features: [String: Any]) -> NativeChatInputConfig {
        func str(_ key: String) -> String? {
            guard let raw = features[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let buttons = features["chatActionButtons"] as? [[String: Any]] ?? []
        let hasWebSendReplacement = buttons.contains { ($0["eventName"] as? String) == "chat:send" }
        let timelineMode = (features["timelineMode"] as? String)?.lowercased()
        let isDeveloperContext = timelineMode == "developer" || timelineMode == "admin"
        var config = NativeChatInputConfig()
        config.glassStyle = str("chatInputGlassStyle")
        config.layout = str("chatInputLayout") ?? "twoRow"
        config.showQuickCommands = features["chatInputShowQuickCommands"] as? Bool ?? true
        config.hideAddButton = features["hideAddButton"] as? Bool ?? false
        config.hidePromptHistoryButton = features["hidePromptHistoryButton"] as? Bool ?? false
        config.hideMicButton = features["hideMicButton"] as? Bool ?? false
        config.hideSendButton = (features["hideSendButton"] as? Bool ?? false) && !hasWebSendReplacement
        // The screen/element context picker is a developer tool; hidden by default
        // outside developer/admin view contexts unless explicitly opted in (false).
        config.hideContextPickerButton = features["hideContextPickerButton"] as? Bool ?? !isDeveloperContext
        config.hideNoteButton = features["hideNoteButton"] as? Bool ?? false
        config.imageAttachments = features["imageAttachments"] as? Bool ?? true
        config.plusMenuItems = NativeAllowlist.parse(features["plusMenuItems"])
        config.conversationModes = features["conversationModes"] as? Bool ?? false
        config.backgroundColor = str("chatInputBackgroundColor")
        config.borderColor = str("chatInputBorderColor")
        config.buttonColor = str("chatButtonColor")
        config.buttonBackgroundColor = str("chatButtonBackgroundColor")
        return config
    }
}

public struct NativeChatWelcomePromptGroup: Equatable, Sendable {
    public let title: String
    public let emphasis: String?
    public let rows: [NativeChatWelcomePrompt]

    public init(title: String, emphasis: String? = nil, rows: [NativeChatWelcomePrompt]) {
        self.title = title
        self.emphasis = emphasis
        self.rows = rows
    }
}

public struct NativeChatWelcomePrompt: Equatable, Identifiable, Sendable {
    public let id: String
    public let icon: String
    public let title: String
    public let description: String?
    public let example: String
    public let eventName: String?
    public let immediateSubmit: Bool
    public let openImagePicker: Bool
    public let more: NativeChatWelcomePromptGroup?

    public init(
        id: String,
        icon: String,
        title: String,
        description: String? = nil,
        example: String,
        eventName: String? = nil,
        immediateSubmit: Bool = false,
        openImagePicker: Bool = false,
        more: NativeChatWelcomePromptGroup? = nil
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.description = description
        self.example = example
        self.eventName = eventName
        self.immediateSubmit = immediateSubmit
        self.openImagePicker = openImagePicker
        self.more = more
    }
}

/// Resolved view-context / site-key presentation rules forwarded from the web
/// app via `agent-framework:chatPresentation:config`. Drives tool visibility,
/// respondent label/metadata gating, site colours, corner radius, and the
/// native welcome screen for embedded / end-user chats.
public struct NativeChatPresentationConfig: Equatable, Sendable {
    public static let `default` = NativeChatPresentationConfig()

    public var mode: String = "authenticated"
    public var hideToolCalls: Bool = false
    public var toolCallExpandable: Bool = true
    public var toolCallSummaryMode: String = "list"
    public var toolCallSummaryLayout: String = "chips"
    public var toolCallDefaultExpanded: Bool = false
    public var toolCallSummaryLabel: String? = nil
    public var toolCallSummaryPendingLabel: String? = nil
    public var showThinkingPanels: Bool = true
    public var showAgentAvatar: Bool = true
    public var bubbleActions: NativeAllowlist = .all
    public var userMessageNavigation: Bool = true
    public var readAloudMode: NativeReadAloudMode = .menu

    public var respondentLabelMode: NativeRespondentLabelMode = .model
    public var respondentLabelText: String? = nil
    public var respondentLabelIcon: String? = nil
    public var respondentLabelColor: String? = nil
    public var agentAvatarImageUrl: String? = nil

    public var chatWindowBackgroundColor: String? = nil
    public var chatAreaBackgroundColor: String? = nil
    public var panelBackgroundColor: String? = nil
    public var userMessageBackgroundColor: String? = nil
    public var chatInputBorderColor: String? = nil
    public var chatBorderRadius: String? = nil

    public var hideWelcomeScreen: Bool = false
    public var welcomeReady: Bool = true
    public var welcomeEyebrow: String? = nil
    public var welcomeLogoUrl: String? = nil
    public var welcomeLogoWidth: String? = nil
    public var welcomeTitle: String? = nil
    public var welcomeEmphasis: String? = nil
    public var welcomeDescription: String? = nil
    public var emptyText: String? = nil
    public var welcomeTextColor: String? = nil
    public var welcomeBackgroundColor: String? = nil
    public var welcomePromptStyle: NativeWelcomePromptStyle = .cards
    public var welcomePromptBackgroundColor: String? = nil
    public var welcomePrompts: [NativeChatWelcomePrompt] = []

    public init() {}

    public var hidesThinking: Bool {
        hideToolCalls || !showThinkingPanels
    }

    public func allowsBubbleAction(_ id: String) -> Bool {
        bubbleActions.allows(id)
    }

    public var hasAnyAssistantBubbleAction: Bool {
        bubbleActions.allows("copy")
            || bubbleActions.allows("reply")
            || bubbleActions.allows("pin")
            || bubbleActions.allows("readAloud")
            || bubbleActions.allows("time")
    }

    public var hasAnyUserBubbleAction: Bool {
        bubbleActions.allows("copy")
            || bubbleActions.allows("reply")
            || bubbleActions.allows("pin")
            || bubbleActions.allows("time")
            || userMessageNavigation
    }

    /// Formats `toolCallSummaryLabel` with `{count}` and `{s}`.
    public func formattedCompleteToolsLabel(count: Int) -> String {
        let effectiveCount = max(count, 1)
        guard let template = toolCallSummaryLabel, !template.isEmpty else {
            return "\(effectiveCount) tool call\(effectiveCount == 1 ? "" : "s")"
        }
        return template
            .replacingOccurrences(of: "{count}", with: "\(effectiveCount)")
            .replacingOccurrences(of: "{s}", with: effectiveCount == 1 ? "" : "s")
    }

    public var effectiveCanvasBackgroundHex: String? {
        chatWindowBackgroundColor ?? chatAreaBackgroundColor
    }

    public var effectiveWelcomeBackgroundHex: String? {
        welcomeBackgroundColor ?? chatWindowBackgroundColor ?? chatAreaBackgroundColor
    }

    public var effectiveUserBubbleBackgroundHex: String? {
        userMessageBackgroundColor ?? panelBackgroundColor
    }

    public var showsWelcomeScreen: Bool {
        guard !hideWelcomeScreen else { return false }
        if welcomePromptStyle == .starter {
            return !welcomePrompts.isEmpty
        }
        return !welcomePrompts.isEmpty || welcomeTitle != nil || welcomeLogoUrl != nil || welcomeDescription != nil
    }

    /// Parses a CSS border-radius value like `"14px"` or `"12"` into points.
    public var resolvedCornerRadius: CGFloat? {
        guard let raw = chatBorderRadius?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return CGFloat(min(max(value, 0), 32))
    }

    /// Formats `toolCallSummaryPendingLabel` with `{count}`, `{completedCount}`, `{pendingCount}`, `{s}`.
    public func formattedWorkingLabel(total: Int, completed: Int, pending: Int) -> String {
        guard let template = toolCallSummaryPendingLabel, !template.isEmpty else {
            return "Working…"
        }
        let effectiveCount = max(total, 1)
        let effectivePending = max(pending, 1)
        return template
            .replacingOccurrences(of: "{count}", with: "\(effectiveCount)")
            .replacingOccurrences(of: "{completedCount}", with: "\(completed)")
            .replacingOccurrences(of: "{pendingCount}", with: "\(effectivePending)")
            .replacingOccurrences(of: "{s}", with: effectiveCount == 1 ? "" : "s")
    }

    public static func parse(_ dict: [String: Any]) -> NativeChatPresentationConfig {
        func str(_ key: String) -> String? {
            guard let raw = dict[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        var config = NativeChatPresentationConfig()
        config.mode = str("mode") ?? "authenticated"
        config.hideToolCalls = dict["hideToolCalls"] as? Bool ?? false
        config.toolCallExpandable = dict["toolCallExpandable"] as? Bool ?? true
        config.toolCallSummaryMode = str("toolCallSummaryMode") ?? "list"
        config.toolCallSummaryLayout = str("toolCallSummaryLayout") ?? "chips"
        config.toolCallDefaultExpanded = dict["toolCallDefaultExpanded"] as? Bool ?? false
        config.toolCallSummaryLabel = str("toolCallSummaryLabel")
        config.toolCallSummaryPendingLabel = str("toolCallSummaryPendingLabel")
        config.showThinkingPanels = dict["showThinkingPanels"] as? Bool ?? true
        config.showAgentAvatar = dict["showAgentAvatar"] as? Bool ?? true
        config.bubbleActions = NativeAllowlist.parse(dict["bubbleActions"])
        config.userMessageNavigation = dict["userMessageNavigation"] as? Bool ?? true
        if let rawAloud = str("readAloudMode"), let parsed = NativeReadAloudMode(rawValue: rawAloud) {
            config.readAloudMode = parsed
        }

        if let rawMode = str("respondentLabelMode"), let parsed = NativeRespondentLabelMode(rawValue: rawMode) {
            config.respondentLabelMode = parsed
        }
        config.respondentLabelText = str("respondentLabelText")
        config.respondentLabelIcon = str("respondentLabelIcon")
        config.respondentLabelColor = str("respondentLabelColor")
        config.agentAvatarImageUrl = str("agentAvatarImageUrl")

        config.chatWindowBackgroundColor = str("chatWindowBackgroundColor")
        config.chatAreaBackgroundColor = str("chatAreaBackgroundColor")
        config.panelBackgroundColor = str("panelBackgroundColor")
        config.userMessageBackgroundColor = str("userMessageBackgroundColor")
        config.chatInputBorderColor = str("chatInputBorderColor")
        config.chatBorderRadius = str("chatBorderRadius")

        config.hideWelcomeScreen = dict["hideWelcomeScreen"] as? Bool ?? false
        config.welcomeReady = dict["welcomeReady"] as? Bool ?? true
        config.welcomeEyebrow = str("welcomeEyebrow")
        config.welcomeLogoUrl = str("welcomeLogoUrl")
        config.welcomeLogoWidth = str("welcomeLogoWidth")
        config.welcomeTitle = str("welcomeTitle")
        config.welcomeEmphasis = str("welcomeEmphasis")
        config.welcomeDescription = str("welcomeDescription")
        config.emptyText = str("emptyText")
        config.welcomeTextColor = str("welcomeTextColor")
        config.welcomeBackgroundColor = str("welcomeBackgroundColor")
        if let rawStyle = str("welcomePromptStyle"), let parsed = NativeWelcomePromptStyle(rawValue: rawStyle) {
            config.welcomePromptStyle = parsed
        }
        config.welcomePromptBackgroundColor = str("welcomePromptBackgroundColor")
        config.welcomePrompts = parseWelcomePrompts(dict["welcomePrompts"])
        return config
    }

    private static func parseWelcomePrompts(_ raw: Any?, idPrefix: String = "") -> [NativeChatWelcomePrompt] {
        guard let entries = raw as? [[String: Any]] else { return [] }
        return entries.enumerated().compactMap { index, entry in
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let example = (entry["example"] as? String) ?? ""
            let eventName = (entry["eventName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var moreGroup: NativeChatWelcomePromptGroup? = nil
            if let moreDict = entry["more"] as? [String: Any] {
                let moreTitle = (moreDict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let moreEmphasis = (moreDict["emphasis"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let moreRows = parseWelcomePrompts(moreDict["rows"], idPrefix: "\(idPrefix)\(index).")
                if !moreTitle.isEmpty && !moreRows.isEmpty {
                    moreGroup = NativeChatWelcomePromptGroup(
                        title: moreTitle,
                        emphasis: (moreEmphasis?.isEmpty == false) ? moreEmphasis : nil,
                        rows: moreRows
                    )
                }
            }
            guard !title.isEmpty || !example.isEmpty || !(eventName ?? "").isEmpty || moreGroup != nil else { return nil }
            let icon = (entry["icon"] as? String) ?? ""
            let description = (entry["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return NativeChatWelcomePrompt(
                id: "\(idPrefix)\(index):\(title):\(example)",
                icon: icon,
                title: title,
                description: (description?.isEmpty == false) ? description : nil,
                example: example,
                eventName: (eventName?.isEmpty == false) ? eventName : nil,
                immediateSubmit: entry["immediateSubmit"] as? Bool ?? false,
                openImagePicker: entry["openImagePicker"] as? Bool ?? false,
                more: moreGroup
            )
        }
    }

    /// Builds a live `NativeChatPresentationConfig` directly from a `ViewContext.features`
    /// dictionary (used by the native WYSIWYG View Context editor).
    public static func fromViewContextFeatures(_ features: [String: Any]) -> NativeChatPresentationConfig {
        var normalized = features
        if normalized["mode"] == nil { normalized["mode"] = "siteKey" }
        if normalized["welcomeReady"] == nil { normalized["welcomeReady"] = true }
        if normalized["welcomePrompts"] == nil, let suggested = features["suggestedPrompts"] as? [[String: Any]] {
            normalized["welcomePrompts"] = suggested
        }
        return parse(normalized)
    }
}

extension MastheadConfig {
    /// Builds a `MastheadConfig` directly from a `ViewContext.features` dictionary.
    public static func fromViewContextFeatures(_ features: [String: Any]) -> MastheadConfig? {
        func str(_ key: String) -> String? {
            guard let raw = features[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let text = str("mastheadText")
        let imageUrl = str("mastheadImageUrl")
        guard text != nil || imageUrl != nil else { return nil }
        return MastheadConfig(
            text: text,
            imageUrl: imageUrl,
            backgroundColor: str("mastheadBackgroundColor"),
            textColor: str("mastheadTextColor"),
            height: (features["mastheadHeight"] as? NSNumber).map { CGFloat($0.doubleValue) },
            imageWidth: str("mastheadImageWidth"),
            fontSize: (features["mastheadFontSize"] as? NSNumber).map { CGFloat($0.doubleValue) },
            topOffset: (features["mastheadTopOffset"] as? NSNumber).map { CGFloat($0.doubleValue) },
            glassStyle: str("mastheadGlassStyle")
        )
    }
}

// MARK: - Row Filtering for End-User Presentation

enum NativeChatPresentationFilter {
    struct FilterResult {
        let rows: [NativeChatRow]
        /// Maps raw row IDs absorbed into a coalesced row -> the emitted row ID so
        /// incremental dirty-row updates and scroll-position restorations stay exact.
        let sourceToEmittedId: [String: String]
        /// IDs of assistant rows classified as working screenshots (eligible for inline
        /// fold control when open, coalesced when folded).
        let workingImageRowIds: Set<String>
        /// IDs of assistant rows classified as mid-turn working status updates (eligible
        /// for inline fold control when open, coalesced when folded).
        let workingUpdateRowIds: Set<String>
    }

    /// Mirrors web `withoutToolRows` (`useChatItems.ts`) and `showThinkingPanels`, and
    /// coalesces consecutive work bursts (`toolGroup` + interleaved `thinking`, working
    /// screenshots, and mid-turn status updates) whenever any of those panel kinds are
    /// `.folded` or `.none` so a long investigation never fragments into a ladder of pills.
    static func visibleRows(
        _ rows: [NativeChatRow],
        presentation: NativeChatPresentationConfig,
        thinkingMode: ThinkingDisplayMode = .open,
        workingImagesMode: ThinkingDisplayMode = .open,
        statusUpdatesMode: ThinkingDisplayMode = .open
    ) -> [NativeChatRow] {
        filter(
            rows,
            presentation: presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        ).rows
    }

    static func filter(
        _ rows: [NativeChatRow],
        presentation: NativeChatPresentationConfig,
        thinkingMode: ThinkingDisplayMode = .open,
        workingImagesMode: ThinkingDisplayMode = .open,
        statusUpdatesMode: ThinkingDisplayMode = .open
    ) -> FilterResult {
        // 1. End-user hidden-tools mode: hide thinking and completed tool groups;
        //    keep only a trailing active group as a working indicator.
        if presentation.hideToolCalls {
            let lastRowId = rows.last?.id
            var filtered: [NativeChatRow] = []
            filtered.reserveCapacity(rows.count)
            for row in rows {
                switch row {
                case .thinking:
                    continue
                case .toolGroup(let group):
                    if row.id == lastRowId && groupHasActiveTool(group) {
                        filtered.append(row)
                    }
                default:
                    filtered.append(row)
                }
            }
            return FilterResult(
                rows: filtered,
                sourceToEmittedId: [:],
                workingImageRowIds: [],
                workingUpdateRowIds: []
            )
        }

        let (workingImages, workingUpdates) = classifyAssistantRows(rows)
        let effectiveThinking: ThinkingDisplayMode = presentation.hidesThinking ? .none : thinkingMode

        // 2. All three panel kinds open: preserve every row inline in chronological order,
        //    while passing the classifications so open working panels show their inline fold control.
        if effectiveThinking == .open && workingImagesMode == .open && statusUpdatesMode == .open {
            return FilterResult(
                rows: rows,
                sourceToEmittedId: [:],
                workingImageRowIds: workingImages,
                workingUpdateRowIds: workingUpdates
            )
        }

        // 3. Any panel kind folded or hidden: coalesce consecutive internal activity
        //    (`toolGroup` + folded/hidden `thinking`, working screenshots, and mid-turn
        //    status updates) into one chronologically faithful burst while never reordering
        //    across substantive embedded cards (`taskRuns`, `agentComms`) or open rows.
        let keepFoldedThinking = effectiveThinking == .folded
        let keepFoldedScreenshots = workingImagesMode == .folded
        let keepFoldedUpdates = statusUpdatesMode == .folded
        var result: [NativeChatRow] = []
        result.reserveCapacity(rows.count)
        var idMap: [String: String] = [:]

        var pendingGroups: [NativeChatToolGroup] = []
        var pendingThoughts: [(row: NativeChatRow, chatId: String, timestamp: Double, step: NativeChatThinkingStep)] = []
        var pendingScreenshots: [(row: NativeChatRow, chatId: String, timestamp: Double, item: NativeChatFoldedScreenshot)] = []
        var pendingUpdates: [(row: NativeChatRow, chatId: String, timestamp: Double, item: NativeChatFoldedUpdate)] = []
        var unlabeledThoughtStart = 0
        var unlabeledUpdateStart = 0

        func flushBurst() {
            guard !pendingGroups.isEmpty || !pendingThoughts.isEmpty || !pendingScreenshots.isEmpty || !pendingUpdates.isEmpty else { return }
            defer {
                pendingGroups.removeAll(keepingCapacity: true)
                pendingThoughts.removeAll(keepingCapacity: true)
                pendingScreenshots.removeAll(keepingCapacity: true)
                pendingUpdates.removeAll(keepingCapacity: true)
                unlabeledThoughtStart = 0
                unlabeledUpdateStart = 0
            }

            let thoughts = keepFoldedThinking ? pendingThoughts.map(\.step) : []
            let screenshots = keepFoldedScreenshots ? pendingScreenshots.map(\.item) : []
            let updates = keepFoldedUpdates ? pendingUpdates.map(\.item) : []

            if pendingGroups.isEmpty {
                guard !thoughts.isEmpty || !screenshots.isEmpty || !updates.isEmpty else { return }
                // Preserve standalone single thinking row when nothing else joined the burst.
                if thoughts.count == 1 && screenshots.isEmpty && updates.isEmpty {
                    result.append(pendingThoughts[0].row)
                    return
                }
                let firstChatId = pendingThoughts.first?.chatId
                    ?? pendingScreenshots.first?.chatId
                    ?? pendingUpdates.first?.chatId
                    ?? "chat"
                let burstId: String
                if let first = pendingThoughts.first {
                    burstId = "thinking-burst:\(first.row.id)"
                } else if let first = pendingScreenshots.first {
                    burstId = "screenshot-burst:\(first.row.id)"
                } else if let first = pendingUpdates.first {
                    burstId = "update-burst:\(first.row.id)"
                } else {
                    burstId = "work-burst"
                }
                let maxTs = [
                    pendingThoughts.map(\.timestamp).max(),
                    pendingScreenshots.map(\.timestamp).max(),
                    pendingUpdates.map(\.timestamp).max(),
                ].compactMap { $0 }.max() ?? 0
                let merged = NativeChatToolGroup(
                    id: burstId,
                    chatId: firstChatId,
                    updatedAt: maxTs,
                    tools: [],
                    callIdsByToolId: [:],
                    taskRuns: [],
                    agentComms: [],
                    calls: [],
                    allCallIds: [],
                    foldedThinking: thoughts,
                    foldedScreenshots: screenshots,
                    foldedUpdates: updates
                )
                let emitted = NativeChatRow.toolGroup(merged)
                let emittedId = emitted.id
                for thought in pendingThoughts { idMap[thought.row.id] = emittedId }
                for shot in pendingScreenshots { idMap[shot.row.id] = emittedId }
                for upd in pendingUpdates { idMap[upd.row.id] = emittedId }
                result.append(emitted)
                return
            }

            let merged = NativeChatMessageStore.mergeToolGroups(
                pendingGroups,
                foldedThinking: thoughts,
                foldedScreenshots: screenshots,
                foldedUpdates: updates
            )
            let emitted = NativeChatRow.toolGroup(merged)
            let emittedId = emitted.id
            if pendingGroups.count > 1 || !thoughts.isEmpty || !screenshots.isEmpty || !updates.isEmpty {
                for group in pendingGroups {
                    let rawId = "toolGroup:\(group.id)"
                    if rawId != emittedId {
                        idMap[rawId] = emittedId
                    }
                }
                for thought in pendingThoughts { idMap[thought.row.id] = emittedId }
                for shot in pendingScreenshots { idMap[shot.row.id] = emittedId }
                for upd in pendingUpdates { idMap[upd.row.id] = emittedId }
            }
            result.append(emitted)
        }

        for row in rows {
            switch row {
            case .thinking(let msg):
                if effectiveThinking == .open {
                    flushBurst()
                    result.append(row)
                    continue
                }
                if !keepFoldedThinking {
                    // Dropping thinking must NOT split consecutive tool groups; just skip it.
                    continue
                }
                if pendingGroups.last?.hasEmbeddedCards == true {
                    flushBurst()
                }
                let content = msg.thinking ?? ""
                guard !content.isEmpty || msg.isThinkingStreaming else { continue }
                let step = NativeChatThinkingStep(
                    id: row.id,
                    content: content,
                    isStreaming: msg.isThinkingStreaming,
                    nextActivityLabel: nil
                )
                pendingThoughts.append((row: row, chatId: msg.chatId ?? "chat", timestamp: msg.timestamp, step: step))

            case .assistant(let msg) where workingImages.contains(row.id):
                if workingImagesMode == .open {
                    flushBurst()
                    result.append(row)
                    continue
                }
                if !keepFoldedScreenshots {
                    // Hiding working screenshots must NOT split consecutive tool groups.
                    continue
                }
                if pendingGroups.last?.hasEmbeddedCards == true {
                    flushBurst()
                }
                let label = pendingGroups.last.flatMap(activityContextLabel(for:))
                let item = NativeChatFoldedScreenshot(
                    id: row.id,
                    images: msg.imageAttachments,
                    timestamp: msg.timestamp,
                    activityLabel: label
                )
                pendingScreenshots.append((row: row, chatId: msg.chatId ?? "chat", timestamp: msg.timestamp, item: item))

            case .assistant(let msg) where workingUpdates.contains(row.id):
                if statusUpdatesMode == .open {
                    flushBurst()
                    result.append(row)
                    continue
                }
                if !keepFoldedUpdates {
                    // Hiding working status updates must NOT split consecutive tool groups.
                    continue
                }
                if pendingGroups.last?.hasEmbeddedCards == true {
                    flushBurst()
                }
                let item = NativeChatFoldedUpdate(
                    id: row.id,
                    content: msg.content,
                    timestamp: msg.timestamp,
                    nextActivityLabel: nil
                )
                pendingUpdates.append((row: row, chatId: msg.chatId ?? "chat", timestamp: msg.timestamp, item: item))

            case .toolGroup(let group):
                if pendingGroups.last?.hasEmbeddedCards == true {
                    flushBurst()
                }
                if let label = activityContextLabel(for: group) {
                    if keepFoldedThinking && unlabeledThoughtStart < pendingThoughts.count {
                        for idx in unlabeledThoughtStart..<pendingThoughts.count {
                            let existing = pendingThoughts[idx].step
                            pendingThoughts[idx].step = NativeChatThinkingStep(
                                id: existing.id,
                                content: existing.content,
                                isStreaming: existing.isStreaming,
                                nextActivityLabel: label
                            )
                        }
                        unlabeledThoughtStart = pendingThoughts.count
                    }
                    if keepFoldedUpdates && unlabeledUpdateStart < pendingUpdates.count {
                        for idx in unlabeledUpdateStart..<pendingUpdates.count {
                            let existing = pendingUpdates[idx].item
                            pendingUpdates[idx].item = NativeChatFoldedUpdate(
                                id: existing.id,
                                content: existing.content,
                                timestamp: existing.timestamp,
                                nextActivityLabel: label
                            )
                        }
                        unlabeledUpdateStart = pendingUpdates.count
                    }
                }
                pendingGroups.append(group)
                // Flush after substantive cards (`taskRuns` / `agentComms`) so subsequent
                // tools or thinking stay chronologically below those cards.
                if group.hasEmbeddedCards {
                    flushBurst()
                }

            default:
                flushBurst()
                result.append(row)
            }
        }

        flushBurst()
        return FilterResult(
            rows: result,
            sourceToEmittedId: idMap,
            workingImageRowIds: workingImages,
            workingUpdateRowIds: workingUpdates
        )
    }

    // MARK: - Working Screenshot & Status Update Classification

    private static func isWorkingImagesCandidate(_ msg: NativeChatMessage) -> Bool {
        guard !msg.imageAttachments.isEmpty,
              msg.videoAttachments.isEmpty,
              msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              msg.table == nil,
              msg.tabs.isEmpty,
              msg.artefactRef == nil,
              msg.speech == nil else {
            return false
        }
        if let ask = msg.askUser {
            if !ask.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !ask.options.isEmpty {
                return false
            }
        }
        if let explicit = msg.isWorkingImages {
            return explicit
        }
        return msg.id.hasPrefix("cli_tool_images_")
    }

    private static func isInteractiveQuestion(_ ask: NativeAskUser?) -> Bool {
        guard let ask else { return false }
        return ask.expectsResponse || !ask.options.isEmpty || ask.hasRecordedAnswer
            || ask.dateInput != nil || ask.passwordInput || ask.isPermission
    }

    private static func isStatusUpdateCandidate(_ msg: NativeChatMessage) -> Bool {
        guard msg.part == nil,
              !isWorkingImagesCandidate(msg),
              !isInteractiveQuestion(msg.askUser),
              msg.imageAttachments.isEmpty,
              msg.videoAttachments.isEmpty,
              msg.artefactRef == nil,
              msg.table == nil,
              msg.tabs.isEmpty,
              msg.speech == nil,
              !msg.isFinalReply,
              !msg.id.contains("_completion_"),
              (msg.deliveryStatus ?? "").isEmpty,
              !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
    }

    private static func isHumanPromptRow(_ row: NativeChatRow) -> Bool {
        guard case .user(let msg) = row else { return false }
        if msg.senderNotice != nil || msg.trainyardJob != nil || msg.trainyardNotice != nil || msg.senderAgent != nil {
            return false
        }
        if let label = msg.senderLabel, label.hasSuffix("· Schedule") {
            return false
        }
        return true
    }

    /// Classifies assistant rows into working screenshots vs. mid-turn working status updates
    /// while protecting direct replies (end-of-turn replies, interactive questions, deliberate
    /// presentations, and the first reply immediately following a steered human message when
    /// no final reply closes that segment).
    private static func classifyAssistantRows(_ rows: [NativeChatRow]) -> (workingImages: Set<String>, workingUpdates: Set<String>) {
        var workingImages = Set<String>()
        var workingUpdates = Set<String>()

        // Split into turn segments delimited by `.user` rows.
        var segmentStart = 0
        var segmentStartedByHuman = false

        func classifySegment(_ range: Range<Int>, startedByHuman: Bool) {
            guard !range.isEmpty else { return }
            var lastWorkIdx: Int? = nil
            var lastNonImageAssistantIdx: Int? = nil

            for idx in range {
                switch rows[idx] {
                case .toolGroup, .thinking:
                    lastWorkIdx = idx
                case .assistant(let msg):
                    if isWorkingImagesCandidate(msg) {
                        workingImages.insert(rows[idx].id)
                        lastWorkIdx = idx
                    } else {
                        lastNonImageAssistantIdx = idx
                    }
                default:
                    break
                }
            }

            var midTurnCandidates: [Int] = []
            var hasDirectReply = false

            for idx in range {
                guard case .assistant(let msg) = rows[idx] else { continue }
                if workingImages.contains(rows[idx].id) { continue }

                let followedByWork = (lastWorkIdx.map { idx < $0 } ?? false)
                    || (lastNonImageAssistantIdx.map { idx < $0 } ?? false)

                if followedByWork && isStatusUpdateCandidate(msg) {
                    midTurnCandidates.append(idx)
                } else {
                    hasDirectReply = true
                }
            }

            // Steered mid-turn reply protection: if a human sent a message and the agent
            // answered mid-turn and kept working without ending the turn in this segment,
            // keep the first assistant reply open as a direct reply aimed at the user.
            if startedByHuman && !hasDirectReply && !midTurnCandidates.isEmpty {
                midTurnCandidates.removeFirst()
            }

            for idx in midTurnCandidates {
                workingUpdates.insert(rows[idx].id)
            }
        }

        for idx in rows.indices {
            if case .user = rows[idx] {
                classifySegment(segmentStart..<idx, startedByHuman: segmentStartedByHuman)
                segmentStart = idx + 1
                segmentStartedByHuman = isHumanPromptRow(rows[idx])
            }
        }
        classifySegment(segmentStart..<rows.count, startedByHuman: segmentStartedByHuman)

        return (workingImages, workingUpdates)
    }

    private static func activityContextLabel(for group: NativeChatToolGroup) -> String? {
        if let firstTool = group.tools.first {
            if group.tools.count == 1 {
                return firstTool.label
            }
            let totalCalls = group.tools.reduce(0) { $0 + $1.count }
            return "\(totalCalls) tool \(totalCalls == 1 ? "call" : "calls")"
        }
        if let comms = group.agentComms.first {
            return comms.presentation.target.name.isEmpty
                ? comms.presentation.verb
                : "\(comms.presentation.verb) \(comms.presentation.target.name)"
        }
        if let task = group.taskRuns.first {
            return task.snapshot.title
        }
        return nil
    }

    static func groupHasActiveTool(_ group: NativeChatToolGroup) -> Bool {
        group.tools.contains { tool in
            let status = (tool.status ?? "").lowercased()
            return status == "running" || status == "pending" || status == "in_progress"
        } || group.taskRuns.contains { $0.snapshot.state == .running }
    }
}

// MARK: - CSS Colour Parsing (Hex + rgb/rgba)

struct ParsedCSSColor {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    /// True when the colour is mostly opaque and dark enough that white text
    /// provides stronger contrast than the default primary label.
    var prefersLightText: Bool {
        guard alpha >= 0.7 else { return false }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance < 0.45
    }

    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha) // theme-exempt: dynamic CSS colour from site-key config
    }

    static func parse(_ raw: String?) -> ParsedCSSColor? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("#") {
            let stripped = String(s.dropFirst())
            let scanner = Scanner(string: stripped)
            var rgb: UInt64 = 0
            guard scanner.scanHexInt64(&rgb), scanner.isAtEnd else { return nil }
            switch stripped.count {
            case 3:
                return ParsedCSSColor(
                    red: Double((rgb >> 8) & 0xF) / 15.0,
                    green: Double((rgb >> 4) & 0xF) / 15.0,
                    blue: Double(rgb & 0xF) / 15.0,
                    alpha: 1.0
                )
            case 6:
                return ParsedCSSColor(
                    red: Double((rgb >> 16) & 0xFF) / 255.0,
                    green: Double((rgb >> 8) & 0xFF) / 255.0,
                    blue: Double(rgb & 0xFF) / 255.0,
                    alpha: 1.0
                )
            case 8:
                return ParsedCSSColor(
                    red: Double((rgb >> 24) & 0xFF) / 255.0,
                    green: Double((rgb >> 16) & 0xFF) / 255.0,
                    blue: Double((rgb >> 8) & 0xFF) / 255.0,
                    alpha: Double(rgb & 0xFF) / 255.0
                )
            default:
                return nil
            }
        }

        let lower = s.lowercased()
        if (lower.hasPrefix("rgba(") || lower.hasPrefix("rgb(")), lower.hasSuffix(")") {
            let openIndex = lower.firstIndex(of: "(")!
            let inner = lower[lower.index(after: openIndex)..<lower.index(before: lower.endIndex)]
            let parts = inner
                .replacingOccurrences(of: "/", with: ",")
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count == 3 || parts.count == 4,
                  let r = Double(parts[0]),
                  let g = Double(parts[1]),
                  let b = Double(parts[2]) else {
                return nil
            }
            let a = parts.count == 4 ? (Double(parts[3]) ?? 1.0) : 1.0
            return ParsedCSSColor(
                red: min(max(r / 255.0, 0), 1),
                green: min(max(g / 255.0, 0), 1),
                blue: min(max(b / 255.0, 0), 1),
                alpha: min(max(a, 0), 1)
            )
        }
        return nil
    }
}

extension Color {
    /// Parse `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(...)`, or `rgba(...)` from site-key config.
    init?(cssColor raw: String?) {
        guard let parsed = ParsedCSSColor.parse(raw) else { return nil }
        self = parsed.swiftUIColor
    }
}

// MARK: - Compact Working Indicator (when hideToolCalls is true)

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatWorkingSign: View {
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            RenderServerSpinner(size: 14)
            Text(label)
                .font(.ripul(.footnote, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityIdentifier("NativeChat.workingSign")
    }
}

// MARK: - Native Welcome Screen (Site-Key / Embedded & First-Party Starter Chats)

@available(iOS 17.0, macOS 14.0, *)
struct NativeChatWelcomeView: View {
    let presentation: NativeChatPresentationConfig
    let topInset: CGFloat
    let bottomInset: CGFloat
    var chatId: String? = nil
    var embedsInOuterScroll: Bool = false
    let onSelectPrompt: (NativeChatWelcomePrompt) -> Void

    private var accentColor: Color {
        Color(cssColor: presentation.chatInputBorderColor) ?? Color.ripul(.accent)
    }

    private var titleColor: Color {
        Color(cssColor: presentation.welcomeTextColor) ?? Color.ripul(.text)
    }

    private var descriptionColor: Color {
        if let explicit = Color(cssColor: presentation.welcomeTextColor) {
            return explicit.opacity(0.75)
        }
        return Color.ripul(.textSecondary)
    }

    private var cardRadius: CGFloat {
        presentation.resolvedCornerRadius ?? (presentation.welcomePromptStyle == .compact ? 10 : 12)
    }

    private var explicitLogoWidth: CGFloat? {
        guard let raw = presentation.welcomeLogoWidth?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.hasSuffix("%") else { return nil }
        let cleaned = raw.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite, value > 0 else { return nil }
        return CGFloat(min(value, 280))
    }

    var body: some View {
        if presentation.welcomePromptStyle == .starter {
            NativeChatStarterView(
                presentation: presentation,
                topInset: topInset,
                bottomInset: bottomInset,
                chatId: chatId,
                embedsInOuterScroll: embedsInOuterScroll,
                onSelectPrompt: onSelectPrompt
            )
        } else {
            siteKeyWelcomeBody
        }
    }

    @ViewBuilder
    private var siteKeyWelcomeBody: some View {
        let isCompact = presentation.welcomePromptStyle == .compact
        let stack = LazyVStack(alignment: isCompact ? .leading : .center, spacing: isCompact ? 10 : 14) {
                if let logoUrl = presentation.welcomeLogoUrl, let url = URL(string: logoUrl) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            if let width = explicitLogoWidth {
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: width)
                            } else {
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: 160, maxHeight: 56)
                            }
                        case .empty:
                            Color.clear.frame(height: 40)
                        case .failure:
                            EmptyView()
                        @unknown default:
                            EmptyView()
                        }
                    }
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                }

                if let title = presentation.welcomeTitle, !title.isEmpty {
                    Text(title)
                        .font(.ripul(isCompact ? .title3 : .title2, weight: .bold))
                        .foregroundStyle(titleColor)
                        .multilineTextAlignment(isCompact ? .leading : .center)
                        .accessibilityIdentifier("NativeChatWelcome.title")
                }

                if let description = presentation.welcomeDescription, !description.isEmpty {
                    Text(description)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(descriptionColor)
                        .multilineTextAlignment(isCompact ? .leading : .center)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("NativeChatWelcome.description")
                }

                if !presentation.welcomePrompts.isEmpty {
                    ForEach(presentation.welcomePrompts) { prompt in
                        promptButton(prompt, compact: isCompact)
                    }
                }
            }
            .frame(maxWidth: 520, alignment: isCompact ? .leading : .center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, isCompact ? 16 : 20)
            .padding(.top, max(topInset, 0) + (isCompact ? 16 : 28))
            .padding(.bottom, max(bottomInset, 0) + 24)

        Group {
            if embedsInOuterScroll {
                stack
            } else {
                ScrollView {
                    stack
                }
                .scrollDismissesKeyboard(.interactively)
                .modifier(WelcomeScrollEdgeEffectModifier())
            }
        }
        .background(
            (Color(cssColor: presentation.effectiveWelcomeBackgroundHex) ?? Color.clear)
                .ignoresSafeArea()
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChatWelcome.root")
    }

    @ViewBuilder
    private func promptButton(_ prompt: NativeChatWelcomePrompt, compact: Bool) -> some View {
        Button {
            onSelectPrompt(prompt)
        } label: {
            if compact {
                compactRow(prompt)
            } else {
                fullCard(prompt)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("NativeChatWelcome.prompt.\(prompt.title)")
    }

    private func compactRow(_ prompt: NativeChatWelcomePrompt) -> some View {
        let fill = Color(cssColor: presentation.welcomePromptBackgroundColor) ?? Color.ripul(.surface)
        return HStack(spacing: 12) {
            Image(systemName: Self.sfSymbol(forFontAwesome: prompt.icon))
                .font(.ripulIcon(size: 13, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 28, height: 28)
                .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title)
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                if let desc = prompt.description {
                    Text(desc)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.ripulIcon(size: 11, weight: .semibold))
                .foregroundStyle(.ripul(.textTertiary))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private func fullCard(_ prompt: NativeChatWelcomePrompt) -> some View {
        let fill = Color(cssColor: presentation.welcomePromptBackgroundColor) ?? Color.ripul(.surface)
        let border = Color(cssColor: presentation.chatInputBorderColor)?.opacity(0.45) ?? Color.ripul(.separator)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: Self.sfSymbol(forFontAwesome: prompt.icon))
                    .font(.ripulIcon(size: 16, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(prompt.title)
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }

            if let desc = prompt.description {
                Text(desc)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                    .multilineTextAlignment(.leading)
            }

            if prompt.eventName == nil && !prompt.example.isEmpty {
                Text("\"\(prompt.example)\"")
                    .font(.ripul(.footnote))
                    .italic()
                    .foregroundStyle(.ripul(.textSecondary))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.text).opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(border, lineWidth: 1)
        )
    }

    /// Maps common FontAwesome icon names configured on CMS prompt collections
    /// to SF Symbols for native rendering.
    static func sfSymbol(forFontAwesome raw: String) -> String {
        let token = raw
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .last { $0.hasPrefix("fa-") && $0 != "fa-solid" && $0 != "fa-regular" && $0 != "fa-light" }
            ?? raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let name = token.hasPrefix("fa-") ? String(token.dropFirst(3)) : token
        switch name {
        case "calendar", "calendar-alt", "calendar-days", "calendar-plus", "calendar-check":
            return "calendar"
        case "clock", "stopwatch", "hourglass":
            return "clock"
        case "receipt", "file-invoice", "file-invoice-dollar", "file-lines", "file-alt":
            return "doc.text"
        case "sterling-sign", "pound-sign":
            return "sterlingsign.circle"
        case "dollar-sign", "money-bill", "money-bill-wave", "wallet", "coins":
            return "banknote"
        case "briefcase", "building", "store", "shop":
            return "briefcase"
        case "camera", "image", "images", "photo-film":
            return "camera"
        case "map-marker-alt", "location-dot", "map-pin", "map":
            return "mappin.and.ellipse"
        case "chart-line", "chart-bar", "chart-pie", "calculator":
            return "chart.bar"
        case "plus", "plus-circle", "circle-plus":
            return "plus.circle"
        case "search", "magnifying-glass":
            return "magnifyingglass"
        case "check", "check-circle", "circle-check", "clipboard-check":
            return "checkmark.circle"
        case "list", "list-ul", "list-check", "tasks":
            return "list.bullet"
        case "table", "file-excel", "file-csv", "table-cells":
            return "tablecells"
        case "download", "file-export", "share-from-square":
            return "square.and.arrow.up"
        case "upload", "file-import":
            return "square.and.arrow.down"
        case "user", "user-circle":
            return "person.circle"
        case "users", "user-group":
            return "person.2"
        case "cog", "gear", "sliders":
            return "gearshape"
        case "question", "question-circle", "circle-question", "life-ring":
            return "questionmark.circle"
        case "lightbulb":
            return "lightbulb"
        case "comment", "comments", "message":
            return "bubble.left.and.bubble.right"
        case "bolt", "zap":
            return "bolt"
        case "bell":
            return "bell"
        case "umbrella-beach", "plane":
            return "sun.max"
        default:
            return "sparkles"
        }
    }
}

private struct WelcomeScrollEdgeEffectModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - First-Party Native Starter Screen (mirrors V2StarterScreen)

extension RipulColorRole {
    /// The website's three companion dot accents alongside `.accent` teal
    /// (website/public/css/site.css, chrome-extension/src/themes/namedColours.ts).
    static let starterCoral = RipulColorRole("starterCoral", default: "#e2714f", dark: "#f0947a", label: "Starter dot coral")
    static let starterSun = RipulColorRole("starterSun", default: "#d9a43c", dark: "#f1c56f", label: "Starter dot sun")
    static let starterLilac = RipulColorRole("starterLilac", default: "#8d86d6", dark: "#aaa4ee", label: "Starter dot lilac")
}

/// The cut dot of the "i" in Ripul (`M5.2 60.4 A46 46 0 1 0 91 29.2 Z` in 0...100).
struct RipulCutDotShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.46
        let start = Angle(radians: atan2(60.4 - 50.0, 5.2 - 50.0))
        let end = Angle(radians: atan2(29.2 - 50.0, 91.0 - 50.0))
        var path = Path()
        // In SwiftUI's y-down coordinates, `clockwise: true` sweeps visually
        // counter-clockwise through the bottom-right large arc, leaving the
        // diagonal cut across the top-left.
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct StarterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Color.ripul(.text).opacity(0.05) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
    }
}

@available(iOS 17.0, macOS 14.0, *)
struct NativeChatStarterView: View {
    let presentation: NativeChatPresentationConfig
    let topInset: CGFloat
    let bottomInset: CGFloat
    var chatId: String? = nil
    var embedsInOuterScroll: Bool = false
    let onSelectPrompt: (NativeChatWelcomePrompt) -> Void

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var openIndex: Int? = nil
    @State private var viewportHeight: CGFloat = 0
    @State private var revealed: Bool = false

    @ScaledMetric(relativeTo: .caption) private var scaledEyebrowSize: CGFloat = 11.5
    @ScaledMetric(relativeTo: .largeTitle) private var scaledCompactHeadingSize: CGFloat = 44
    @ScaledMetric(relativeTo: .largeTitle) private var scaledRegularHeadingSize: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var scaledRowTitleSize: CGFloat = 16.5
    @ScaledMetric(relativeTo: .subheadline) private var scaledRowDescriptionSize: CGFloat = 14
    @ScaledMetric(relativeTo: .footnote) private var scaledHintSize: CGFloat = 13.5

    /// The website's four list-dot colour roles, in the exact order V2StarterScreen cycles them.
    static let dotRoles: [RipulColorRole] = [.accent, .starterCoral, .starterSun, .starterLilac]

    private var isRegularWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }

    private var eyebrowSize: CGFloat { min(max(scaledEyebrowSize, 11), 15) }
    private var headingSize: CGFloat {
        let base = isRegularWidth ? scaledRegularHeadingSize : scaledCompactHeadingSize
        return min(max(base, 36), 60)
    }
    private var rowTitleSize: CGFloat { min(max(scaledRowTitleSize, 15), 24) }
    private var rowDescriptionSize: CGFloat { min(max(scaledRowDescriptionSize, 13), 20) }
    private var hintSize: CGFloat { min(max(scaledHintSize, 12), 18) }
    private var horizontalPadding: CGFloat { isRegularWidth ? 40 : 24 }

    private var activeGroup: NativeChatWelcomePromptGroup? {
        guard let openIndex, presentation.welcomePrompts.indices.contains(openIndex) else { return nil }
        return presentation.welcomePrompts[openIndex].more
    }

    private var currentTitle: String {
        activeGroup?.title ?? presentation.welcomeTitle ?? "What shall we work on?"
    }

    private var currentEmphasis: String? {
        if let group = activeGroup { return group.emphasis }
        return presentation.welcomeEmphasis
    }

    private var currentRows: [NativeChatWelcomePrompt] {
        activeGroup?.rows ?? presentation.welcomePrompts
    }

    private var hairlineHeight: CGFloat {
        1 / max(displayScale, 1)
    }

    private var minimumCenteredHeight: CGFloat {
        guard !embedsInOuterScroll, viewportHeight > 0 else { return 0 }
        let verticalPadding = max(topInset, 0) + 24 + max(bottomInset, 0) + 32
        return max(0, viewportHeight - verticalPadding)
    }

    private func dotColor(at index: Int) -> Color {
        Color.ripul(Self.dotRoles[index % Self.dotRoles.count])
    }

    private func triggerReveal() {
        if reduceMotion {
            revealed = true
            return
        }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            revealed = false
        }
        DispatchQueue.main.async {
            revealed = true
        }
    }

    var body: some View {
        Group {
            if embedsInOuterScroll {
                starterColumn(onScrollTop: {})
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        starterColumn {
                            proxy.scrollTo("starter-top", anchor: .top)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .modifier(WelcomeScrollEdgeEffectModifier())
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if abs(viewportHeight - height) > 1 {
                            viewportHeight = height
                        }
                    }
                }
                .background(Color.ripul(.canvas).ignoresSafeArea())
            }
        }
        .onAppear { triggerReveal() }
        .onChange(of: chatId) {
            openIndex = nil
            triggerReveal()
        }
        .onChange(of: presentation) {
            openIndex = nil
            triggerReveal()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChatStarter.root")
    }

    private func starterColumn(onScrollTop: @escaping () -> Void) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .id("starter-top")

            eyebrowRow(onScrollTop: onScrollTop)
                .padding(.bottom, 14)
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed ? 0 : 8)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.36), value: revealed)

            headingText
                .padding(.bottom, 28)
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed ? 0 : 8)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.36).delay(0.04), value: revealed)

            Rectangle()
                .fill(Color.ripul(.separator))
                .frame(height: hairlineHeight)

            ForEach(Array(currentRows.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        if openIndex == nil && row.more != nil {
                            openIndex = index
                            onScrollTop()
                            triggerReveal()
                        } else {
                            onSelectPrompt(row)
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            HStack(alignment: .top, spacing: 14) {
                                Circle()
                                    .fill(dotColor(at: index))
                                    .frame(width: 9, height: 9)
                                    .padding(.top, max(4, round(rowTitleSize * 0.36)))
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title)
                                        .font(.ripul(size: rowTitleSize, weight: .semibold))
                                        .foregroundStyle(.ripul(.text))
                                        .lineSpacing(2)
                                        .multilineTextAlignment(.leading)

                                    if let desc = row.description, !desc.isEmpty {
                                        Text(desc)
                                            .font(.ripul(size: rowDescriptionSize))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .lineSpacing(2.5)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                            }

                            Spacer(minLength: 8)

                            if openIndex == nil && row.more != nil {
                                Image(systemName: "chevron.right")
                                    .font(.ripulIcon(size: 13, weight: .regular))
                                    .foregroundStyle(.ripul(.textTertiary))
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StarterRowButtonStyle())
                    .accessibilityIdentifier("NativeChatStarter.row.\(row.title)")

                    Rectangle()
                        .fill(Color.ripul(.separator))
                        .frame(height: hairlineHeight)
                }
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed ? 0 : 8)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: 0.36).delay(0.08 + Double(min(index, 6)) * 0.035),
                    value: revealed
                )
            }

            Text("Or say what you want in your own words.")
                .font(.ripul(size: hintSize))
                .foregroundStyle(.ripul(.textTertiary))
                .padding(.top, 18)
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed ? 0 : 8)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: 0.36).delay(0.08 + Double(min(currentRows.count, 6)) * 0.035),
                    value: revealed
                )
                .accessibilityIdentifier("NativeChatStarter.hint")
        }
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: minimumCenteredHeight, alignment: .center)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, max(topInset, 0) + 24)
        .padding(.bottom, max(bottomInset, 0) + 32)
    }

    private func eyebrowRow(onScrollTop: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            RipulCutDotShape()
                .fill(Color.ripul(.accent))
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)

            if activeGroup != nil {
                Button {
                    openIndex = nil
                    onScrollTop()
                    triggerReveal()
                } label: {
                    Text("\u{2190} Back")
                        .font(.ripul(size: eyebrowSize, weight: .bold))
                        .tracking(1.6)
                        .textCase(.uppercase)
                        .foregroundStyle(.ripul(.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("NativeChatStarter.back")
            } else if let eyebrow = presentation.welcomeEyebrow, !eyebrow.isEmpty {
                Text(eyebrow)
                    .font(.ripul(size: eyebrowSize, weight: .bold))
                    .tracking(1.6)
                    .textCase(.uppercase)
                    .foregroundStyle(.ripul(.accent))
                    .accessibilityIdentifier("NativeChatStarter.eyebrow")
            }
        }
    }

    @ViewBuilder
    private var headingText: some View {
        let tightLeading = -(headingSize * 0.20)
        let editorialTracking = -(headingSize * 0.012)
        if let emphasis = currentEmphasis, !emphasis.isEmpty, currentTitle.hasSuffix(emphasis) {
            let plain = String(currentTitle.dropLast(emphasis.count))
            let plainPart = Text(plain)
                .font(.ripul(size: headingSize, family: .display))
                .foregroundStyle(Color.ripul(.text))
            let emphasisPart = Text(emphasis)
                .font(.ripul(size: headingSize, family: .display, italic: true))
                .foregroundStyle(Color.ripul(.accent))
            Text("\(plainPart)\(emphasisPart)")
                .tracking(editorialTracking)
                .lineSpacing(tightLeading)
                .multilineTextAlignment(.leading)
                .accessibilityIdentifier("NativeChatStarter.title")
        } else {
            Text(currentTitle)
                .font(.ripul(size: headingSize, family: .display))
                .tracking(editorialTracking)
                .lineSpacing(tightLeading)
                .foregroundStyle(.ripul(.text))
                .multilineTextAlignment(.leading)
                .accessibilityIdentifier("NativeChatStarter.title")
        }
    }
}
