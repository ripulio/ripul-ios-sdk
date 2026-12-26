#if DEBUG
import Foundation

/// The open chat held as it is, for scroll measurements that can be repeated: no new or
/// changed rows reach its list and no older page is asked for. Central Command takes posts
/// from many agents, so two runs of the same flicks scrolled different content. Codex asked
/// for frozen content in each A/B (15 November 2026). `ripul://perf?freezeRows=on` (or
/// `off`), at once; another chat opened meanwhile still gets its rows.
@MainActor
public enum DebugFreeze {
    public static var rows = false
}
#endif
