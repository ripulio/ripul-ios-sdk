#if os(iOS)
import SwiftUI
import UIKit

/// Every interactive element the user can tap on the WYSIWYG View Context canvas.
enum RipulViewContextWYSIWYGTarget: Identifiable, Hashable {
    enum ComposerButtonKind: String, Hashable {
        case plus
        case history
        case context
        case mic
        case conversationModes
        case note
        case send
    }

    case masthead
    case canvas
    case userBubble
    case thinking
    case toolCalls
    case respondent
    case assistantPanel
    case bubbleActions
    case speak
    case composerShell
    case composerButton(ComposerButtonKind)
    case welcome

    var id: String {
        switch self {
        case .masthead: return "masthead"
        case .canvas: return "canvas"
        case .userBubble: return "userBubble"
        case .thinking: return "thinking"
        case .toolCalls: return "toolCalls"
        case .respondent: return "respondent"
        case .assistantPanel: return "assistantPanel"
        case .bubbleActions: return "bubbleActions"
        case .speak: return "speak"
        case .composerShell: return "composerShell"
        case .composerButton(let kind): return "composerButton.\(kind.rawValue)"
        case .welcome: return "welcome"
        }
    }

    var title: String {
        switch self {
        case .masthead: return "Masthead"
        case .canvas: return "Chat Canvas"
        case .userBubble: return "User Bubble"
        case .thinking: return "Thinking Panel"
        case .toolCalls: return "Tool Lozenges"
        case .respondent: return "Agent Label"
        case .assistantPanel: return "Assistant Panel"
        case .bubbleActions: return "Bubble Action Pills"
        case .speak: return "Speak Pill"
        case .composerShell: return "Chat Composer"
        case .composerButton(let kind):
            switch kind {
            case .plus: return "+ Attachments & Actions"
            case .history: return "Recent Prompts Button"
            case .context: return "Context Picker Button"
            case .mic: return "Microphone Button"
            case .conversationModes: return "Agent / Group Switcher"
            case .note: return "Private Note Button"
            case .send: return "Send Button"
            }
        case .welcome: return "Welcome Screen"
        }
    }
}

// MARK: - Reusable Controls (Colour Picker + Allowlist Toggles)

@available(iOS 16.0, *)
struct RipulCSSColorField: View {
    let title: String
    let key: String
    @Binding var features: [String: Any]

    private var rawHex: String {
        features[key] as? String ?? ""
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: {
                Color(cssColor: rawHex) ?? Color.ripul(.accent)
            },
            set: { newColor in
                let ui = UIColor(newColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
                    features[key] = RipulViewContextFeaturesMutator.cssHexString(
                        red: Double(r),
                        green: Double(g),
                        blue: Double(b),
                        alpha: Double(a)
                    )
                }
            }
        )
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { features[key] as? String ?? "" },
            set: {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                features[key] = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ColorPicker(title, selection: colorBinding, supportsOpacity: true)
                    .font(.ripul(.body))
                if !rawHex.isEmpty {
                    Button("Reset") {
                        features[key] = nil
                    }
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .buttonStyle(.borderless)
                }
            }
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(cssColor: rawHex) ?? Color.ripul(.surface))
                    .overlay(Circle().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                    .frame(width: 18, height: 18)
                TextField("Default (inherit theme)", text: textBinding)
                    .font(.ripul(.caption))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .uiKitIdentifier("RipulViewContexts.color.\(key)")
    }
}

@available(iOS 16.0, *)
struct RipulAllowlistToggleList: View {
    let key: String
    let options: [RipulViewContextField.AllowlistOption]
    @Binding var features: [String: Any]

    private func isEnabled(_ id: String) -> Bool {
        if key == "bubbleActions" {
            return RipulViewContextFeaturesMutator.isBubbleActionEnabled(id, in: features)
        } else if key == "plusMenuItems" {
            return RipulViewContextFeaturesMutator.isPlusMenuItemEnabled(id, in: features)
        }
        return NativeAllowlist.parse(features[key]).allows(id)
    }

