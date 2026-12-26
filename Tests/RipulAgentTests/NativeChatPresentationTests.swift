import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI
import RipulThemeKit

@MainActor
final class NativeChatPresentationTests: XCTestCase {
    func testParseFullSiteKeyPresentationPayload() {
        let payload: [String: Any] = [
            "mode": "siteKey",
            "hideToolCalls": true,
            "toolCallExpandable": false,
            "toolCallSummaryMode": "latest",
            "toolCallSummaryLabel": "Ran {count} step{s}",
            "toolCallSummaryPendingLabel": "Working on {pendingCount} step{s}…",
            "showThinkingPanels": false,
            "respondentLabelMode": "custom",
            "respondentLabelText": "wac AI",
            "respondentLabelIcon": "✦",
            "respondentLabelColor": "#753589",
            "agentAvatarImageUrl": "https://acme.example.com/icon.png",
            "chatWindowBackgroundColor": "#FAFAFC",
            "chatAreaBackgroundColor": "#FFFFFF",
            "panelBackgroundColor": "#F3EEFA",
            "userMessageBackgroundColor": "#753589",
            "chatInputBorderColor": "#753589",
            "chatBorderRadius": "14px",
            "hideWelcomeScreen": false,
            "welcomeReady": true,
            "welcomeLogoUrl": "https://acme.example.com/logo.png",
            "welcomeLogoWidth": "120px",
            "welcomeTitle": "How can I help?",
            "welcomeDescription": "Manage shifts and payslips.",
            "emptyText": "Ask anything about your shifts.",
            "welcomeTextColor": "#1E1B24",
            "welcomeBackgroundColor": "#F8F5FC",
            "welcomePromptStyle": "compact",
            "welcomePromptBackgroundColor": "#FFFFFF",
            "welcomePrompts": [
                [
                    "icon": "fa-calendar",
                    "title": "Add a shift",
                    "description": "Log a shift quickly",
                    "example": "Add a 9-5 shift today",
                    "immediateSubmit": true,
                    "openImagePicker": false,
                ],
                [
                    "icon": "fa-receipt",
                    "title": "Scan receipt",
                    "example": "Add this receipt",
                    "openImagePicker": true,
                ],
            ],
        ]

        let parsed = NativeChatPresentationConfig.parse(payload)
        XCTAssertEqual(parsed.mode, "siteKey")
        XCTAssertTrue(parsed.hideToolCalls)
        XCTAssertFalse(parsed.toolCallExpandable)
        XCTAssertTrue(parsed.hidesThinking)
        XCTAssertEqual(parsed.respondentLabelMode, .custom)
        XCTAssertEqual(parsed.respondentLabelText, "wac AI")
        XCTAssertEqual(parsed.respondentLabelIcon, "✦")
        XCTAssertEqual(parsed.respondentLabelColor, "#753589")
        XCTAssertEqual(parsed.effectiveCanvasBackgroundHex, "#FAFAFC")
        XCTAssertEqual(parsed.effectiveWelcomeBackgroundHex, "#F8F5FC")
        XCTAssertEqual(parsed.effectiveUserBubbleBackgroundHex, "#753589")
        XCTAssertEqual(parsed.resolvedCornerRadius, 14)
        XCTAssertTrue(parsed.showsWelcomeScreen)
        XCTAssertEqual(parsed.welcomePromptStyle, .compact)
        XCTAssertEqual(parsed.welcomePrompts.count, 2)
        XCTAssertEqual(parsed.welcomePrompts[0].title, "Add a shift")
        XCTAssertTrue(parsed.welcomePrompts[0].immediateSubmit)
        XCTAssertTrue(parsed.welcomePrompts[1].openImagePicker)
        XCTAssertEqual(parsed.formattedWorkingLabel(total: 2, completed: 1, pending: 1), "Working on 1 steps…")
    }

    func testParsedCSSColorSupportsHexRgbRgbaAndContrastDetection() {
        let wacPurple = ParsedCSSColor.parse("#753589")
        XCTAssertNotNil(wacPurple)
        XCTAssertTrue(wacPurple?.prefersLightText == true)

        let lightLavender = ParsedCSSColor.parse("#F3EEFA")
        XCTAssertNotNil(lightLavender)
        XCTAssertFalse(lightLavender?.prefersLightText == true)

        let translucent = ParsedCSSColor.parse("rgba(117, 53, 137, 0.12)")
        XCTAssertNotNil(translucent)
        XCTAssertEqual(translucent?.alpha ?? 0, 0.12, accuracy: 0.001)
        XCTAssertFalse(translucent?.prefersLightText == true)

        let rgb = ParsedCSSColor.parse("rgb(10, 20, 30)")
        XCTAssertNotNil(rgb)
        XCTAssertTrue(rgb?.prefersLightText == true)

        XCTAssertNil(ParsedCSSColor.parse("not-a-color"))
        XCTAssertNil(ParsedCSSColor.parse(""))
    }

