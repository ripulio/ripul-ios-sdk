import Foundation

/// Reads the journal back: what the app was doing in the minutes before, during
/// and after the phone got warm, after the fact.
public struct PerfJournalTool: NativeTool {
    public let name = "perf_journal"
    public let description = "Read the app's kept record of its once-a-minute [PERFMIN] lines (processor use, main-thread "
        + "wake time, thermal state, what was counted) and every change of the device's thermal state, each stamped "
        + "with the time. It survives a page restart and an app relaunch, unlike console_logs, so it answers what "
        + "happened around a heat spike after the fact. Late scroll callbacks also retain bounded [LISTHITCH] "
        + "details after scrolling rests, with original eventUnix times and observed touch/coast phases. "
        + "Lines are returned in append order, which may differ from event-time order. These callback records "
        + "do not establish displayed-frame or GPU deadlines. Debug builds record; retention depends on activity."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .number("limit", "How many of the newest lines to return (default 40, max 300)"),
        .string("query", "Only lines containing this text, e.g. THERMAL or serious"),
        .bool("brief", "Leave out each line's counts and stack frames: time, processor, wake and thermal state only")
    )

    /// SDK-internal — see `RipulDeveloperOnlyTool`.
    init() {}

    public func execute(args: [String: Any]) async throws -> Any {
        let limit = min(max(args["limit"] as? Int ?? 40, 1), 300)
        var lines = await PerfJournal.linesOffMain(last: limit, containing: args["query"] as? String)
        if args["brief"] as? Bool == true {
            lines = lines.map { $0.components(separatedBy: " | counts:").first ?? $0 }
        }
        return ["success": true, "count": lines.count, "lines": lines]
    }
}
