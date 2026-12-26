import Foundation
import SwiftUI
import RipulCmsCore

/// Interactive UI state for the CMS-backed `ToolCallDetailsSheet`.
/// All state lives in the thin Swift host shell and projects into `host:tool_call_rows`.
struct ToolCallDetailsCmsState: Equatable {
    var expandedCallIds: Set<String> = []
    var expandedSubKeys: Set<String> = []
    var searchQueries: [String: String] = [:]
    var activeFilters: [String: String] = [:]
    var newestFirst: [String: Bool] = [:]
    var visibleLimits: [String: Int] = [:]
    var copiedKeys: Set<String> = []
    var savedSecureConnectionIds: Set<String> = []
}

/// Pure host-data adapter projecting `[ToolCallDetail]` + interactive sheet state into
/// flat, virtualized `host:tool_call_rows` for the `tool_call_details` CMS page.
enum ToolCallDetailsCmsHostDataBuilder {
    static let rowsQuerySlug = "host:tool_call_rows"

    static func build(
        request: ToolCallDetailsRequest,
        state: ToolCallDetailsCmsState,
        hasSimulatorAction: Bool,
        resolveAgentComms: ((ToolCallDetail) -> ToolCallDetail)? = nil
    ) -> [String: [[String: CmsJSON]]] {
        var allRows: [[String: CmsJSON]] = []
        let totalCount = request.calls.count
        for (originalIndex, rawCall) in request.calls.enumerated().reversed() {
            let call = resolveAgentComms?(rawCall) ?? rawCall
            let number = originalIndex + 1
            let isExpanded = state.expandedCallIds.contains(call.id)
            let summary = NativeToolSummary(call)
            var callRows: [[String: CmsJSON]] = []

            callRows.append(makeCallHeaderRow(
                call: call,
                summary: summary,
                number: number,
                count: totalCount,
                isExpanded: isExpanded
            ))

            if isExpanded {
                if hasSimulatorAction, let targets = call.simulatorTargets, !targets.isEmpty {
                    for (idx, _) in targets.enumerated() {
                        callRows.append(makeActionButtonRow(
                            id: "\(call.id):sim:\(idx)",
                            callId: call.id,
                            title: targets.count == 1 ? "View Simulator" : "View Simulator \(idx + 1)",
                            iconSf: "iphone",
                            color: "primary",
                            hostAction: "toolCalls.viewSimulator",
                            actionTarget: "\(idx)",
                            testId: "ToolCallDetails.viewSimulator.\(call.id).\(idx)"
                        ))
                    }
                }

                if let task = call.task {
                    appendTaskRows(call: call, task: task, summary: summary, state: state, into: &callRows)
                } else {
                    let content = NativeToolContent(call)
                    appendContentRows(
                        content: content,
                        summaryTitle: call.commandPresentation == nil ? summary.title : summary.subtitle,
                        state: state,
                        into: &callRows
                    )
                    if let error = call.error, !error.isEmpty {
                        callRows.append(makeBannerRow(
                            id: "\(call.id):error",
                            callId: call.id,
                            title: "Error",
                            subtitle: error,
                            color: "error",
                            iconSf: "exclamationmark.triangle.fill",
                            testId: "ToolCallDetails.error"
                        ))
                    }
                }

                appendCallInfoRows(call: call, state: state, into: &callRows)
            }

            allRows.append(contentsOf: callRows)
        }
        return [rowsQuerySlug: allRows]
    }

    /// Resolves copyable text for `toolCalls.copy` host actions (logs, screen elements, etc.).
    static func copyText(
        for call: ToolCallDetail,
        key: String,
        state: ToolCallDetailsCmsState
    ) -> String? {
        let content = NativeToolContent(call)
        if key == "logs", let logs = NativeConsoleLogs(content.output) {
            let query = state.searchQueries[call.id] ?? ""
            let rawFilter = state.activeFilters[call.id] ?? ""
            let level = rawFilter.isEmpty ? nil : rawFilter
            let newest = state.newestFirst[call.id] ?? true
            return logs.copyText(query: query, level: level, newestFirst: newest)
        }
        if key == "screenInspect", let parsed = NativeScreenElements(content.output) {
            let query = state.searchQueries[call.id] ?? ""
            let rawFilter = state.activeFilters[call.id] ?? ""
            let role = rawFilter.isEmpty ? nil : rawFilter
            return parsed.copyText(query: query, roleFilter: role)
        }
        return call.result ?? call.arguments
    }

    // MARK: - Card chrome

    private static func makeCallHeaderRow(
        call: ToolCallDetail,
        summary: NativeToolSummary,
        number: Int,
        count: Int,
        isExpanded: Bool
    ) -> [String: CmsJSON] {
        var eyebrowParts = [call.task?.kindTitle ?? "Call \(number) of \(count)"]
        if call.timestamp > 0 {
            let date = Date(timeIntervalSince1970: call.timestamp / 1000)
            eyebrowParts.append(date.formatted(.dateTime.hour().minute()))
        }
        let status = call.task.map { taskStatusPresentation($0.status) } ?? callStatusPresentation(call.statusTitle)
        let title = call.task?.title ?? summary.title
        let subtitle = call.task == nil ? summary.subtitle : call.task?.variant
        let execCtx = call.task == nil ? call.commandPresentation?.executionContext : nil
        let iconColor = call.commandPresentation?.color ?? "mutedText"

        return [
            "id": .string("\(call.id):header"),
            "callId": .string(call.id),
            "rowKind": .string("callHeader"),
            "isExpanded": .string(isExpanded ? "true" : "false"),
            "expandedState": .string(isExpanded ? "Expanded" : "Collapsed"),
            "eyebrow": .string(eyebrowParts.joined(separator: " · ").uppercased()),
            "isRunning": .string(status.running ? "true" : "false"),
            "statusText": .string(status.label),
            "statusColor": .string(status.color),
            "statusSf": .string(status.sf),
            "statusMaterial": .string(materialSymbol(forSf: status.sf)),
            "iconSf": .string(summary.symbol),
            "iconMaterial": .string(materialSymbol(forSf: summary.symbol)),
            "iconColor": .string(iconColor),
            "title": .string(title),
            "executionContext": .string(execCtx ?? ""),
            "subtitle": .string(subtitle ?? ""),
            "subtitleIsCode": .string(summary.isCode ? "true" : "false"),
        ]
    }

    private static func callStatusPresentation(_ statusTitle: String) -> (label: String, color: String, sf: String, running: Bool) {
        switch statusTitle {
        case "Failed": return ("Failed", "error", "exclamationmark.circle.fill", false)
        case "Running": return ("Running", "warning", "clock", true)
        case "Completed": return ("Completed", "success", "checkmark.circle", false)
        default: return (statusTitle, "mutedText", "circle", false)
        }
    }

    private static func taskStatusPresentation(_ status: String) -> (label: String, color: String, sf: String, running: Bool) {
        switch status.lowercased() {
        case "running", "pending", "streaming": return ("Running", "warning", "clock", true)
        case "completed", "success", "done": return ("Completed", "success", "checkmark.circle.fill", false)
        case "failed", "error": return ("Failed", "error", "exclamationmark.circle.fill", false)
        case "stopped", "killed": return ("Stopped", "mutedText", "stop.circle", false)
        case "orphaned": return ("Interrupted", "warning", "exclamationmark.circle", false)
        case "ended": return ("Ended", "mutedText", "checkmark.circle", false)
        default: return (status.prefix(1).uppercased() + status.dropFirst(), "mutedText", "circle", false)
        }
    }

    // MARK: - Task / workflow rows

    private static func appendTaskRows(
        call: ToolCallDetail,
        task: ToolTaskActivity,
        summary: NativeToolSummary,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let st = taskStatusPresentation(task.status)
        rows.append(makeBannerRow(
            id: "\(call.id):task:status",
            callId: call.id,
            title: st.label,
            subtitle: task.usage ?? "",
            color: st.color,
            iconSf: st.sf,
            isRunning: st.running
        ))
        if let taskSummary = task.summary, !taskSummary.isEmpty, taskSummary != task.title {
            rows.append(makeItemRow(
                id: "\(call.id):task:summary",
                callId: call.id,
                title: taskSummary,
                titleColor: "mutedText"
            ))
        }
        if let err = task.error, !err.isEmpty {
            rows.append(makeBannerRow(
                id: "\(call.id):task:error",
                callId: call.id,
                title: "Task error",
                subtitle: err,
                color: "error",
                iconSf: "exclamationmark.triangle.fill"
            ))
        }
        if let workflow = task.workflow {
            let pct = workflow.total > 0 ? (Double(workflow.done) / Double(workflow.total) * 100.0) : 0
            rows.append(makeProgressRow(
                id: "\(call.id):task:wfProgress",
                callId: call.id,
                title: "Workflow",
                percent: pct,
                subtitle: workflow.progress,
                color: st.color == "error" ? "error" : "primary"
            ))
            for phase in workflow.phases {
                let pIcon = workflowStateIcon(phase.state)
                rows.append(makeItemRow(
                    id: "\(call.id):wf:phase:\(phase.id)",
                    callId: call.id,
                    title: phase.title,
                    metaText: phase.count,
                    iconSf: pIcon.sf,
                    iconColor: pIcon.color
                ))
                for agent in phase.agents {
                    let aIcon = workflowStateIcon(agent.state)
                    rows.append(makeItemRow(
                        id: "\(call.id):wf:agent:\(phase.id):\(agent.id)",
                        callId: call.id,
                        title: agent.label,
                        subtitle: agent.detail ?? "",
                        iconSf: aIcon.sf,
                        iconColor: aIcon.color,
                        titleColor: agent.state == "failed" ? "error" : "text"
                    ))
                }
                if phase.omitted > 0 {
                    rows.append(makeItemRow(
                        id: "\(call.id):wf:omitted:\(phase.id)",
                        callId: call.id,
                        title: "\(phase.omitted) more \(phase.omitted == 1 ? "agent" : "agents") not listed",
                        titleColor: "mutedText"
                    ))
                }
            }
        } else {
            let countLabel = task.totalCount > 0 ? "\(task.totalCount)" : ""
            if task.entries.isEmpty {
                rows.append(makeItemRow(
                    id: "\(call.id):task:empty",
                    callId: call.id,
                    sectionTitle: "Recent activity",
                    sectionSubtitle: countLabel,
                    title: st.running ? "Working. Activity will appear here when reported." : "No activity was reported.",
                    titleColor: "mutedText"
                ))
            } else {
                for (idx, entry) in task.entries.reversed().enumerated() {
                    rows.append(makeItemRow(
                        id: "\(call.id):task:entry:\(idx)",
                        callId: call.id,
                        sectionTitle: idx == 0 ? "Recent activity" : "",
                        sectionSubtitle: idx == 0 ? countLabel : "",
                        title: entry.label ?? "Step",
                        bodyText: entry.detail ?? "",
                        bodyIsCode: entry.kind == "tool",
                        iconSf: entry.kind == "tool" ? "wrench" : "text.alignleft",
                        iconColor: "mutedText"
                    ))
                }
                let earlier = max(0, task.totalCount - task.entries.count)
                if earlier > 0 {
                    rows.append(makeItemRow(
                        id: "\(call.id):task:earlier",
                        callId: call.id,
                        title: "\(earlier) earlier \(earlier == 1 ? "activity" : "activities")",
                        titleColor: "mutedText"
                    ))
                }
            }
        }

        if !task.synthetic {
            let launchKey = "\(call.id):launchDetails"
            let launchOpen = state.expandedSubKeys.contains(launchKey)
            rows.append(makeDisclosureHeaderRow(
                id: "\(call.id):launchToggle",
                callId: call.id,
                subKey: launchKey,
                title: "Launch details",
                isExpanded: launchOpen,
                testId: "ToolTask.launchDetails"
            ))
            if launchOpen {
                let content = NativeToolContent(call)
                appendContentRows(content: content, summaryTitle: summary.title, state: state, into: &rows)
                if let error = call.error, !error.isEmpty {
                    rows.append(makeBannerRow(
                        id: "\(call.id):launchError",
                        callId: call.id,
                        title: "Launch error",
                        subtitle: error,
                        color: "error",
                        iconSf: "exclamationmark.triangle.fill"
                    ))
                }
            }
        }
    }