    func testPresentationFilterHidesCompletedToolsAndKeepsTrailingActiveToolGroup() {
        let store = NativeChatMessageStore()
        store.applyBackfill([
            [
                "messageId": "u1",
                "role": "user",
                "content": "Add my shift",
                "timestamp": 1,
            ],
            [
                "messageId": "t1",
                "role": "assistant",
                "method": "get_workplaces",
                "status": "completed",
                "timestamp": 2,
                "toolCall": [
                    "toolName": "get_workplaces",
                    "status": "completed",
                ],
            ],
            [
                "messageId": "a1",
                "role": "assistant",
                "content": "Checking your workplaces…",
                "thinking": "Inspecting workplace list",
                "timestamp": 3,
            ],
            [
                "messageId": "t2",
                "role": "assistant",
                "method": "create_rota",
                "status": "running",
                "timestamp": 4,
                "toolCall": [
                    "toolName": "create_rota",
                    "status": "running",
                ],
            ],
        ], chatId: "wac-chat", loadingState: .ready)

        // Default presentation keeps all rows.
        let defaultRows = NativeChatPresentationFilter.visibleRows(store.rows, presentation: .default)
        XCTAssertEqual(defaultRows.count, store.rows.count)

        // End-user hideToolCalls drops the completed tool group, keeps only the trailing running one.
        var hiddenTools = NativeChatPresentationConfig()
        hiddenTools.hideToolCalls = true
        let filteredWhileWorking = NativeChatPresentationFilter.visibleRows(store.rows, presentation: hiddenTools)
        let toolRowsWhileWorking = filteredWhileWorking.filter {
            if case .toolGroup = $0 { return true }
            return false
        }
        XCTAssertEqual(toolRowsWhileWorking.count, 1)
        if case .toolGroup(let group) = filteredWhileWorking.last {
            XCTAssertTrue(NativeChatPresentationFilter.groupHasActiveTool(group))
        } else {
            XCTFail("Expected trailing active toolGroup to stay visible as working indicator")
        }

        // Once the trailing tool completes, no tool groups remain visible.
        store.applyAdd([
            "messageId": "t2",
            "role": "assistant",
            "method": "create_rota",
            "status": "completed",
            "timestamp": 4,
            "toolCall": [
                "toolName": "create_rota",
                "status": "completed",
            ],
        ])
        let filteredAfterComplete = NativeChatPresentationFilter.visibleRows(store.rows, presentation: hiddenTools)
        let toolRowsAfterComplete = filteredAfterComplete.filter {
            if case .toolGroup = $0 { return true }
            return false
        }
        XCTAssertTrue(toolRowsAfterComplete.isEmpty)
    }

    func testAgentConfigurationDefaultsToNativeRendererWithEscapeHatch() {
        let defaultConfig = AgentConfiguration(baseURL: AgentConfiguration.defaultBaseURL)
        XCTAssertTrue(defaultConfig.useNativeRenderer)

        let webFallback = AgentConfiguration(baseURL: AgentConfiguration.defaultBaseURL, useNativeRenderer: false)
        XCTAssertFalse(webFallback.useNativeRenderer)
    }

    func testWelcomeFontAwesomeMappingFallsBackToSparkles() {
        XCTAssertEqual(NativeChatWelcomeView.sfSymbol(forFontAwesome: "fa-solid fa-calendar"), "calendar")
        XCTAssertEqual(NativeChatWelcomeView.sfSymbol(forFontAwesome: "fa-receipt"), "doc.text")
        XCTAssertEqual(NativeChatWelcomeView.sfSymbol(forFontAwesome: "fa-unknown-icon"), "sparkles")
    }

