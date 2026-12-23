import Foundation

/// Prose needs no field-name registration. Explicit source/data fields and
/// dedicated code syntax keep their literal meaning throughout nested output.
enum NativeToolNarrative {
    private static let literalFields: Set<String> = ["code", "source", "sourcecode", "script", "command", "cmd", "expression", "patch", "diff",
        "stdout", "stderr", "stack", "stacktrace", "html", "css", "sql", "query", "regex", "pattern",
        "path", "filepath", "filename", "directory", "url", "uri"]

    static func isLiteralField(_ field: String?) -> Bool {
        literalFields.contains((field ?? "").replacingOccurrences(of: "[_-]", with: "", options: .regularExpression).lowercased())
    }

    static func isProse(_ text: String, field: String? = nil, enabled: Bool = true, hasSyntax: Bool = false) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !hasSyntax, !isLiteralField(field), !trimmed.isEmpty, !text.contains("\u{001B}") else { return false }
        if trimmed.range(of: #"^[\p{L}\p{N}_./:@%+=\\-]+$"#, options: .regularExpression) != nil { return false }
        if !trimmed.contains("\n"), trimmed.range(of: #"^(?:/|~/|\.\.?/|[A-Za-z]:[\\/]|[a-z][a-z0-9+.-]*://)"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return true
    }

    /// Decode structured JSON strings anywhere in a result, preserving literal
    /// fields and bounding malformed/deep transport wrappers.
    static func expanded(_ value: CmsJSON, field: String? = nil, depth: Int = 0) -> CmsJSON {
        guard depth < 12, !isLiteralField(field) else { return value }
        switch value {
        case .string(let text):
            let parsed = ToolValue.parse(text)
            guard parsed.objectValue != nil || parsed.toolArray != nil else { return value }
            return expanded(parsed, field: field, depth: depth + 1)
        case .object(let object):
            return .object(Dictionary(uniqueKeysWithValues: object.map { key, item in (key, expanded(item, field: key, depth: depth + 1)) }))
        case .array(let items): return .array(items.map { expanded($0, field: field, depth: depth + 1) })
        default: return value
        }
    }

    static func allowsLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return true }
        return ["https", "http", "mailto", "tel", "file", "ripul"].contains(scheme)
    }
}

/// The native counterpart of the web field/result renderer registries. The
/// bridge supplies the web normalizer's canonical name; aliases here also cover
/// CLI-native tools that intentionally keep their own names in the web stream.
enum NativeToolRendererKind: String {
    case terminal, read, write, edit, patch, grep, glob, logs, evaluate, todos, web, agent, agentComms, agentList, chatSearch, chatPresent, http, tools, host, image, secureConnection
    case deviceAction, screenInspect, milestone, observation, schedule, bug, question, readChat, roomPost, guide, decision
    case fields

    static func normalizedName(_ toolName: String) -> String {
        toolName.replacingOccurrences(of: "^functions[._]+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^mcp_+ripul_(?:tools|permissions)_+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^[0-9a-f]{8}_", with: "", options: .regularExpression)
            .components(separatedBy: ":")[0].lowercased()
    }

