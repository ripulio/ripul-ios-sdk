import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulRepoNavigator
@testable import RipulUI

final class NativeToolRendererTests: XCTestCase {
    func testNarrativePolicyPreservesLiteralFieldsAndRejectsUnsafeLinks() throws {
        XCTAssertTrue(NativeToolNarrative.isProse("## Done\n**All checks passed**"))
        XCTAssertFalse(NativeToolNarrative.isProse("# shell comment", hasSyntax: true))
        XCTAssertFalse(NativeToolNarrative.isProse("a_b_c", enabled: false))
        XCTAssertFalse(NativeToolNarrative.isProse("\u{001B}[31merror"))
        for field in ["guide", "unexpectedField", "details", "payload"] {
            XCTAssertTrue(NativeToolNarrative.isProse("# Trains\n\n**Ready**", field: field))
        }
        for field in ["path", "stdout", "code", "command"] {
            XCTAssertFalse(NativeToolNarrative.isProse("# literal", field: field))
        }
        for value in ["cli_a_b_c", "/tmp/a file.md", "https://example.com/a_b_c"] {
            XCTAssertFalse(NativeToolNarrative.isProse(value))
        }
        for link in ["https://example.com", "ripul://file/a", "file:///tmp/test.swift", "/tmp/test.swift"] {
            XCTAssertTrue(NativeToolNarrative.allowsLink(try XCTUnwrap(URL(string: link))))
        }
        for link in ["javascript:alert(1)", "data:text/html,hello", "vbscript:hello"] {
            XCTAssertFalse(NativeToolNarrative.allowsLink(try XCTUnwrap(URL(string: link))))
        }
    }