    func testBubbleActionsAndReadAloudModeParsing() {
        let restricted = NativeChatPresentationConfig.parse([
            "bubbleActions": ["copy", "time"],
            "userMessageNavigation": false,
            "readAloudMode": "quick",
            "showAgentAvatar": false,
            "toolCallSummaryLayout": "list",
            "toolCallSummaryLabel": "{count} Task{s} Completed",
        ])
        XCTAssertTrue(restricted.allowsBubbleAction("copy"))
        XCTAssertTrue(restricted.allowsBubbleAction("TIME"))
        XCTAssertFalse(restricted.allowsBubbleAction("readAloud"))
        XCTAssertFalse(restricted.allowsBubbleAction("reply"))
        XCTAssertFalse(restricted.userMessageNavigation)
        XCTAssertEqual(restricted.readAloudMode, .quick)
        XCTAssertFalse(restricted.showAgentAvatar)
        XCTAssertEqual(restricted.toolCallSummaryLayout, "list")
        XCTAssertEqual(restricted.formattedCompleteToolsLabel(count: 1), "1 Task Completed")
        XCTAssertEqual(restricted.formattedCompleteToolsLabel(count: 3), "3 Tasks Completed")

        let none = NativeChatPresentationConfig.parse([
            "bubbleActions": false,
            "userMessageNavigation": false,
        ])
        XCTAssertFalse(none.hasAnyAssistantBubbleAction)
        XCTAssertFalse(none.hasAnyUserBubbleAction)
    }

    func testChatInputConfigParsingAndPlusMenuFiltering() {
        let config = NativeChatInputConfig.parse([
            "glassStyle": "clear",
            "layout": "single",
            "showQuickCommands": false,
            "hideAddButton": false,
            "hidePromptHistoryButton": true,
            "hideMicButton": true,
            "hideSendButton": false,
            "hideContextPickerButton": true,
            "hideNoteButton": true,
            "imageAttachments": false,
            "plusMenuItems": ["camera", "photos", "files", "newChat"],
            "backgroundColor": "#ffffff",
            "borderColor": "#75358a",
            "buttonColor": "#75358a",
            "buttonBackgroundColor": "#f5f3ff",
        ])
        XCTAssertEqual(config.layout, "single")
        XCTAssertEqual(config.glassStyle, "clear")
        XCTAssertTrue(config.hidePromptHistoryButton)
        XCTAssertTrue(config.hideMicButton)
        XCTAssertTrue(config.hideContextPickerButton)
        XCTAssertTrue(config.hideNoteButton)
        // imageAttachments=false gates camera & photos even if listed in plusMenuItems
        XCTAssertFalse(config.allowsPlusItem("camera"))
        XCTAssertFalse(config.allowsPlusItem("photos"))
        XCTAssertTrue(config.allowsPlusItem("files"))
        XCTAssertTrue(config.allowsPlusItem("newChat"))
        XCTAssertFalse(config.allowsPlusItem("artefact"))
        XCTAssertTrue(config.hasAnyPlusItem)

        // Legacy web chat:send replacement keeps native send button visible,
        // and omits hideContextPickerButton -> hidden by default outside developer/admin contexts.
        let wacLegacy = NativeChatInputConfig.fromViewContextFeatures([
            "hideSendButton": true,
            "chatActionButtons": [
                ["id": "send", "label": "Send", "eventName": "chat:send"]
            ],
        ])
        XCTAssertFalse(wacLegacy.hideSendButton)
        XCTAssertTrue(wacLegacy.hideContextPickerButton)

        // Developer timeline mode shows context picker by default; non-dev contexts can explicitly opt in.
        let devContext = NativeChatInputConfig.fromViewContextFeatures(["timelineMode": "developer"])
        XCTAssertFalse(devContext.hideContextPickerButton)
        let optInContext = NativeChatInputConfig.fromViewContextFeatures([
            "timelineMode": "user",
            "hideContextPickerButton": false,
        ])
        XCTAssertFalse(optInContext.hideContextPickerButton)
    }

