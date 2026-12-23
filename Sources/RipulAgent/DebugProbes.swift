#if DEBUG
import Foundation

/// The measuring probes a Debug build runs, off together for a clean baseline.
///
/// Set by Settings or `ripul://perf?probes=off|on`. A whole run uses one setting.
public enum DebugProbes {
    public static let defaultsKey = "ripul.debug.probesOff"

    /// Whether this run leaves the probes off. Read once: fixed for the process's life.
    public static let off = UserDefaults.standard.bool(forKey: defaultsKey)

    /// The setting for the next launch.
    public static func setOff(_ off: Bool) {
        UserDefaults.standard.set(off, forKey: defaultsKey)
    }
}

/// The open chat held as it is, for scroll measurements that can be repeated: no new or
/// changed rows reach its list and no older page is asked for. Central Command takes posts
/// from many agents, so two runs of the same flicks scrolled different content. Codex asked
/// for frozen content in each A/B (15 November 2026). `ripul://perf?freezeRows=on` (or
/// `off`), at once; another chat opened meanwhile still gets its rows.
@MainActor
public enum DebugFreeze {
    public static var rows = false
}
#else
enum DebugProbes {
    static let off = false
}
#endif
