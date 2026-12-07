import Foundation

/// The once-a-minute `[PERFMIN]` lines and every change of the phone's thermal
/// state, kept in a file.
///
/// The lines go to the app's console buffer, which lives in the page and is
/// emptied when the page restarts. On 11 October 2026 Peter reported a large
/// thermal spike; the page had restarted ninety seconds before the log was
/// read, so the spike itself was gone and only "thermal=serious" in the minute
/// after it was left. This file survives a page restart and a relaunch: the
/// last few hours can be read back with the `perf_journal` device tool.
public enum PerfJournal {
    /// Lines kept. 300 was four hours of `[PERFMIN]` minutes alone, but the moves, opens,
    /// swipes and stalls journalled beside them filled it in about 15 minutes of Peter's
    /// use, so a morning's baseline was gone before it could be compared (19 November 2026).
    private static let keptLines = 4000
    /// Lines are appended at the end of the file, which is cut back to `keptLines` once it
    /// passes this. Rewriting the whole file for every line wrote about 150 KB a line.
    private static let compactAt = 6000
    /// Lines in the file, counted once and then kept on `queue`.
    nonisolated(unsafe) private static var lineCount: Int?
    private static let queue = DispatchQueue(label: "ripul.perf-journal", qos: .utility)

    private static var file: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ripul-perf-journal.log")
    }

    private static let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Appends a performance measurement only when this run has probes enabled.
    public static func appendMeasurement(_ line: @autoclosure () -> String) {
        guard !DebugProbes.off else { return }
        append(line())
    }

    /// Adds one line, stamped with the time. Safe from any thread.
    public static func append(_ line: String) {
        let stamped = Data("\(stamp.string(from: Date())) \(line)\n".utf8)
        queue.async {
            guard let file else { return }
            if lineCount == nil {
                lineCount = (try? Data(contentsOf: file))?.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 } ?? 0
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: stamped)
                try? handle.close()
            } else {
                try? stamped.write(to: file)
            }
            lineCount = (lineCount ?? 0) + 1
            if let count = lineCount, count > compactAt,
               let all = try? String(contentsOf: file, encoding: .utf8) { // main-thread-ok: on the journal's own queue
                let kept = all.split(separator: "\n").suffix(keptLines)
                try? (kept.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8) // main-thread-ok: on the journal's own queue
                lineCount = kept.count
            }
        }
    }

    /// The newest lines, oldest first.
    public static func lines(last count: Int, containing text: String? = nil) -> [String] {
        queue.sync { read(last: count, containing: text) }
    }

    /// The same, read on the journal's queue: the file holds thousands of lines, so a
    /// caller on the main thread never waits for it.
    public static func linesOffMain(last count: Int, containing text: String? = nil) async -> [String] {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read(last: count, containing: text)) }
        }
    }

    private static func read(last count: Int, containing text: String?) -> [String] {
        guard let file, let all = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        var lines = all.split(separator: "\n").map(String.init)
        if let text, !text.isEmpty { lines = lines.filter { $0.localizedCaseInsensitiveContains(text) } }
        return Array(lines.suffix(count))
    }
}

/// Reads the journal back: what the app was doing in the minutes before, during
/// and after the phone got warm, after the fact.
public struct PerfJournalTool: NativeTool {
    public let name = "perf_journal"
    public let description = "Read the app's kept record of its once-a-minute [PERFMIN] lines (processor use, main-thread "
        + "wake time, thermal state, what was counted) and every change of the device's thermal state, each stamped "
        + "with the time. It survives a page restart and an app relaunch, unlike console_logs, so it answers what "
        + "happened around a heat spike after the fact. Debug builds record; about four hours are kept."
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