    static func resolve(_ toolName: String) -> Self {
        let name = normalizedName(toolName)
        switch name {
        case "bash", "exec_command", "shell_command", "shell", "run_command", "host_run_command", "write_stdin": return .terminal
        case "read", "read_file", "view_file": return .read
        case "write", "write_file", "write_to_file": return .write
        case "edit", "edit_file", "multiedit", "replace_file_content", "multi_replace_file_content": return .edit
        case "apply_patch": return .patch
        case "grep", "grep_search", "searchfiles": return .grep
        case "glob", "list_dir", "list_directory": return .glob
        case "host_console_logs", "device_console_logs", "console_logs", "searchconsolelogs": return .logs
        case "device_evaluate", "browser_run_js", "executecode", "runcode", "exec": return .evaluate
        case "todowrite", "update_plan", "update_steps": return .todos
        case "websearch", "webfetch", "web_search", "web_fetch", "search_web", "search", "getpagesummary": return .web
        case "agent", "task", "runagent", "parallelagents", "invoke_subagent": return .agent
        case "send_to_agent", "spawn_agent", "await_agent", "archive_agent": return .agentComms
        case "list_agents": return .agentList
        case "search_chats": return .chatSearch
        case "present_chats", "presentchats": return .chatPresent
        case "httprequest", "http_request": return .http
        case "iphone_inspect", "agentdiscovery", "device_list_targets", "browser_list_targets", "find_tools", "toolsearch", "discover_artefacts": return .tools
        case "host_get_host_status", "device_get_host_status", "host_get_host_diagnostics", "device_get_host_diagnostics", "host_bridge_status": return .host
        case "request_integration", "request_integration_key", "request_integration_access": return .secureConnection
        case "capturepagescreenshot", "queryscreenshot", "take_screenshot", "screenshot",
             "device_screenshot", "device_screen_frame", "host_bridge_screenshot", "presentimages", "present_images": return .image
        case "device_tap_element", "device_touch", "device_wait_for_element", "device_open_app_url", "device_open_url",
             "device_type_text", "device_scroll_element", "device_set_value", "device_swipe",
             "device_tap", "device_long_press", "device_press_button", "device_alert",
             "device_open_screen", "device_scroll", "device_scroll_to_element",
             "device_set_working_device", "device_connect_simulator_app", "device_launch_app", "device_terminate_app",
             "host_bridge_launch", "host_bridge_install": return .deviceAction
        case "device_inspect_screen", "inspect_screen", "device_screen_audit", "device_query_elements": return .screenInspect
        case "milestone", "read_milestones": return .milestone
        case "observation", "read_observations": return .observation
        case "ripul_schedule", "schedule", "schedule_report": return .schedule
        case "bug": return .bug
        case "ask_user", "askuserquestion", "question_card": return .question
        case "read_chat": return .readChat
        case "post_to_room", "post_to_thread", "room_topic": return .roomPost
        case "ripul_guide": return .guide
        case "decision": return .decision
        default: return .fields
        }
    }
}

/// Compact input summaries can render for closed disclosures without decoding
/// their results or constructing the expensive source/output views.
struct NativeToolSummary {
    let title: String
    let subtitle: String?
    let symbol: String
    let isCode: Bool

