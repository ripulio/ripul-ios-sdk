#if DEBUG
import Foundation
#endif

#if DEBUG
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
#endif

#if !DEBUG
package enum DebugProbes {
    package static let off = false
}
#endif
