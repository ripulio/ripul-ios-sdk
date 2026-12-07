#if os(iOS)
import Foundation

/// Matches ViewContextFeatures in config/interfaces.ts. Missing values remain
/// missing so the consuming surface retains its own defaults.
struct RipulViewContextField: Identifiable {
    struct AllowlistOption: Identifiable, Hashable {
        let id: String
        let title: String
        let systemImage: String
    }

    enum Kind {
        case boolean
        case number
        case text
        case color
        case allowlist([AllowlistOption])
        case choice([String])
    }

    let key: String
    let title: String
    let group: String
    let kind: Kind
    var id: String { key }

    static let bubbleActionOptions: [AllowlistOption] = [
        .init(id: "copy", title: "Copy", systemImage: "doc.on.doc"),
        .init(id: "reply", title: "Reply", systemImage: "arrowshape.turn.up.left"),
        .init(id: "readAloud", title: "Speak (read aloud)", systemImage: "speaker.wave.2"),
        .init(id: "time", title: "Time sent", systemImage: "clock"),
        .init(id: "quote", title: "Quote reply", systemImage: "quote.bubble"),
        .init(id: "pin", title: "Pin shortcut", systemImage: "pin"),
        .init(id: "fork", title: "Fork from here", systemImage: "arrow.triangle.branch"),
        .init(id: "add", title: "Add to clipboard", systemImage: "plus.square.on.square"),
        .init(id: "rawPanel", title: "Raw request (dev)", systemImage: "curlybraces"),
    ]

    static let plusMenuOptions: [AllowlistOption] = [
        .init(id: "camera", title: "Camera", systemImage: "camera"),
        .init(id: "photos", title: "Photos", systemImage: "photo"),
        .init(id: "files", title: "Files", systemImage: "doc"),
        .init(id: "artefact", title: "Artefact", systemImage: "square.stack.3d.up"),
        .init(id: "sendLater", title: "Send Later", systemImage: "clock"),
        .init(id: "quickCommands", title: "Quick Commands", systemImage: "bolt.fill"),
        .init(id: "newChat", title: "New Chat", systemImage: "plus.bubble"),
    ]

    static let groups = [
        "Composer",
        "Panel actions",
        "Tool calls",
        "Agent identity",
        "Thinking",
        "Appearance",
        "Welcome screen",
        "Masthead",
        "Chat features",
    ]