    init(_ call: ToolCallDetail) {
        let args = call.renderArguments?.objectValue ?? ToolValue.parse(call.arguments).objectValue ?? [:]
        func first(_ keys: String...) -> String? {
            keys.compactMap { args[$0]?.stringValue.flatMap(Self.compact) }.first
        }
        let kind = NativeToolRendererKind.resolve(call.rendererName ?? call.toolName)
        let description = first("description", "Description", "reason", "title")
        let path = first("file_path", "path", "TargetFile", "AbsolutePath")
        let name = path.map { ($0 as NSString).lastPathComponent }
        var heading: String
        var detail: String?
        switch kind {
        case .terminal:
            if let presentation = call.commandPresentation {
                heading = presentation.label
                detail = description ?? presentation.summary
                symbol = presentation.symbol
            } else {
                let command = first("command", "cmd", "CommandLine", "chars")
                heading = description ?? command ?? "Read command output"
                detail = description != nil ? command : first("workdir", "cwd", "working_directory")
                symbol = "terminal"
            }
        case .read, .write, .edit:
            let action = kind == .read ? "Read" : kind == .write ? "Write" : "Edit"
            heading = "\(action) \(name ?? "file")"
            detail = path
            symbol = kind == .read ? "doc.text" : "square.and.pencil"
        case .patch:
            let paths: [String]
            if let changes = args["changes"]?.objectValue { paths = changes.keys.sorted() }
            else if let changes = args["changes"]?.toolArray { paths = changes.compactMap { $0.objectValue?.string("path") } }
            else {
                // Inspect only the start of a raw patch; never build its diffs
                // just to label a closed panel.
                let patch = args.string("input") ?? args.string("patch") ?? ""
                paths = patch.prefix(8_000).split(separator: "\n").compactMap { line in
                    for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] where line.hasPrefix(prefix) {
                        return String(line.dropFirst(prefix.count))
                    }
                    return nil
                }
            }
            heading = paths.count == 1 ? "Update \((paths[0] as NSString).lastPathComponent)" : "Update files"
            detail = paths.isEmpty ? description : paths.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ") + (paths.count > 3 ? " +\(paths.count - 3) more" : "")
            symbol = "doc.badge.gearshape"
        case .grep, .glob:
            heading = kind == .grep ? "Search file contents" : "Find files"
            detail = [first("pattern", "query", "SearchPattern"), path].compactMap { $0 }.joined(separator: " · ")
            symbol = "doc.text.magnifyingglass"
        case .web, .http:
            let url = first("url", "URL")
            let host = url.flatMap { URL(string: $0)?.host }
            heading = first("query") != nil ? "Search the web" : "\(first("method") ?? "Fetch") \(host ?? "page")"
            detail = first("query") ?? url
            symbol = "globe"
        case .evaluate:
            heading = description ?? "Evaluate code"
            detail = first("expression", "code", "script", "input")
            symbol = "chevron.left.forwardslash.chevron.right"
        case .agent:
            heading = description ?? "Run agent"
            detail = first("prompt", "message", "task")
            symbol = "person.crop.circle"
        case .agentComms:
            if let shown = call.agentComms {
                heading = "\(shown.verb) \(shown.target.name)"
                detail = (shown.sent ?? shown.reply).map { Self.plain(String($0.prefix(600))) } ?? shown.status.text
            } else {
                // A web build from before the card: lead with what was asked, never the ids.
                heading = description ?? ToolDisplayName.format(call.toolName)
                detail = first("task", "message")
            }
            symbol = "bubble.left.and.bubble.right"
        case .agentList:
            heading = ["running": "Running agents", "all": "All agents"][first("status") ?? ""] ?? "Recent agents"
            detail = first("machine").map { "On \($0)" }
            symbol = "bubble.left.and.bubble.right"
        case .chatSearch:
            heading = "Search chats"
            detail = first("query", "path") ?? first("machine").map { "On \($0)" }
            symbol = "bubble.left.and.bubble.right"
        case .chatPresent:
            heading = first("title") ?? "Present chats"
            detail = nil
            symbol = "bubble.left.and.bubble.right"
        case .todos:
            let tasks = args["todos"]?.toolArray ?? args["plan"]?.toolArray ?? args["steps"]?.toolArray ?? []
            let active = tasks.first { $0.objectValue?.string("status") == "in_progress" }?.objectValue
            heading = active?.string("content") ?? active?.string("step") ?? active?.string("title") ?? description ?? "Update task plan"
            let completed = tasks.filter { ["completed", "done"].contains($0.objectValue?.string("status") ?? "") }.count
            detail = tasks.isEmpty ? nil : "\(completed) of \(tasks.count) tasks complete"
            symbol = "checklist"
        case .logs:
            heading = "Read console logs"
            detail = first("query", "filter") ?? args["limit"].map { "Latest \($0.displayString) entries" }
            symbol = "text.alignleft"
        case .tools:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            heading = description ?? (bare == "find_tools" ? "Find tools" : bare == "toolsearch" ? "Search tools" : "Discover available tools")
            let names = args["names"]?.toolArray?.compactMap(\.stringValue)
            detail = first("query", "category", "search") ?? (names.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") })
            symbol = "wrench.and.screwdriver"
        case .host:
            heading = "Check host status"
            detail = first("machineName", "machineId", "device", "phone")
            symbol = "desktopcomputer"
        case .image:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            heading = description ?? (bare == "presentimages" || bare == "present_images" ? "Present images" : "Capture screenshot")
            detail = path ?? first("device", "phone")
            symbol = "camera"
        case .secureConnection:
            heading = first("name") ?? "Connect securely"
            detail = "Private API key entry"
            symbol = "lock.shield"
        case .deviceAction:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            let target = first("id", "handle", "text", "url", "button", "bundleId", "screens")
            switch bare {
            case "device_tap_element":
                heading = target.map { "Tap \($0)" } ?? "Tap element"
                symbol = "hand.tap"
            case "device_touch":
                let act = first("action")?.capitalized ?? "Touch"
                heading = "\(act) screen"
                if let x = args["x"]?.displayString, let y = args["y"]?.displayString {
                    if let tx = args["toX"]?.displayString, let ty = args["toY"]?.displayString {
                        detail = "(\(x), \(y)) → (\(tx), \(ty))"
                    } else {
                        detail = "(\(x), \(y))"
                    }
                } else {
                    detail = first("device")
                }
                symbol = "hand.point.up.left"
            case "device_wait_for_element":
                heading = target.map { "Wait for \($0)" } ?? "Wait for element"
                symbol = "clock.badge.checkmark"
            case "device_type_text":
                heading = first("text").map { "Type \"\($0)\"" } ?? "Type text"
                detail = first("id", "handle", "device")
                symbol = "keyboard"
            case "device_set_value":
                heading = first("value").map { "Set value to \($0)" } ?? "Set control value"
                detail = first("id", "handle", "device")
                symbol = "slider.horizontal.3"
            case "device_open_app_url":
                heading = "Open app URL"
                detail = first("url")
                symbol = "link"
            case "device_scroll_element", "device_scroll", "device_swipe", "device_scroll_to_element":
                let dir = first("direction")
                heading = dir.map { "Scroll \($0)" } ?? "Scroll element"
                detail = first("id", "handle", "device")
                symbol = "arrow.up.and.down"
            case "device_connect_simulator_app":
                heading = first("bundleId").map { "Connect \($0)" } ?? "Connect simulator app"
                detail = first("simulator", "device")
                symbol = "iphone.radiowaves.left.and.right"
            case "device_set_working_device":
                heading = args.bool("release") == true ? "Release device" : "Select working device"
                detail = first("device")
                symbol = "iphone"
            case "device_alert":
                heading = first("button").map { "Alert: \($0)" } ?? "Handle alert"
                detail = first("device")
                symbol = "exclamationmark.bubble"
            default:
                heading = description ?? ToolDisplayName.format(call.toolName)
                detail = target ?? first("device")
                symbol = "iphone"
            }
            if detail == nil { detail = first("device") }
        case .screenInspect:
            heading = "Inspect screen"
            detail = [first("filter", "identifier", "query"), first("device")].compactMap { $0 }.joined(separator: " · ")
            symbol = "rectangle.3.group.bubble"
        case .milestone:
            if let t = first("title") {
                heading = t
                detail = first("kind").map { $0.capitalized } ?? first("composerGoal")
            } else if let g = first("goal") {
                heading = "Update goal"
                detail = first("composerGoal") ?? g
            } else {
                heading = "Milestones"
                detail = first("agentId")
            }
            symbol = "flag.checkered"
        case .observation:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            if bare == "read_observations" {
                heading = "Search observations"
                detail = first("query", "category", "severity")
            } else if let t = first("title") {
                heading = t
                detail = [first("severity")?.capitalized, first("category"), first("kind")].compactMap { $0 }.joined(separator: " · ")
            } else if let status = first("status") {
                heading = "Observation · \(status.capitalized)"
                detail = first("resolution", "id")
            } else {
                heading = "List observations"
                detail = first("category", "severity")
            }
            symbol = "eye"
        case .schedule:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            if bare == "schedule_report" {
                let outcome = first("outcome")?.capitalized ?? "Report"
                heading = "Schedule report · \(outcome)"
                detail = first("summary")
                symbol = "bell.badge"
            } else {
                heading = first("title") ?? (first("in", "at", "cron", "CronExpression", "DurationSeconds") != nil ? "Schedule follow-up" : "Schedules")
                let timing = first("in").map { "In \($0)" } ?? first("at").map { "At \($0)" } ?? first("cron", "CronExpression")
                detail = [timing, first("message", "Prompt")].compactMap { $0 }.joined(separator: " · ")
                symbol = "clock.arrow.2.circlepath"
            }
        case .bug:
            let action = first("action")
            let bugId = first("id")
            if let bugId, let action {
                heading = "\(bugId) · \(action.capitalized)"
            } else if let t = first("title") {
                heading = t
            } else if let action {
                heading = "Bugs · \(action.capitalized)"
            } else {
                heading = "Bugs"
            }
            detail = first("title", "comment", "description", "status")
            symbol = "ladybug"
        case .question:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            if bare == "question_card" {
                heading = args.bool("withdraw") == true ? "Withdraw question" : "Update question card"
                detail = first("reason", "question")
            } else {
                let qs = args["questions"]?.toolArray ?? []
                let firstQ = qs.first?.objectValue
                heading = firstQ?.string("header").map { "Ask · \($0)" } ?? "Ask user"
                detail = firstQ?.string("question").map { Self.plain(String($0.prefix(240))) }
            }
            symbol = "questionmark.bubble"
        case .readChat:
            heading = "Read chat"
            if let q = first("query") {
                detail = "Query: \(q)"
            } else if args.bool("tail") == true {
                detail = "Latest messages"
            } else if let line = args["line"]?.displayString {
                detail = "From line \(line)"
            } else {
                detail = first("agentId")
            }
            symbol = "text.bubble"
        case .roomPost:
            let bare = NativeToolRendererKind.normalizedName(call.toolName)
            heading = bare == "post_to_thread" ? "Post to thread" : bare == "room_topic" ? "Room topics" : "Post to room"
            detail = first("text", "title", "action").map { Self.plain(String($0.prefix(240))) }
            symbol = "bubble.left.and.text.bubble.right"
        case .guide:
            let topic = first("topic")
            let section = first("section")
            let path = [topic, section].compactMap { $0 }.joined(separator: "/")
            heading = path.isEmpty ? "Read Ripul guide" : "Guide · \(path)"
            detail = nil
            symbol = "book.pages"
        case .decision:
            if let t = first("title") {
                heading = t
                detail = first("chosen")
            } else if let s = first("search") {
                heading = "Search decisions"
                detail = s
            } else {
                heading = "Record decision"
                detail = first("chosen")
            }
            symbol = "checkmark.seal"
        case .fields:
            heading = description ?? ToolDisplayName.format(call.toolName)
            detail = args.keys.sorted().lazy.compactMap { key -> String? in
                guard !["description", "Description", "reason", "title", "toolSummary"].contains(key),
                      !key.hasPrefix("_"),
                      let text = args[key]?.displayString, let value = Self.compact(text) else { return nil }
                return "\(ToolValue.title(key)): \(value)"
            }.prefix(2).joined(separator: " · ")
            symbol = ToolIconMap.symbol(for: call.toolName)
        }
        title = Self.compact(heading) ?? "Tool call"
        let secondary = detail.flatMap(Self.compact)
        subtitle = secondary == title ? nil : secondary
        isCode = (kind == .terminal && call.commandPresentation == nil) || kind == .evaluate
    }

