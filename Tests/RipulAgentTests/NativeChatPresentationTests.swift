import XCTest
@testable import RipulAgent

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
            "agentAvatarImageUrl": "https://wac.rocks/icon.png",
            "chatWindowBackgroundColor": "#FAFAFC",
            "chatAreaBackgroundColor": "#FFFFFF",
            "panelBackgroundColor": "#F3EEFA",
            "userMessageBackgroundColor": "#753589",
            "chatInputBorderColor": "#753589",
            "chatBorderRadius": "14px",
            "hideWelcomeScreen": false,
            "welcomeReady": true,
            "welcomeLogoUrl": "https://wac.rocks/logo.png",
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
}
