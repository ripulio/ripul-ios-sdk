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
        var config = NativeChatInputConfig()
        config.glassStyle = str("chatInputGlassStyle")
        config.layout = str("chatInputLayout") ?? "twoRow"
        config.showQuickCommands = features["chatInputShowQuickCommands"] as? Bool ?? true
        config.hideAddButton = features["hideAddButton"] as? Bool ?? false
        config.hidePromptHistoryButton = features["hidePromptHistoryButton"] as? Bool ?? false
        config.hideMicButton = features["hideMicButton"] as? Bool ?? false
        config.hideSendButton = (features["hideSendButton"] as? Bool ?? false) && !hasWebSendReplacement
        config.hideContextPickerButton = features["hideContextPickerButton"] as? Bool ?? false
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

public struct NativeChatWelcomePrompt: Equatable, Identifiable, Sendable {
    public let id: String
    public let icon: String
    public let title: String
    public let description: String?
    public let example: String
    public let eventName: String?
    public let immediateSubmit: Bool
    public let openImagePicker: Bool

    public init(
        id: String,
        icon: String,
        title: String,
        description: String? = nil,
        example: String,
        eventName: String? = nil,
        immediateSubmit: Bool = false,
        openImagePicker: Bool = false
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.description = description
        self.example = example
        self.eventName = eventName
        self.immediateSubmit = immediateSubmit
        self.openImagePicker = openImagePicker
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
    public var welcomeLogoUrl: String? = nil
    public var welcomeLogoWidth: String? = nil
    public var welcomeTitle: String? = nil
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
            || bubbleActions.allows("readAloud")
            || bubbleActions.allows("time")
    }

    public var hasAnyUserBubbleAction: Bool {
        bubbleActions.allows("copy")
            || bubbleActions.allows("reply")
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
        !hideWelcomeScreen && (!welcomePrompts.isEmpty || welcomeTitle != nil || welcomeLogoUrl != nil || welcomeDescription != nil)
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
        config.welcomeLogoUrl = str("welcomeLogoUrl")
        config.welcomeLogoWidth = str("welcomeLogoWidth")
        config.welcomeTitle = str("welcomeTitle")
        config.welcomeDescription = str("welcomeDescription")
        config.emptyText = str("emptyText")
        config.welcomeTextColor = str("welcomeTextColor")
        config.welcomeBackgroundColor = str("welcomeBackgroundColor")
        if let rawStyle = str("welcomePromptStyle"), let parsed = NativeWelcomePromptStyle(rawValue: rawStyle) {
            config.welcomePromptStyle = parsed
        }
        config.welcomePromptBackgroundColor = str("welcomePromptBackgroundColor")

        if let rawPrompts = dict["welcomePrompts"] as? [[String: Any]] {
            config.welcomePrompts = rawPrompts.enumerated().compactMap { index, entry in
                let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let example = (entry["example"] as? String) ?? ""
                let eventName = (entry["eventName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty || !example.isEmpty || !(eventName ?? "").isEmpty else { return nil }
                let icon = (entry["icon"] as? String) ?? ""
                let description = (entry["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return NativeChatWelcomePrompt(
                    id: "\(index):\(title):\(example)",
                    icon: icon,
                    title: title,
                    description: (description?.isEmpty == false) ? description : nil,
                    example: example,
                    eventName: (eventName?.isEmpty == false) ? eventName : nil,
                    immediateSubmit: entry["immediateSubmit"] as? Bool ?? false,
                    openImagePicker: entry["openImagePicker"] as? Bool ?? false
                )
            }
        }
        return config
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
    /// Mirrors web `withoutToolRows` (`useChatItems.ts`) and `showThinkingPanels`:
    /// - Fast O(1) pass-through when tools and thinking are both visible.
    /// - Drops `.thinking` rows when `hidesThinking` is true.
    /// - Drops `.toolGroup` rows when `hideToolCalls` is true, except the trailing
    ///   row while it still has running/pending calls (drawn as `NativeChatWorkingSign`).
    static func visibleRows(
        _ rows: [NativeChatRow],
        presentation: NativeChatPresentationConfig
    ) -> [NativeChatRow] {
        guard presentation.hideToolCalls || !presentation.showThinkingPanels else {
            return rows
        }
        let lastRowId = rows.last?.id
        var filtered: [NativeChatRow] = []
        filtered.reserveCapacity(rows.count)
        for row in rows {
            switch row {
            case .thinking:
                continue
            case .toolGroup(let group):
                if !presentation.hideToolCalls {
                    filtered.append(row)
                } else if row.id == lastRowId && groupHasActiveTool(group) {
                    filtered.append(row)
                }
            default:
                filtered.append(row)
            }
        }
        return filtered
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

// MARK: - Native Welcome Screen (Site-Key / Embedded Chats)

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatWelcomeView: View {
    let presentation: NativeChatPresentationConfig
    let topInset: CGFloat
    let bottomInset: CGFloat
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
        let isCompact = presentation.welcomePromptStyle == .compact
        ScrollView {
            LazyVStack(alignment: isCompact ? .leading : .center, spacing: isCompact ? 10 : 14) {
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
        }
        .modifier(WelcomeScrollEdgeEffectModifier())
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