    func testViewContextMutatorBubbleActionsPlusMenuAndPresets() {
        var features: [String: Any] = [:]

        // Start default (all on) -> disable Speak ("readAloud")
        XCTAssertTrue(RipulViewContextFeaturesMutator.isBubbleActionEnabled("readAloud", in: features))
        RipulViewContextFeaturesMutator.setBubbleAction("readAloud", enabled: false, in: &features)
        XCTAssertFalse(RipulViewContextFeaturesMutator.isBubbleActionEnabled("readAloud", in: features))
        XCTAssertTrue(RipulViewContextFeaturesMutator.isBubbleActionEnabled("copy", in: features))

        // Re-enable Speak -> collapses back to `true` (all enabled)
        RipulViewContextFeaturesMutator.setBubbleAction("readAloud", enabled: true, in: &features)
        XCTAssertEqual(features["bubbleActions"] as? Bool, true)

        // Turning off Quick Commands in + menu also sets chatInputShowQuickCommands = false
        RipulViewContextFeaturesMutator.setPlusMenuItem("quickCommands", enabled: false, in: &features)
        XCTAssertEqual(features["chatInputShowQuickCommands"] as? Bool, false)
        XCTAssertFalse(RipulViewContextFeaturesMutator.isPlusMenuItemEnabled("quickCommands", in: features))

        // Clean end-user preset configures end-user stream + trimmed composer
        RipulViewContextFeaturesMutator.applyCleanEndUserPreset(to: &features)
        XCTAssertEqual(features["hideToolCalls"] as? Bool, true)
        XCTAssertEqual(features["showThinkingPanels"] as? Bool, false)
        XCTAssertEqual(features["hideNoteButton"] as? Bool, true)
        XCTAssertEqual(features["hideContextPickerButton"] as? Bool, true)
        XCTAssertTrue(RipulViewContextFeaturesMutator.isBubbleActionEnabled("copy", in: features))
        XCTAssertFalse(RipulViewContextFeaturesMutator.isBubbleActionEnabled("readAloud", in: features))

        // CSS hex formatting
        XCTAssertEqual(RipulViewContextFeaturesMutator.cssHexString(red: 1, green: 0, blue: 0.5), "#ff0080")
        XCTAssertEqual(RipulViewContextFeaturesMutator.cssHexString(red: 1, green: 0, blue: 0, alpha: 0.5), "#ff000080")
    }

    @MainActor
    func testSyncToolStripStoreRespectsLatestSummaryMode() {
        let store = NativeToolStripStore()
        let group = NativeChatToolGroup(
            id: "grp-1",
            chatId: "chat-1",
            updatedAt: 100,
            tools: [
                NativeToolStripItem(id: "t1", label: "List workplaces", count: 1, rendererName: nil, symbol: nil, status: "completed"),
                NativeToolStripItem(id: "t2", label: "Fetch shifts", count: 2, rendererName: nil, symbol: nil, status: "running"),
                NativeToolStripItem(id: "t3", label: "Done later", count: 1, rendererName: nil, symbol: nil, status: "completed"),
            ],
            callIdsByToolId: [:],
            taskRuns: [],
            agentComms: [],
            calls: [],
            allCallIds: ["t1", "t2", "t3"]
        )
        NativeChatRowStateRegistry.syncToolStripStore(store, with: group, summaryMode: "latest")
        XCTAssertEqual(store.display?.tools.map(\.id), ["t2"])

        NativeChatRowStateRegistry.syncToolStripStore(store, with: group, summaryMode: "list")
        XCTAssertEqual(store.display?.tools.map(\.id), ["t1", "t2", "t3"])
    }

    func testAgentViewTopClearanceIncludesMastheadTopOffset() {
        let wacMasthead = MastheadConfig(text: nil, imageUrl: "https://example.com/logo.png", height: 56, topOffset: 40)

        // Regular iPhone (safeTop = 47) without top bar: masthead occupies 47+40..47+40+56 (87..143) -> 155pt
        XCTAssertEqual(
            AgentViewTopClearance.scrollerTopInset(
                hostRendersMasthead: false,
                respectsContainerSafeArea: false,
                hasTopBar: false,
                topChromeTop: 47,
                topChromeSafeTop: 47,
                topBarOuterHeight: 52,
                masthead: wacMasthead
            ),
            155
        )

        // iPhone Duo cover screen (safeTop = 0): masthead occupies 40..96 -> 108pt
        XCTAssertEqual(
            AgentViewTopClearance.scrollerTopInset(
                hostRendersMasthead: false,
                respectsContainerSafeArea: false,
                hasTopBar: false,
                topChromeTop: 0,
                topChromeSafeTop: 0,
                topBarOuterHeight: 52,
                masthead: wacMasthead
            ),
            108
        )

        // iPhone Duo open (top pulled beside corner camera: top = 22, safeTop = 82) with small masthead
        let smallMasthead = MastheadConfig(text: "Ask", height: 48, topOffset: 4)
        XCTAssertEqual(
            AgentViewTopClearance.scrollerTopInset(
                hostRendersMasthead: false,
                respectsContainerSafeArea: false,
                hasTopBar: false,
                topChromeTop: 22,
                topChromeSafeTop: 82,
                topBarOuterHeight: 52,
                masthead: smallMasthead
            ),
            86
        )

        // Host renders masthead -> 0
        XCTAssertEqual(
            AgentViewTopClearance.scrollerTopInset(
                hostRendersMasthead: true,
                respectsContainerSafeArea: false,
                hasTopBar: true,
                topChromeTop: 47,
                topChromeSafeTop: 47,
                topBarOuterHeight: 52,
                masthead: wacMasthead
            ),
            0
        )

        // Contained mode (respectsContainerSafeArea = true): only masthead span
        XCTAssertEqual(
            AgentViewTopClearance.scrollerTopInset(
                hostRendersMasthead: false,
                respectsContainerSafeArea: true,
                hasTopBar: false,
                topChromeTop: 47,
                topChromeSafeTop: 47,
                topBarOuterHeight: 52,
                masthead: wacMasthead
            ),
            108
        )
    }