    private func setEnabled(_ id: String, _ enabled: Bool) {
        if key == "bubbleActions" {
            RipulViewContextFeaturesMutator.setBubbleAction(id, enabled: enabled, in: &features)
        } else if key == "plusMenuItems" {
            RipulViewContextFeaturesMutator.setPlusMenuItem(id, enabled: enabled, in: &features)
        } else {
            var current: [String]
            switch NativeAllowlist.parse(features[key]) {
            case .all: current = options.map(\.id)
            case .none: current = []
            case .only(let list): current = list
            }
            if enabled {
                if !current.contains(id) { current.append(id) }
            } else {
                current.removeAll { $0.caseInsensitiveCompare(id) == .orderedSame }
            }
            features[key] = current.isEmpty ? false : current
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button("All") { features[key] = true }
                .font(.ripul(.caption, weight: .semibold))
                .buttonStyle(.bordered)
            Button("None") { features[key] = false }
                .font(.ripul(.caption, weight: .semibold))
                .buttonStyle(.bordered)
            Button("Default") { features[key] = nil }
                .font(.ripul(.caption, weight: .semibold))
                .buttonStyle(.bordered)
            Spacer()
        }
        ForEach(options) { option in
            Toggle(isOn: Binding(
                get: { isEnabled(option.id) },
                set: { setEnabled(option.id, $0) }
            )) {
                Label(option.title, systemImage: option.systemImage)
                    .font(.ripul(.body))
            }
            .uiKitIdentifier("RipulViewContexts.\(key).\(option.id)")
        }
    }
}

// MARK: - Focused WYSIWYG Element Inspector Sheet

