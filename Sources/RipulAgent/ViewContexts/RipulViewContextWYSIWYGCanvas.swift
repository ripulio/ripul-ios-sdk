#if os(iOS)
import SwiftUI

/// Interactive WYSIWYG preview stage for a `RipulViewContext`.
/// Renders the real native masthead, welcome screen, chat bubbles, tool lozenges,
/// bubble action pills, and composer driven directly from `features`.
///
/// In Design mode (`isDesignMode == true`), hidden controls remain softly ghosted
/// so they can be tapped back on; in Preview mode they disappear completely.
@available(iOS 16.0, *)
struct RipulViewContextWYSIWYGCanvas: View {
    enum Stage: String, CaseIterable {
        case chat = "Chat"
        case welcome = "Welcome"
    }

    let stage: Stage
    let isDesignMode: Bool
    let isReadOnly: Bool
    @Binding var features: [String: Any]
    let onInspect: (RipulViewContextWYSIWYGTarget) -> Void

    private var presentation: NativeChatPresentationConfig {
        NativeChatPresentationConfig.fromViewContextFeatures(features)
    }

    private var inputConfig: NativeChatInputConfig {
        NativeChatInputConfig.fromViewContextFeatures(features)
    }

    private var mastheadConfig: MastheadConfig? {
        MastheadConfig.fromViewContextFeatures(features)
    }

    private var canvasColor: Color {
        Color(cssColor: presentation.effectiveCanvasBackgroundHex) ?? Color.ripul(.canvas)
    }

    private var cardRadius: CGFloat {
        presentation.resolvedCornerRadius ?? 12
    }

    var body: some View {
        ZStack(alignment: .top) {
            canvasColor.ignoresSafeArea(edges: .bottom)

            VStack(spacing: 0) {
                if isDesignMode {
                    designHintBar
                }

                mastheadRegion

                if stage == .chat {
                    chatStageBody
                } else {
                    welcomeStageBody
                }

                composerRegion
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
            }
        }
        .uiKitIdentifier("RipulViewContexts.wysiwyg.\(stage.rawValue.lowercased())")
    }

    // MARK: - Design Hint