    func testNarrativeExpandsUnknownNestedFieldsWithoutReinterpretingSource() throws {
        let value = ToolValue.parse(##"{"embeddedToolResult":{"status":"success","result":"{\"guide\":\"# Trains\\n\\n**Ready**\"}"},"source":"{\"unexpected\":\"# Literal code\"}","items":["cli_a_b_c",{"unfamiliar":"**Formatted**"}]}"##)
        let object = try XCTUnwrap(NativeToolNarrative.expanded(value).objectValue)
        let result = try XCTUnwrap(object["embeddedToolResult"]?.objectValue?["result"]?.objectValue)
        XCTAssertEqual(result["guide"]?.stringValue, "# Trains\n\n**Ready**")
        XCTAssertNotNil(object["source"]?.stringValue, "Explicit source must not be parsed into prose fields")
        XCTAssertEqual(object["items"]?.toolArray?.first, .string("cli_a_b_c"))
        XCTAssertEqual(object["items"]?.toolArray?.last?.objectValue?["unfamiliar"], .string("**Formatted**"))
    }

    func testConsoleNamesRouteWithoutCanonicalRendererMetadata() {
        for name in ["host_console_logs", "device_console_logs", "console_logs",
                     "mcp_ripul_tools_host_console_logs", "mcp__ripul_tools_host_console_logs",
                     "mcp__ripul_tools__host_console_logs", "functions.mcp_ripul_tools_device_console_logs"] {
            XCTAssertEqual(NativeToolRendererKind.resolve(name), .logs, name)
        }
        XCTAssertEqual(NativeToolRendererKind.resolve("another_console_logs_tool"), .fields)
    }

    func testConsoleSearchKeepsCaptureCountsRepeatBoundariesAndCopiesEveryEntry() throws {
        let logs = try XCTUnwrap(NativeConsoleLogs(ToolValue.parse("""
        {"total":120,"logs":[
          {"level":"info","message":"Connected","ts":1789120000000},
          {"level":"info","message":"Connected","ts":1789120001000},
          {"level":"warning","message":"Retrying","ts":1789120002000},
          {"level":"info","message":"Connected","ts":1789120003000},
          {"level":"error","message":"Failed","stack":"fetchData (app.ts:12)","ts":1789120004000}
        ]}
        """)))
        XCTAssertEqual(logs.total, 120)
        XCTAssertEqual(logs.levels, ["ERROR", "WARN", "INFO"])
        let groups = logs.matching(query: " connected ", level: "INFO")
        XCTAssertEqual(groups.map(\.count), [2, 1], "Filtering must not coalesce non-consecutive repeats")
        XCTAssertEqual(groups.map(\.id), [0, 3], "Filtering and ordering must retain original row identities")
        XCTAssertEqual(groups.first?.lastEntry.timestamp, .number(1789120001000))
        XCTAssertEqual(logs.matching(query: "FETCHDATA", level: nil).map(\.id), [4])
        XCTAssertTrue(logs.matching(query: "fetchData", level: "INFO").isEmpty)
        let copy = logs.copyText(query: "Connected", level: nil, newestFirst: false)
        XCTAssertEqual(copy.components(separatedBy: "\n").count, 3, "Copy includes folded and unrevealed entries")
        XCTAssertTrue(copy.contains("[INFO] Connected"))
        XCTAssertEqual(logs.copyText(query: "Connected", level: nil, newestFirst: true).components(separatedBy: "\n"), copy.components(separatedBy: "\n").reversed())
        XCTAssertTrue(logs.copyText(query: "fetchData", level: nil, newestFirst: true).contains("\nfetchData (app.ts:12)"))
    }

    func testConsoleCurrentDeviceWebRecordsAndEmptyResults() throws {
        let output = ToolValue.parse("""
        {"logs":[{"level":"debug","text":"Web console","timestamp":"2026-09-16T10:00:00.123Z"}]}
        """)
        let logs = try XCTUnwrap(NativeConsoleLogs(output))
        XCTAssertEqual(logs.entries.first?.message, "Web console")
        XCTAssertNotNil(logs.entries.first?.date)
        XCTAssertTrue(logs.entries.first!.copyText.hasPrefix("2026-09-16T10:00:00.123Z"))
        XCTAssertEqual(NativeConsoleLogs(ToolValue.parse("{\"logs\":[]}"))?.entries, [])
        XCTAssertNil(NativeConsoleLogs(ToolValue.parse("{\"error\":\"Connection failed\"}")))
        XCTAssertNil(NativeConsoleLogs(.string("unavailable")))
    }

    func testSharedWebNativeFixtures() throws {
        let fixture = try RepositoryFixtures.required(["shared/tool-call-renderers.json"], from: #filePath)
        let fixtures = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [[String: Any]])
        for fixture in fixtures {
            let name = fixture["name"] as! String
            func text(_ value: Any) throws -> String {
                if let value = value as? String { return value }
                return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]), as: UTF8.self)
            }
            var wire: [String: Any] = ["id": name, "toolName": fixture["toolName"]!, "status": "success", "timestamp": 1,
                "arguments": try text(fixture["args"]!), "result": try text(fixture["result"]!), "diagnostics": "{}",
                "rendererName": fixture["rendererName"]!, "renderArguments": fixture["renderArguments"]!]
            wire["commandPresentation"] = fixture["commandPresentation"]
            wire["agentComms"] = fixture["agentComms"]
            let call = try JSONDecoder().decode(ToolCallDetail.self, from: JSONSerialization.data(withJSONObject: wire))
            let content = NativeToolContent(call)
            XCTAssertEqual(content.kind.rawValue, fixture["expectedKind"] as? String, name)
            XCTAssertNotNil(content.output, name)
            if name == "provider-read" { XCTAssertEqual(content.args.double("offset"), 4); XCTAssertEqual(content.args.double("limit"), 3) }
            if name == "grep" { XCTAssertEqual(content.args.string("output_mode"), "content") }
            if name == "logs" { XCTAssertEqual(content.output?.objectValue?["logs"]?.toolArray?.count, 4) }
            if name == "wrapped-python" {
                let summary = NativeToolSummary(call)
                XCTAssertEqual(summary.title, "Python")
                XCTAssertEqual(summary.subtitle, "Verify iPhone installation")
                XCTAssertFalse(summary.isCode)
                XCTAssertEqual(call.commandPresentation?.language, "python")
                XCTAssertEqual(call.commandPresentation?.executionContext, "zsh")
                XCTAssertTrue(call.commandPresentation!.source!.contains("assert a['bundleVersion']==v"))
                XCTAssertTrue(call.recordedCommand!.hasPrefix("'/bin/zsh'"))
                XCTAssertEqual(NativeToolCodeSyntax.language("python").language, "python")
            }
            if name == "package-script" {
                let summary = NativeToolSummary(call)
                XCTAssertEqual(summary.title, "Build: typecheck")
                XCTAssertNil(summary.subtitle, "The command belongs in the expanded body")
                XCTAssertEqual(call.commandPresentation?.executionContext, "npm · zsh")
                XCTAssertEqual(call.commandPresentation?.command, "npm run build:typecheck")
                XCTAssertEqual(call.recordedCommand, "npm run build:typecheck")
            }
            if name == "compound-command" {
                XCTAssertEqual(NativeToolSummary(call).title, "Python + Status")
                XCTAssertNil(call.commandPresentation?.source)
                XCTAssertTrue(call.commandPresentation!.command.contains("&&"))
                XCTAssertEqual(call.commandPresentation?.commandBreakLines, [1])
                XCTAssertEqual(call.commandPresentation?.command, "python3 check.py &&\ngit status --short")
            }
            if name == "agent-spawn" {
                let summary = NativeToolSummary(call)
                XCTAssertEqual(summary.title, "Started Check the upload retry")
                XCTAssertEqual(summary.subtitle, "Review how the upload queue retries a failed part. Read UploadQueue.swift and say whether a part that fails three times is dropped or kept. Do not change any code.", "The task as plain text, not the ids")
                XCTAssertEqual(call.agentComms?.target.harness, "Claude Code")
                XCTAssertEqual(call.agentComms?.details?.first, .init(label: "Agent ID", value: "cli_3f9a2c1b-77aa-4e0c-9d54-1f2b6c0a9e11"))
            }
            if name == "agent-await" {
                let summary = NativeToolSummary(call)
                XCTAssertEqual(summary.title, "Reply from Check the upload retry", "Named from the chat's earlier start, not its handle")
                XCTAssertEqual(summary.subtitle, "A part that fails three times is kept, not dropped. UploadQueue.retry moves it to parked. Parked parts are retried when the network path changes.", "Markdown marks are left out of a one-line preview")
                XCTAssertFalse((summary.title + summary.subtitle!).contains("agentmsg_"))
            }
            if name == "agent-list" {
                XCTAssertNil(call.agentComms)
                let summary = NativeToolSummary(call)
                XCTAssertEqual(summary.title, "Recent agents")
                XCTAssertNil(summary.subtitle)
                let list = try XCTUnwrap(NativeAgentList(content.output))
                XCTAssertEqual(list.summary, "3 agents · 1 working · 1 needs input")
                XCTAssertEqual(list.agents.map(\.harness), ["Claude Code", "Codex", "Claude Code"])
                XCTAssertEqual(list.agents.map(\.activity), ["Review how the upload queue retries a failed part.", "Two pass. May I delete the stale snapshot?", nil])
                // This folder label comes from a literal path in the shared JSON, not the current layout.
                XCTAssertEqual(list.agents.map(\.folder), ["ripul", "chrome-" + "extension", "website"])
                XCTAssertEqual(list.agents[1].device, "iPhone 16 Pro")
                XCTAssertEqual(list.agents.map(\.startedByCaller), [true, false, false])
                XCTAssertEqual(list.inFlight, [.init(summary: "Task to Check the upload retry", state: "Running")])
                XCTAssertEqual(list.otherMachines, ["MacBook Pro"])
                XCTAssertEqual(list.ids.first, .init(label: "Check the upload retry", value: "cli_3f9a2c1b-77aa-4e0c-9d54-1f2b6c0a9e11"))
                XCTAssertNil(list.rest["agents"])
                let taken = try Date.ISO8601FormatStyle().parse("2026-09-11T05:53:20Z")
                // The wording is the system's and follows the locale ("5 min ago", "5 min. ago").
                XCTAssertTrue(NativeAgentList.ago(list.agents[0].lastActive!, asOf: taken).contains("5"), "Told as of the call, not as of now")
                XCTAssertEqual(NativeAgentList.ago(taken, asOf: taken), "just now")
            }
            if name == "pipeline-command" {
                XCTAssertEqual(call.commandPresentation?.commandBreakLines, [1, 2])
                XCTAssertEqual(call.commandPresentation?.commandPipeLines, [1])
                XCTAssertEqual(NativeToolSummary(call).title, "Grep + Head + Sed")
            }
        }
    }

    func testAgentCallsRouteToTheirOwnPanelsAndIcons() {
        for name in ["send_to_agent", "spawn_agent", "await_agent", "archive_agent"] {
            XCTAssertEqual(NativeToolRendererKind.resolve("mcp__ripul_tools__\(name)"), .agentComms, name)
            XCTAssertEqual(ToolIconMap.symbol(for: "mcp__ripul_tools__\(name)"), "bubble.left.and.bubble.right", name)
            XCTAssertEqual(ToolIconMap.symbol(for: "mcp_ripul_tools_\(name)"), "bubble.left.and.bubble.right", name)
        }
        XCTAssertEqual(ToolValue.parse("Created At: 2026-11-19T13:30:01Z\nCompleted At: 2026-11-19T13:30:07Z\nCreated At: 2026-11-19T13:30:01Z\nCompleted At: 2026-11-19T13:30:07Z\n{\"presented\":true}"), .object(["presented": .bool(true)]))
        XCTAssertEqual(ToolValue.parse("Created At: a\nplain text"), .string("Created At: a\nplain text"))
        XCTAssertEqual(NativeToolRendererKind.resolve("functions.mcp__ripul_tools__list_agents"), .agentList)
        XCTAssertEqual(ToolIconMap.symbol(for: "list_agents"), "bubble.left.and.bubble.right")
        XCTAssertEqual(NativeToolRendererKind.resolve("mcp__ripul_tools__search_chats"), .chatSearch)
        XCTAssertEqual(ToolIconMap.symbol(for: "mcp__ripul_tools__search_chats"), "bubble.left.and.bubble.right")
        XCTAssertEqual(NativeToolRendererKind.resolve("mcp__ripul_tools__present_chats"), .chatPresent)
        XCTAssertEqual(ToolIconMap.symbol(for: "present_chats"), "bubble.left.and.bubble.right")
        XCTAssertEqual(NativeToolRendererKind.resolve("Agent"), .agent, "Claude's own sub-agent tool keeps its panel")
        XCTAssertEqual(NativeAgentRuntime.text(harness: "Claude Code", model: "claude-cli-raw-opus", "on MacBook Pro"), "Claude Code · Opus · on MacBook Pro")
        XCTAssertEqual(NativeAgentRuntime.text(harness: "Codex", model: "codex-shared-cli-raw-default", nil), "Codex", "A default model named after its CLI is not said twice")
        XCTAssertEqual(NativeAgentRuntime.text(harness: nil, model: "claude-cli-raw-haiku"), "Haiku")
        XCTAssertEqual(NativeAgentRuntime.text(harness: nil, model: nil), "")
    }

    func testAgentCallWithoutThePresentationLeadsWithWhatWasAsked() throws {
        // A web build from before the card: no ids in the heading or the subtitle.
        let wire: [String: Any] = ["id": "old", "toolName": "mcp__ripul_tools__await_agent", "status": "success", "timestamp": 1,
            "arguments": #"{"handle":"agentmsg_1791624528515_7ix9q2u14","timeoutSec":120}"#, "result": "{}", "diagnostics": "{}"]
        let call = try JSONDecoder().decode(ToolCallDetail.self, from: JSONSerialization.data(withJSONObject: wire))
        let summary = NativeToolSummary(call)
        XCTAssertEqual(summary.title, "Await agent")
        XCTAssertNil(summary.subtitle)
        XCTAssertNil(NativeAgentList(ToolValue.parse(#"{"error":"Connection failed"}"#)))
        // A reply on its way back to the caller, as a live list showed it on 10 October 2026.
        let live = NativeAgentList(ToolValue.parse(#"{"self":{"agentId":"me"},"agents":[{"agentId":"a","title":"Panel test: ready","status":"idle"}],"pending":[{"from":"a","to":"me","kind":"reply","status":"running"}]}"#))
        XCTAssertEqual(live?.inFlight, [.init(summary: "Reply from Panel test: ready", state: "Running")])
        XCTAssertNil(NativeAgentList(.string("unavailable")))
    }

    func testDiffReconstructsBothSourcesWithoutInventingChanges() {
        for (before, after) in [("one\ntwo\nthree", "one\nchanged\nthree"), ("", "new"), ("old", ""), ("same", "same")] {
            let rows = NativeToolDiffLine.compare(old: before, new: after)
            XCTAssertEqual(rows.filter { $0.kind != .added }.map(\.text).joined(separator: "\n"), before)
            XCTAssertEqual(rows.filter { $0.kind != .removed }.map(\.text).joined(separator: "\n"), after)
        }
    }

    func testLogGroupingPreservesSeverityAndStackDifferences() {
        let logs = ToolValue.parse("""
        [{"level":"info","message":"ready"},{"level":"info","message":"ready"},
         {"level":"error","message":"ready","stack":"first"},{"level":"error","message":"ready","stack":"second"}]
        """).toolArray!
        let groups = NativeToolLogGroup.collect(logs)
        XCTAssertEqual(groups.map(\.count), [2, 1, 1])
        XCTAssertEqual(groups.map(\.level), ["INFO", "ERROR", "ERROR"])
    }

    func testCodexFileChangeMapAndLiveArray() {
        let stored = ToolValue.parse(#"""
        {"a.swift":{"type":"update","unified_diff":"-old\n+new"},"b.swift":{"type":"add","content":"created"}}
        """#)
        let files = NativeToolFileChange.collect(stored)
        XCTAssertEqual(files.map(\.path), ["a.swift", "b.swift"])
        XCTAssertEqual(files.first?.lines?.map(\.kind), [.removed, .added])
        XCTAssertEqual(files.last?.lines?.first?.text, "+created")
        let live = ToolValue.parse("""
        [{"path":"renamed.swift","kind":{"type":"update","move_path":"old.swift"},"diff":"+new"}]
        """)
        let file = NativeToolFileChange.collect(live).first
        XCTAssertEqual(file?.path, "renamed.swift")
        XCTAssertEqual(file?.lines?.first?.kind, .added)
        XCTAssertNotNil(file?.fields["kind"], "Preserve move metadata alongside the diff")
    }

    func testTransportUnwrapAndTerminalControls() {
        XCTAssertEqual(ToolValue.unwrap(ToolValue.parse("{\"content\":[{\"type\":\"text\",\"text\":\"false\"}]}")), .bool(false))
        XCTAssertEqual(ToolValue.unwrap(.string("null")), .null)
        XCTAssertEqual(ToolValue.cleanTerminal("\u{001B}[32mPassed\u{001B}[0m"), "Passed")
        let mixed = ToolValue.parse("{\"status\":200,\"result\":\"keep\",\"headers\":{\"ETag\":\"123\"}}")
        XCTAssertEqual(ToolValue.unwrap(mixed), mixed, "An HTTP result with other fields is not a transport envelope")
    }

    func testFieldFlowLayoutPacksShortFieldsInOneRowAndIsolatesWideOrBlockFields() {
        let rows = NativeToolFieldFlowLayout.packRows(idealWidths: [76, 82, 88, 280], availableWidth: 340, spacing: 8, maxPerRow: 3)
        XCTAssertEqual(rows.count, 2, "Three narrow fields share the first row while the wide path takes the second row")
        XCTAssertEqual(rows[0].map(\.index), [0, 1, 2])
        XCTAssertEqual(rows[0].reduce(0) { $0 + $1.width } + 16, 340, accuracy: 0.01)
        XCTAssertEqual(rows[1].map(\.index), [3])
        XCTAssertEqual(rows[1][0].width, 340, accuracy: 0.01)

        XCTAssertTrue(NativeToolValueView.isCompactFieldControl(key: "offset", item: .number(1)))
        XCTAssertTrue(NativeToolValueView.isCompactFieldControl(key: "followSymlinks", item: .bool(true)))
        XCTAssertTrue(NativeToolValueView.isCompactFieldControl(key: "path", item: .string("Sources/App.swift")))
        XCTAssertFalse(NativeToolValueView.isCompactFieldControl(key: "script", item: .string("echo 1\necho 2")))
        XCTAssertFalse(NativeToolValueView.isCompactFieldControl(key: "nested", item: .object(["a": .number(1)])))
        XCTAssertFalse(NativeToolValueView.isCompactFieldControl(key: "summary", item: .string("## Heading\n\nA multi-sentence markdown explanation.")))
    }

    @MainActor
    func testPresentChatsAndSearchChatsResolveSessionsAndSummaries() throws {
        let presentWire: [String: Any] = [
            "id": "present-1",
            "toolName": "mcp__ripul_tools__present_chats",
            "status": "success",
            "timestamp": 1_726_034_000_000,
            "arguments": #"{"title":"Related chats","chats":[{"agentId":"cli_abc","note":"Working on masthead"}]}"#,
            "result": #"{"title":"Related chats","chats":[{"agentId":"cli_abc","title":"Masthead safe area","harness":"claude","model":"claude-cli-raw-opus","status":"running","note":"Working on masthead","currentTask":"Extend purple background"}]}"#,
            "diagnostics": "{}",
            "agentComms": [
                "kind": "present",
                "verb": "Presented chats",
                "title": "Related chats",
                "target": ["name": "Related chats"],
                "status": ["text": "1 chat", "tone": "ok"],
                "sessions": [
                    [
                        "chatId": "cli_abc",
                        "agentId": "cli_abc",
                        "title": "Masthead safe area",
                        "harness": "claude",
                        "model": "claude-cli-raw-opus",
                        "status": "running",
                        "note": "Working on masthead",
                        "currentTask": "Extend purple background",
                    ],
                ],
                "details": [["label": "Masthead safe area", "value": "cli_abc"]],
            ],
        ]
        let presentCall = try JSONDecoder().decode(ToolCallDetail.self, from: JSONSerialization.data(withJSONObject: presentWire))
        let presentSummary = NativeToolSummary(presentCall)
        XCTAssertEqual(presentSummary.title, "Related chats")
        let presentContent = NativeToolContent(presentCall)
        XCTAssertEqual(presentContent.kind, .chatPresent)
        let items = NativeChatSessionListResolver.extractItems(from: presentContent)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.agentId, "cli_abc")
        XCTAssertEqual(items.first?.note, "Working on masthead")

        let resolved = NativeChatSessionListResolver.resolveUnifiedSession(
            for: items[0],
            listModel: nil,
            bridge: nil
        )
        XCTAssertEqual(resolved.title, "Masthead safe area")
        XCTAssertTrue(resolved.runningOnHost)
        XCTAssertEqual(resolved.provider, "claude-cli")
    }

    @MainActor
    func testAgentCommsFallbackTargetResolvesHumanSessionNameAcrossMachines() {
        let studioMachineId = "machine-B62369ADA3BD4449B18F7774774CDC89"
        let fullAgentId = "\(studioMachineId)/cli_bc4a236a-099f-44f3-9ffd-9fd4bce9e19a"
        let fallback = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "agent bc4a236a"),
            sent: "Please gate e98cb104a",
            status: .init(text: "Working on it. The reply will arrive in this chat as a new message.", tone: "pending"),
            details: [
                .init(label: "Agent ID", value: fullAgentId),
                .init(label: "Handle", value: "\(studioMachineId)/agentmsg_1"),
            ]
        )

        let studioSession = UnifiedSession(
            id: "bc4a236a-099f-44f3-9ffd-9fd4bce9e19a",
            title: "Wac 3.1 test lab handover",
            lastUsed: Date(),
            gitBranch: nil,
            messageCount: nil,
            projectName: nil,
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-cli-raw-opus",
            machineName: "Studio",
            machineId: studioMachineId,
            matchKeys: [
                "claude-cli:bc4a236a-099f-44f3-9ffd-9fd4bce9e19a",
                "cli_bc4a236a-099f-44f3-9ffd-9fd4bce9e19a",
            ],
            ripulSession: nil
        )

        let resolved = NativeChatSessionListResolver.resolvedPresentation(
            for: fallback,
            sessions: [studioSession],
            tabs: []
        )
        XCTAssertEqual(resolved.target.name, "Wac 3.1 test lab handover")
        XCTAssertEqual(resolved.target.model, "claude-cli-raw-opus")
        XCTAssertEqual(resolved.target.machine, "Studio")

        // Spawn cards keep their explicit spawn title rather than being overwritten by a different session title,
        // unless the card itself only had a fallback ID.
        let spawnExplicit = AgentCommsPresentation(
            verb: "Started",
            target: .init(name: "Explicit task title"),
            status: .init(text: "Starting…", tone: "pending"),
            details: [.init(label: "Agent ID", value: fullAgentId)]
        )
        let resolvedSpawn = NativeChatSessionListResolver.resolvedPresentation(
            for: spawnExplicit,
            sessions: [studioSession],
            tabs: []
        )
        XCTAssertEqual(resolvedSpawn.target.name, "Explicit task title")

        // Placeholder session titles like "New Chat" or raw IDs never replace a name.
        let placeholderSession = UnifiedSession(
            id: "bc4a236a-099f-44f3-9ffd-9fd4bce9e19a",
            title: "New Chat",
            lastUsed: Date(),
            gitBranch: nil,
            messageCount: nil,
            projectName: nil,
            provider: nil,
            providerLabel: nil,
            machineName: "Studio",
            machineId: studioMachineId,
            matchKeys: ["cli_bc4a236a-099f-44f3-9ffd-9fd4bce9e19a"],
            ripulSession: nil
        )
        let unchanged = NativeChatSessionListResolver.resolvedPresentation(
            for: fallback,
            sessions: [placeholderSession],
            tabs: []
        )
        XCTAssertEqual(unchanged.target.name, "agent bc4a236a")
    }

    func testAgentCommsRowVisualStateNeverSpinsForNoReplyDeliveredOrNotSteered() {
        let settledOneWay = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "Delivered. No reply needed.", tone: "ok"),
            details: [.init(label: "Reply", value: "Not expected")]
        )
        XCTAssertEqual(settledOneWay.rowVisualState(callStatus: "success"), .settled)

        // Cached or older-web snapshots that still send `tone: "pending"` for "Delivered. No reply needed."
        // must still render as settled rather than spinning forever.
        let legacyPendingOneWay = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "Delivered. No reply needed.", tone: "pending"),
            details: [.init(label: "Reply", value: "Not expected")]
        )
        XCTAssertEqual(legacyPendingOneWay.rowVisualState(callStatus: "success"), .settled)

        // Settled `notSteered` notices expect no reply and must show a static clock notice, not an infinite spinner.
        let notSteered = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "Not steered: waits for current task.", tone: "pending"),
            details: [.init(label: "Reply", value: "Not expected"), .init(label: "Steer", value: "Not taken")]
        )
        XCTAssertEqual(notSteered.rowVisualState(callStatus: "success"), .waitingNotice)

        // Live in-progress send calls and messages awaiting an expected reply keep spinning.
        let liveSending = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "Sending…", tone: "pending"),
            details: [.init(label: "Reply", value: "Not expected")]
        )
        XCTAssertEqual(liveSending.rowVisualState(callStatus: "pending"), .spinning)

        let awaitingReply = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "Working on it. The reply will arrive in this chat as a new message.", tone: "pending")
        )
        XCTAssertEqual(awaitingReply.rowVisualState(callStatus: "success"), .spinning)

        let failed = AgentCommsPresentation(
            verb: "Message to",
            target: .init(name: "Release"),
            status: .init(text: "The call failed.", tone: "error")
        )
        XCTAssertEqual(failed.rowVisualState(callStatus: "error"), .error)
    }

    func testToolValueParsesAntigravityDurationAndTruncatedJsonPreviews() throws {
        let withDuration = """
        Duration: 2m30s
        {"agentId":"cli_ec195ff8","status":"running","title":"WAC pay-breakdown environment setup"}
        """
        let parsedDuration = try XCTUnwrap(ToolValue.parse(withDuration).objectValue)
        XCTAssertEqual(parsedDuration.string("status"), "running")
        XCTAssertEqual(parsedDuration.string("title"), "WAC pay-breakdown environment setup")

        let truncatedPreview = """
        The tool's output was truncated due to being too long. You can find the full output in a file at file:///tmp/steps/289/output.txt.

        Here is a preview with the middle of the output truncated:
        Duration: 28s
        {"agentId":"cli_5381b342","reply":"# Summary\\nFirst half\\
        <truncated 6211 bytes>
        "quoted tail","status":"completed"}
        """
        let parsedTruncated = try XCTUnwrap(ToolValue.parse(truncatedPreview).objectValue)
        XCTAssertEqual(parsedTruncated.string("status"), "completed")
        XCTAssertTrue(parsedTruncated.string("reply")?.contains("[…6211 bytes truncated…]") == true)
        XCTAssertTrue(parsedTruncated.string("reply")?.contains("\"quoted tail") == true)
    }
}