@available(iOS 16.0, *)
struct RipulViewContextInspectorSheet: View {
    let target: RipulViewContextWYSIWYGTarget
    let isReadOnly: Bool
    @Binding var features: [String: Any]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if isReadOnly {
                    Section {
                        Label("System view contexts are read-only.", systemImage: "lock")
                            .font(.ripul(.footnote))
                            .foregroundStyle(.ripul(.textSecondary))
                    }.ripulThemedListRows()
                }
                Group {
                    inspectorContent
                }
                .disabled(isReadOnly)
            }
            .ripulThemedList()
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .ripulSheet(.form, detents: [.medium, .large])
        .uiKitIdentifier("RipulViewContexts.inspector.\(target.id)")
    }

    @ViewBuilder
    private var inspectorContent: some View {
        switch target {
        case .masthead:
            mastheadInspector
        case .canvas:
            canvasInspector
        case .userBubble:
            userBubbleInspector
        case .thinking:
            thinkingInspector
        case .toolCalls:
            toolCallsInspector
        case .respondent:
            respondentInspector
        case .assistantPanel:
            assistantPanelInspector
        case .bubbleActions:
            bubbleActionsInspector
        case .speak:
            speakInspector
        case .composerShell:
            composerShellInspector
        case .composerButton(let kind):
            composerButtonInspector(kind)
        case .welcome:
            welcomeInspector
        }
    }

    // MARK: - Bindings

    private func boolBinding(_ key: String, default defaultValue: Bool) -> Binding<Bool> {
        Binding(
            get: { (features[key] as? Bool) ?? defaultValue },
            set: { features[key] = $0 }
        )
    }

    private func invertedBoolBinding(_ key: String, defaultVisible: Bool = true) -> Binding<Bool> {
        Binding(
            get: { !((features[key] as? Bool) ?? !defaultVisible) },
            set: { features[key] = !$0 }
        )
    }

    private func stringBinding(_ key: String, default defaultValue: String = "") -> Binding<String> {
        Binding(
            get: { features[key] as? String ?? defaultValue },
            set: {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                features[key] = trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private func numberBinding(_ key: String, default defaultValue: Double) -> Binding<Double> {
        Binding(
            get: { (features[key] as? NSNumber)?.doubleValue ?? defaultValue },
            set: { features[key] = $0 }
        )
    }

    // MARK: - Section Views

    @ViewBuilder
    private var mastheadInspector: some View {
        let hasMasthead = MastheadConfig.fromViewContextFeatures(features) != nil
        Section {
            Toggle("Show masthead", isOn: Binding(
                get: { hasMasthead },
                set: { show in
                    if show {
                        if (features["mastheadText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
                           (features["mastheadImageUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                            features["mastheadText"] = "Assistant"
                        }
                    } else {
                        features["mastheadText"] = nil
                        features["mastheadImageUrl"] = nil
                    }
                }
            ))
            TextField("Masthead title text", text: stringBinding("mastheadText"))
            TextField("Logo image URL", text: stringBinding("mastheadImageUrl"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Logo width (e.g. 140px)", text: stringBinding("mastheadImageWidth"))
                .textInputAutocapitalization(.never)
        } header: { RipulSectionHeader { Text("Content") } }.ripulThemedListRows()

        Section {
            RipulPicker("Glass style", selection: stringBinding("mastheadGlassStyle")) {
                Text("Clear (default)").tag("")
                Text("Regular").tag("regular")
                Text("Clear").tag("clear")
                Text("None (solid)").tag("identity")
            }
            RipulCSSColorField(title: "Background colour", key: "mastheadBackgroundColor", features: $features)
            RipulCSSColorField(title: "Text colour", key: "mastheadTextColor", features: $features)
            Stepper("Height: \(Int((features["mastheadHeight"] as? NSNumber)?.doubleValue ?? 48)) pt",
                    value: numberBinding("mastheadHeight", default: 48), in: 32...96, step: 4)
            Stepper("Top offset: \(Int((features["mastheadTopOffset"] as? NSNumber)?.doubleValue ?? 0)) pt",
                    value: numberBinding("mastheadTopOffset", default: 0), in: 0...80, step: 4)
        } header: { RipulSectionHeader { Text("Appearance") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private var canvasInspector: some View {
        let currentRadius = NativeChatPresentationConfig.fromViewContextFeatures(features).resolvedCornerRadius ?? 12
        Section {
            RipulCSSColorField(title: "Chat window background", key: "chatWindowBackgroundColor", features: $features)
            RipulCSSColorField(title: "Chat area background", key: "chatAreaBackgroundColor", features: $features)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Corner radius")
                    Spacer()
                    Text("\(Int(currentRadius)) px")
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Slider(value: Binding(
                    get: { Double(currentRadius) },
                    set: { features["chatBorderRadius"] = "\(Int($0.rounded()))px" }
                ), in: 0...28, step: 2)
            }
        } header: { RipulSectionHeader { Text("Canvas & shape") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private var userBubbleInspector: some View {
        Section {
            RipulCSSColorField(title: "User bubble background", key: "userMessageBackgroundColor", features: $features)
            Toggle("Show ↑/↓ message jump arrows", isOn: boolBinding("userMessageNavigation", default: true))
        } header: { RipulSectionHeader { Text("User message bubble") } }.ripulThemedListRows()

        Section {
            RipulAllowlistToggleList(
                key: "bubbleActions",
                options: RipulViewContextField.bubbleActionOptions.filter { ["copy", "reply", "time"].contains($0.id) },
                features: $features
            )
        } header: { RipulSectionHeader { Text("Tap-revealed pills") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private var thinkingInspector: some View {
        let hideTools = (features["hideToolCalls"] as? Bool) == true
        Section {
            Toggle("Show thinking panels", isOn: boolBinding("showThinkingPanels", default: true))
                .disabled(hideTools)
        } header: { RipulSectionHeader { Text("Thinking") } } footer: {
            if hideTools {
                RipulSectionFooter {
                    Text("Thinking panels are also hidden while \"Hide tool calls\" is turned on.")
                }
            }
        }.ripulThemedListRows()
    }

    @ViewBuilder
    private var toolCallsInspector: some View {
        let hidden = (features["hideToolCalls"] as? Bool) == true
        Section {
            Toggle("Show tool lozenges", isOn: Binding(
                get: { !hidden },
                set: { features["hideToolCalls"] = !$0 }
            ))
            if !hidden {
                RipulPicker("Which tools to show", selection: Binding(
                    get: { features["toolCallSummaryMode"] as? String ?? "list" },
                    set: { features["toolCallSummaryMode"] = $0 }
                )) {
                    Text("All tool calls").tag("list")
                    Text("Latest / active only").tag("latest")
                }
                RipulPicker("Layout style", selection: Binding(
                    get: { features["toolCallSummaryLayout"] as? String ?? "chips" },
                    set: { features["toolCallSummaryLayout"] = $0 }
                )) {
                    Text("Horizontal lozenges (chips)").tag("chips")
                    Text("Vertical summary list").tag("list")
                }
                Toggle("Allow tapping to inspect details", isOn: boolBinding("toolCallExpandable", default: true))
            }
        } header: { RipulSectionHeader { Text("Visibility & layout") } } footer: {
            RipulSectionFooter {
                Text(hidden
                     ? "Visitors see only a subtle spinner while the agent works; completed tool calls stay hidden."
                     : "Tool calls stay visible inline between assistant turns.")
            }
        }.ripulThemedListRows()

        Section {
            TextField("Working label (e.g. Working on {pendingCount} step{s}…)", text: stringBinding("toolCallSummaryPendingLabel"))
            TextField("Completed label (e.g. {count} Task{s} Completed)", text: stringBinding("toolCallSummaryLabel"))
        } header: { RipulSectionHeader { Text("Labels") } } footer: {
            RipulSectionFooter {
                Text("Placeholders: {count}, {completedCount}, {pendingCount}, {s}.")
            }
        }.ripulThemedListRows()
    }

    @ViewBuilder
    private var respondentInspector: some View {
        let mode = features["respondentLabelMode"] as? String ?? "model"
        Section {
            RipulPicker("Label mode", selection: Binding(
                get: { mode },
                set: { features["respondentLabelMode"] = $0 }
            )) {
                Text("Model name & metadata").tag("model")
                Text("Custom label (no metadata)").tag("custom")
                Text("Hidden").tag("hidden")
            }
            if mode == "custom" {
                TextField("Custom label (e.g. wac agent)", text: stringBinding("respondentLabelText"))
                TextField("Optional glyph (e.g. ✦)", text: stringBinding("respondentLabelIcon"))
                RipulCSSColorField(title: "Badge colour", key: "respondentLabelColor", features: $features)
            }
        } header: { RipulSectionHeader { Text("Who answered") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private var assistantPanelInspector: some View {
        Section {
            RipulCSSColorField(title: "Assistant panel background", key: "panelBackgroundColor", features: $features)
            Toggle("Show agent avatar", isOn: boolBinding("showAgentAvatar", default: true))
            TextField("Agent avatar image URL", text: stringBinding("agentAvatarImageUrl"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: { RipulSectionHeader { Text("Assistant card") } }.ripulThemedListRows()

        Section {
            RipulAllowlistToggleList(
                key: "bubbleActions",
                options: RipulViewContextField.bubbleActionOptions,
                features: $features
            )
        } header: { RipulSectionHeader { Text("Tap-revealed action pills") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private var bubbleActionsInspector: some View {
        Section {
            RipulAllowlistToggleList(
                key: "bubbleActions",
                options: RipulViewContextField.bubbleActionOptions,
                features: $features
            )
        } header: { RipulSectionHeader { Text("Bubble action pills") } } footer: {
            RipulSectionFooter {
                Text("Turning every pill off disables tap-to-reveal on chat bubbles.")
            }
        }.ripulThemedListRows()
    }

    @ViewBuilder
    private var speakInspector: some View {
        Section {
            Toggle("Show Speak pill on bubbles", isOn: Binding(
                get: { RipulViewContextFeaturesMutator.isBubbleActionEnabled("readAloud", in: features) },
                set: { RipulViewContextFeaturesMutator.setBubbleAction("readAloud", enabled: $0, in: &features) }
            ))
            RipulPicker("Tap behaviour", selection: Binding(
                get: { features["readAloudMode"] as? String ?? "menu" },
                set: { features["readAloudMode"] = $0 }
            )) {
                Text("Menu (Quick / Detailed)").tag("menu")
                Text("1-tap Quick overview").tag("quick")
                Text("1-tap Detailed read aloud").tag("detailed")
            }
        } header: { RipulSectionHeader { Text("Read aloud") } } footer: {
            RipulSectionFooter {
                Text("Speak is also gated by the site's Voice Profile (readAloudEnabled).")
            }
        }.ripulThemedListRows()
    }

    @ViewBuilder
    private var composerShellInspector: some View {
        Section {
            RipulPicker("Layout", selection: Binding(
                get: { features["chatInputLayout"] as? String ?? "twoRow" },
                set: { features["chatInputLayout"] = $0 }
            )) {
                Text("Two rows (buttons below)").tag("twoRow")
                Text("Single row").tag("single")
            }
            RipulPicker("Glass style", selection: stringBinding("chatInputGlassStyle")) {
                Text("Adaptive default").tag("")
                Text("Regular glass").tag("regular")
                Text("Clear glass").tag("clear")
                Text("Solid (no glass)").tag("identity")
            }
        } header: { RipulSectionHeader { Text("Layout & glass") } }.ripulThemedListRows()

        Section {
            RipulCSSColorField(title: "Composer background", key: "chatInputBackgroundColor", features: $features)
            RipulCSSColorField(title: "Composer border", key: "chatInputBorderColor", features: $features)
            RipulCSSColorField(title: "Button icon colour", key: "chatButtonColor", features: $features)
            RipulCSSColorField(title: "Button fill colour", key: "chatButtonBackgroundColor", features: $features)
        } header: { RipulSectionHeader { Text("Colours") } }.ripulThemedListRows()
    }

    @ViewBuilder
    private func composerButtonInspector(_ kind: RipulViewContextWYSIWYGTarget.ComposerButtonKind) -> some View {
        switch kind {
        case .plus:
            Section {
                Toggle("Show + button", isOn: invertedBoolBinding("hideAddButton"))
            } header: { RipulSectionHeader { Text("+ button") } }.ripulThemedListRows()

            Section {
                RipulAllowlistToggleList(
                    key: "plusMenuItems",
                    options: RipulViewContextField.plusMenuOptions,
                    features: $features
                )
            } header: { RipulSectionHeader { Text("Items inside the + menu") } } footer: {
                RipulSectionFooter {
                    Text("Turning off every item also hides the + button.")
                }
            }.ripulThemedListRows()

        case .history:
            Section {
                Toggle("Show Recent Prompts button", isOn: invertedBoolBinding("hidePromptHistoryButton"))
            } footer: {
                RipulSectionFooter { Text("Clock icon that opens previously sent prompts.") }
            }.ripulThemedListRows()

        case .context:
            let timelineMode = (features["timelineMode"] as? String)?.lowercased()
            let isDeveloperContext = timelineMode == "developer" || timelineMode == "admin"
            Section {
                Toggle(
                    "Show Context Picker button",
                    isOn: invertedBoolBinding("hideContextPickerButton", defaultVisible: isDeveloperContext)
                )
            } footer: {
                RipulSectionFooter {
                    Text("Lets users attach app screen or element context (Current screen, Selected element). Hidden by default outside developer mode; always available in developer mode.")
                }
            }.ripulThemedListRows()

        case .mic:
            Section {
                Toggle("Show Microphone button", isOn: invertedBoolBinding("hideMicButton"))
            } footer: {
                RipulSectionFooter { Text("Controls dictation & voice mode entry. Also gated by the site's Voice Profile (voiceEnabled).") }
            }.ripulThemedListRows()

        case .conversationModes:
            Section {
                Toggle("Show Agent / Group mode switcher", isOn: boolBinding("conversationModes", default: false))
            } footer: {
                RipulSectionFooter { Text("Off by default for embedded audiences so visitors cannot mute the agent.") }
            }.ripulThemedListRows()

        case .note:
            Section {
                Toggle("Show Private Note button", isOn: invertedBoolBinding("hideNoteButton"))
            } footer: {
                RipulSectionFooter { Text("Purple bubble next to Send that posts a human note without waking the agent.") }
            }.ripulThemedListRows()

        case .send:
            let buttons = features["chatActionButtons"] as? [[String: Any]] ?? []
            let hasWebSend = buttons.contains { ($0["eventName"] as? String) == "chat:send" }
            Section {
                Toggle("Show Send button", isOn: invertedBoolBinding("hideSendButton"))
            } footer: {
                RipulSectionFooter {
                    if hasWebSend {
                        Text("Note: this context defines a web-only chat:send action button, so native iOS keeps its Send button visible.")
                    } else {
                        Text("Hiding Send removes the submit arrow from the composer.")
                    }
                }
            }.ripulThemedListRows()
        }
    }

    @ViewBuilder
    private var welcomeInspector: some View {
        Section {
            Toggle("Show welcome screen", isOn: invertedBoolBinding("hideWelcomeScreen"))
            TextField("Title", text: stringBinding("welcomeTitle"))
            TextField("Description", text: stringBinding("welcomeDescription"), axis: .vertical)
            TextField("Empty state fallback text", text: stringBinding("emptyText"))
            TextField("Prompt collection ID", text: stringBinding("promptCollectionId"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: { RipulSectionHeader { Text("Copy & prompts") } }.ripulThemedListRows()

        Section {
            TextField("Logo image URL", text: stringBinding("welcomeLogoUrl"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Logo width (e.g. 180px)", text: stringBinding("welcomeLogoWidth"))
                .textInputAutocapitalization(.never)
            RipulPicker("Prompt style", selection: Binding(
                get: { features["welcomePromptStyle"] as? String ?? "cards" },
                set: { features["welcomePromptStyle"] = $0 }
            )) {
                Text("Cards").tag("cards")
                Text("Compact rows").tag("compact")
            }
            RipulCSSColorField(title: "Welcome background", key: "welcomeBackgroundColor", features: $features)
            RipulCSSColorField(title: "Welcome text colour", key: "welcomeTextColor", features: $features)
            RipulCSSColorField(title: "Prompt card background", key: "welcomePromptBackgroundColor", features: $features)
        } header: { RipulSectionHeader { Text("Branding") } }.ripulThemedListRows()
    }
}
#endif
