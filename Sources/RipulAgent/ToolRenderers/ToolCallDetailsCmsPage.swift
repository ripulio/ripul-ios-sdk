import Foundation

/// Canonical `tool_call_details` CMS page definition bundled inside `ripul-ios-sdk`
/// so standalone/OSS hosts, offline sessions, previews, and tests render through the
/// exact same `CmsPageView` + `CmsRichListBlock` + `CmsPrimitives` pipeline as the
/// live `ripul-app` CMS site (`cms_je7w1zilnjfk`).
///
/// Kept in 1:1 sync with `shared/tool-call-details-cms-page.json` (verified by unit test).
enum ToolCallDetailsCmsPage {
    static let pageSlug = "tool_call_details"

    static let json: String = #"""
{
  "id": "page_tool_call_details",
  "slug": "tool_call_details",
  "title": "Tool calls",
  "documentTitle": "Tool calls · Ripul",
  "hideShell": true,
  "bodyType": "blocks",
  "body": "",
  "blocks": {
    "layout": "list",
    "items": [
      {
        "id": "block_tool_call_rows",
        "slug": "tool_call_rows",
        "name": "Tool Call Details",
        "type": "richList",
        "props": {
          "querySlug": "host:tool_call_rows",
          "rowKey": "id",
          "scroll": "page",
          "surface": "card",
          "density": "adaptive",
          "rowPadding": "none",
          "showSeparators": false,
          "emptyText": "No tool calls to display.",
          "testId": "ToolCallDetails.list",
          "grouping": {
            "sectionColumn": "callId",
            "sectionHeaderHidden": true
          },
          "row": {
            "title": { "textColumn": "title" },
            "trailing": { "textColumn": "statusText" },
            "layout": {
              "kind": "stack",
              "gap": "none",
              "padding": { "x": "lg", "y": "xs" },
              "children": [
                {
                  "id": "callHeader",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "callHeader" },
                  "gap": "sm",
                  "children": [
                    {
                      "kind": "row",
                      "align": "center",
                      "gap": "sm",
                      "padding": { "y": "xs" },
                      "tap": { "open": { "host": "toolCalls.toggle", "params": { "callId": "{callId}" } } },
                      "accessibilityValue": "{expandedState}",
                      "testId": "ToolCallDetails.toggle.{callId}",
                      "children": [
                        {
                          "kind": "icon",
                          "sf": "chevron.right",
                          "material": "chevron_right",
                          "size": 12,
                          "color": "mutedText",
                          "rotate": { "when": { "column": "isExpanded", "equals": "true" }, "degrees": 90, "otherwise": 0 },
                          "hidden": true
                        },
                        {
                          "kind": "stack",
                          "width": "fill",
                          "gap": "xs",
                          "children": [
                            {
                              "kind": "row",
                              "align": "center",
                              "gap": "xs",
                              "children": [
                                { "kind": "text", "text": "{eyebrow}", "style": "caption2", "weight": "semibold", "color": "mutedText", "width": "fill", "lines": 1 },
                                { "kind": "spinner", "when": { "column": "isRunning", "equals": "true" }, "size": "small", "color": "warning" },
                                { "kind": "badge", "text": "{statusText}", "color": "{statusColor}", "look": "tinted", "sf": "{statusSf}", "material": "{statusMaterial}", "testId": "ToolCallDetails.status" }
                              ]
                            },
                            {
                              "kind": "row",
                              "align": "top",
                              "gap": "sm",
                              "children": [
                                {
                                  "kind": "row",
                                  "width": 30,
                                  "height": 30,
                                  "align": "center",
                                  "background": "surfaceMuted",
                                  "radius": "sm",
                                  "padding": "xs",
                                  "hidden": true,
                                  "children": [
                                    { "kind": "spacer" },
                                    { "kind": "icon", "sf": "{iconSf}", "material": "{iconMaterial}", "size": 14, "color": "{iconColor}" },
                                    { "kind": "spacer" }
                                  ]
                                },
                                {
                                  "kind": "stack",
                                  "width": "fill",
                                  "gap": "xxs",
                                  "children": [
                                    { "kind": "text", "text": "{title}", "style": "subheadline", "weight": "semibold", "lines": 2, "testId": "ToolCallDetails.summary.{callId}" },
                                    { "kind": "text", "text": "{executionContext}", "style": "caption2", "color": "mutedText", "lines": 2, "testId": "ToolCallDetails.executionContext.{callId}" },
                                    { "kind": "text", "when": { "column": "subtitleIsCode", "equals": "true" }, "text": "{subtitle}", "style": "caption", "fontFamily": "code", "color": "mutedText", "lines": 2, "testId": "ToolCallDetails.subtitle.{callId}" },
                                    { "kind": "text", "when": { "column": "subtitleIsCode", "equals": "false" }, "text": "{subtitle}", "style": "caption", "color": "mutedText", "lines": 2, "testId": "ToolCallDetails.subtitle.{callId}" }
                                  ]
                                }
                              ]
                            }
                          ]
                        }
                      ]
                    },
                    { "kind": "divider", "when": { "column": "isExpanded", "equals": "true" } }
                  ]
                },
                {
                  "id": "actionButton",
                  "kind": "row",
                  "when": { "column": "rowKind", "equals": "actionButton" },
                  "align": "center",
                  "gap": "xs",
                  "width": "fill",
                  "minHeight": 38,
                  "padding": { "x": "md", "y": "sm" },
                  "background": "{color}",
                  "backgroundOpacity": 0.14,
                  "radius": "md",
                  "disabled": { "column": "disabled", "equals": "true" },
                  "tap": { "open": { "host": "toolCalls.action", "params": { "action": "{hostAction}", "callId": "{callId}", "key": "{actionKey}", "target": "{actionTarget}", "url": "{actionUrl}", "value": "{actionValue}" } } },
                  "testId": "{testId}",
                  "children": [
                    { "kind": "spacer" },
                    { "kind": "icon", "sf": "{iconSf}", "material": "{iconMaterial}", "size": 14, "color": "{color}" },
                    { "kind": "text", "text": "{title}", "style": "subheadline", "weight": "semibold", "color": "{color}", "lines": 1 },
                    { "kind": "spacer" }
                  ]
                },
                {
                  "id": "banner",
                  "kind": "row",
                  "when": { "column": "rowKind", "equals": "banner" },
                  "align": "top",
                  "gap": "sm",
                  "padding": "md",
                  "background": "{color}",
                  "backgroundOpacity": 0.09,
                  "border": "{color}",
                  "borderOpacity": 0.25,
                  "radius": "md",
                  "children": [
                    { "kind": "spinner", "when": { "column": "isRunning", "equals": "true" }, "size": "small", "color": "{color}" },
                    { "kind": "icon", "when": { "column": "isRunning", "equals": "false" }, "sf": "{iconSf}", "material": "{iconMaterial}", "size": 16, "color": "{color}" },
                    {
                      "kind": "stack",
                      "width": "fill",
                      "gap": "xxs",
                      "children": [
                        { "kind": "text", "text": "{title}", "style": "subheadline", "weight": "semibold", "color": "{titleColor}", "selectable": true, "testId": "{testId}" },
                        { "kind": "text", "text": "{subtitle}", "style": "caption", "color": "mutedText", "selectable": true }
                      ]
                    },
                    { "kind": "badge", "text": "{badgeText}", "color": "{badgeColor}", "look": "tinted" }
                  ]
                },
                {
                  "id": "entityHeader",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "entityHeader" },
                  "gap": "xs",
                  "testId": "{testId}",
                  "children": [
                    {
                      "kind": "row",
                      "align": "center",
                      "gap": "sm",
                      "children": [
                        {
                          "kind": "row",
                          "when": { "column": "hasGlyph", "equals": "true" },
                          "width": 36,
                          "height": 36,
                          "align": "center",
                          "background": "{glyphColor}",
                          "backgroundOpacity": 0.14,
                          "radius": "full",
                          "children": [
                            { "kind": "spacer" },
                            { "kind": "text", "text": "{glyphText}", "style": "subheadline", "weight": "semibold", "color": "{glyphColor}" },
                            { "kind": "spacer" }
                          ]
                        },
                        { "kind": "icon", "when": { "column": "hasIcon", "equals": "true" }, "sf": "{iconSf}", "material": "{iconMaterial}", "size": 18, "color": "{iconColor}" },
                        { "kind": "badge", "when": { "column": "hasPill", "equals": "true" }, "text": "{pillText}", "color": "{pillColor}", "look": "filled", "fontFamily": "code" },
                        {
                          "kind": "stack",
                          "width": "fill",
                          "gap": "xxs",
                          "children": [
                            { "kind": "text", "text": "{eyebrow}", "style": "caption", "color": "mutedText" },
                            { "kind": "text", "when": { "column": "hasUrl", "equals": "true" }, "text": "{title}", "style": "headline", "selectable": true, "underline": true, "color": "primary", "tap": { "open": { "host": "toolCalls.openUrl", "params": { "url": "{url}" } } } },
                            { "kind": "text", "when": { "column": "hasUrl", "equals": "false" }, "text": "{title}", "style": "headline", "selectable": true, "color": "{titleColor}" },
                            { "kind": "text", "when": { "column": "subtitleIsCode", "equals": "true" }, "text": "{subtitle}", "style": "caption", "fontFamily": "code", "color": "mutedText", "selectable": true },
                            { "kind": "text", "when": { "column": "subtitleIsCode", "equals": "false" }, "text": "{subtitle}", "style": "caption", "color": "mutedText", "selectable": true }
                          ]
                        }
                      ]
                    },
                    {
                      "kind": "row",
                      "wrap": true,
                      "gap": "xs",
                      "rowGap": "xs",
                      "children": [
                        {
                          "kind": "repeat",
                          "fromColumn": "badges",
                          "key": "id",
                          "max": 8,
                          "child": {
                            "kind": "badge",
                            "text": "{text}",
                            "color": "{color}",
                            "look": "tinted",
                            "sf": "{sf}",
                            "material": "{material}"
                          }
                        }
                      ]
                    }
                  ]
                },
                {
                  "id": "searchToolbar",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "searchToolbar" },
                  "gap": "sm",
                  "children": [
                    {
                      "kind": "row",
                      "align": "center",
                      "gap": "sm",
                      "children": [
                        { "kind": "icon", "sf": "{iconSf}", "material": "{iconMaterial}", "size": 15, "color": "mutedText" },
                        { "kind": "text", "text": "{title}", "style": "headline", "width": "fill" },
                        {
                          "kind": "row",
                          "when": { "column": "hasSort", "equals": "true" },
                          "gap": "xs",
                          "align": "center",
                          "width": "fit",
                          "testId": "{sortTestId}",
                          "menu": [
                            { "id": "newest", "label": "Newest first", "sf": "arrow.down", "material": "arrow_downward", "checked": { "column": "newestFirst", "equals": "true" }, "action": { "open": { "host": "toolCalls.setOrder", "params": { "callId": "{callId}", "newestFirst": "true" } } } },
                            { "id": "oldest", "label": "Oldest first", "sf": "arrow.up", "material": "arrow_upward", "checked": { "column": "newestFirst", "equals": "false" }, "action": { "open": { "host": "toolCalls.setOrder", "params": { "callId": "{callId}", "newestFirst": "false" } } } }
                          ],
                          "children": [
                            { "kind": "icon", "sf": "arrow.up.arrow.down", "material": "swap_vert", "size": 12, "color": "primary" },
                            { "kind": "text", "text": "{orderLabel}", "style": "caption", "color": "primary" }
                          ]
                        },
                        {
                          "kind": "row",
                          "when": { "column": "hasCopy", "equals": "true" },
                          "gap": "xs",
                          "align": "center",
                          "width": "fit",
                          "disabled": { "column": "copyDisabled", "equals": "true" },
                          "tap": { "open": { "host": "toolCalls.copy", "params": { "callId": "{callId}", "key": "{copyKey}" } } },
                          "testId": "{copyTestId}",
                          "children": [
                            { "kind": "icon", "sf": "{copyIconSf}", "material": "{copyIconMaterial}", "size": 12, "color": "primary" },
                            { "kind": "text", "text": "{copyLabel}", "style": "caption", "color": "primary" }
                          ]
                        }
                      ]
                    },
                    { "kind": "text", "text": "{summaryText}", "style": "caption", "color": "mutedText", "testId": "{summaryTestId}" },
                    {
                      "kind": "searchField",
                      "placeholder": "{placeholder}",
                      "valueColumn": "searchQuery",
                      "testId": "{searchTestId}",
                      "onChange": { "open": { "host": "toolCalls.setSearch", "params": { "callId": "{callId}", "query": "{value}" } } }
                    },
                    {
                      "kind": "row",
                      "wrap": true,
                      "gap": "xs",
                      "rowGap": "xs",
                      "children": [
                        {
                          "kind": "repeat",
                          "fromColumn": "filters",
                          "key": "id",
                          "max": 8,
                          "child": {
                            "kind": "row",
                            "width": "fit",
                            "gap": "xs",
                            "align": "center",
                            "padding": { "x": "md", "y": "xs" },
                            "background": "{bgColor}",
                            "backgroundOpacity": 0.14,
                            "border": "{borderColor}",
                            "borderOpacity": 0.45,
                            "radius": "full",
                            "testId": "{testId}",
                            "tap": { "open": { "host": "toolCalls.setFilter", "params": { "callId": "{callId}", "filter": "{value}" } } },
                            "children": [
                              { "kind": "text", "text": "{label}", "style": "caption", "weight": "semibold", "color": "{textColor}" },
                              { "kind": "text", "text": "{count}", "style": "caption", "color": "{textColor}", "monospacedDigits": true, "opacity": 0.8 }
                            ]
                          }
                        }
                      ]
                    },
                    { "kind": "text", "text": "{matchText}", "style": "caption", "color": "mutedText", "testId": "{matchTestId}" }
                  ]
                },
                {
                  "id": "markdownSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "markdown" },
                  "gap": "xs",
                  "children": [
                    { "kind": "text", "text": "{title}", "style": "headline" },
                    { "kind": "markdown", "when": { "column": "foldMode", "equals": "short" }, "column": "content", "collapsedHeight": 132, "copyable": true, "testId": "{testId}" },
                    { "kind": "markdown", "when": { "column": "foldMode", "equals": "tall" }, "column": "content", "collapsedHeight": 320, "copyable": true, "testId": "{testId}" },
                    { "kind": "markdown", "when": { "column": "foldMode", "equals": "none" }, "column": "content", "copyable": true, "testId": "{testId}" }
                  ]
                },
                {
                  "id": "codeSection",
                  "kind": "code",
                  "when": { "column": "rowKind", "equals": "code" },
                  "column": "code",
                  "title": "{title}",
                  "language": "{language}",
                  "filePathColumn": "filePath",
                  "numbered": { "column": "numbered", "equals": "true" },
                  "firstLineColumn": "firstLine",
                  "readLineNumbers": { "column": "readLineNumbers", "equals": "true" },
                  "compact": { "column": "compact", "equals": "true" },
                  "commandBreakLinesColumn": "commandBreakLines",
                  "commandPipeLinesColumn": "commandPipeLines",
                  "testId": "{testId}"
                },
                {
                  "id": "diffSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "diff" },
                  "gap": "xs",
                  "children": [
                    {
                      "kind": "row",
                      "align": "center",
                      "gap": "xs",
                      "children": [
                        { "kind": "text", "text": "{title}", "style": "headline", "width": "fill" },
                        { "kind": "badge", "text": "{changeKind}", "color": "mutedText", "look": "neutral" }
                      ]
                    },
                    { "kind": "text", "text": "{filePath}", "style": "caption", "fontFamily": "code", "color": "mutedText", "selectable": true },
                    { "kind": "diff", "patchColumn": "patch", "oldColumn": "oldText", "newColumn": "newText", "pathColumn": "filePath", "includesPrefix": { "column": "includesPrefix", "equals": "true" }, "testId": "{testId}" }
                  ]
                },
                {
                  "id": "progressSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "progress" },
                  "gap": "xs",
                  "testId": "{testId}",
                  "children": [
                    { "kind": "text", "text": "{title}", "style": "headline" },
                    { "kind": "meter", "valueColumn": "percent", "max": 100, "color": "{color}", "height": 6 },
                    { "kind": "text", "text": "{subtitle}", "style": "caption", "color": "mutedText" }
                  ]
                },
                {
                  "id": "kvGridSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "kvGrid" },
                  "gap": "xs",
                  "testId": "{testId}",
                  "children": [
                    { "kind": "text", "text": "{title}", "style": "headline" },
                    {
                      "kind": "row",
                      "wrap": true,
                      "gap": "sm",
                      "rowGap": "sm",
                      "children": [
                        {
                          "kind": "repeat",
                          "fromColumn": "fields",
                          "key": "id",
                          "max": 12,
                          "child": {
                            "kind": "stack",
                            "width": "fit",
                            "gap": "xxs",
                            "padding": { "x": "sm", "y": "xs" },
                            "background": "surfaceMuted",
                            "border": "divider",
                            "radius": "sm",
                            "children": [
                              { "kind": "text", "text": "{label}", "style": "caption2", "weight": "semibold", "color": "mutedText", "lines": 1 },
                              { "kind": "text", "when": { "column": "isCode", "equals": "true" }, "text": "{value}", "style": "caption", "fontFamily": "code", "selectable": true },
                              { "kind": "text", "when": { "column": "isCode", "equals": "false" }, "text": "{value}", "style": "subheadline", "weight": "medium", "color": "{valueColor}", "selectable": true }
                            ]
                          }
                        }
                      ]
                    }
                  ]
                },
                {
                  "id": "itemSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "item" },
                  "gap": "xs",
                  "testId": "{testId}",
                  "children": [
                    {
                      "kind": "row",
                      "align": "center",
                      "gap": "xs",
                      "children": [
                        { "kind": "text", "text": "{sectionTitle}", "style": "headline", "width": "fill" },
                        { "kind": "text", "text": "{sectionSubtitle}", "style": "caption", "color": "mutedText" }
                      ]
                    },
                    {
                      "kind": "stack",
                      "gap": "xs",
                      "padding": "sm",
                      "background": "{cardTint}",
                      "backgroundOpacity": 0.07,
                      "border": "{cardBorder}",
                      "borderOpacity": 0.25,
                      "radius": "md",
                      "children": [
                        {
                          "kind": "row",
                          "align": "top",
                          "gap": "sm",
                          "children": [
                            { "kind": "icon", "when": { "column": "hasIcon", "equals": "true" }, "sf": "{iconSf}", "material": "{iconMaterial}", "size": 15, "color": "{iconColor}" },
                            { "kind": "badge", "when": { "column": "hasPill", "equals": "true" }, "text": "{pillText}", "color": "{pillColor}", "look": "neutral", "fontFamily": "code" },
                            {
                              "kind": "stack",
                              "width": "fill",
                              "gap": "xxs",
                              "children": [
                                {
                                  "kind": "row",
                                  "align": "center",
                                  "gap": "xs",
                                  "children": [
                                    { "kind": "text", "when": { "column": "titleMode", "equals": "code" }, "text": "{title}", "style": "caption", "fontFamily": "code", "weight": "semibold", "color": "{titleColor}", "strikethrough": { "column": "isDone", "equals": "true" }, "width": "fill", "selectable": true },
                                    { "kind": "text", "when": { "column": "titleMode", "equals": "tap" }, "text": "{title}", "style": "subheadline", "weight": "semibold", "color": "{titleColor}", "strikethrough": { "column": "isDone", "equals": "true" }, "underline": { "column": "hasUrl", "equals": "true" }, "width": "fill", "selectable": true, "tap": { "open": { "host": "toolCalls.itemAction", "params": { "callId": "{callId}", "action": "{itemAction}", "url": "{url}", "chatId": "{targetChatId}" } } } },
                                    { "kind": "text", "when": { "column": "titleMode", "equals": "plain" }, "text": "{title}", "style": "subheadline", "weight": "semibold", "color": "{titleColor}", "strikethrough": { "column": "isDone", "equals": "true" }, "width": "fill", "selectable": true },
                                    { "kind": "badge", "text": "{badgeText}", "color": "{badgeColor}", "look": "tinted" },
                                    { "kind": "text", "text": "{metaText}", "style": "caption2", "color": "mutedText", "monospacedDigits": true }
                                  ]
                                },
                                { "kind": "text", "text": "{subtitle}", "style": "caption", "color": "mutedText", "selectable": true },
                                { "kind": "text", "when": { "column": "bodyIsCode", "equals": "true" }, "text": "{bodyText}", "style": "caption", "fontFamily": "code", "selectable": true, "testId": "{bodyTestId}" },
                                { "kind": "text", "when": { "column": "bodyIsCode", "equals": "false" }, "text": "{bodyText}", "style": "callout", "selectable": true, "testId": "{bodyTestId}" },
                                {
                                  "kind": "row",
                                  "wrap": true,
                                  "gap": "xs",
                                  "rowGap": "xs",
                                  "children": [
                                    {
                                      "kind": "repeat",
                                      "fromColumn": "tags",
                                      "key": "id",
                                      "max": 6,
                                      "child": {
                                        "kind": "badge",
                                        "text": "{text}",
                                        "color": "{color}",
                                        "look": "neutral",
                                        "fontFamily": "code"
                                      }
                                    }
                                  ]
                                },
                                {
                                  "kind": "row",
                                  "wrap": true,
                                  "gap": "md",
                                  "children": [
                                    {
                                      "kind": "repeat",
                                      "fromColumn": "actions",
                                      "key": "id",
                                      "max": 3,
                                      "child": {
                                        "kind": "text",
                                        "text": "{label}",
                                        "style": "caption",
                                        "weight": "medium",
                                        "color": "primary",
                                        "testId": "{testId}",
                                        "tap": { "open": { "host": "toolCalls.action", "params": { "action": "{hostAction}", "callId": "{callId}", "key": "{actionKey}", "value": "{actionValue}" } } }
                                      }
                                    }
                                  ]
                                }
                              ]
                            }
                          ]
                        }
                      ]
                    }
                  ]
                },
                {
                  "id": "imageSection",
                  "kind": "stack",
                  "when": { "column": "rowKind", "equals": "image" },
                  "gap": "xs",
                  "children": [
                    { "kind": "text", "text": "{title}", "style": "headline" },
                    { "kind": "text", "text": "{subtitle}", "style": "caption", "color": "mutedText" },
                    {
                      "kind": "image",
                      "src": "imageSrc",
                      "fit": "fit",
                      "radius": "md",
                      "label": "Enlarge image",
                      "tap": { "open": { "host": "toolCalls.zoomImage", "params": { "src": "{imageSrc}", "title": "{title}" } } }
                    },
                    { "kind": "badge", "text": "{offloadedNote}", "color": "mutedText", "look": "neutral", "sf": "photo", "material": "image" }
                  ]
                },
                {
                  "id": "disclosureHeader",
                  "kind": "row",
                  "when": { "column": "rowKind", "equals": "disclosureHeader" },
                  "align": "center",
                  "gap": "xs",
                  "minHeight": 40,
                  "padding": { "y": "xs" },
                  "tap": { "open": { "host": "toolCalls.toggleSub", "params": { "key": "{subKey}" } } },
                  "accessibilityValue": "{expandedState}",
                  "testId": "{testId}",
                  "children": [
                    {
                      "kind": "icon",
                      "sf": "chevron.right",
                      "material": "chevron_right",
                      "size": 11,
                      "color": "mutedText",
                      "rotate": { "when": { "column": "isExpanded", "equals": "true" }, "degrees": 90, "otherwise": 0 },
                      "hidden": true
                    },
                    { "kind": "text", "text": "{title}", "style": "subheadline", "weight": "medium", "width": "fill" },
                    { "kind": "text", "text": "{subtitle}", "style": "caption", "color": "mutedText", "lines": 1 }
                  ]
                }
              ]
            }
          }
        }
      }
    ]
  }
}
"""#

    static let fallbackPage: CmsPage? = {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CmsPage.self, from: data) // main-thread-ok: one-time static decode of bundled fallback CMS page
    }()
}