    private static func workflowStateIcon(_ state: String) -> (sf: String, color: String) {
        switch state {
        case "done": return ("checkmark.circle.fill", "success")
        case "failed": return ("exclamationmark.circle.fill", "error")
        case "running": return ("circle.fill", "blue")
        default: return ("circle", "mutedText")
        }
    }

    // MARK: - Call information disclosure

    private static func appendCallInfoRows(
        call: ToolCallDetail,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let infoKey = "\(call.id):callInfo"
        let isOpen = state.expandedSubKeys.contains(infoKey)
        rows.append(makeDisclosureHeaderRow(
            id: "\(call.id):callInfoToggle",
            callId: call.id,
            subKey: infoKey,
            title: "Call information",
            subtitle: "",
            isExpanded: isOpen
        ))
        if isOpen {
            var meta: [(String, String, Bool)] = [
                ("Tool", call.toolName, true),
                ("Call ID", call.id, true),
            ]
            if let task = call.task { meta.append(("Task ID", task.id, true)) }
            appendKvGridChunks(idPrefix: "\(call.id):callInfoMeta", callId: call.id, title: "", pairs: meta, into: &rows)
            if call.commandPresentation != nil, let command = call.recordedCommand, !command.isEmpty {
                rows.append(makeCodeRow(
                    id: "\(call.id):invocation",
                    callId: call.id,
                    title: "Invocation",
                    code: command,
                    language: "shell",
                    testId: "ToolCallDetails.invocation"
                ))
            }
            rows.append(makeCodeRow(
                id: "\(call.id):diagnostics",
                callId: call.id,
                title: "Diagnostics",
                code: call.diagnostics,
                language: "json",
                testId: "ToolCallDetails.diagnostics"
            ))
        }
    }

    // MARK: - Content dispatcher (all 32 tool families!)

    static func appendContentRows(
        content: NativeToolContent,
        summaryTitle: String?,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        switch content.kind {
        case .terminal: appendTerminalRows(content: content, summaryTitle: summaryTitle, state: state, into: &rows)
        case .read, .write: appendFileRows(content: content, state: state, into: &rows)
        case .edit, .patch: appendEditRows(content: content, state: state, into: &rows)
        case .grep, .glob: appendSearchRows(content: content, state: state, into: &rows)
        case .logs: appendLogsRows(content: content, state: state, into: &rows)
        case .todos: appendTodosRows(content: content, state: state, into: &rows)
        case .evaluate: appendEvaluateRows(content: content, state: state, into: &rows)
        case .web, .http: appendWebRows(content: content, state: state, into: &rows)
        case .agent: appendAgentRows(content: content, state: state, into: &rows)
        case .agentComms: appendAgentCommsRows(content: content, state: state, into: &rows)
        case .agentList: appendAgentListRows(content: content, state: state, into: &rows)
        case .chatSearch, .chatPresent: appendChatSessionsRows(content: content, state: state, into: &rows)
        case .tools: appendToolsRows(content: content, state: state, into: &rows)
        case .secureConnection: appendSecureConnectionRows(content: content, state: state, into: &rows)
        case .host: appendHostRows(content: content, state: state, into: &rows)
        case .image: appendImageRows(content: content, state: state, into: &rows)
        // Top 10 new + bonus tool families (ToolCallDetailsCmsRichRenderers.swift)
        case .deviceAction: appendDeviceActionRows(content: content, state: state, into: &rows)
        case .screenInspect: appendScreenInspectRows(content: content, state: state, into: &rows)
        case .milestone: appendMilestoneRows(content: content, state: state, into: &rows)
        case .observation: appendObservationRows(content: content, state: state, into: &rows)
        case .schedule: appendScheduleRows(content: content, state: state, into: &rows)
        case .bug: appendBugRows(content: content, state: state, into: &rows)
        case .question: appendQuestionRows(content: content, state: state, into: &rows)
        case .readChat: appendReadChatRows(content: content, state: state, into: &rows)
        case .roomPost: appendRoomPostRows(content: content, state: state, into: &rows)
        case .guide: appendGuideRows(content: content, state: state, into: &rows)
        case .decision: appendDecisionRows(content: content, state: state, into: &rows)
        case .fields: appendFieldsRows(content: content, state: state, into: &rows)
        }
    }

    // MARK: - Existing 21 tool families (moved to CMS!)