    /// Markdown for a one-line preview: its marks read as noise in a subtitle.
    private static func plain(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: "(?m)^\\s{0,3}(#{1,6}|[-*+]|\\d+\\.)\\s+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\*\\*|`", with: "", options: .regularExpression)
    }

    private static func compact(_ value: String) -> String? {
        let prefix = String(value.prefix(241))
        let text = prefix.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return String(text.prefix(240)) + (prefix.count > 240 ? "…" : "")
    }
}

struct NativeToolContent {
    let call: ToolCallDetail
    let kind: NativeToolRendererKind
    let args: [String: CmsJSON]
    let output: CmsJSON?

    init(_ call: ToolCallDetail) {
        self.call = call
        kind = .resolve(call.rendererName ?? call.toolName)
        args = call.renderArguments?.objectValue ?? ToolValue.parse(call.arguments).objectValue ?? ["input": .string(call.arguments)]
        output = call.result.map { ToolValue.unwrap(ToolValue.parse($0)) }
    }

    func string(_ keys: String...) -> String {
        keys.compactMap { args[$0]?.stringValue }.first ?? ""
    }
    var filePath: String { string("file_path", "path", "TargetFile", "AbsolutePath") }
    var running: Bool { call.statusTitle == "Running" }
}

enum ToolValue {
    static func parse(_ string: String) -> CmsJSON {
        // One decode, tried on the text and then on it without an Antigravity wrapper: two
        // decode calls tripped the app build's main-thread check (check_main_thread_work.py).
        func decode(_ text: String) -> CmsJSON? {
            text.data(using: .utf8).flatMap { try? JSONDecoder().decode(CmsJSON.self, from: $0) }
        }
        if let value = decode(string) { return value }
        let cleaned = stripAgyWrapper(string)
        if cleaned != string, let value = decode(cleaned) { return value }
        return .string(string)
    }