    func testParseFirstPartyStarterPresentationPayloadWithDrillDownIdeas() {
        let payload: [String: Any] = [
            "mode": "siteKey",
            "hideWelcomeScreen": false,
            "welcomeReady": true,
            "welcomePromptStyle": "starter",
            "welcomeEyebrow": "Coding agent",
            "welcomeTitle": "What shall we work on?",
            "welcomeEmphasis": "work on?",
            "welcomePrompts": [
                [
                    "icon": "fa-folder-open",
                    "title": "Explain this project",
                    "description": "What it does and how it is laid out",
                    "example": "Look through this folder and explain what the project does and how it is laid out.",
                ],
                [
                    "icon": "fa-wand-magic-sparkles",
                    "title": "Build a Ripul artefact",
                    "description": "A small tool or page to keep, use and share",
                    "example": "Make me an artefact.",
                    "more": [
                        "title": "What would be useful?",
                        "emphasis": "be useful?",
                        "rows": [
                            [
                                "icon": "fa-calculator",
                                "title": "A calculator",
                                "description": "Quotes, tips, margins",
                                "example": "Make me an artefact: a calculator.",
                            ],
                        ],
                    ],
                ],
            ],
        ]

        let parsed = NativeChatPresentationConfig.parse(payload)
        XCTAssertEqual(parsed.welcomePromptStyle, .starter)
        XCTAssertEqual(parsed.welcomeEyebrow, "Coding agent")
        XCTAssertEqual(parsed.welcomeTitle, "What shall we work on?")
        XCTAssertEqual(parsed.welcomeEmphasis, "work on?")
        XCTAssertTrue(parsed.showsWelcomeScreen)
        XCTAssertEqual(parsed.welcomePrompts.count, 2)
        XCTAssertNil(parsed.welcomePrompts[0].more)
        XCTAssertEqual(parsed.welcomePrompts[1].more?.title, "What would be useful?")
        XCTAssertEqual(parsed.welcomePrompts[1].more?.emphasis, "be useful?")
        XCTAssertEqual(parsed.welcomePrompts[1].more?.rows.count, 1)
        XCTAssertEqual(parsed.welcomePrompts[1].more?.rows[0].title, "A calculator")

        // Starter style requires at least one prompt row to show.
        let emptyStarter = NativeChatPresentationConfig.parse([
            "welcomePromptStyle": "starter",
            "welcomeTitle": "What shall we work on?",
            "welcomePrompts": [],
        ])
        XCTAssertFalse(emptyStarter.showsWelcomeScreen)
    }

    func testRipulCutDotShapeCoversBottomRightArcAndCutsTopLeft() {
        let path = RipulCutDotShape().path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(path.contains(CGPoint(x: 50, y: 50)), "Center should be inside the cut dot")
        XCTAssertTrue(path.contains(CGPoint(x: 50, y: 90)), "Bottom arc should be filled")
        XCTAssertTrue(path.contains(CGPoint(x: 85, y: 55)), "Right arc should be filled")
        XCTAssertFalse(path.contains(CGPoint(x: 20, y: 20)), "Top-left cut corner should be outside")
    }

    func testStarterWebsiteDotRolesMatchWebsitePalette() {
        XCTAssertEqual(NativeChatStarterView.dotRoles, [.accent, .starterCoral, .starterSun, .starterLilac])
        XCTAssertEqual(RipulColorRole.starterCoral.defaultValue.light.reference, "#E2714F")
        XCTAssertEqual(RipulColorRole.starterCoral.defaultValue.dark?.reference, "#F0947A")
        XCTAssertEqual(RipulColorRole.starterSun.defaultValue.light.reference, "#D9A43C")
        XCTAssertEqual(RipulColorRole.starterSun.defaultValue.dark?.reference, "#F1C56F")
        XCTAssertEqual(RipulColorRole.starterLilac.defaultValue.light.reference, "#8D86D6")
        XCTAssertEqual(RipulColorRole.starterLilac.defaultValue.dark?.reference, "#AAA4EE")
    }
}
