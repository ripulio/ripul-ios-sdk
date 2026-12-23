import Foundation

/// A repeatable chat for proving performance theories (Peter, 22 November 2026: "remember we have
/// synthetic chats, that can allow us to create repeatable test data … using arbitrary chats may
/// be extending our debug and isolation time"). `ripul://perf?chatFixture=bubbles` fills the chat
/// on screen with generated rows of every kind at fixed sizes, the same on every phone and every
/// run, and holds them: while a fixture is active the page's own chat messages are ignored
/// (`AgentBridge.handleNativeChatMessage`). `&stream=<seconds>` then appends the next row of a
/// fixed sequence every so many seconds, for a streaming segment. `chatFixture=off` lets the page
/// back in (reopen the chat, or relaunch, to see its own rows again). Debug builds only.
///
/// The rows are what the page sends (`NativeChatMessageStore.parseMessage`'s keys: `messageId`, not
/// `id`), so they take
/// the app's real path: backfill, row building, the owned list, each kind's row view.
@MainActor
public enum NativeChatFixture {
    /// A fixture is on screen: the page's chat messages are not applied.
    public private(set) static var isActive = false
    private static var streamTimer: Timer?
    private static var streamed = 0

    /// Fills `store` with the named fixture (`bubbles`, `splits`, `tools`) for `chatId` and holds it.
    /// `repeat`: the set that many times over (fresh ids, later times), for a chat longer than the
    /// list's steady band (160 rows) so a sweep mounts and measures rows as a real long chat does.
    public static func load(_ name: String, into store: NativeChatMessageStore, chatId: String?, stream: TimeInterval?,
                            repeat count: Int = 1) {
        stop()
        #if DEBUG
        let chat = chatId ?? store.currentChatId ?? "fixture"
        guard name == "bubbles" || name == "splits" || name == "tools" else { return }
        isActive = true
        let rows = messages(name, chatId: chat, repeat: count)
        store.applyBackfill(rows, chatId: chat)
        PerfJournal.append("[FIXTURE] \(name) rows=\(store.rows.count) chat=\(chat)\(stream.map { " stream=\($0)s" } ?? "")")
        if let stream, stream > 0 {
            // A repeating timer, on purpose: the stream is the fixture's own content arriving, the
            // event a streaming test needs.
            // perf-ok: Debug-only test fixture; runs only while a fixture stream is asked for
            streamTimer = Timer.scheduledTimer(withTimeInterval: stream, repeats: true) { _ in
                MainActor.assumeIsolated {
                    streamed += 1
                    store.applyAdd(streamRow(streamed, chatId: chat))
                }
            }
        }
        #endif
    }

    /// Shared input for the full app and the isolated scroll rig. Building it does
    /// not set the global fixture flag or start a timer.
    static func messages(_ name: String, chatId: String, repeat count: Int) -> [[String: Any]] {
        guard ["tools", "splits", "bubbles"].contains(name) else { return [] }
        let set = name == "tools" ? toolHistory(chatId: chatId)
            : name == "splits" ? splits(chatId: chatId) : bubbles(chatId: chatId)
        return (0..<max(1, min(count, 20))).flatMap { copy in
            set.map { original in
                var row = original
                if copy > 0 {
                    row["messageId"] = "\(row["messageId"] as? String ?? "fx")_r\(copy)"
                    row["timestamp"] = (row["timestamp"] as? Double ?? start) + Double(copy) * 86_400_000
                }
                return row
            }
        }
    }

    /// The page's messages apply again; any stream stops.
    public static func stop() {
        streamTimer?.invalidate()
        streamTimer = nil
        streamed = 0
        isActive = false
    }

    // MARK: - The rows

    /// Fixed timestamps a minute apart from a fixed start, so every run builds the same rows.
    private static let start: Double = 1_795_000_000_000

