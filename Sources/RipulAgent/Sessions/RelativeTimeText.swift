import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private enum RelativeTimeTicker {
    /// The run loop's default mode, not common, on a 15-second cadence: 1-second
    /// ticks re-drew every sub-minute row on Home ("12s" → "13s" → "14s"), causing
    /// a 10–11 ms GPU Rendering hitch every second in Instruments Frame Lifetimes
    /// on Test iphone 15 (10 December 2026). Sub-minute ages bucket to "now", "15s",
    /// "30s", "45s", eliminating 1 Hz GPU redraws while keeping recency clear.
    static let shared = Timer.publish(every: 15, on: .main, in: .default).autoconnect()
}

/// When any list last moved: a scroll's drag and coast run in the run loop's tracking mode,
/// whatever scroll view it is, so an observer there stamps the time (`agesPauseWhileScrolling`:
/// installed while that switch is on, removed when it goes off, and run only while something
/// scrolls).
@MainActor
enum ListMotion {
    static private(set) var lastMovedAt: CFTimeInterval = 0
    private static var observer: CFRunLoopObserver?
    private static var switchWatch: NSObjectProtocol?
    /// The switch as it is now, read when it changes.
    static private(set) var pauses = false

    /// Reads the switch and follows it from now on, so flipping it in Settings works at once.
    static func follow() {
        guard switchWatch == nil else { return }
        sync()
        // perf-ok: an event, not polling: runs only when a performance switch is flipped
        switchWatch = NotificationCenter.default.addObserver(forName: NativeChatPerformance.changed, object: nil,
                                                             queue: .main) { _ in
            MainActor.assumeIsolated { sync() }
        }
    }

    private static func sync() {
        pauses = NativeChatPerformance.isEnabled(.agesPauseWhileScrolling)
        if pauses { start() } else { stop() }
    }

    private static func stop() {
        #if canImport(UIKit)
        guard let observer else { return }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, CFRunLoopMode(RunLoop.Mode.tracking.rawValue as CFString))
        self.observer = nil
        #endif
    }

    private static func start() {
        #if canImport(UIKit)
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let watch = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { _, _ in
            MainActor.assumeIsolated { lastMovedAt = CACurrentMediaTime() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, CFRunLoopMode(RunLoop.Mode.tracking.rawValue as CFString))
        observer = watch
        #endif
    }

    /// The switch is on and something scrolled within the last second, or any
    /// scroll/slide is actively holding updates (`ChatSlideProbe.isHolding`).
    static var holdsTicks: Bool {
        pauses && (ChatSlideProbe.isHolding || CACurrentMediaTime() - lastMovedAt < 1)
    }
}

/// Shows seconds for the first minute, then rounds to minutes.
/// Re-renders only when the displayed label would actually change.
struct RelativeTimeText: View {
    let date: Date
    /// Its box is at least this wide, the label against its trailing edge, so
    /// what it sits beside stays put while the first minute's seconds tick.
    /// nil: as wide as the label.
    var minWidth: CGFloat? = 28
    /// The role of the font it is set in, given for a box exactly as wide as
    /// what the label draws (`TextInk`), for a column lined up by what is
    /// drawn. nil keeps the text's own box.
    var inkRole: RipulTextRole? = nil
    @State private var now = Date()
    /// Out of sight (a chat over the list or over Home, a tab not shown), the label stops
    /// counting and catches up when shown: each tick laid the hidden screen out again,
    /// Home about 20 ms a second behind an open chat (iPhone 15 and 17 Pro Max,
    /// 13-15 November 2026).
    @Environment(\.screenIsShown) private var screenIsShown
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    private var counts: Bool { screenIsShown && listCanBeSeen }

    private var label: String { RelativeTimeText.string(for: date, relativeTo: now) }

    /// Ages hold still while a list moves and for a second after, then catch up: on Peter's Duo
    /// each second's tick during a scroll of Home cost the render server about 85 ms (22 November
    /// 2026, `NativeChatPerformance.agesPauseWhileScrolling`, followed live).
    private static let followsMotion: Void = ListMotion.follow()

    /// Single source of truth for terse relative-time strings ("now", "15s", "30s", "45s", "1m", "2h", "3d").
    /// Sub-minute ages step in 15-second buckets so recently active rows do not trigger 1 Hz GPU redraws.
    static func string(for date: Date, relativeTo now: Date) -> String {
        let secs = Int(max(0, now.timeIntervalSince(date)))
        if secs < 15 { return "now" }
        if secs < 60 { return "\((secs / 15) * 15)s" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h" }
        return "\(hrs / 24)d"
    }

    var body: some View {
        labelText
            .frame(minWidth: minWidth ?? 0, alignment: .trailing)
            .onReceive(RelativeTimeTicker.shared) { tick in
                guard counts else { return }
                // Held while a list moves; the first tick after a second's rest catches up.
                _ = Self.followsMotion
                if ListMotion.holdsTicks { return }
                // Only touch state when the rendered label changes — rows past
                // the seconds range skip 59 of every 60 ticks instead of
                // re-rendering.
                if Self.string(for: date, relativeTo: tick) != label { now = tick }
            }
            .onChange(of: counts) { _, counting in
                if counting { now = Date() }
            }
    }

    @ViewBuilder private var labelText: some View {
        if let inkRole {
            // A box as wide as what the label draws, its letters set from where
            // the line starts. Not the text's own box trimmed: SwiftUI makes
            // that a little wider than the letters (0.3 to 0.4 points at
            // caption2, the spare after the last), which left every time that
            // much short of the edge the icons under it end on (17 November 2026).
            let ink = TextInk.measure(label, role: inkRole, monospacedDigits: true)
            Text(label)
                .monospacedDigit()
                .fixedSize()
                .padding(.leading, -ink.before)
                .frame(width: ink.width, alignment: .leading)
                // Its digits and letters run left to right in every language.
                .environment(\.layoutDirection, .leftToRight)
        } else {
            Text(label).monospacedDigit()
        }
    }
}