    private var designHintBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.tap")
                .font(.ripulIcon(size: 11, weight: .semibold))
                .foregroundStyle(.ripul(.accent))
            Text(isReadOnly
                 ? "System context (read-only). Tap any element to inspect its settings."
                 : "Tap any element to show, hide, or style it. Faded items are hidden.")
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textSecondary))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                onInspect(.canvas)
            } label: {
                Label("Canvas", systemImage: "paintpalette")
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.ripul(.accent).opacity(0.12)))
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.canvasButton")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.ripul(.surface).opacity(0.92))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.ripul(.separator)).frame(height: 0.5)
        }
    }

    // MARK: - Masthead Region

    @ViewBuilder
    private var mastheadRegion: some View {
        if let masthead = mastheadConfig {
            Button { onInspect(.masthead) } label: {
                GlassMastheadView(config: masthead)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .overlay(alignment: .topTrailing) {
                        if isDesignMode { designTag("Masthead") }
                    }
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.masthead")
        } else if isDesignMode {
            Button { onInspect(.masthead) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash")
                        .font(.ripulIcon(size: 11))
                    Text("Masthead (hidden — tap to add)")
                        .font(.ripul(.caption, weight: .medium))
                }
                .foregroundStyle(.ripul(.textSecondary))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.ripul(.separator), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                )
                .opacity(0.65)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.masthead.hidden")
        }
    }

    // MARK: - Chat Stage

    private var chatStageBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                sampleUserBubble
                sampleThinkingRow
                sampleToolCallsRow
                sampleAssistantCard
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .scrollEdgeEffectHiddenIfAvailable()
        .contentShape(Rectangle())
        .onTapGesture {
            if isDesignMode { onInspect(.canvas) }
        }
    }

    // MARK: - Sample User Bubble

    private var sampleUserBubble: some View {
        let userBg = Color(cssColor: presentation.effectiveUserBubbleBackgroundHex) ?? Color.ripul(.surface)
        let prefersLight = ParsedCSSColor.parse(presentation.effectiveUserBubbleBackgroundHex)?.prefersLightText ?? false
        let textColor = prefersLight ? Color.ripul(.surface) : Color.ripul(.text)
        let showCopy = presentation.allowsBubbleAction("copy")
        let showReply = presentation.allowsBubbleAction("reply")
        let showTime = presentation.allowsBubbleAction("time")
        let showNav = presentation.userMessageNavigation

        return HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 0) {
                Button { onInspect(.userBubble) } label: {
                    Text("What shifts do I have this week?")
                        .font(.ripul(.body))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .fill(userBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .strokeBorder(
                                    isDesignMode ? Color.ripul(.accent).opacity(0.35) : Color.ripul(.separator),
                                    style: StrokeStyle(lineWidth: 1, dash: isDesignMode ? [4, 3] : [])
                                )
                        )
                }
                .buttonStyle(.plain)
                .overlay(alignment: .topTrailing) {
                    if isDesignMode || showReply || showCopy || showNav {
                        HStack(spacing: 4) {
                            wysiwygPill(title: "Reply", systemImage: "arrowshape.turn.up.left", enabled: showReply) {
                                toggleBubbleActionOrInspect("reply")
                            }
                            wysiwygPill(title: "Copy", systemImage: "doc.on.doc", enabled: showCopy) {
                                toggleBubbleActionOrInspect("copy")
                            }
                            wysiwygPill(title: nil, systemImage: "chevron.up", enabled: showNav) {
                                toggleUserNavOrInspect()
                            }
                            wysiwygPill(title: nil, systemImage: "chevron.down", enabled: showNav) {
                                toggleUserNavOrInspect()
                            }
                        }
                        .offset(x: -6, y: -12)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isDesignMode || showTime {
                        wysiwygCutIn(text: "14:22", enabled: showTime) {
                            toggleBubbleActionOrInspect("time")
                        }
                        .offset(x: -8, y: 8)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
        }
        .uiKitIdentifier("RipulViewContexts.wysiwyg.userBubble")
    }

    // MARK: - Sample Thinking Row

    @ViewBuilder
    private var sampleThinkingRow: some View {
        let visible = !presentation.hidesThinking
        if visible || isDesignMode {
            Button { onInspect(.thinking) } label: {
                HStack(spacing: 6) {
                    Image(systemName: visible ? "brain" : "eye.slash")
                        .font(.ripulIcon(size: 12, weight: .medium))
                    Text(visible ? "Thought for 1.4s" : "Thinking panel (hidden)")
                        .font(.ripul(.caption, weight: .medium))
                    Spacer()
                    if isDesignMode { designTag(visible ? "Shown" : "Hidden") }
                }
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.ripul(.text).opacity(visible ? 0.045 : 0.02))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            Color.ripul(.separator),
                            style: StrokeStyle(lineWidth: 1, dash: isDesignMode ? [4, 3] : [])
                        )
                )
                .opacity(visible ? 1.0 : 0.42)
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.thinking")
        }
    }

    // MARK: - Sample Tool Calls Row

    private var sampleToolCallsRow: some View {
        let sampleTools: [(icon: String, label: String, count: Int, running: Bool)] = [
            ("building.2", "List workplaces", 1, false),
            ("calendar", "Fetch shifts", 2, false),
            ("sterlingsign.circle", "Estimate pay", 1, true),
        ]
        let visibleTools = presentation.toolCallSummaryMode == "latest"
            ? Array(sampleTools.suffix(1))
            : sampleTools

        return Button { onInspect(.toolCalls) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if presentation.hideToolCalls {
                    HStack(spacing: 8) {
                        NativeChatWorkingSign(
                            label: presentation.formattedWorkingLabel(total: 3, completed: 2, pending: 1)
                        )
                        if isDesignMode {
                            designTag("Tools hidden · spinner only")
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDesignMode ? Color.ripul(.accent).opacity(0.4) : Color.clear,
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                } else if presentation.toolCallSummaryLayout == "list" {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.ripulIcon(size: 11, weight: .semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                            Text(presentation.formattedCompleteToolsLabel(count: sampleTools.count))
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                            Spacer()
                            if isDesignMode {
                                designTag(presentation.toolCallExpandable ? "List · Tappable" : "List · Locked")
                            }
                        }
                        ForEach(Array(visibleTools.enumerated()), id: \.offset) { _, tool in
                            HStack(spacing: 8) {
                                Image(systemName: tool.running ? "arrow.triangle.2.circlepath" : tool.icon)
                                    .font(.ripulIcon(size: 12))
                                    .foregroundStyle(.ripul(.textSecondary))
                                Text(tool.label)
                                    .font(.ripul(.footnote))
                                    .foregroundStyle(.ripul(.text))
                                Spacer()
                                if tool.count > 1 {
                                    Text("×\(tool.count)")
                                        .font(.ripul(.caption2, weight: .medium))
                                        .foregroundStyle(.ripul(.textTertiary))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                            .fill(Color.ripul(.text).opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                            .strokeBorder(
                                isDesignMode ? Color.ripul(.accent).opacity(0.4) : Color.ripul(.separator),
                                style: StrokeStyle(lineWidth: 1, dash: isDesignMode ? [4, 3] : [])
                            )
                    )
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ForEach(Array(visibleTools.enumerated()), id: \.offset) { _, tool in
                                HStack(spacing: 5) {
                                    Image(systemName: tool.icon)
                                        .font(.ripulIcon(size: 11, weight: .semibold))
                                    Text(tool.label)
                                        .font(.ripul(.caption, weight: .medium))
                                        .lineLimit(1)
                                    if tool.count > 1 {
                                        Text("\(tool.count)")
                                            .font(.ripul(.caption2, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.ripul(.accent).opacity(0.18)))
                                    }
                                    if !presentation.toolCallExpandable && isDesignMode {
                                        Image(systemName: "lock.fill")
                                            .font(.ripulIcon(size: 9))
                                            .foregroundStyle(.ripul(.textTertiary))
                                    }
                                }
                                .foregroundStyle(.ripul(.text))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.ripul(.surface)))
                                .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                            }
                            Spacer(minLength: 0)
                        }
                        if isDesignMode {
                            Text(presentation.toolCallSummaryMode == "latest"
                                 ? "Tool lozenges · latest only · \(presentation.toolCallExpandable ? "expandable" : "not expandable")"
                                 : "Tool lozenges · all tools · \(presentation.toolCallExpandable ? "expandable" : "not expandable")")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textTertiary))
                        }
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isDesignMode ? Color.ripul(.accent).opacity(0.35) : Color.clear,
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                }
            }
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("RipulViewContexts.wysiwyg.toolCalls")
    }

    // MARK: - Sample Assistant Card

    private var sampleAssistantCard: some View {
        let panelBg = Color(cssColor: presentation.panelBackgroundColor) ?? Color.ripul(.text).opacity(0.055)
        let prefersLight = ParsedCSSColor.parse(presentation.panelBackgroundColor)?.prefersLightText ?? false
        let bodyColor = prefersLight ? Color.ripul(.surface) : Color.ripul(.text)
        let showReply = presentation.allowsBubbleAction("reply")
        let showCopy = presentation.allowsBubbleAction("copy")
        let showSpeak = presentation.allowsBubbleAction("readAloud")
        let showTime = presentation.allowsBubbleAction("time")

        return VStack(alignment: .leading, spacing: 0) {
            Button { onInspect(.assistantPanel) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("You have 3 shifts this week totalling 24 hours:")
                        .font(.ripul(.body))
                        .foregroundStyle(bodyColor)
                    Text("• Tue 09:00–17:00 — Café Central\n• Thu 09:00–17:00 — Café Central\n• Sat 10:00–18:00 — Harbour Kitchen")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(bodyColor.opacity(0.85))
                }
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .fill(panelBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .strokeBorder(
                            isDesignMode ? Color.ripul(.accent).opacity(0.35) : Color.ripul(.separator),
                            style: StrokeStyle(lineWidth: 1, dash: isDesignMode ? [4, 3] : [])
                        )
                )
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) {
                HStack(spacing: 6) {
                    respondentBadgeButton
                    Spacer(minLength: 4)
                    if isDesignMode || showReply || showCopy || showSpeak {
                        HStack(spacing: 4) {
                            wysiwygPill(title: "Reply", systemImage: "arrowshape.turn.up.left", enabled: showReply) {
                                toggleBubbleActionOrInspect("reply")
                            }
                            wysiwygPill(title: "Copy", systemImage: "doc.on.doc", enabled: showCopy) {
                                toggleBubbleActionOrInspect("copy")
                            }
                            wysiwygPill(
                                title: presentation.readAloudMode == .menu ? "Speak" : "Speak (\(presentation.readAloudMode.rawValue))",
                                systemImage: "speaker.wave.2",
                                enabled: showSpeak
                            ) {
                                onInspect(.speak)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .offset(y: -11)
            }
            .overlay(alignment: .bottomTrailing) {
                if isDesignMode || showTime {
                    wysiwygCutIn(text: "14:22", enabled: showTime) {
                        toggleBubbleActionOrInspect("time")
                    }
                    .offset(x: -10, y: 8)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
        .uiKitIdentifier("RipulViewContexts.wysiwyg.assistantPanel")
    }

    @ViewBuilder
    private var respondentBadgeButton: some View {
        let hidden = presentation.respondentLabelMode == .hidden
        if !hidden || isDesignMode {
            let label: String = {
                switch presentation.respondentLabelMode {
                case .model: return "Opus 5.5"
                case .custom: return presentation.respondentLabelText ?? "Assistant"
                case .hidden: return "Agent label (hidden)"
                }
            }()
            let glyph: String? = {
                switch presentation.respondentLabelMode {
                case .model: return "✦"
                case .custom: return presentation.respondentLabelIcon
                case .hidden: return nil
                }
            }()
            let tint: Color = {
                switch presentation.respondentLabelMode {
                case .custom:
                    return Color(cssColor: presentation.respondentLabelColor) ?? Color.ripul(.textSecondary)
                case .model:
                    return Color.ripul(.accent)
                case .hidden:
                    return Color.ripul(.textSecondary)
                }
            }()

            Button { onInspect(.respondent) } label: {
                HStack(spacing: 4) {
                    if hidden {
                        Image(systemName: "eye.slash").font(.ripulIcon(size: 10))
                    } else if let glyph, !glyph.isEmpty {
                        Text(glyph).font(.ripul(size: 11, weight: .bold))
                    }
                    Text(label)
                        .font(.ripul(size: 11, weight: .semibold))
                        .lineLimit(1)
                    if presentation.respondentLabelMode == .model {
                        Image(systemName: "chevron.down").font(.ripulIcon(size: 8, weight: .bold))
                    }
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(Color.ripul(.surface)))
                .overlay(
                    Capsule().strokeBorder(
                        tint.opacity(hidden ? 0.35 : 0.45),
                        style: StrokeStyle(lineWidth: 1, dash: hidden ? [3, 2] : [])
                    )
                )
                .opacity(hidden ? 0.42 : 1.0)
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.respondent")
        }
    }

    // MARK: - Welcome Stage

    private var welcomeStageBody: some View {
        var previewPresentation = presentation
        if previewPresentation.welcomePrompts.isEmpty {
            previewPresentation.welcomePrompts = [
                NativeChatWelcomePrompt(id: "sample-1", icon: "fa-calendar", title: "Show my shifts", description: "See your upcoming week at a glance", example: "What shifts do I have this week?"),
                NativeChatWelcomePrompt(id: "sample-2", icon: "fa-clock", title: "Log a shift", description: "Add hours, breaks, and overtime", example: "Add a 9-5 shift today"),
                NativeChatWelcomePrompt(id: "sample-3", icon: "fa-receipt", title: "Add from a payslip", description: "Extract job details from a photo", example: "Add my workplace from this payslip", openImagePicker: true),
            ]
        }

        return ZStack {
            if presentation.hideWelcomeScreen {
                if isDesignMode {
                    Button { onInspect(.welcome) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "eye.slash")
                                .font(.ripulIcon(size: 24))
                            Text("Welcome screen is hidden")
                                .font(.ripul(.headline))
                            Text("Tap to re-enable or edit empty-state text.")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.ripul(.separator), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        )
                        .padding(16)
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack {
                        Spacer()
                        Text(presentation.emptyText ?? "No messages yet")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                NativeChatWelcomeView(
                    presentation: previewPresentation,
                    topInset: 8,
                    bottomInset: 16
                ) { _ in
                    if isDesignMode { onInspect(.welcome) }
                }
                .overlay(alignment: .topTrailing) {
                    if isDesignMode {
                        Button { onInspect(.welcome) } label: {
                            Label("Edit Welcome", systemImage: "slider.horizontal.3")
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.accent))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.ripul(.surface)))
                                .overlay(Capsule().strokeBorder(Color.ripul(.accent).opacity(0.4), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .padding(12)
                        .uiKitIdentifier("RipulViewContexts.wysiwyg.welcome.edit")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Composer Region

    private var composerRegion: some View {
        let isTwoRow = inputConfig.layout != "single"
        let activePlusCount = NativeChatInputConfig.allPlusMenuItemIDs.filter { inputConfig.allowsPlusItem($0) }.count
        let plusVisible = !inputConfig.hideAddButton && activePlusCount > 0
        let historyVisible = !inputConfig.hidePromptHistoryButton
        let contextVisible = !inputConfig.hideContextPickerButton
        let micVisible = !inputConfig.hideMicButton
        let modeVisible = inputConfig.conversationModes
        let noteVisible = !inputConfig.hideNoteButton
        let sendVisible = !inputConfig.hideSendButton

        return VStack(spacing: 6) {
            if isTwoRow {
                VStack(spacing: 8) {
                    composerTextFieldTrigger
                    HStack(spacing: 6) {
                        composerCircleButton(
                            systemImage: "plus",
                            badge: isDesignMode ? "\(activePlusCount)" : nil,
                            visible: plusVisible,
                            size: 36,
                            target: .composerButton(.plus)
                        )
                        composerCircleButton(
                            systemImage: "clock.arrow.circlepath",
                            visible: historyVisible,
                            size: 36,
                            target: .composerButton(.history)
                        )
                        composerCircleButton(
                            systemImage: "text.badge.plus",
                            visible: contextVisible,
                            size: 36,
                            target: .composerButton(.context)
                        )
                        composerCircleButton(
                            systemImage: "mic",
                            visible: micVisible,
                            size: 36,
                            isAccent: true,
                            target: .composerButton(.mic)
                        )
                        Spacer(minLength: 4)
                        if modeVisible || isDesignMode {
                            composerModePill(visible: modeVisible)
                        }
                        composerCircleButton(
                            systemImage: "bubble.left.fill",
                            visible: noteVisible,
                            size: 36,
                            customTint: Color.ripul(system: .systemPurple),
                            target: .composerButton(.note)
                        )
                        composerCircleButton(
                            systemImage: "arrow.up",
                            visible: sendVisible,
                            size: 36,
                            isAccent: true,
                            target: .composerButton(.send)
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .modifier(GlassChatInputBackground(
                    glassStyle: inputConfig.glassStyle ?? "clear",
                    backgroundColor: inputConfig.backgroundColor,
                    borderColor: inputConfig.borderColor
                ))
            } else {
                HStack(spacing: 6) {
                    composerCircleButton(
                        systemImage: "plus",
                        badge: isDesignMode ? "\(activePlusCount)" : nil,
                        visible: plusVisible,
                        size: 36,
                        target: .composerButton(.plus)
                    )
                    HStack(spacing: 4) {
                        composerTextFieldTrigger
                        composerCircleButton(
                            systemImage: "text.badge.plus",
                            visible: contextVisible,
                            size: 32,
                            target: .composerButton(.context)
                        )
                        composerCircleButton(
                            systemImage: "mic",
                            visible: micVisible,
                            size: 32,
                            isAccent: true,
                            target: .composerButton(.mic)
                        )
                        composerCircleButton(
                            systemImage: "bubble.left.fill",
                            visible: noteVisible,
                            size: 32,
                            customTint: Color.ripul(system: .systemPurple),
                            target: .composerButton(.note)
                        )
                        composerCircleButton(
                            systemImage: "arrow.up",
                            visible: sendVisible,
                            size: 32,
                            isAccent: true,
                            target: .composerButton(.send)
                        )
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .modifier(GlassChatInputBackground(
                        glassStyle: inputConfig.glassStyle ?? "clear",
                        backgroundColor: inputConfig.backgroundColor,
                        borderColor: inputConfig.borderColor
                    ))
                    composerCircleButton(
                        systemImage: "clock.arrow.circlepath",
                        visible: historyVisible,
                        size: 36,
                        target: .composerButton(.history)
                    )
                }
            }
        }
        .uiKitIdentifier("RipulViewContexts.wysiwyg.composer")
    }

    private var composerTextFieldTrigger: some View {
        Button { onInspect(.composerShell) } label: {
            HStack {
                Text("Message…")
                    .font(.ripul(.body))
                    .foregroundStyle(.ripul(.textTertiary))
                Spacer()
                if isDesignMode {
                    designTag(inputConfig.layout == "single" ? "Single row" : "Two rows")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("RipulViewContexts.wysiwyg.composerShell")
    }

    @ViewBuilder
    private func composerCircleButton(
        systemImage: String,
        badge: String? = nil,
        visible: Bool,
        size: CGFloat,
        isAccent: Bool = false,
        customTint: Color? = nil,
        target: RipulViewContextWYSIWYGTarget
    ) -> some View {
        if visible || isDesignMode {
            let iconColor: Color = {
                if !visible { return Color.ripul(.textSecondary) }
                if let customTint { return customTint }
                if let configured = Color(cssColor: inputConfig.buttonColor) { return configured }
                return isAccent ? Color.ripul(.accent) : Color.ripul(.text)
            }()
            let fillColor: Color = {
                if !visible { return Color.clear }
                if let configured = Color(cssColor: inputConfig.buttonBackgroundColor) { return configured }
                return Color.ripul(.surface).opacity(0.8)
            }()

            Button { onInspect(target) } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: systemImage)
                        .font(.ripulIcon(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(iconColor)
                        .frame(width: size, height: size)
                        .background(Circle().fill(fillColor))
                        .overlay(
                            Circle().strokeBorder(
                                visible ? Color.ripul(.separator) : Color.ripul(.textTertiary),
                                style: StrokeStyle(lineWidth: 1, dash: visible ? [] : [3, 2])
                            )
                        )
                        .opacity(visible ? 1.0 : 0.34)
                    if !visible {
                        Image(systemName: "eye.slash.fill")
                            .font(.ripulIcon(size: 8))
                            .foregroundStyle(.ripul(.textSecondary))
                            .padding(2)
                            .background(Circle().fill(Color.ripul(.surface)))
                            .offset(x: 3, y: -3)
                    } else if let badge {
                        Text(badge)
                            .font(.ripul(size: 9, weight: .bold))
                            .foregroundStyle(.ripul(.accent))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.ripul(.surface)))
                            .overlay(Capsule().strokeBorder(Color.ripul(.accent).opacity(0.4), lineWidth: 0.75))
                            .offset(x: 4, y: -4)
                    }
                }
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RipulViewContexts.wysiwyg.\(target.id)")
        }
    }

    private func composerModePill(visible: Bool) -> some View {
        Button { onInspect(.composerButton(.conversationModes)) } label: {
            HStack(spacing: 3) {
                Image(systemName: visible ? "person.2" : "eye.slash")
                    .font(.ripulIcon(size: 10, weight: .semibold))
                Text("Agent")
                    .font(.ripul(size: 10, weight: .semibold))
            }
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Capsule().fill(visible ? Color.ripul(.surface) : Color.clear))
            .overlay(
                Capsule().strokeBorder(
                    Color.ripul(.separator),
                    style: StrokeStyle(lineWidth: 1, dash: visible ? [] : [3, 2])
                )
            )
            .opacity(visible ? 1.0 : 0.34)
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("RipulViewContexts.wysiwyg.composerButton.conversationModes")
    }

    // MARK: - Pill Helpers

    @ViewBuilder
    private func wysiwygPill(
        title: String?,
        systemImage: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        if enabled || isDesignMode {
            Button(action: action) {
                HStack(spacing: 3) {
                    Image(systemName: enabled ? systemImage : "eye.slash")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                    if let title {
                        Text(title)
                            .font(.ripul(size: 10, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(enabled ? Color.ripul(.text) : Color.ripul(.textSecondary))
                .padding(.horizontal, title == nil ? 6 : 7)
                .frame(height: 22)
                .background(Capsule().fill(Color.ripul(.surface)))
                .overlay(
                    Capsule().strokeBorder(
                        enabled ? Color.ripul(.separator) : Color.ripul(.textTertiary),
                        style: StrokeStyle(lineWidth: 1, dash: enabled ? [] : [3, 2])
                    )
                )
                .opacity(enabled ? 1.0 : 0.36)
            }
            .buttonStyle(.plain)
        }
    }

    private func wysiwygCutIn(text: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if !enabled {
                    Image(systemName: "eye.slash").font(.ripulIcon(size: 8))
                }
                Text(text)
                    .font(.ripul(size: 10, weight: .medium))
                    .monospacedDigit()
            }
            .foregroundStyle(.ripul(.textTertiary))
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(Capsule().fill(Color.ripul(.surface)))
            .overlay(
                Capsule().strokeBorder(
                    Color.ripul(.separator),
                    style: StrokeStyle(lineWidth: 1, dash: enabled ? [] : [3, 2])
                )
            )
            .opacity(enabled ? 1.0 : 0.36)
        }
        .buttonStyle(.plain)
    }

    private func designTag(_ text: String) -> some View {
        Text(text)
            .font(.ripul(size: 9, weight: .semibold))
            .foregroundStyle(.ripul(.accent))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.ripul(.accent).opacity(0.12)))
    }

    // MARK: - Direct Tap-to-Toggle Actions

    private func toggleBubbleActionOrInspect(_ id: String) {
        if isDesignMode && !isReadOnly {
            let currentlyEnabled = RipulViewContextFeaturesMutator.isBubbleActionEnabled(id, in: features)
            withAnimation(.easeInOut(duration: 0.16)) {
                RipulViewContextFeaturesMutator.setBubbleAction(id, enabled: !currentlyEnabled, in: &features)
            }
        } else {
            onInspect(.bubbleActions)
        }
    }

    private func toggleUserNavOrInspect() {
        if isDesignMode && !isReadOnly {
            let current = (features["userMessageNavigation"] as? Bool) ?? true
            withAnimation(.easeInOut(duration: 0.16)) {
                features["userMessageNavigation"] = !current
            }
        } else {
            onInspect(.userBubble)
        }
    }
}

@available(iOS 16.0, *)
private extension View {
    @ViewBuilder
    func scrollEdgeEffectHiddenIfAvailable() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}
#endif