    private static let agyDurationLineRegex = try? NSRegularExpression(
        pattern: #"^Duration:\s+\d+(?:\.\d+)?(?:ns|us|µs|μs|ms|s|m|h)(?:\s*\d+(?:\.\d+)?(?:ns|us|µs|μs|ms|s|m|h))*$"#
    )
    private static let agyTruncatedPreambleRegex = try? NSRegularExpression(
        pattern: #"^The tool's output was truncated due to being too long\.[\s\S]*?Here is a preview with the middle of the output truncated:\r?\n"#
    )
    private static let agyTruncatedMiddleRegex = try? NSRegularExpression(
        pattern: #"\r?\n<truncated (\d+) bytes>\r?\n"#
    )
    private static let agyUnicodeCutRegex = try? NSRegularExpression(
        pattern: #"\\u[0-9a-fA-F]{0,3}$"#
    )

    private static func isAgyDurationLine(_ line: String) -> Bool {
        guard line.hasPrefix("Duration:"), let regex = agyDurationLineRegex else { return false }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return regex.firstMatch(in: line, range: range) != nil
    }

    private static func stripAgyHeaderLines(_ content: String) -> String {
        var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let first = lines.first {
            let trimmed = first.hasSuffix("\r") ? String(first.dropLast()) : first
            if trimmed.hasPrefix("Created At: ") || trimmed.hasPrefix("Completed At: ")
                || (lines.count > 1 && isAgyDurationLine(trimmed)) {
                lines.removeFirst()
            } else {
                break
            }
        }
        while lines.last == "" { lines.removeLast() }
        while let last = lines.last,
              last.hasPrefix("[Resource offloaded to "),
              last.hasSuffix("]") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    private static func trimDanglingJsonEscape(_ prefix: String) -> (trimmed: String, droppedSingleBackslash: Bool) {
        if let regex = agyUnicodeCutRegex,
           let match = regex.firstMatch(in: prefix, range: NSRange(prefix.startIndex..<prefix.endIndex, in: prefix)),
           let range = Range(match.range, in: prefix) {
            var slashes = 0
            var idx = range.lowerBound
            while idx > prefix.startIndex {
                let prev = prefix.index(before: idx)
                if prefix[prev] == "\\" { slashes += 1; idx = prev } else { break }
            }
            if slashes % 2 == 0 { return (String(prefix[..<range.lowerBound]), false) }
        }
        var trailingSlashes = 0
        var idx = prefix.endIndex
        while idx > prefix.startIndex {
            let prev = prefix.index(before: idx)
            if prefix[prev] == "\\" { trailingSlashes += 1; idx = prev } else { break }
        }
        if trailingSlashes % 2 == 1 {
            return (String(prefix.dropLast()), true)
        }
        return (prefix, false)
    }

    private static func stripAgyWrapper(_ content: String) -> String {
        var cleaned = stripAgyHeaderLines(content)
        if let regex = agyTruncatedPreambleRegex {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            if let match = regex.firstMatch(in: cleaned, range: range),
               let swiftRange = Range(match.range, in: cleaned) {
                cleaned = stripAgyHeaderLines(String(cleaned[swiftRange.upperBound...]))
            }
        }
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let regex = agyTruncatedMiddleRegex {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               let fullRange = Range(match.range, in: trimmed),
               let bytesRange = Range(match.range(at: 1), in: trimmed) {
                let rawPrefix = String(trimmed[..<fullRange.lowerBound])
                let (prefix, droppedSlash) = trimDanglingJsonEscape(rawPrefix)
                let rawSuffix = String(trimmed[fullRange.upperBound...])
                let suffix = (droppedSlash && rawSuffix.hasPrefix("\"")) ? "\\" + rawSuffix : rawSuffix
                let bytes = String(trimmed[bytesRange])
                return "\(prefix)\\n\\n[…\(bytes) bytes truncated…]\\n\\n\(suffix)"
            }
        }
        return cleaned
    }

    /// MCP text envelopes and JSON-encoded result envelopes are transport,
    /// not user content. Preserve actual objects/arrays for native field views.
    static func unwrap(_ value: CmsJSON, depth: Int = 0) -> CmsJSON {
        guard depth < 6 else { return value }
        if case .string(let string) = value {
            let parsed = parse(string)
            return parsed == value ? value : unwrap(parsed, depth: depth + 1)
        }
        guard case .object(let object) = value else { return value }
        if let structured = object["structuredContent"], structured != .null { return unwrap(structured, depth: depth + 1) }
        if let content = object["content"]?.toolArray, !content.isEmpty,
           content.allSatisfy({ ["text", "image"].contains($0.objectValue?.string("type") ?? "") }) {
            let blocks = content.map { block -> CmsJSON in
                if block.objectValue?.string("type") == "text", let text = block.objectValue?.string("text") {
                    return unwrap(parse(text), depth: depth + 1)
                }
                return block
            }
            return blocks.count == 1 ? blocks[0] : .array(blocks)
        }
        let envelopeKeys: Set<String> = ["status", "result", "resultType", "toolName", "toolInvocationId", "timestamp", "_device", "_deviceLabel"]
        if let result = object["result"], object["status"] != nil, Set(object.keys).isSubset(of: envelopeKeys) {
            return unwrap(result, depth: depth + 1)
        }
        return value
    }

    static func title(_ key: String) -> String {
        let words = key.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func plainText(_ value: CmsJSON?) -> String? {
        guard let value else { return nil }
        if case .string(let text) = value { return text }
        if let array = value.toolArray, array.allSatisfy({ $0.stringValue != nil }) { return array.compactMap(\.stringValue).joined(separator: "\n") }
        if let object = value.objectValue {
            for key in ["stdout", "output", "text", "content"] {
                if let text = object.string(key) { return text }
            }
            if let file = object["file"] { return plainText(file) }
        }
        return nil
    }

    static func cleanTerminal(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{001B}\\][^\u{0007}]*\u{0007}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{001B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }
}

extension CmsJSON {
    var toolArray: [CmsJSON]? { if case .array(let values) = self { return values }; return nil }
}

struct NativeToolDiffLine: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case context, removed, added }
    let kind: Kind
    let text: String

