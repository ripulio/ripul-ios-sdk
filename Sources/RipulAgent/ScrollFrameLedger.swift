#if DEBUG
import CoreGraphics
import Foundation

/// What `[LISTPERF]` could not say from the gaps between display link callbacks alone
/// (Peter's Duo, 22 December 2026: a Home he saw stutter logged `hitches=0`). Fed once a
/// frame by `NativeChatScrollFrames`; holds numbers only, and formats them at the end.
///
/// - `stalled`: frames of a coast in which the offset stood still between two that moved the
///   same way. The callback came on time and the content did not move. Not the second frame of
///   a coast, which UIKit holds as it takes over from the finger (12 of 12 strokes on the 17
///   Pro Max, 22 December 2026).
/// - `halfRate`: held frames that alternate with moving ones: the content at 60 a second under a
///   display link at 120. `halfRateStep` is the furthest it moved at once meanwhile, in points.
///   UIKit does it at the slow end of a bounce (2.3 pt there); at speed it is a stutter.
/// - `commitLate`: frames whose main-thread work ended after the frame's own target, so the
///   render server had it a frame late, though the next callback may still be on time.
/// - `foldFrames`: frames in which the bars folded, and what they cost, apart from the rest
///   (`plainP90`): a fold is about 20 frames, a tenth of a short scroll and nothing in a long one.
///
/// None of this sees the render server or the GPU: a frame missed there needs Instruments.
struct ScrollFrameLedger {
    /// A coast slower than this moves by less than a pixel in some frames, by rounding.
    static let movingStep: CGFloat = 1

    /// Frames UIKit takes to start a coast from a finger.
    static let handOffFrames = 2

    private(set) var stalled = 0
    private(set) var halfRate = 0
    private(set) var halfRateStep: CGFloat = 0
    private var coastFrames = 0
    private var lastHeld: (frame: Int, alone: Bool, step: CGFloat)?
    private(set) var commitLate = 0
    private(set) var worstCommitMs: Double?
    private var foldBusy: [Double] = []
    private var plainBusy: [Double] = []
    private var lastSteps: (before: CGFloat, latest: CGFloat)?
    private let capacity: Int

    init(capacity: Int = 2048) {
        self.capacity = capacity
        plainBusy.reserveCapacity(capacity)
        foldBusy.reserveCapacity(256)
    }

    mutating func reset() {
        stalled = 0
        halfRate = 0
        halfRateStep = 0
        coastFrames = 0
        lastHeld = nil
        commitLate = 0
        worstCommitMs = nil
        lastSteps = nil
        foldBusy.removeAll(keepingCapacity: true)
        plainBusy.removeAll(keepingCapacity: true)
    }

    /// - Parameters:
    ///   - step: how far the offset moved since the frame before.
    ///   - coasting: nothing but the coast moves the content. A finger may hold still.
    ///   - commitMs: when the frame's work ended against its target; more than 0 is late.
    /// - Returns: whether the frame's work ended late.
    @discardableResult
    mutating func add(step: CGFloat, coasting: Bool, busyMs: Double, folding: Bool, commitMs: Double?) -> Bool {
        if coasting {
            coastFrames += 1
            // The frame before this one is the one judged.
            let held = coastFrames - 1
            if held > Self.handOffFrames, let last = lastSteps, last.latest == 0,
               abs(last.before) >= Self.movingStep, abs(step) >= Self.movingStep,
               (last.before > 0) == (step > 0) {
                let furthest = max(abs(last.before), abs(step))
                if let previous = lastHeld, previous.frame == held - 2 {
                    if previous.alone { stalled -= 1; halfRate += 1 }
                    halfRate += 1
                    halfRateStep = max(halfRateStep, previous.step, furthest)
                    lastHeld = (held, false, furthest)
                } else {
                    stalled += 1
                    lastHeld = (held, true, furthest)
                }
            }
            lastSteps = (lastSteps?.latest ?? 0, step)
        } else {
            lastSteps = nil
            coastFrames = 0
            lastHeld = nil
        }
        if folding {
            if foldBusy.count < capacity { foldBusy.append(busyMs) }
        } else if plainBusy.count < capacity {
            plainBusy.append(busyMs)
        }
        guard let commitMs else { return false }
        worstCommitMs = max(worstCommitMs ?? commitMs, commitMs)
        guard commitMs > 0 else { return false }
        commitLate += 1
        return true
    }