    /// Many short text/tool pairs, rather than bubbles' very tall relayed messages:
    /// a long sweep crosses enough rows to exercise host creation and eviction.
    private static func toolHistory(chatId: String) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for index in 0..<16 {
            let time = start + Double(index) * 120_000
            rows += tools("fx_history_tools_\(index)", 1 + index % 3, chatId, time)
            rows.append(assistant("fx_history_reply_\(index)", paragraphs(1 + index % 3), chatId, time + 60_000))
        }
        rows.append(note("fx_tool_history_end", "End of the tool history fixture.", chatId, start + 2_000_000))
        return rows
    }

    private static func bubbles(chatId: String) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        var t = start
        func next() -> Double { t += 60_000; return t }
        let agent: [String: Any] = ["agentId": "cli_fixture_agent", "title": "Fixture agent", "model": "claude-cli-raw-opus"]

        // Own messages: short, and a long one.
        rows.append(user("fx_own_short", "Can you check the build?", chatId, next()))
        rows.append(assistant("fx_reply_short", paragraphs(1), chatId, next()))
        rows += tools("fx_tools_1", 1, chatId, next())
        rows.append(assistant("fx_reply_list", list(12), chatId, next()))
        rows += tools("fx_tools_3", 3, chatId, next())
        rows.append(assistant("fx_reply_table", table(8), chatId, next()))
        rows += tools("fx_tools_8", 8, chatId, next())
        rows.append(assistant("fx_reply_code", code(30), chatId, next()))
        rows.append(assistant("fx_reply_headings", headingsAndQuote(), chatId, next()))
        rows.append(user("fx_own_long", paragraphs(12), chatId, next()))
        // Relayed agent messages: incoming group bubbles at about 800, 2,900, 6,900 and 9,900 pt
        // on a 440 pt phone, with and without a quote.
        for (index, paragraphCount) in [5, 18, 43, 62].enumerated() {
            rows.append(agentMessage("fx_agent_\(index)", mixed(paragraphCount), agent: agent, quote: nil, chatId, next()))
            rows.append(agentMessage("fx_agent_re_\(index)", mixed(paragraphCount),
                                     agent: agent, quote: ["correlationId": "fx_agent_\(index)", "senderDisplayName": "Fixture agent",
                                                           "excerpt": "The earlier message this answers."], chatId, next()))
        }
        // A question card, and a note.
        rows.append(question("fx_question", chatId, next()))
        rows.append(note("fx_note", "A note kept for later: the fixture's end.", chatId, next()))
        return rows
    }

    /// `splits`: one tall message (paragraphs, lists, tables and code) of every kind a split could
    /// touch, each with its delivery note where that kind has one, for comparing
    /// `splitTallMessages` on and off: one note, one avatar, the same edges
    /// (`NativeChatMessageParts`, 23 November 2026).
    static func splits(chatId: String) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        var t = start
        func next() -> Double { t += 60_000; return t }
        let agent: [String: Any] = ["agentId": "cli_fixture_agent", "title": "Fixture agent", "model": "claude-cli-raw-opus"]
        let body = mixed(24)
        rows.append(user("fx_split_own", body, chatId, next()))
        var steered = user("fx_split_steered", body, chatId, next())
        steered["deliveryStatus"] = "Steered into the running task."
        rows.append(steered)
        var task = agentMessage("fx_split_task", body, agent: agent, quote: nil, chatId, next())
        task["senderLabel"] = "Fixture agent (sent a task)"
        task["deliveryStatus"] = "The reply goes back to Fixture agent automatically."
        rows.append(task)
        rows.append(agentMessage("fx_split_message", body, agent: agent, quote: nil, chatId, next()))
        rows.append(agentMessage("fx_split_reply", body, agent: agent,
                                 quote: ["correlationId": "fx_split_task", "senderDisplayName": "Fixture agent",
                                         "excerpt": "The task this answers."], chatId, next()))
        var person = user("fx_split_person", body, chatId, next())
        person["isOwnMessage"] = false
        person["isGroupChat"] = true
        person["senderLabel"] = "Fixture person"
        person["senderUserId"] = "fixture_person"
        rows.append(person)
        // A relayed message outside a group chat: the one incoming kind that still splits.
        var direct = agentMessage("fx_split_direct", body, agent: agent, quote: nil, chatId, next())
        direct["isGroupChat"] = false
        direct["deliveryStatus"] = "The reply goes back to Fixture agent automatically."
        rows.append(direct)
        rows.append(note("fx_split_end", "The splits fixture's end.", chatId, next()))
        return rows
    }

    /// The streaming sequence: an assistant reply, a tool call and a relayed message in turn.
    private static func streamRow(_ n: Int, chatId: String) -> [String: Any] {
        let t = start + 3_600_000 + Double(n) * 1_000
        switch n % 3 {
        case 0: return tools("fx_stream_tools_\(n)", 1, chatId, t)[0]
        case 1: return assistant("fx_stream_reply_\(n)", mixed(3 + n % 5), chatId, t)
        default: return agentMessage("fx_stream_agent_\(n)", mixed(2 + n % 6),
                                     agent: ["agentId": "cli_fixture_agent", "title": "Fixture agent"], quote: nil, chatId, t)
        }
    }

    private static func user(_ id: String, _ text: String, _ chat: String, _ t: Double) -> [String: Any] {
        ["messageId": id, "chatId": chat, "role": "user", "content": text, "timestamp": t, "isOwnMessage": true]
    }

    private static func assistant(_ id: String, _ text: String, _ chat: String, _ t: Double) -> [String: Any] {
        ["messageId": id, "chatId": chat, "role": "assistant", "content": text, "timestamp": t]
    }

    private static func note(_ id: String, _ text: String, _ chat: String, _ t: Double) -> [String: Any] {
        ["messageId": id, "chatId": chat, "role": "user", "content": text, "timestamp": t, "isNote": true]
    }

    private static func agentMessage(_ id: String, _ text: String, agent: [String: Any], quote: [String: Any]?,
                                     _ chat: String, _ t: Double) -> [String: Any] {
        var row: [String: Any] = ["messageId": id, "chatId": chat, "role": "user", "content": text, "timestamp": t,
                                  "isOwnMessage": false, "isGroupChat": true, "senderLabel": "Fixture agent",
                                  "senderAgent": agent]
        if let quote { row["replyQuote"] = quote }
        return row
    }

    /// A tool strip of `count` tools: consecutive tool-call messages, which the rows group.
    private static func tools(_ id: String, _ count: Int, _ chat: String, _ t: Double) -> [[String: Any]] {
        let names = ["Read", "Bash", "Edit", "Grep", "Write", "Glob", "WebFetch", "Task"]
        return (0..<count).map { i in
            ["messageId": "\(id)_\(i)", "chatId": chat, "role": "assistant", "content": "", "timestamp": t + Double(i),
             "toolCall": ["id": "\(id)_call_\(i)", "toolName": names[i % names.count], "label": names[i % names.count],
                          "status": "completed"]]
        }
    }

    private static func question(_ id: String, _ chat: String, _ t: Double) -> [String: Any] {
        ["messageId": id, "chatId": chat, "role": "assistant", "content": "", "timestamp": t,
         "askUser": ["question": "Which build should the fixture use?",
                     "options": [["label": "Main", "value": "main"], ["label": "Last night's", "value": "nightly"]]]]
    }

    // MARK: - Text of known shape

    private static let sentence = "The quick measurement of a chat row's layout depends on its text, its width and what surrounds it on the screen."

    private static func paragraphs(_ count: Int) -> String {
        (1...max(1, count)).map { "Paragraph \($0). " + String(repeating: sentence + " ", count: 3) }.joined(separator: "\n\n")
    }

    private static func list(_ items: Int) -> String {
        "Steps:\n\n" + (1...items).map { "- Item \($0): " + sentence }.joined(separator: "\n")
    }

    private static func table(_ rows: Int) -> String {
        "| Arm | Busy ms | Bodies | Late frames |\n|---|---|---|---|\n"
            + (1...rows).map { "| arm \($0) | \(200 + $0 * 7) | \(20 + $0) | \($0 % 5) |" }.joined(separator: "\n")
    }

    private static func code(_ lines: Int) -> String {
        "```swift\n" + (1...lines).map { "let value\($0) = measure(row: \($0), width: 440) // a line of code" }.joined(separator: "\n") + "\n```"
    }

    /// Headings of each level, a quote, inline code and emphasis.
    private static func headingsAndQuote() -> String {
        """
        # A first-level heading

        A paragraph under it with **bold**, *italic* and `inline code`.

        ## A second-level heading

        > A quoted line from an earlier message, long enough to wrap onto a second line at a phone's width.
        > And its second line.

        ### A third-level heading

        \(sentence)
        """
    }

    /// Paragraphs, with a list, a table and code every few, as a long agent report is.
    private static func mixed(_ paragraphCount: Int) -> String {
        (1...max(1, paragraphCount)).map { i -> String in
            switch i % 6 {
            case 2: return list(4)
            case 4: return table(4)
            case 5: return code(6)
            default: return "**Finding \(i).** " + String(repeating: sentence + " ", count: 2)
            }
        }.joined(separator: "\n\n")
    }
}