    static func unified(_ patch: String) -> [Self] {
        patch.components(separatedBy: "\n").map {
            .init(kind: $0.hasPrefix("+") && !$0.hasPrefix("+++") ? .added : $0.hasPrefix("-") && !$0.hasPrefix("---") ? .removed : .context, text: $0)
        }
    }

    static func compare(old: String, new: String) -> [Self] {
        let before = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let after = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let changes = after.difference(from: before)
        var removed = Set<Int>(), added = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var rows: [Self] = [], i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count && removed.contains(i) { rows.append(.init(kind: .removed, text: before[i])); i += 1 }
            else if j < after.count && added.contains(j) { rows.append(.init(kind: .added, text: after[j])); j += 1 }
            else if i < before.count && j < after.count { rows.append(.init(kind: .context, text: before[i])); i += 1; j += 1 }
            else { break }
        }
        return rows
    }
}

/// Codex's durable FileChange records carry a map of paths to edits, while
/// live app-server events can carry an array. Both differ from a raw patch.
struct NativeToolFileChange {
    let path: String
    let kind: String
    let lines: [NativeToolDiffLine]?
    let fields: [String: CmsJSON]

    static func collect(_ value: CmsJSON?) -> [Self] {
        let entries: [(String, CmsJSON)]
        if let object = value?.objectValue { entries = object.keys.sorted().map { ($0, object[$0]!) } }
        else { entries = (value?.toolArray ?? []).map { ($0.objectValue?.string("path") ?? "", $0) } }
        return entries.map { path, value in
            let fields = value.objectValue ?? [:]
            let kind = fields.string("type") ?? fields.string("kind") ?? fields["kind"]?.objectValue?.string("type") ?? "Change"
            let diff = fields.string("unified_diff") ?? fields.string("diff")
            let source = fields.string("content")
            let lines: [NativeToolDiffLine]?
            if let diff { lines = NativeToolDiffLine.unified(diff) }
            else if let source, ["add", "delete"].contains(kind.lowercased()) {
                let added = kind.lowercased() == "add"
                lines = source.components(separatedBy: "\n").map { .init(kind: added ? .added : .removed, text: (added ? "+" : "-") + $0) }
            } else { lines = nil }
            let consumed: Set<String> = ["path", "type", "unified_diff", "diff"]
            return .init(path: path, kind: ToolValue.title(kind), lines: lines,
                         fields: fields.filter { !consumed.contains($0.key) && !(lines != nil && $0.key == "content") && !($0.key == "kind" && $0.value.stringValue != nil) })
        }
    }
}