    static let all: [Self] = [
        // Composer
        .init(key: "chatInputLayout", title: "Composer layout", group: "Composer", kind: .choice(["single", "twoRow"])),
        .init(key: "chatInputGlassStyle", title: "Composer glass style", group: "Composer", kind: .choice(["regular", "clear", "identity"])),
        .init(key: "hideAddButton", title: "Hide + button", group: "Composer", kind: .boolean),
        .init(key: "plusMenuItems", title: "+ menu items", group: "Composer", kind: .allowlist(plusMenuOptions)),
        .init(key: "imageAttachments", title: "Image attachments (Camera & Photos)", group: "Composer", kind: .boolean),
        .init(key: "chatInputShowQuickCommands", title: "Show Quick Commands", group: "Composer", kind: .boolean),
        .init(key: "hidePromptHistoryButton", title: "Hide recent prompts button", group: "Composer", kind: .boolean),
        .init(key: "hideContextPickerButton", title: "Hide context picker button", group: "Composer", kind: .boolean),
        .init(key: "hideMicButton", title: "Hide microphone button", group: "Composer", kind: .boolean),
        .init(key: "hideNoteButton", title: "Hide private note button", group: "Composer", kind: .boolean),
        .init(key: "hideSendButton", title: "Hide send button", group: "Composer", kind: .boolean),
        .init(key: "conversationModes", title: "Conversation modes (Agent / Group)", group: "Composer", kind: .boolean),
        .init(key: "chatInputBackgroundColor", title: "Composer background colour", group: "Composer", kind: .color),
        .init(key: "chatInputBorderColor", title: "Composer border colour", group: "Composer", kind: .color),
        .init(key: "chatButtonColor", title: "Composer button icon colour", group: "Composer", kind: .color),
        .init(key: "chatButtonBackgroundColor", title: "Composer button fill colour", group: "Composer", kind: .color),

        // Panel actions
        .init(key: "bubbleActions", title: "Bubble action pills", group: "Panel actions", kind: .allowlist(bubbleActionOptions)),
        .init(key: "userMessageNavigation", title: "User message ↑/↓ arrows", group: "Panel actions", kind: .boolean),
        .init(key: "readAloudMode", title: "Speak button behaviour", group: "Panel actions", kind: .choice(["menu", "quick", "detailed"])),

        // Tool calls
        .init(key: "hideToolCalls", title: "Hide tool calls (spinner only)", group: "Tool calls", kind: .boolean),
        .init(key: "toolCallSummaryMode", title: "Tool call summary mode", group: "Tool calls", kind: .choice(["list", "latest"])),
        .init(key: "toolCallSummaryLayout", title: "Tool call layout", group: "Tool calls", kind: .choice(["chips", "list"])),
        .init(key: "toolCallExpandable", title: "Allow expanding tool details", group: "Tool calls", kind: .boolean),
        .init(key: "toolCallDefaultExpanded", title: "Start groups expanded", group: "Tool calls", kind: .boolean),
        .init(key: "toolCallSummaryLabel", title: "Summary label (complete)", group: "Tool calls", kind: .text),
        .init(key: "toolCallSummaryPendingLabel", title: "Summary label (running)", group: "Tool calls", kind: .text),
        .init(key: "toolCallFontFamily", title: "Tool call font family", group: "Tool calls", kind: .text),
        .init(key: "toolCallFontSize", title: "Tool call font size", group: "Tool calls", kind: .text),
        .init(key: "toolCallIcon", title: "Tool call icon", group: "Tool calls", kind: .text),

        // Agent identity
        .init(key: "respondentLabelMode", title: "Respondent label mode", group: "Agent identity", kind: .choice(["model", "custom", "hidden"])),
        .init(key: "respondentLabelText", title: "Custom respondent label", group: "Agent identity", kind: .text),
        .init(key: "respondentLabelIcon", title: "Custom respondent glyph", group: "Agent identity", kind: .text),
        .init(key: "respondentLabelColor", title: "Custom respondent colour", group: "Agent identity", kind: .color),
        .init(key: "showAgentAvatar", title: "Show agent avatar", group: "Agent identity", kind: .boolean),
        .init(key: "agentAvatarIcon", title: "Agent avatar icon", group: "Agent identity", kind: .text),
        .init(key: "agentAvatarImageUrl", title: "Agent avatar image URL", group: "Agent identity", kind: .text),

        // Thinking
        .init(key: "showThinkingPanels", title: "Show thinking panels", group: "Thinking", kind: .boolean),
        .init(key: "inlineThinkingFontSize", title: "Inline thinking font size", group: "Thinking", kind: .number),
        .init(key: "inlineThinkingMaxHeight", title: "Inline thinking max height", group: "Thinking", kind: .number),

        // Appearance
        .init(key: "chatWindowBackgroundColor", title: "Chat window background", group: "Appearance", kind: .color),
        .init(key: "chatAreaBackgroundColor", title: "Chat area background", group: "Appearance", kind: .color),
        .init(key: "panelBackgroundColor", title: "Assistant panel background", group: "Appearance", kind: .color),
        .init(key: "userMessageBackgroundColor", title: "User bubble background", group: "Appearance", kind: .color),
        .init(key: "chatBorderRadius", title: "Corner radius (px)", group: "Appearance", kind: .text),
        .init(key: "embeddedChatPresentation", title: "Embedded chat presentation", group: "Appearance", kind: .choice(["fullscreen", "floating"])),
        .init(key: "hideGutterOnMobile", title: "Hide gutter on mobile", group: "Appearance", kind: .boolean),
        .init(key: "chatBottomBuffer", title: "Chat bottom buffer", group: "Appearance", kind: .number),
        .init(key: "uiScale", title: "UI scale", group: "Appearance", kind: .number),

        // Welcome screen
        .init(key: "hideWelcomeScreen", title: "Hide welcome screen", group: "Welcome screen", kind: .boolean),
        .init(key: "promptCollectionId", title: "Prompt collection ID", group: "Welcome screen", kind: .text),
        .init(key: "welcomeLogoUrl", title: "Welcome logo URL", group: "Welcome screen", kind: .text),
        .init(key: "welcomeLogoWidth", title: "Welcome logo width", group: "Welcome screen", kind: .text),
        .init(key: "welcomeTitle", title: "Welcome title", group: "Welcome screen", kind: .text),
        .init(key: "welcomeDescription", title: "Welcome description", group: "Welcome screen", kind: .text),
        .init(key: "emptyText", title: "Empty chat text", group: "Welcome screen", kind: .text),
        .init(key: "welcomeTextColor", title: "Welcome text colour", group: "Welcome screen", kind: .color),
        .init(key: "welcomeBackgroundColor", title: "Welcome background", group: "Welcome screen", kind: .color),
        .init(key: "welcomePromptStyle", title: "Welcome prompt style", group: "Welcome screen", kind: .choice(["cards", "compact"])),
        .init(key: "welcomePromptBackgroundColor", title: "Prompt card background", group: "Welcome screen", kind: .color),

        // Masthead
        .init(key: "mastheadText", title: "Masthead text", group: "Masthead", kind: .text),
        .init(key: "mastheadImageUrl", title: "Masthead image URL", group: "Masthead", kind: .text),
        .init(key: "mastheadBackgroundColor", title: "Masthead background", group: "Masthead", kind: .color),
        .init(key: "mastheadTextColor", title: "Masthead text colour", group: "Masthead", kind: .color),
        .init(key: "mastheadHeight", title: "Masthead height", group: "Masthead", kind: .number),
        .init(key: "mastheadImageWidth", title: "Masthead image width", group: "Masthead", kind: .text),
        .init(key: "mastheadFontSize", title: "Masthead font size", group: "Masthead", kind: .number),
        .init(key: "mastheadSticky", title: "Masthead sticky", group: "Masthead", kind: .boolean),
        .init(key: "mastheadTopOffset", title: "Masthead top offset", group: "Masthead", kind: .number),
        .init(key: "mastheadGlassStyle", title: "Masthead glass style", group: "Masthead", kind: .choice(["regular", "clear", "identity"])),

        // Chat features
        .init(key: "modelSelection", title: "Model selection", group: "Chat features", kind: .boolean),
        .init(key: "exportChat", title: "Export chat", group: "Chat features", kind: .boolean),
        .init(key: "webTools", title: "Web tools", group: "Chat features", kind: .boolean),
        .init(key: "workflowView", title: "Workflow view", group: "Chat features", kind: .boolean),
        .init(key: "workflowEdit", title: "Workflow edit", group: "Chat features", kind: .boolean),
        .init(key: "showUsage", title: "Show usage", group: "Chat features", kind: .boolean),
        .init(key: "multiTabChat", title: "Multi-tab chat", group: "Chat features", kind: .boolean),
        .init(key: "autocomplete", title: "Autocomplete", group: "Chat features", kind: .boolean),
        .init(key: "timelineMode", title: "Timeline mode", group: "Chat features", kind: .choice(["user", "solution-builder", "developer", "admin"])),
        .init(key: "showSidebarNav", title: "Show sidebar nav", group: "Chat features", kind: .boolean),
        .init(key: "slashCommands", title: "Slash commands", group: "Chat features", kind: .allowlist([])),
        .init(key: "atCommands", title: "@ commands", group: "Chat features", kind: .allowlist([])),
    ]
}
#endif