    private static func appendTerminalRows(
        content: NativeToolContent,
        summaryTitle: String?,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let pres = content.call.commandPresentation
        let command = pres?.command ?? content.string("command", "cmd", "CommandLine", "chars")
        let desc = content.string("description", "Description")
        if !desc.isEmpty, desc != summaryTitle {
            rows.append(makeItemRow(id: "\(id):term:desc", callId: id, title: desc, titleColor: "text"))
        }
        if command.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):term:running",
                callId: id,
                title: "Running command",
                subtitle: "Read output from the running command",
                color: "mutedText",
                iconSf: "terminal"
            ))
        } else if let source = pres?.source, let language = pres?.language {
            rows.append(makeCodeRow(
                id: "\(id):term:script",
                callId: id,
                title: "Script",
                code: source,
                language: language,
                numbered: true,
                testId: "NativeTool.command"
            ))
        } else {
            rows.append(makeCodeRow(
                id: "\(id):term:cmd",
                callId: id,
                title: "Command",
                code: command,
                language: "shell",
                commandBreakLines: pres?.commandBreakLines ?? [],
                commandPipeLines: pres?.commandPipeLines ?? [],
                testId: "NativeTool.command"
            ))
        }
        let dir = content.string("workdir", "cwd", "working_directory")
        if !dir.isEmpty {
            rows.append(makeEntityHeaderRow(id: "\(id):term:cwd", callId: id, title: dir, iconSf: "folder", iconColor: "mutedText"))
        }
        appendParametersDisclosure(
            idPrefix: "\(id):term:params",
            callId: id,
            args: content.args,
            excluding: ["command", "cmd", "CommandLine", "chars", "description", "Description", "workdir", "cwd", "working_directory"],
            state: state,
            into: &rows
        )
        appendResultRows(content: content, title: "Output", textSyntax: "auto", state: state, into: &rows)
    }

    private static func appendFileRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        if !content.filePath.isEmpty {
            rows.append(makeEntityHeaderRow(
                id: "\(id):file:path",
                callId: id,
                title: (content.filePath as NSString).lastPathComponent,
                subtitle: content.filePath,
                subtitleIsCode: true,
                iconSf: "doc.text",
                iconColor: "mutedText"
            ))
        }
        let isWrite = content.kind == .write
        let source = isWrite ? content.string("content", "CodeContent") : ToolValue.plainText(content.output)
        if let source, !source.isEmpty {
            let offset = content.args.double("offset") ?? 1
            let first = offset.isFinite && offset > 0 && offset < 1_000_000_000 ? Int(offset) : 1
            let alreadyNumbered = source.range(of: "^\\s*\\d+[→\\t]", options: .regularExpression) != nil
            rows.append(makeCodeRow(
                id: "\(id):file:contents",
                callId: id,
                title: isWrite ? "File contents" : "Contents",
                code: source,
                filePath: content.filePath,
                numbered: !alreadyNumbered,
                firstLine: first,
                readLineNumbers: alreadyNumbered,
                testId: "NativeTool.fileContents"
            ))
            if isWrite { appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows) }
        } else {
            appendResultRows(content: content, title: "Contents", textSyntax: "auto", state: state, into: &rows)
        }
        appendParametersDisclosure(
            idPrefix: "\(id):file:params",
            callId: id,
            args: content.args,
            excluding: ["file_path", "path", "TargetFile", "AbsolutePath", "content", "CodeContent"],
            state: state,
            into: &rows
        )
    }

    private static func appendEditRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        if !content.filePath.isEmpty {
            rows.append(makeEntityHeaderRow(
                id: "\(id):edit:path",
                callId: id,
                title: (content.filePath as NSString).lastPathComponent,
                subtitle: content.filePath,
                subtitleIsCode: true,
                iconSf: "square.and.pencil",
                iconColor: "mutedText"
            ))
        }
        if content.kind == .patch {
            let patch = content.string("patch", "input", "patch_text")
            let files = NativeToolFileChange.collect(content.args["changes"])
            if !patch.isEmpty {
                rows.append(makeDiffRow(id: "\(id):patch:raw", callId: id, title: "", filePath: content.filePath, patch: patch, includesPrefix: true))
            } else if !files.isEmpty {
                for (idx, file) in files.enumerated() {
                    let unifiedText = file.lines?.map(\.text).joined(separator: "\n")
                    if let unifiedText, !unifiedText.isEmpty {
                        rows.append(makeDiffRow(
                            id: "\(id):patch:file:\(idx)",
                            callId: id,
                            title: (file.path as NSString).lastPathComponent,
                            filePath: file.path,
                            changeKind: file.kind,
                            patch: unifiedText,
                            includesPrefix: true
                        ))
                    } else {
                        rows.append(makeEntityHeaderRow(
                            id: "\(id):patch:file:\(idx)",
                            callId: id,
                            title: (file.path as NSString).lastPathComponent,
                            subtitle: file.path,
                            subtitleIsCode: true,
                            iconSf: "doc.badge.gearshape",
                            iconColor: "mutedText",
                            badges: [(file.kind, "mutedText", "", "")]
                        ))
                    }
                    if !file.fields.isEmpty {
                        appendParametersDisclosure(idPrefix: "\(id):patch:file:\(idx):p", callId: id, args: file.fields, state: state, into: &rows)
                    }
                }
            } else {
                rows.append(makeBannerRow(
                    id: "\(id):patch:empty",
                    callId: id,
                    title: content.running ? "Waiting for file changes…" : "No patch was recorded.",
                    color: "mutedText",
                    iconSf: "doc.badge.gearshape",
                    isRunning: content.running
                ))
            }
        } else if let chunks = content.args["_chunks"]?.toolArray ?? content.args["edits"]?.toolArray {
            for (idx, chunk) in chunks.enumerated() {
                let fields = chunk.objectValue ?? [:]
                rows.append(makeDiffRow(
                    id: "\(id):edit:chunk:\(idx)",
                    callId: id,
                    title: "Change \(idx + 1)",
                    filePath: content.filePath,
                    oldText: fields.string("old_string") ?? fields.string("TargetContent") ?? fields.string("Target") ?? "",
                    newText: fields.string("new_string") ?? fields.string("ReplacementContent") ?? fields.string("Replacement") ?? ""
                ))
            }
        } else {
            rows.append(makeDiffRow(
                id: "\(id):edit:single",
                callId: id,
                title: "",
                filePath: content.filePath,
                oldText: content.string("old_string", "TargetContent", "Target"),
                newText: content.string("new_string", "ReplacementContent", "Replacement")
            ))
        }
        if content.args.bool("replace_all") == true {
            rows.append(makeBannerRow(id: "\(id):edit:all", callId: id, title: "Replace all occurrences", color: "mutedText", iconSf: "arrow.triangle.2.circlepath"))
        }
        appendParametersDisclosure(
            idPrefix: "\(id):edit:params",
            callId: id,
            args: content.args,
            excluding: ["file_path", "path", "TargetFile", "Path", "old_string", "new_string", "TargetContent", "ReplacementContent", "Target", "Replacement", "replace_all", "_chunks", "ReplacementChunks", "edits", "patch", "input", "patch_text", "changes"],
            state: state,
            into: &rows
        )
        if content.args["changes"] == nil || content.output != content.args["changes"] {
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
        }
    }

    private static func appendSearchRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let pattern = content.string("pattern", "Query", "query")
        let path = content.string("path", "SearchPath", "DirectoryPath")
        rows.append(makeEntityHeaderRow(
            id: "\(id):search:head",
            callId: id,
            title: pattern.isEmpty ? "All files" : pattern,
            subtitle: path,
            subtitleIsCode: !path.isEmpty,
            iconSf: "magnifyingglass",
            iconColor: "mutedText"
        ))
        let value = content.output?.objectValue?["files"] ?? content.output
        if let text = ToolValue.plainText(value) {
            let lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let limit = state.visibleLimits["\(id):matches"] ?? 100
            if lines.isEmpty {
                rows.append(makeItemRow(id: "\(id):search:empty", callId: id, sectionTitle: "Matches", title: "No matches found", titleColor: "mutedText"))
            } else {
                for (idx, line) in lines.prefix(limit).enumerated() {
                    rows.append(makeItemRow(
                        id: "\(id):search:m:\(idx)",
                        callId: id,
                        sectionTitle: idx == 0 ? "Matches" : "",
                        sectionSubtitle: idx == 0 ? "\(lines.count) results" : "",
                        title: line,
                        titleIsCode: true,
                        iconSf: content.kind == .glob ? "doc" : "text.magnifyingglass",
                        iconColor: "mutedText",
                        testId: idx == 0 ? "NativeTool.matches" : ""
                    ))
                }
                if lines.count > limit {
                    rows.append(makeActionButtonRow(
                        id: "\(id):search:more",
                        callId: id,
                        title: "Show more matches (\(lines.count - limit) remaining)",
                        iconSf: "ellipsis.circle",
                        color: "primary",
                        hostAction: "toolCalls.showMore",
                        actionKey: "\(id):matches",
                        actionValue: "\(limit + 200)"
                    ))
                }
            }
        } else {
            appendResultRows(content: content, title: "Matches", textSyntax: "auto", state: state, into: &rows)
        }
        appendParametersDisclosure(
            idPrefix: "\(id):search:params",
            callId: id,
            args: content.args,
            excluding: ["pattern", "Query", "query", "path", "SearchPath", "DirectoryPath"],
            state: state,
            into: &rows
        )
    }

    private static func appendLogsRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        guard let logs = NativeConsoleLogs(content.output) else {
            appendParametersDisclosure(idPrefix: "\(id):logs:filters", callId: id, args: content.args, title: "Filters", state: state, into: &rows)
            appendResultRows(content: content, title: "Console", textSyntax: nil, state: state, into: &rows)
            return
        }
        let query = state.searchQueries[id] ?? ""
        let rawFilter = state.activeFilters[id] ?? ""
        let levelFilter = rawFilter.isEmpty ? nil : rawFilter
        let newest = state.newestFirst[id] ?? true
        let matches = logs.matching(query: query, level: levelFilter)
        let ordered = newest ? Array(matches.reversed()) : matches
        let matchingCount = matches.reduce(0) { $0 + $1.count }

        let totalCount = logs.entries.count
        let totalSuffix = logs.total.map { $0 > totalCount ? " of \($0)" : "" } ?? ""
        let errors = logs.entries.filter { $0.level == "ERROR" }.count
        let warnings = logs.entries.filter { $0.level == "WARN" }.count
        let summaryText = "\(totalCount)\(totalSuffix) logs · \(errors) \(errors == 1 ? "error" : "errors") · \(warnings) \(warnings == 1 ? "warning" : "warnings")"

        var filters: [CmsJSON] = [
            makeFilterPill(callId: id, id: "all", label: "All", count: "\(totalCount)", value: "", selected: levelFilter == nil, color: "primary", testId: "NativeTool.logs.level.all")
        ]
        for lvl in logs.levels {
            let cnt = logs.entries.filter { $0.level == lvl }.count
            let title = lvl == "WARN" ? "Warning" : lvl.prefix(1) + lvl.dropFirst().lowercased()
            filters.append(makeFilterPill(callId: id, id: lvl, label: String(title), count: "\(cnt)", value: lvl, selected: levelFilter == lvl, color: logLevelRole(lvl), testId: "NativeTool.logs.level.\(lvl)"))
        }

        let copied = state.copiedKeys.contains("\(id):logs")
        rows.append([
            "id": .string("\(id):logs:toolbar"),
            "callId": .string(id),
            "rowKind": .string("searchToolbar"),
            "iconSf": .string("terminal"),
            "iconMaterial": .string("terminal"),
            "title": .string("Console"),
            "summaryText": .string(summaryText),
            "summaryTestId": .string("NativeTool.logs.summary"),
            "placeholder": .string("Search captured logs"),
            "searchQuery": .string(query),
            "searchTestId": .string("NativeTool.logs.search"),
            "filters": .array(filters),
            "matchText": .string("\(matchingCount) matching \(matchingCount == 1 ? "entry" : "entries")"),
            "matchTestId": .string("NativeTool.logs.matchCount"),
            "hasSort": .string("true"),
            "newestFirst": .string(newest ? "true" : "false"),
            "orderLabel": .string(newest ? "Newest first" : "Oldest first"),
            "sortTestId": .string("NativeTool.logs.order"),
            "hasCopy": .string("true"),
            "copyKey": .string("logs"),
            "copyDisabled": .string(matches.isEmpty ? "true" : "false"),
            "copyIconSf": .string(copied ? "checkmark" : "doc.on.doc"),
            "copyIconMaterial": .string(copied ? "check" : "content_copy"),
            "copyLabel": .string(copied ? "Copied" : "Copy"),
            "copyTestId": .string("NativeTool.logs.copy"),
        ])

        if ordered.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):logs:empty",
                callId: id,
                title: logs.entries.isEmpty ? "No logs were captured" : "No matching logs",
                subtitle: logs.entries.isEmpty ? "" : "Try another search or log level.",
                color: "mutedText",
                iconSf: "text.magnifyingglass",
                testId: "NativeTool.logs.empty"
            ))
            if !logs.entries.isEmpty {
                rows.append(makeActionButtonRow(
                    id: "\(id):logs:reset",
                    callId: id,
                    title: "Clear filters",
                    iconSf: "arrow.counterclockwise",
                    color: "primary",
                    hostAction: "toolCalls.resetFilter",
                    testId: "NativeTool.logs.reset"
                ))
            }
        } else {
            let limit = state.visibleLimits["\(id):logs"] ?? 100
            for group in ordered.prefix(limit) {
                let entry = group.entry
                let lvlColor = logLevelRole(entry.level)
                let lvlTitle = entry.level == "WARN" ? "Warning" : entry.level.prefix(1) + entry.level.dropFirst().lowercased()
                let lvlSf = logLevelSf(entry.level)
                let clean = ToolValue.cleanTerminal(entry.message)
                let isLong = clean.count > 320 || clean.components(separatedBy: "\n").count > 4
                let expandKey = "\(id):log:exp:\(group.id)"
                let stackKey = "\(id):log:stack:\(group.id)"
                let isMsgExpanded = state.expandedSubKeys.contains(expandKey)
                let isStackExpanded = state.expandedSubKeys.contains(stackKey)
                let preview = String(clean.prefix(320).split(separator: "\n", omittingEmptySubsequences: false).prefix(4).joined(separator: "\n"))
                let timeStr = entry.date?.formatted(date: .omitted, time: .standard) ?? ""
                var sub = ""
                if group.count > 1, let last = group.lastEntry.date, last != entry.date {
                    sub = "Last repeated \(last.formatted(date: .omitted, time: .standard))"
                }
                var actions: [CmsJSON] = []
                if isLong {
                    actions.append(.object([
                        "id": .string("exp"),
                        "label": .string(isMsgExpanded ? "Show less" : "Show full message"),
                        "hostAction": .string("toolCalls.toggleSub"),
                        "actionKey": .string(expandKey),
                        "actionValue": .string(""),
                        "callId": .string(id),
                        "testId": .string("NativeTool.logs.expand.\(group.id)"),
                    ]))
                }
                if let stack = entry.stack, !stack.isEmpty {
                    actions.append(.object([
                        "id": .string("stack"),
                        "label": .string(isStackExpanded ? "Hide stack trace" : "Stack trace"),
                        "hostAction": .string("toolCalls.toggleSub"),
                        "actionKey": .string(stackKey),
                        "actionValue": .string(""),
                        "callId": .string(id),
                        "testId": .string("NativeTool.logs.stackToggle.\(group.id)"),
                    ]))
                }
                rows.append(makeItemRow(
                    id: "\(id):logs:row:\(group.id)",
                    callId: id,
                    title: String(lvlTitle),
                    subtitle: sub,
                    bodyText: isMsgExpanded ? "" : (isLong ? preview + "…" : clean),
                    bodyIsCode: true,
                    bodyTestId: isMsgExpanded ? "" : "NativeTool.logs.message.\(group.id)",
                    metaText: timeStr,
                    badgeText: group.count > 1 ? "Repeated \(group.count) times" : "",
                    badgeColor: lvlColor,
                    iconSf: lvlSf,
                    iconColor: lvlColor,
                    titleColor: lvlColor,
                    cardTint: lvlColor,
                    cardBorder: lvlColor,
                    actions: actions,
                    testId: "NativeTool.logs.row.\(group.id)"
                ))
                if isMsgExpanded {
                    rows.append(makeCodeRow(
                        id: "\(id):logs:full:\(group.id)",
                        callId: id,
                        code: entry.message,
                        compact: true,
                        testId: "NativeTool.logs.message.\(group.id)"
                    ))
                }
                if isStackExpanded, let stack = entry.stack, !stack.isEmpty {
                    rows.append(makeCodeRow(
                        id: "\(id):logs:stack:\(group.id)",
                        callId: id,
                        title: "Stack trace",
                        code: stack,
                        compact: true,
                        testId: "NativeTool.logs.stack.\(group.id)"
                    ))
                }
            }
            if ordered.count > limit {
                rows.append(makeActionButtonRow(
                    id: "\(id):logs:more",
                    callId: id,
                    title: "Show more (\(ordered.count - limit) remaining)",
                    iconSf: "ellipsis.circle",
                    color: "primary",
                    hostAction: "toolCalls.showMore",
                    actionKey: "\(id):logs",
                    actionValue: "\(limit + 100)",
                    testId: "NativeTool.logs.more"
                ))
            }
        }
        appendParametersDisclosure(idPrefix: "\(id):logs:capturedWith", callId: id, args: content.args, title: "Captured with", state: state, into: &rows)
    }

    private static func logLevelRole(_ level: String) -> String {
        switch level {
        case "ERROR": return "error"
        case "WARN": return "warning"
        case "INFO": return "blue"
        default: return "mutedText"
        }
    }

    private static func logLevelSf(_ level: String) -> String {
        switch level {
        case "ERROR": return "xmark.octagon.fill"
        case "WARN": return "exclamationmark.triangle.fill"
        case "INFO": return "info.circle.fill"
        default: return "text.alignleft"
        }
    }

    private static func appendTodosRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let todos = content.args["todos"]?.toolArray ?? content.args["plan"]?.toolArray ?? content.args["steps"]?.toolArray ?? []
        let completed = todos.filter { ["completed", "done"].contains($0.objectValue?.string("status") ?? "") }.count
        let pct = todos.isEmpty ? 0 : (Double(completed) / Double(todos.count) * 100.0)
        rows.append(makeProgressRow(
            id: "\(id):todos:progress",
            callId: id,
            title: "Tasks",
            percent: pct,
            subtitle: "\(completed) of \(todos.count) completed",
            color: completed == todos.count && !todos.isEmpty ? "success" : "primary",
            testId: "NativeTool.todos"
        ))
        for (idx, todo) in todos.enumerated() {
            let fields = todo.objectValue ?? [:]
            let st = fields.string("status") ?? "pending"
            let title = fields.string("content") ?? fields.string("step") ?? fields.string("title") ?? "Task"
            let active = st == "in_progress" ? (fields.string("activeForm") ?? "") : ""
            let (sf, color, done): (String, String, Bool) = {
                switch st {
                case "completed", "done": return ("checkmark.circle.fill", "success", true)
                case "in_progress": return ("play.circle.fill", "blue", false)
                case "skipped": return ("forward.circle", "mutedText", true)
                case "failed": return ("xmark.circle.fill", "error", false)
                default: return ("circle", "mutedText", false)
                }
            }()
            rows.append(makeItemRow(
                id: "\(id):todos:item:\(idx)",
                callId: id,
                title: title,
                subtitle: active,
                badgeText: st == "in_progress" ? "In progress" : st == "failed" ? "Failed" : st == "skipped" ? "Skipped" : "",
                badgeColor: color,
                iconSf: sf,
                iconColor: color,
                titleColor: done ? "mutedText" : "text",
                isDone: done
            ))
        }
        appendParametersDisclosure(idPrefix: "\(id):todos:params", callId: id, args: content.args, excluding: ["todos", "plan", "steps"], state: state, into: &rows)
        appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
    }

    private static func appendEvaluateRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let reason = content.string("reason", "description")
        if !reason.isEmpty {
            rows.append(makeEntityHeaderRow(id: "\(id):eval:reason", callId: id, title: reason, iconSf: "text.magnifyingglass", iconColor: "mutedText"))
        }
        // Includes `"input"` for Codex `exec` custom_tool_call payloads (obs_mxrmp4oc_de426090).
        let source = content.string("expression", "code", "script", "input")
        if !source.isEmpty {
            rows.append(makeCodeRow(
                id: "\(id):eval:code",
                callId: id,
                title: "JavaScript",
                code: source,
                language: "javascript",
                numbered: true,
                testId: "NativeTool.expression"
            ))
        }
        appendParametersDisclosure(
            idPrefix: "\(id):eval:params",
            callId: id,
            args: content.args,
            excluding: ["reason", "description", "expression", "code", "script", "input"],
            state: state,
            into: &rows
        )
        appendResultRows(content: content, title: "Result", textSyntax: "auto", state: state, into: &rows)
    }

    private static func appendWebRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let address = content.string("url", "uri")
        let query = content.string("query", "search_term")
        let method = content.kind == .http ? (content.string("method").isEmpty ? "GET" : content.string("method").uppercased()) : ""
        let validUrl = URL(string: address).flatMap { ["http", "https"].contains($0.scheme) ? address : nil }
        rows.append(makeEntityHeaderRow(
            id: "\(id):web:head",
            callId: id,
            title: !query.isEmpty ? query : (validUrl ?? address.nilIfEmpty ?? "Web request"),
            subtitle: !query.isEmpty && validUrl != nil ? validUrl! : content.string("prompt", "question"),
            iconSf: !query.isEmpty ? "magnifyingglass" : "globe",
            iconColor: "primary",
            pillText: method,
            pillColor: "primary",
            url: query.isEmpty ? validUrl : nil
        ))
        appendParametersDisclosure(
            idPrefix: "\(id):web:params",
            callId: id,
            args: content.args,
            excluding: ["url", "uri", "query", "search_term", "prompt", "question", "method"],
            state: state,
            into: &rows
        )
        let rawText = content.kind == .web ? ToolValue.plainText(content.output) : nil
        let (inlineLinks, remainingProse) = extractInlineSearchLinks(from: rawText)
        let matches = content.output?.objectValue?["results"]?.toolArray ?? inlineLinks
        if !matches.isEmpty {
            for (idx, match) in matches.enumerated() {
                let fields = match.objectValue ?? [:]
                let url = fields.string("url")
                let valid = url.flatMap { URL(string: $0).flatMap { ["http", "https"].contains($0.scheme) ? url : nil } }
                rows.append(makeItemRow(
                    id: "\(id):web:res:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Search results" : "",
                    title: fields.string("title") ?? valid ?? "Result",
                    subtitle: valid ?? "",
                    bodyText: fields.string("snippet") ?? fields.string("description") ?? "",
                    iconSf: "globe",
                    iconColor: "primary",
                    titleColor: valid != nil ? "primary" : "text",
                    url: valid,
                    itemAction: valid != nil ? "openUrl" : ""
                ))
            }
            if let remainingProse, !remainingProse.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):web:prose", callId: id, title: "Response", content: remainingProse, foldMode: "tall"))
            }
        } else if content.kind == .web, let rawText, !rawText.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):web:resp", callId: id, title: "Response", content: rawText, foldMode: "tall"))
        } else {
            appendResultRows(content: content, title: "Response", textSyntax: nil, state: state, into: &rows)
        }
    }

    private static func extractInlineSearchLinks(from text: String?) -> ([CmsJSON], String?) {
        guard let text, let range = text.range(of: #"(?m)^Links:\s*(\[\{.*\}\])\s*$"#, options: .regularExpression) else {
            return ([], text)
        }
        let line = String(text[range])
        guard let start = line.firstIndex(of: "["),
              let parsed = ToolValue.parse(String(line[start...])).toolArray,
              !parsed.isEmpty else {
            return ([], text)
        }
        var remaining = text
        remaining.removeSubrange(range)
        let cleaned = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
        return (parsed, cleaned.isEmpty ? nil : cleaned)
    }

    private static func appendAgentRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let desc = content.string("description", "subagent_type", "agent_type", "family", "Role")
        if !desc.isEmpty {
            rows.append(makeEntityHeaderRow(id: "\(id):agent:desc", callId: id, title: desc, iconSf: "person.crop.circle", iconColor: "primary"))
        }
        let prompt = content.string("prompt", "Prompt", "message", "task")
        if !prompt.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):agent:task", callId: id, title: "Task", content: prompt, foldMode: "short"))
        }
        appendParametersDisclosure(
            idPrefix: "\(id):agent:params",
            callId: id,
            args: content.args,
            excluding: ["description", "subagent_type", "agent_type", "family", "Role", "prompt", "Prompt", "message", "task"],
            state: state,
            into: &rows
        )
        appendResultRows(content: content, title: "Response", textSyntax: nil, state: state, into: &rows)
    }

    private static func appendAgentCommsRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        guard let shown = content.call.agentComms else {
            let sent = content.string("task", "message")
            if !sent.isEmpty { rows.append(makeMarkdownRow(id: "\(id):ac:msg", callId: id, title: "Message", content: sent, foldMode: "short")) }
            appendParametersDisclosure(idPrefix: "\(id):ac:params", callId: id, args: content.args, excluding: ["task", "message"], state: state, into: &rows)
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
            return
        }
        let identity = ModelIdentity.resolve(modelId: shown.target.model)
        let runtime = NativeAgentRuntime.text(harness: shown.target.harness, model: shown.target.model, shown.target.machine.map { "on \($0)" })
        rows.append(makeEntityHeaderRow(
            id: "\(id):ac:who",
            callId: id,
            eyebrow: shown.verb,
            title: shown.target.name,
            subtitle: runtime,
            glyphText: identity?.glyph ?? "◆",
            glyphColor: modelColorHex(shown.target.model),
            testId: "NativeTool.agent.who"
        ))
        let tone = shown.status.tone
        let failed = tone == "error"
        let done = tone == "ok"
        let live = content.running && !failed && !done
        rows.append(makeBannerRow(
            id: "\(id):ac:status",
            callId: id,
            title: shown.status.text,
            color: failed ? "error" : done ? "success" : "warning",
            iconSf: failed ? "exclamationmark.circle.fill" : done ? "checkmark.circle.fill" : "clock",
            isRunning: live,
            testId: "NativeTool.agent.status"
        ))
        if let sent = shown.sent, !sent.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):ac:sent", callId: id, title: content.args["task"] != nil ? "Task" : "Message", content: sent, foldMode: "short", testId: "NativeTool.agent.sent"))
        }
        if let reply = shown.reply, !reply.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):ac:reply", callId: id, title: "Reply", content: reply, foldMode: "tall", testId: "NativeTool.agent.reply"))
        }
        if shown.unreadResult == true, content.output != nil {
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
        }
        if let caption = shown.caption, !caption.isEmpty {
            rows.append(makeItemRow(id: "\(id):ac:caption", callId: id, title: caption, titleColor: "mutedText"))
        }
        if let detailRows = shown.details, !detailRows.isEmpty {
            let subKey = "\(id):ac:details"
            let open = state.expandedSubKeys.contains(subKey)
            rows.append(makeDisclosureHeaderRow(id: "\(id):ac:detailsToggle", callId: id, subKey: subKey, title: "Details", subtitle: "", isExpanded: open))
            if open {
                let pairs = detailRows.map { ($0.label, $0.value, NativeToolNarrative.isLiteralField($0.label)) }
                appendKvGridChunks(idPrefix: "\(id):ac:detailsGrid", callId: id, title: "", pairs: pairs, testId: "NativeTool.agent.details", into: &rows)
            }
        }
        appendParametersDisclosure(
            idPrefix: "\(id):ac:other",
            callId: id,
            args: content.args,
            excluding: ["task", "message", "agentId", "handle", "title", "harness", "model", "cwd", "effort", "wait", "timeoutSec", "expectReply", "device", "machine"],
            title: "Other parameters",
            state: state,
            into: &rows
        )
    }

    private static func appendAgentListRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        guard let list = NativeAgentList(content.output) else {
            appendParametersDisclosure(idPrefix: "\(id):al:params", callId: id, args: content.args, state: state, into: &rows)
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
            return
        }
        let asOf = content.call.timestamp > 0 ? Date(timeIntervalSince1970: content.call.timestamp / 1000) : Date()
        rows.append(makeEntityHeaderRow(
            id: "\(id):al:summary",
            callId: id,
            title: list.machine.map { "On \($0)" } ?? "Agents",
            subtitle: list.summary,
            iconSf: "desktopcomputer",
            iconColor: "mutedText",
            testId: "NativeTool.agentList.summary"
        ))
        let limit = state.visibleLimits["\(id):agentList"] ?? 20
        for (idx, agent) in list.agents.prefix(limit).enumerated() {
            let runtime = NativeAgentRuntime.text(harness: agent.harness, model: agent.model, agent.lastActive.map { NativeAgentList.ago($0, asOf: asOf) })
            let working = agent.status == "running"
            let waiting = agent.status == "waiting_for_input"
            var tags: [(String, String)] = []
            let place = [agent.folder, agent.branch].compactMap { $0 }.joined(separator: " · ")
            if !place.isEmpty { tags.append((place, "mutedText")) }
            if let dev = agent.device { tags.append((dev, "mutedText")) }
            if agent.startedByCaller { tags.append(("Started by this chat", "primary")) }
            rows.append(makeItemRow(
                id: "\(id):al:row:\(agent.id)",
                callId: id,
                title: agent.title,
                subtitle: runtime,
                bodyText: agent.activity ?? "",
                badgeText: working ? "Working" : waiting ? "Needs input" : "Idle",
                badgeColor: working ? "warning" : waiting ? "blue" : "mutedText",
                iconSf: "bubble.left.and.bubble.right",
                iconColor: modelColorHex(agent.model),
                tags: tags,
                testId: "NativeTool.agentList.row.\(idx)"
            ))
        }
        if list.agents.count > limit {
            rows.append(makeActionButtonRow(
                id: "\(id):al:more",
                callId: id,
                title: "Show more (\(list.agents.count - limit) remaining)",
                iconSf: "ellipsis.circle",
                color: "primary",
                hostAction: "toolCalls.showMore",
                actionKey: "\(id):agentList",
                actionValue: "\(limit + 40)"
            ))
        }
        for (idx, del) in list.inFlight.enumerated() {
            rows.append(makeItemRow(id: "\(id):al:inflight:\(idx)", callId: id, sectionTitle: idx == 0 ? "In flight" : "", title: del.summary, metaText: del.state, iconSf: "paperplane", iconColor: "mutedText"))
        }
        for (idx, mac) in list.otherMachines.enumerated() {
            rows.append(makeItemRow(id: "\(id):al:mac:\(idx)", callId: id, sectionTitle: idx == 0 ? "Other Macs" : "", title: mac, iconSf: "desktopcomputer", iconColor: "mutedText"))
        }
        let subKey = "\(id):al:details"
        let open = state.expandedSubKeys.contains(subKey)
        rows.append(makeDisclosureHeaderRow(id: "\(id):al:detailsToggle", callId: id, subKey: subKey, title: "Details", isExpanded: open))
        if open {
            appendKvGridChunks(idPrefix: "\(id):al:ids", callId: id, title: "Agent IDs", pairs: list.ids.map { ($0.label, $0.value, true) }, into: &rows)
            appendJsonObjectRows(idPrefix: "\(id):al:rest", callId: id, title: "", object: list.rest(filter: content.args), state: state, into: &rows)
        }
    }

    private static func appendChatSessionsRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let isPresent = content.kind == .chatPresent
        if !isPresent {
            let q = content.string("query")
            if !q.isEmpty {
                rows.append(makeEntityHeaderRow(id: "\(id):cs:q", callId: id, title: q, iconSf: "magnifyingglass", iconColor: "primary"))
            }
            if let st = content.call.agentComms?.status {
                rows.append(makeBannerRow(id: "\(id):cs:st", callId: id, title: st.text, color: st.tone == "error" ? "error" : st.tone == "ok" ? "success" : "warning", iconSf: "info.circle", isRunning: content.running))
            }
        }
        let items = NativeChatSessionListResolver.extractItems(from: content)
        let title = content.call.agentComms?.title ?? content.string("title").nilIfEmpty
        if items.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):cs:empty",
                callId: id,
                title: content.running ? (isPresent ? "Loading chats…" : "Searching chats…") : (isPresent ? "No chats to display" : "No matching chats"),
                color: "mutedText",
                iconSf: "bubble.left.and.bubble.right",
                isRunning: content.running
            ))
        } else {
            for (idx, item) in items.enumerated() {
                let runtime = NativeAgentRuntime.text(harness: item.harness, model: item.model, item.machine.map { "on \($0)" })
                let snippet = item.snippets?.first?.text ?? item.lastReply ?? item.currentTask ?? item.note ?? ""
                rows.append(makeItemRow(
                    id: "\(id):cs:item:\(item.id)",
                    callId: id,
                    sectionTitle: idx == 0 ? (title ?? (isPresent ? "Chats" : "Matching chats")) : "",
                    title: item.title ?? item.chatId,
                    subtitle: runtime,
                    bodyText: snippet,
                    badgeText: item.status ?? "",
                    badgeColor: item.status == "running" ? "warning" : "mutedText",
                    iconSf: "bubble.left.and.bubble.right",
                    iconColor: "primary",
                    titleColor: "primary",
                    itemAction: "openChat",
                    targetChatId: item.chatId,
                    testId: idx == 0 ? "NativeTool.chatSessions" : ""
                ))
            }
        }
        appendParametersDisclosure(idPrefix: "\(id):cs:details", callId: id, args: content.args, title: "Details", state: state, into: &rows)
    }

    private static func appendSecureConnectionRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        var payloadObj: [String: CmsJSON]? = nil
        var value = content.output
        for _ in 0..<6 {
            if let obj = value?.objectValue {
                if obj["captureUrl"] != nil { payloadObj = obj; break }
                value = obj["result"] ?? obj["structuredContent"]
            } else if let text = value?.stringValue {
                value = ToolValue.parse(text)
            } else { break }
        }
        if let payload = payloadObj, let raw = payload.string("captureUrl"), let url = URL(string: raw), SecureConnectionRequest.recognizes(url) {
            let conn = payload["connection"]?.objectValue
            let connId = conn?.string("id") ?? id
            let saved = state.savedSecureConnectionIds.contains(connId)
            let perms = payload.string("requestKind") == "permissions"
            let name = conn?.string("name") ?? "Secure connection"
            let msg = saved
                ? (perms ? "Your API access has been updated." : "Your key has been saved privately.")
                : (perms ? "Review API access for your saved credential. No need to enter the key again." : "Save your API key privately. You can configure API access later.")
            rows.append(makeBannerRow(
                id: "\(id):sec:card",
                callId: id,
                title: name,
                subtitle: msg,
                color: saved ? "success" : "primary",
                iconSf: saved ? "checkmark.shield.fill" : "lock.shield"
            ))
            if !saved {
                rows.append(makeActionButtonRow(
                    id: "\(id):sec:cta",
                    callId: id,
                    title: perms ? "Review API access" : "Save credential securely",
                    iconSf: "lock.shield",
                    color: "primary",
                    hostAction: "toolCalls.openSecureConnection",
                    actionKey: connId,
                    actionUrl: raw,
                    testId: "NativeTool.secureConnection.connect"
                ))
            }
        } else {
            rows.append(makeBannerRow(
                id: "\(id):sec:none",
                callId: id,
                title: content.running ? "Preparing a private connection…" : "Secure connection link unavailable",
                subtitle: content.running ? "" : "Request a new one in the chat.",
                color: "mutedText",
                iconSf: "lock.shield",
                isRunning: content.running
            ))
        }
    }

    private static func appendHostRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        if let obj = content.output?.objectValue {
            let name = obj.string("machineName") ?? obj.string("_deviceLabel") ?? "Host"
            let relay = obj.string("relayState") ?? (obj.bool("available") == true ? "Available" : nil)
            var badges: [(String, String, String, String)] = []
            if let relay { badges.append(("Relay: \(relay)", relay.lowercased().contains("connect") || relay == "Available" ? "success" : "warning", "network", "hub")) }
            if let build = obj.string("build") { badges.append(("Build \(build)", "mutedText", "hammer", "build")) }
            rows.append(makeEntityHeaderRow(id: "\(id):host:head", callId: id, title: name, iconSf: "desktopcomputer", iconColor: "primary", badges: badges))
            if let phones = obj["phones"]?.toolArray, !phones.isEmpty {
                for (idx, p) in phones.enumerated() {
                    let po = p.objectValue ?? [:]
                    rows.append(makeItemRow(
                        id: "\(id):host:phone:\(idx)",
                        callId: id,
                        sectionTitle: idx == 0 ? "Paired phones" : "",
                        title: po.string("name") ?? po.string("model") ?? "iPhone",
                        subtitle: [po.string("model"), po.string("build")].compactMap { $0 }.joined(separator: " · "),
                        badgeText: po.bool("agent_loaded") == true ? "Ready" : "Idle",
                        badgeColor: po.bool("agent_loaded") == true ? "success" : "mutedText",
                        iconSf: "iphone",
                        iconColor: "primary"
                    ))
                }
            }
            let rest = obj.filter { !["machineName", "relayState", "build", "phones", "_device", "_deviceLabel"].contains($0.key) }
            if !rest.isEmpty {
                appendJsonObjectRows(idPrefix: "\(id):host:rest", callId: id, title: "Details", object: rest, state: state, into: &rows)
            }
        } else {
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
        }
        appendParametersDisclosure(idPrefix: "\(id):host:params", callId: id, args: content.args, state: state, into: &rows)
    }

    private static func appendImageRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        var sources: [(String, String, String)] = [] // (title, subtitle, dataOrUrl)
        var offloadedNotes: [(String, String)] = []
        if let obj = content.output?.objectValue {
            let app = obj.string("app") ?? obj.string("_deviceLabel")
            let dims: String? = {
                if let w = obj.double("pixelWidth") ?? obj.double("width"), let h = obj.double("pixelHeight") ?? obj.double("height") {
                    return "\(Int(w))×\(Int(h))"
                }
                if let scr = obj["screen"]?.objectValue, let w = scr.double("w"), let h = scr.double("h") {
                    return "\(Int(w))×\(Int(h))"
                }
                return nil
            }()
            let metaSubtitle = [app, obj.string("modelName"), dims].compactMap { $0 }.joined(separator: " · ")
            let decoded = NativeToolImage.allSources(obj)
            for (idx, src) in decoded.enumerated() {
                sources.append((decoded.count == 1 ? "Screenshot" : "Image \(idx + 1)", metaSubtitle, src))
            }
            if sources.isEmpty {
                // Check for transcript-offloaded image placeholders so we show a clean attachment badge instead of raw JSON.
                for key in ["jpeg", "screenshotJpegBase64", "imageData"] {
                    if let raw = obj.string(key), raw.hasPrefix("[attached as image") {
                        offloadedNotes.append((metaSubtitle.isEmpty ? "Screenshot" : metaSubtitle, raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))))
                    }
                }
                if let blobs = obj["blobs"]?.toolArray {
                    for blob in blobs {
                        if let bo = blob.objectValue, let data = bo.string("data"), data.hasPrefix("[attached as image") {
                            offloadedNotes.append((bo.string("name") ?? "Image", data.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))))
                        }
                    }
                }
            }
            if let text = obj.string("text"), !text.isEmpty {
                rows.append(makeItemRow(id: "\(id):img:text", callId: id, title: text, iconSf: "photo.on.rectangle", iconColor: "primary"))
            }
        }
        if !sources.isEmpty {
            for (idx, item) in sources.enumerated() {
                rows.append([
                    "id": .string("\(id):img:\(idx)"),
                    "callId": .string(id),
                    "rowKind": .string("image"),
                    "title": .string(item.0),
                    "subtitle": .string(item.1),
                    "imageSrc": .string(item.2),
                    "offloadedNote": .string(""),
                ])
            }
        } else if !offloadedNotes.isEmpty {
            for (idx, note) in offloadedNotes.enumerated() {
                rows.append([
                    "id": .string("\(id):img:off:\(idx)"),
                    "callId": .string(id),
                    "rowKind": .string("image"),
                    "title": .string(note.0),
                    "subtitle": .string(""),
                    "imageSrc": .string(""),
                    "offloadedNote": .string(note.1),
                ])
            }
        } else {
            appendResultRows(content: content, title: "Screenshot", textSyntax: nil, state: state, into: &rows)
        }
        appendParametersDisclosure(idPrefix: "\(id):img:params", callId: id, args: content.args, state: state, into: &rows)
    }

    // MARK: - Shared generic value & helper builders

    static func appendFieldsRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let primaryArgs = content.args.filter { !$0.key.hasPrefix("_") && $0.key != "toolSummary" }
        let metaArgs = content.args.filter { $0.key.hasPrefix("_") || $0.key == "toolSummary" }
        if !primaryArgs.isEmpty {
            appendJsonObjectRows(idPrefix: "\(id):fields:args", callId: id, title: "Parameters", object: primaryArgs, state: state, into: &rows)
        }
        appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
        if !metaArgs.isEmpty {
            appendParametersDisclosure(idPrefix: "\(id):fields:meta", callId: id, args: metaArgs, title: "Metadata", state: state, into: &rows)
        }
    }

    static func appendParametersDisclosure(
        idPrefix: String,
        callId: String,
        args: [String: CmsJSON],
        excluding: Set<String> = [],
        title: String = "Parameters",
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let fields = args.filter { !excluding.contains($0.key) && $0.value != .null }
        guard !fields.isEmpty else { return }
        let open = state.expandedSubKeys.contains(idPrefix)
        rows.append(makeDisclosureHeaderRow(
            id: "\(idPrefix):toggle",
            callId: callId,
            subKey: idPrefix,
            title: title,
            subtitle: "\(fields.count) \(fields.count == 1 ? "field" : "fields")",
            isExpanded: open
        ))
        if open {
            appendJsonObjectRows(idPrefix: "\(idPrefix):body", callId: callId, title: "", object: fields, state: state, into: &rows)
        }
    }

    static func appendResultRows(
        content: NativeToolContent,
        title: String,
        textSyntax: String?,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        guard let rawOutput = content.output else {
            rows.append(makeBannerRow(
                id: "\(id):res:empty",
                callId: id,
                title: title,
                subtitle: content.running ? "Waiting for result…" : "No output was recorded.",
                color: "mutedText",
                iconSf: content.running ? "clock" : "minus.circle",
                isRunning: content.running
            ))
            return
        }
        let output = textSyntax == nil ? NativeToolNarrative.expanded(rawOutput) : rawOutput
        switch output {
        case .string(let text):
            if NativeToolNarrative.isProse(text, enabled: true, hasSyntax: textSyntax != nil) {
                rows.append(makeMarkdownRow(id: "\(id):res:md", callId: id, title: title, content: text, foldMode: "tall", testId: "ToolCallDetails.result"))
            } else if text.contains("\n") || (textSyntax != nil && !text.isEmpty) {
                rows.append(makeCodeRow(id: "\(id):res:code", callId: id, title: title, code: text, language: textSyntax, testId: "ToolCallDetails.result"))
            } else {
                rows.append(makeItemRow(id: "\(id):res:str", callId: id, sectionTitle: title, title: ToolValue.cleanTerminal(text.isEmpty ? "Empty text" : text), testId: "ToolCallDetails.result"))
            }
        case .object(let obj):
            if let imgSrc = NativeToolImage.source(obj) {
                rows.append([
                    "id": .string("\(id):res:img"),
                    "callId": .string(id),
                    "rowKind": .string("image"),
                    "title": .string(title),
                    "subtitle": .string(""),
                    "imageSrc": .string(imgSrc),
                    "offloadedNote": .string(""),
                ])
                return
            }
            // Strip noisy _device* plumbing into a secondary Metadata disclosure so results read cleanly!
            let primary = obj.filter { !$0.key.hasPrefix("_") }
            let meta = obj.filter { $0.key.hasPrefix("_") }
            if primary.isEmpty && meta.isEmpty {
                rows.append(makeItemRow(id: "\(id):res:none", callId: id, sectionTitle: title, title: "None", titleColor: "mutedText"))
            } else {
                if !primary.isEmpty {
                    appendJsonObjectRows(idPrefix: "\(id):res:obj", callId: id, title: title, object: primary, textSyntax: textSyntax, state: state, resultIdentifier: "ToolCallDetails.result", into: &rows)
                }
                if !meta.isEmpty {
                    appendParametersDisclosure(idPrefix: "\(id):res:meta", callId: id, args: meta, title: "Device metadata", state: state, into: &rows)
                }
            }
        case .array(let arr):
            if arr.isEmpty {
                rows.append(makeItemRow(id: "\(id):res:emptyArr", callId: id, sectionTitle: title, title: "None", titleColor: "mutedText"))
            } else {
                let limit = state.visibleLimits["\(id):res:arr"] ?? 40
                for (idx, item) in arr.prefix(limit).enumerated() {
                    rows.append(makeItemRow(
                        id: "\(id):res:arr:\(idx)",
                        callId: id,
                        sectionTitle: idx == 0 ? title : "",
                        title: item.displayString,
                        pillText: "\(idx + 1)",
                        pillColor: "mutedText"
                    ))
                }
                if arr.count > limit {
                    rows.append(makeActionButtonRow(
                        id: "\(id):res:arrMore",
                        callId: id,
                        title: "Show more (\(arr.count - limit) remaining)",
                        iconSf: "ellipsis.circle",
                        color: "primary",
                        hostAction: "toolCalls.showMore",
                        actionKey: "\(id):res:arr",
                        actionValue: "\(limit + 100)"
                    ))
                }
            }
        case .number, .bool, .null:
            rows.append(makeItemRow(id: "\(id):res:scalar", callId: id, sectionTitle: title, title: scalarDisplayString(output), testId: "ToolCallDetails.result"))
        }
    }

    static func scalarDisplayString(_ item: CmsJSON) -> String {
        switch item {
        case .bool(let yes): return yes ? "Yes" : "No"
        case .null: return "No value"
        default: return item.displayString
        }
    }

    static func appendJsonObjectRows(
        idPrefix: String,
        callId: String,
        title: String,
        object: [String: CmsJSON],
        textSyntax: String? = nil,
        state: ToolCallDetailsCmsState,
        resultIdentifier: String = "",
        into rows: inout [[String: CmsJSON]]
    ) {
        let sortedKeys = object.keys.sorted()
        var scalars: [(String, String, Bool)] = []
        var blocks: [(String, CmsJSON)] = []
        for k in sortedKeys {
            guard let item = object[k] else { continue }
            let syntax: NativeToolCodeSyntax? = ["stdout", "stderr", "output", "text", "content"].contains(k) ? textSyntax.map { $0 == "auto" ? .automatic : .language($0) } : nil
            if NativeToolValueView.isCompactFieldControl(key: k, item: item, textSyntax: syntax, narrative: true) {
                scalars.append((ToolValue.title(k), scalarDisplayString(item), NativeToolNarrative.isLiteralField(k)))
            } else {
                blocks.append((k, item))
            }
        }
        var usedTitle = false
        if !scalars.isEmpty {
            appendKvGridChunks(idPrefix: "\(idPrefix):kv", callId: callId, title: title, pairs: scalars, into: &rows)
            usedTitle = true
        }
        for (k, item) in blocks {
            let label = ToolValue.title(k)
            if item.objectValue != nil || item.toolArray != nil {
                let subKey = "\(idPrefix):f:\(k)"
                let open = state.expandedSubKeys.contains(subKey)
                let countText: String = {
                    if let arr = item.toolArray { return "\(arr.count) \(arr.count == 1 ? "item" : "items")" }
                    if let obj = item.objectValue { return "\(obj.count) \(obj.count == 1 ? "field" : "fields")" }
                    return ""
                }()
                rows.append(makeDisclosureHeaderRow(id: "\(subKey):t", callId: callId, subKey: subKey, title: label, subtitle: countText, isExpanded: open))
                if open {
                    if let subObj = item.objectValue {
                        appendJsonObjectRows(idPrefix: "\(subKey):o", callId: callId, title: "", object: subObj, state: state, into: &rows)
                    } else if let subArr = item.toolArray {
                        for (idx, elem) in subArr.prefix(40).enumerated() {
                            rows.append(makeItemRow(id: "\(subKey):a:\(idx)", callId: callId, title: elem.displayString, pillText: "\(idx + 1)", pillColor: "mutedText"))
                        }
                    }
                }
            } else if let text = item.stringValue {
                let fieldSyntax = ["stdout", "stderr", "output", "text", "content"].contains(k) ? textSyntax : nil
                if NativeToolNarrative.isProse(text, field: k, enabled: true, hasSyntax: fieldSyntax != nil) {
                    rows.append(makeMarkdownRow(id: "\(idPrefix):md:\(k)", callId: callId, title: usedTitle ? label : (title.isEmpty ? label : "\(title) · \(label)"), content: text, foldMode: "short"))
                } else {
                    rows.append(makeCodeRow(
                        id: "\(idPrefix):code:\(k)",
                        callId: callId,
                        title: label,
                        code: text,
                        language: fieldSyntax,
                        testId: (k == "stdout" || k == "output") && !resultIdentifier.isEmpty ? resultIdentifier : ""
                    ))
                }
                usedTitle = true
            }
        }
    }

    static func appendKvGridChunks(
        idPrefix: String,
        callId: String,
        title: String,
        pairs: [(label: String, value: String, isCode: Bool)],
        testId: String = "",
        into rows: inout [[String: CmsJSON]]
    ) {
        guard !pairs.isEmpty else { return }
        let chunkSize = 12
        var start = 0
        var chunkIndex = 0
        while start < pairs.count {
            let end = min(start + chunkSize, pairs.count)
            let slice = pairs[start..<end]
            let fieldObjs: [CmsJSON] = slice.enumerated().map { idx, pair in
                .object([
                    "id": .string("\(chunkIndex)-\(idx)"),
                    "label": .string(pair.label),
                    "value": .string(pair.value),
                    "isCode": .string(pair.isCode ? "true" : "false"),
                    "valueColor": .string("text"),
                ])
            }
            rows.append([
                "id": .string("\(idPrefix):\(chunkIndex)"),
                "callId": .string(callId),
                "rowKind": .string("kvGrid"),
                "title": .string(chunkIndex == 0 ? title : ""),
                "fields": .array(fieldObjs),
                "testId": .string(chunkIndex == 0 ? testId : ""),
            ])
            start = end
            chunkIndex += 1
        }
    }

    // MARK: - Row constructors

    static func makeActionButtonRow(
        id: String,
        callId: String,
        title: String,
        iconSf: String,
        color: String,
        hostAction: String,
        actionKey: String = "",
        actionTarget: String = "",
        actionUrl: String = "",
        actionValue: String = "",
        disabled: Bool = false,
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("actionButton"),
            "title": .string(title),
            "iconSf": .string(iconSf),
            "iconMaterial": .string(materialSymbol(forSf: iconSf)),
            "color": .string(color),
            "hostAction": .string(hostAction),
            "actionKey": .string(actionKey),
            "actionTarget": .string(actionTarget),
            "actionUrl": .string(actionUrl),
            "actionValue": .string(actionValue),
            "disabled": .string(disabled ? "true" : "false"),
            "testId": .string(testId),
        ]
    }

    static func makeBannerRow(
        id: String,
        callId: String,
        title: String,
        subtitle: String = "",
        color: String,
        iconSf: String,
        badgeText: String = "",
        badgeColor: String = "",
        isRunning: Bool = false,
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("banner"),
            "title": .string(title),
            "titleColor": .string(color == "error" ? "error" : "text"),
            "subtitle": .string(subtitle),
            "color": .string(color),
            "iconSf": .string(iconSf),
            "iconMaterial": .string(materialSymbol(forSf: iconSf)),
            "badgeText": .string(badgeText),
            "badgeColor": .string(badgeColor.isEmpty ? color : badgeColor),
            "isRunning": .string(isRunning ? "true" : "false"),
            "testId": .string(testId),
        ]
    }

    static func makeEntityHeaderRow(
        id: String,
        callId: String,
        eyebrow: String = "",
        title: String,
        subtitle: String = "",
        subtitleIsCode: Bool = false,
        iconSf: String = "",
        iconColor: String = "mutedText",
        glyphText: String = "",
        glyphColor: String = "mutedText",
        pillText: String = "",
        pillColor: String = "primary",
        url: String? = nil,
        badges: [(text: String, color: String, sf: String, material: String)] = [],
        testId: String = ""
    ) -> [String: CmsJSON] {
        let badgeObjs: [CmsJSON] = badges.prefix(8).enumerated().map { idx, b in
            .object([
                "id": .string("b-\(idx)"),
                "text": .string(b.text),
                "color": .string(b.color),
                "sf": .string(b.sf),
                "material": .string(b.material.isEmpty ? materialSymbol(forSf: b.sf) : b.material),
            ])
        }
        return [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("entityHeader"),
            "eyebrow": .string(eyebrow),
            "title": .string(title),
            "titleColor": .string(url != nil ? "primary" : "text"),
            "hasUrl": .string(url != nil ? "true" : "false"),
            "url": .string(url ?? ""),
            "subtitle": .string(subtitle),
            "subtitleIsCode": .string(subtitleIsCode ? "true" : "false"),
            "hasGlyph": .string(glyphText.isEmpty ? "false" : "true"),
            "glyphText": .string(glyphText),
            "glyphColor": .string(glyphColor),
            "hasIcon": .string(iconSf.isEmpty ? "false" : "true"),
            "iconSf": .string(iconSf),
            "iconMaterial": .string(materialSymbol(forSf: iconSf)),
            "iconColor": .string(iconColor),
            "hasPill": .string(pillText.isEmpty ? "false" : "true"),
            "pillText": .string(pillText),
            "pillColor": .string(pillColor),
            "badges": .array(badgeObjs),
            "testId": .string(testId),
        ]
    }

    static func makeMarkdownRow(
        id: String,
        callId: String,
        title: String = "",
        content: String,
        foldMode: String = "short",
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("markdown"),
            "title": .string(title),
            "content": .string(content),
            "foldMode": .string(foldMode),
            "testId": .string(testId),
        ]
    }

    static func makeCodeRow(
        id: String,
        callId: String,
        title: String = "",
        code: String,
        language: String? = nil,
        filePath: String = "",
        numbered: Bool = false,
        firstLine: Int = 1,
        readLineNumbers: Bool = false,
        compact: Bool = false,
        commandBreakLines: [Int] = [],
        commandPipeLines: [Int] = [],
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("code"),
            "title": .string(title),
            "code": .string(code),
            "language": .string(language ?? ""),
            "filePath": .string(filePath),
            "numbered": .string(numbered ? "true" : "false"),
            "firstLine": .number(Double(firstLine)),
            "readLineNumbers": .string(readLineNumbers ? "true" : "false"),
            "compact": .string(compact ? "true" : "false"),
            "commandBreakLines": .array(commandBreakLines.map { .number(Double($0)) }),
            "commandPipeLines": .array(commandPipeLines.map { .number(Double($0)) }),
            "testId": .string(testId),
        ]
    }

    static func makeDiffRow(
        id: String,
        callId: String,
        title: String = "",
        filePath: String = "",
        changeKind: String = "",
        patch: String = "",
        oldText: String = "",
        newText: String = "",
        includesPrefix: Bool = false,
        testId: String = "NativeTool.diff"
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("diff"),
            "title": .string(title),
            "filePath": .string(filePath),
            "changeKind": .string(changeKind),
            "patch": .string(patch),
            "oldText": .string(oldText),
            "newText": .string(newText),
            "includesPrefix": .string(includesPrefix ? "true" : "false"),
            "testId": .string(testId),
        ]
    }

    static func makeProgressRow(
        id: String,
        callId: String,
        title: String,
        percent: Double,
        subtitle: String,
        color: String = "primary",
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("progress"),
            "title": .string(title),
            "percent": .number(percent),
            "subtitle": .string(subtitle),
            "color": .string(color),
            "testId": .string(testId),
        ]
    }

    static func makeItemRow(
        id: String,
        callId: String,
        sectionTitle: String = "",
        sectionSubtitle: String = "",
        title: String,
        titleIsCode: Bool = false,
        subtitle: String = "",
        bodyText: String = "",
        bodyIsCode: Bool = false,
        bodyTestId: String = "",
        metaText: String = "",
        badgeText: String = "",
        badgeColor: String = "mutedText",
        iconSf: String = "",
        iconColor: String = "mutedText",
        pillText: String = "",
        pillColor: String = "mutedText",
        titleColor: String = "text",
        isDone: Bool = false,
        cardTint: String = "",
        cardBorder: String = "",
        tags: [(text: String, color: String)] = [],
        actions: [CmsJSON] = [],
        url: String? = nil,
        itemAction: String = "",
        targetChatId: String = "",
        testId: String = ""
    ) -> [String: CmsJSON] {
        let tagObjs: [CmsJSON] = tags.prefix(6).enumerated().map { idx, t in
            .object(["id": .string("t-\(idx)"), "text": .string(t.text), "color": .string(t.color)])
        }
        let hasTap = !itemAction.isEmpty || url != nil || !targetChatId.isEmpty
        let titleMode = titleIsCode ? "code" : (hasTap ? "tap" : "plain")
        return [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("item"),
            "sectionTitle": .string(sectionTitle),
            "sectionSubtitle": .string(sectionSubtitle),
            "title": .string(title),
            "titleIsCode": .string(titleIsCode ? "true" : "false"),
            "titleMode": .string(titleMode),
            "titleColor": .string(titleColor),
            "isDone": .string(isDone ? "true" : "false"),
            "hasUrl": .string(url != nil ? "true" : "false"),
            "hasTap": .string(hasTap ? "true" : "false"),
            "url": .string(url ?? ""),
            "itemAction": .string(itemAction),
            "targetChatId": .string(targetChatId),
            "subtitle": .string(subtitle),
            "bodyText": .string(bodyText),
            "bodyIsCode": .string(bodyIsCode ? "true" : "false"),
            "bodyTestId": .string(bodyTestId),
            "metaText": .string(metaText),
            "badgeText": .string(badgeText),
            "badgeColor": .string(badgeColor),
            "hasIcon": .string(iconSf.isEmpty ? "false" : "true"),
            "iconSf": .string(iconSf),
            "iconMaterial": .string(materialSymbol(forSf: iconSf)),
            "iconColor": .string(iconColor),
            "hasPill": .string(pillText.isEmpty ? "false" : "true"),
            "pillText": .string(pillText),
            "pillColor": .string(pillColor),
            "cardTint": .string(cardTint),
            "cardBorder": .string(cardBorder),
            "tags": .array(tagObjs),
            "actions": .array(actions),
            "testId": .string(testId),
        ]
    }

    static func makeDisclosureHeaderRow(
        id: String,
        callId: String,
        subKey: String,
        title: String,
        subtitle: String = "",
        isExpanded: Bool,
        testId: String = ""
    ) -> [String: CmsJSON] {
        [
            "id": .string(id),
            "callId": .string(callId),
            "rowKind": .string("disclosureHeader"),
            "subKey": .string(subKey),
            "title": .string(title),
            "subtitle": .string(subtitle),
            "isExpanded": .string(isExpanded ? "true" : "false"),
            "expandedState": .string(isExpanded ? "Expanded" : "Collapsed"),
            "testId": .string(testId),
        ]
    }

    static func makeFilterPill(
        callId: String,
        id: String,
        label: String,
        count: String,
        value: String,
        selected: Bool,
        color: String,
        testId: String = ""
    ) -> CmsJSON {
        .object([
            "callId": .string(callId),
            "id": .string(id),
            "label": .string(label),
            "count": .string(count),
            "value": .string(value),
            "bgColor": .string(selected ? color : "mutedText"),
            "borderColor": .string(selected ? color : "divider"),
            "textColor": .string(selected ? color : "mutedText"),
            "testId": .string(testId),
        ])
    }

    static func modelColorHex(_ modelId: String?) -> String {
        guard let id = modelId?.lowercased() else { return "mutedText" }
        if id.contains("claude") || id.contains("opus") || id.contains("sonnet") || id.contains("haiku") { return "orange" }
        if id.contains("gpt") || id.contains("codex") || id.contains("o1") || id.contains("o3") || id.contains("o4") { return "green" }
        if id.contains("gemini") || id.contains("neon") || id.contains("carbon") { return "blue" }
        return "primary"
    }

    static func materialSymbol(forSf sf: String) -> String {
        switch sf {
        case "": return ""
        case "terminal": return "terminal"
        case "doc.text", "doc": return "description"
        case "square.and.pencil", "pencil", "pencil.line": return "edit"
        case "doc.badge.gearshape": return "difference"
        case "doc.text.magnifyingglass", "magnifyingglass", "text.magnifyingglass": return "search"
        case "globe": return "language"
        case "chevron.left.forwardslash.chevron.right": return "code"
        case "person.crop.circle": return "account_circle"
        case "bubble.left.and.bubble.right", "text.bubble", "bubble.left.and.text.bubble.right": return "forum"
        case "checklist": return "checklist"
        case "text.alignleft": return "notes"
        case "wrench.and.screwdriver", "wrench": return "build"
        case "desktopcomputer": return "desktop_mac"
        case "camera", "photo", "photo.on.rectangle": return "photo_camera"
        case "lock.shield", "checkmark.shield.fill": return "shield"
        case "hand.tap", "hand.point.up.left": return "touch_app"
        case "clock.badge.checkmark", "clock", "clock.arrow.2.circlepath": return "schedule"
        case "keyboard": return "keyboard"
        case "slider.horizontal.3": return "tune"
        case "link": return "link"
        case "arrow.up.and.down": return "swap_vert"
        case "iphone", "iphone.radiowaves.left.and.right": return "smartphone"
        case "rectangle.3.group.bubble": return "view_quilt"
        case "flag.checkered": return "flag"
        case "eye": return "visibility"
        case "bell.badge": return "notifications_active"
        case "ladybug": return "bug_report"
        case "questionmark.bubble": return "help"
        case "book.pages": return "menu_book"
        case "checkmark.seal", "checkmark.seal.fill": return "verified"
        case "checkmark.circle", "checkmark.circle.fill": return "check_circle"
        case "exclamationmark.circle", "exclamationmark.circle.fill", "exclamationmark.bubble": return "error"
        case "exclamationmark.triangle", "exclamationmark.triangle.fill": return "warning"
        case "xmark.octagon.fill", "xmark.circle", "xmark.circle.fill": return "cancel"
        case "info.circle", "info.circle.fill": return "info"
        case "play.circle", "play.circle.fill": return "play_circle"
        case "forward.circle": return "skip_next"
        case "stop.circle": return "stop_circle"
        case "folder": return "folder"
        case "paperplane": return "send"
        case "arrow.triangle.2.circlepath", "arrow.counterclockwise": return "sync"
        case "ellipsis.circle": return "more_horiz"
        case "target": return "gps_fixed"
        case "bolt": return "bolt"
        case "viewfinder": return "center_focus_strong"
        case "person.circle": return "person"
        case "sparkles", "sparkles.rectangle.stack": return "auto_awesome"
        default: return "build"
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