    /// Keys of their own: the perf gates read `busyMed=` and `busyP90=` by name.
    func summary() -> String {
        var parts = ["stalled=\(stalled)", "halfRate=\(halfRate)"]
        if halfRate > 0 { parts.append(String(format: "halfRateStep=%.1f", Double(halfRateStep))) }
        parts.append("commitLate=\(commitLate)")
        if let worstCommitMs { parts.append(String(format: "commitWorst=%+.1f", worstCommitMs)) }
        parts.append("foldFrames=\(foldBusy.count)")
        if !foldBusy.isEmpty {
            parts.append(String(format: "foldMed=%.1f foldP90=%.1f foldMax=%.1f",
                                Self.percentile(foldBusy, 0.5), Self.percentile(foldBusy, 0.9), foldBusy.max() ?? 0))
        }
        if !plainBusy.isEmpty { parts.append(String(format: "plainP90=%.1f", Self.percentile(plainBusy, 0.9))) }
        return parts.joined(separator: " ")
    }

    static func percentile(_ values: [Double], _ share: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]
    }
}

/// Which frame's commit a fold's mark belongs to.
///
/// The bars' display link starts as a finger lands, the recorder's as the drag begins, so in
/// each frame the bars move first and the recorder, called next, still holds the commit of the
/// frame before. Put on one line, a fold was charged with the commit of the step before it. A
/// fold marked after that commit ended waits for the next line, with the commit that drew it.
/// Other marks stay with the interval their own time was spent in.
enum ScrollFoldMarks {
    static func isFold(_ mark: ChatSlideProbeStacks.Mark) -> Bool {
        mark.label.hasPrefix("chrome.publish") || mark.label.hasPrefix("composer.follow")
    }

    /// - Parameter commitEndedAt: when the interval's commit ended, 0 if it had none, nil if
    ///   commits are not timed (then nothing can be moved).
    static func split(_ marks: [ChatSlideProbeStacks.Mark], commitEndedAt: CFTimeInterval?)
        -> (now: [ChatSlideProbeStacks.Mark], next: [ChatSlideProbeStacks.Mark]) {
        guard let commitEndedAt else { return (marks, []) }
        var now: [ChatSlideProbeStacks.Mark] = [], next: [ChatSlideProbeStacks.Mark] = []
        for mark in marks {
            if isFold(mark), mark.at > commitEndedAt { next.append(mark) } else { now.append(mark) }
        }
        return (now, next)
    }
}

/// The app's state a scroll ran in, for its `[LISTPERF]` line. A Home that is smooth after a
/// launch and not later could be either: time gone by, or a chat opened in between. Numbers
/// the shell sets as they change; read at a gesture's start and end.
@MainActor
public enum ScrollPerfContext {
    /// Set as the app launches (`MainThreadSampler`'s thermal log).
    static var launchedAt: CFTimeInterval = 0
    /// Times a chat's screen has gone up on its own layer since launch.
    public static var chatCovers = 0
    /// The trailing pill beside the bottom bar: its buttons, 0 when it does not show.
    public private(set) static var pillButtons = 0
    private static weak var pillBar: AnyObject?

    /// `bar`'s pill shows this many buttons; nil when the bar itself is not on screen. Two bars
    /// can be in the window, so one that is hidden clears only its own count. On a Pro Max held
    /// sideways, where the bar is off, the count stayed as portrait had left it.
    public static func notePill(buttons: Int?, by bar: AnyObject) {
        if let buttons {
            pillBar = bar
            pillButtons = buttons
        } else if pillBar === bar {
            pillBar = nil
            pillButtons = 0
        }
    }

    struct Snapshot: Equatable {
        var secondsUp: Int
        var chatCovers: Int
        var pillButtons: Int
        var pillArm: String
    }

    static func snapshot(now: CFTimeInterval) -> Snapshot {
        Snapshot(secondsUp: launchedAt > 0 ? Int(now - launchedAt) : -1, chatCovers: chatCovers,
                 pillButtons: pillButtons, pillArm: NativeChatPerformance.debugTrailingPill.rawValue)
    }

    /// `ctx=[up:31s chats:1 pill:0>1 arm:current]`: a value that changed in the gesture shows both.
    nonisolated static func describe(from start: Snapshot, to end: Snapshot) -> String {
        func pair(_ a: Int, _ b: Int) -> String { a == b ? "\(a)" : "\(a)>\(b)" }
        return "ctx=[up:\(start.secondsUp)s chats:\(pair(start.chatCovers, end.chatCovers)) "
            + "pill:\(pair(start.pillButtons, end.pillButtons)) arm:\(end.pillArm)]"
    }
}
#endif
