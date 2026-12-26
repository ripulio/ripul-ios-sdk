import CoreGraphics
import Foundation
import QuartzCore
#if os(iOS)
import SwiftUI
#endif
#if os(iOS)
import UIKit
#endif
#if os(iOS)
import WebKit
#endif

#if os(iOS)
#if DEBUG
/// Frames while a finger or a coast moves the chat, for either list: one `[LISTPERF]`
/// line per gesture with the frames, the ones that came more than one and a half
/// intervals after the last, their excess time and the longest gap, plus what the list
/// did meanwhile (`extra`). These are callback gaps; presented-frame deadlines need
/// a separate Instruments capture. The `[STALL]`
/// monitor only sees 50 ms and more; a dropped frame at 120 Hz is 8 to 25 ms. The link
/// runs only from a gesture's start to six still frames after it. Public for the app's
/// own scroll views: Home's scroll logs as `home` (12 November 2026).
@MainActor
public final class NativeChatScrollFrames: NSObject {
    public let path: String
    public var log: ((String) -> Void)?
    public var extra: (() -> String)?
    /// Called every frame with whether it came late; for a late one, what the list did
    /// since the frame before (`[LISTHITCH]`).
    public var frameWork: ((Bool) -> String?)?
    private var hitchLines = 0
    private var keptHitches = ScrollHitchBuffer()
    private var beganWallTime = Date.distantPast
    private var previousPhase = ScrollHitchPhase.rest
    private var previousOffset: CGFloat = 0
    /// The main thread's busy time since the last frame, from the run loop. This helps
    /// locate work below `[STALL]`'s threshold; low busy time alone does not establish
    /// a render-server or GPU cause.
    private var busyObserver: CFRunLoopObserver?
    private var awakeSince: CFTimeInterval = 0
    private var busySinceFrame: Double = 0
    /// Per-frame main-thread runloop busy samples (ms) recorded during moving
    /// gesture frames (excluding gesture start) so `[LISTPERF]` reports
    /// `busyMed`, `busyP90`, and `busyMax` — catching 120 Hz main-thread commit
    /// regressions even when gated on a 60 Hz test phone where `hitches=0`.
    private var busySamples: [Double] = []
    private static let busySampleCapacity = 2048
    /// Held frames in a coast, commits that ended late, and the fold's frames apart.
    private var ledger = ScrollFrameLedger()
    private var contextAtStart: ScrollPerfContext.Snapshot?
    /// When the main thread first went to sleep after the last callback: that frame's own
    /// commit is done by then (the observer runs after Core Animation's). `sleptAt` is the
    /// last sleep, which a page message woken for later in the frame moves on.
    private var firstSleptAt: CFTimeInterval = 0
    private var lastTarget: CFTimeInterval = 0
    /// Core Animation's layout and commit since the last frame, where every hosting view lays
    /// out: `mainBusy` less this is our own code and the system's event handling.
    private var commitMs: Double = 0
    private var commitStartedAt: CFTimeInterval = 0
    private var commitEndedAt: CFTimeInterval = 0
    private var commitLink: AnyObject?
    /// A fold drawn by the next commit (`ScrollFoldMarks`).
    private var nextFolds: [ChatSlideProbeStacks.Mark] = []
    private weak var scrollView: UIScrollView?
    private var link: CADisplayLink?
    /// When the gesture began: a late frame's line says how far into it it came.
    private var beganAt: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var interval: CFTimeInterval = 0
    private var still = 0
    private var frames = 0
    private var hitches = 0
    private var overBudget = 0
    private var lostMs: Double = 0
    private var worstMs: Double = 0
    /// Late frames once the chat had stopped, in the still frames before the link stops:
    /// nothing moved in them (growth building rows, a scroll's end letting held work go),
    /// so they are counted apart from the gesture's hitches.
    private var restLate = 0
    /// The gesture's first interval, which reaches back to the last frame drawn before it
    /// began: an idle screen drew that one long before, and the touch's handling ran in
    /// between. How long the chat took to start moving, so not counted among the hitches,
    /// which are motion broken up (17 Pro Max, 15 November 2026: every drag's only late
    /// frame began 11-16 ms before its gesture did).
    private var startMs: Double = 0
    /// The marked work since the last frame (`ChatSlideProbe.mark`: a view's body, a page
    /// message handled, the store patched), for a late frame's line.
    private var marks: [ChatSlideProbeStacks.Mark] = []

    /// `ripul://perf?frameRing=on`: every frame of a gesture into a ring, written as one CSV
    /// a gesture under Caches/frame-rings, to match a gap Instruments sees between swaps
    /// against what the app did in it (Codex, 16 November 2026): whether the offset still
    /// moved every frame (a held frame, a stutter) or stood still (nothing to show), and
    /// whether the main thread went back to sleep, its commit done, in time. Preallocated;
    /// nothing is written while the gesture runs.
    public static var recordsRing = false
    /// Each frame's layouts and attaches so far, from the list (`frameRing`).
    public var tally: (() -> (layouts: Int, attaches: Int))?
    private static let ringCapacity = 4096
    private var ring = [RingSample](repeating: RingSample(), count: NativeChatScrollFrames.ringCapacity)
    private var ringCount = 0
    /// When the main thread last went to sleep, its commit done (`beforeWaiting`).
    private var sleptAt: CFTimeInterval = 0
    private struct RingSample {
        var callback: CFTimeInterval = 0, timestamp: CFTimeInterval = 0, target: CFTimeInterval = 0
        var offset: CGFloat = 0, shownOffset: CGFloat = 0, busyMs: Double = 0, sleptAt: CFTimeInterval = 0
        var layouts = 0, attaches = 0
        /// 1: a finger is down; 2: coasting; 0: neither.
        var phase: UInt8 = 0
    }

    public init(path: String) { self.path = path }

    public var isRecording: Bool { link != nil }

    public func begin(_ scrollView: UIScrollView) {
        self.scrollView = scrollView
        // A baseline measured without the probe (`DebugProbes`): nothing recorded, so no
        // marks, no change reports, no row laid out inside the timing, no touch timing.
        guard link == nil, !DebugProbes.off else { return }
        TouchDispatchProbe.install()
        frames = 0; hitches = 0; overBudget = 0; lostMs = 0; worstMs = 0; last = 0; still = 0; hitchLines = 0; restLate = 0
        startMs = 0
        busySamples.removeAll(keepingCapacity: true)
        if busySamples.capacity < Self.busySampleCapacity {
            busySamples.reserveCapacity(Self.busySampleCapacity)
        }
        beganAt = CACurrentMediaTime()
        beganWallTime = Date()
        keptHitches.reset()
        previousPhase = Self.phase(of: scrollView)
        previousOffset = scrollView.contentOffset.y
        ScrollChromeCounts.begin()
        ringCount = 0
        ledger.reset()
        contextAtStart = ScrollPerfContext.snapshot(now: beganAt)
        firstSleptAt = 0
        lastTarget = 0
        watchCommits(true)
        marks = []
        ChatSlideProbe.shared.listMarkSink = { [weak self] mark in
            MainActor.assumeIsolated { self?.marks.append(mark) }
        }
        _ = frameWork?(false)
        busySinceFrame = 0
        awakeSince = CACurrentMediaTime()
        if busyObserver == nil {
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue,
                                                              true, Int.max) { [weak self] _, activity in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.awakeSince = now
                } else if self.awakeSince > 0 {
                    self.busySinceFrame += (now - self.awakeSince) * 1000
                    self.awakeSince = 0
                    self.sleptAt = now
                    if self.firstSleptAt == 0 { self.firstSleptAt = now }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            busyObserver = observer
        }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let target = link.targetTimestamp - link.timestamp
        if target > 0 { interval = target }
        let phase = scrollView.map(Self.phase(of:)) ?? .rest
        let moving = phase.isMoving
        let offset = scrollView?.contentOffset.y ?? previousOffset
        let split = ScrollFoldMarks.split(marks, commitEndedAt: commitLink == nil ? nil : commitEndedAt)
        let marked = nextFolds + split.now
        nextFolds = split.next
        marks.removeAll(keepingCapacity: true)
        if last > 0 {
            let gap = link.timestamp - last
            frames += 1
            let late = gap > interval * 1.5
            let beforeGesture = last < beganAt
            if beforeGesture {
                startMs = gap * 1000
            } else if moving {
                worstMs = max(worstMs, gap * 1000)
                if late {
                    hitches += 1
                    lostMs += (gap - interval) * 1000
                }
            } else if late {
                restLate += 1
            }
            // The main thread's busy time since the last frame, counting the part of this
            // wake-up so far.
            let now = CACurrentMediaTime()
            let busy = busySinceFrame + (awakeSince > 0 ? (now - awakeSince) * 1000 : 0)
            busySinceFrame = 0
            if awakeSince > 0 { awakeSince = now }
            let callbackLateMs = (now - link.timestamp) * 1000
            let budgetMs = max(interval * 1000, 1.0)
            let frameOverBudget = !beforeGesture && moving && (busy > budgetMs || callbackLateMs > budgetMs)
            if frameOverBudget {
                overBudget += 1
            }
            if !beforeGesture, moving, busySamples.count < Self.busySampleCapacity {
                busySamples.append(busy)
            }
            // The frame before this one: its work ended as the thread first slept, or has not.
            var committedLate = false
            if !beforeGesture, moving {
                let ended = firstSleptAt > 0 ? firstSleptAt : now
                committedLate = ledger.add(step: offset - previousOffset,
                                           coasting: phase.decelerating && !phase.tracking,
                                           busyMs: busy,
                                           folding: marked.contains { $0.label.hasPrefix("chrome.publish") },
                                           commitMs: lastTarget > 0 ? (ended - lastTarget) * 1000 : nil)
            }
            let committing = commitMs
            if Self.recordsRing, ringCount < Self.ringCapacity, let scrollView {
                let counts = tally?() ?? (0, 0)
                ring[ringCount] = RingSample(callback: now, timestamp: link.timestamp, target: link.targetTimestamp,
                                             offset: scrollView.contentOffset.y,
                                             shownOffset: scrollView.layer.presentation()?.bounds.origin.y ?? scrollView.contentOffset.y,
                                             busyMs: busy, sleptAt: sleptAt, layouts: counts.0, attaches: counts.1,
                                             phase: (scrollView.isTracking ? 1 : 0) | (scrollView.isDecelerating ? 2 : 0))
                ringCount += 1
            }
            // One line a late frame, and one for a frame on time that was heavy (most of the
            // frame's time on the main thread) or brought rows into the window: what the list
            // did in it, and the marked work that ran. Small measured list costs still leave
            // deferred layout and unmarked work to investigate. A frame shown late can be one the probe's
            // own clock saw on time: a commit or render that ran late (15 November 2026).
            let heavy = !late && (busy > budgetMs * 0.6 || frameOverBudget)
            // Every late frame is logged; the cap is for the heavy frames on time. A long
            // scroll of Peter's reached 120 lines in six seconds, and its 176 ms frame came
            // after them, unrecorded (17 Pro Max, 15 November 2026).
            let work = frameWork?(late || heavy)
            if (work != nil || late || frameOverBudget || committedLate), (late || hitchLines < 120) {
                if !late { hitchLines += 1 }
                let named = marked.filter(\.isAppWork).prefix(8).map { String($0.label.prefix(100)) }
                let kind = beforeGesture ? " start" : !moving ? " rest" : late ? "" : committedLate ? " commitLate" : heavy ? " heavy" : " attach"
                var line = String(format: "[LISTHITCH] %@%@ at=+%.0fms gap=%.1fms (%.1f frames) mainBusy=%.1fms commit=%.1fms callbackLate=%.1fms %@%@",
                            path, kind, (last - beganAt) * 1000, gap * 1000,
                            gap / max(interval, 0.001), busy, committing,
                            callbackLateMs, work ?? "",
                            named.isEmpty ? "" : " marks=[\(named.joined(separator: "; "))]")
                if late || frameOverBudget || committedLate {
                    let eventTime = beganWallTime.addingTimeInterval(last - beganAt)
                    line += String(format: " scroll=%.6f eventUnix=%.6f phase=%@->%@ offset=%.2f->%.2f tracking=%d->%d dragging=%d->%d decelerating=%d->%d",
                                   beganAt, eventTime.timeIntervalSince1970, previousPhase.name, phase.name,
                                   previousOffset, offset,
                                   previousPhase.tracking ? 1 : 0, phase.tracking ? 1 : 0,
                                   previousPhase.dragging ? 1 : 0, phase.dragging ? 1 : 0,
                                   previousPhase.decelerating ? 1 : 0, phase.decelerating ? 1 : 0)
                    keptHitches.record(at: eventTime, gapMs: max(gap * 1000, busy), line: line)
                }
                log?("LOG: " + line)
            }
        } else {
            _ = frameWork?(false)
        }
        last = link.timestamp
        lastTarget = link.targetTimestamp
        firstSleptAt = 0
        commitMs = 0
        commitEndedAt = 0
        previousPhase = phase
        previousOffset = offset
        still = moving ? 0 : still + 1
        guard still >= 6 else { return }
        link.invalidate()
        self.link = nil
        watchCommits(false)
        ChatSlideProbe.shared.listMarkSink = nil
        marks = []
        if let busyObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), busyObserver, .commonModes)
            self.busyObserver = nil
        }
        let chrome = ScrollChromeCounts.finish()
        let report = keptHitches.finish()
        guard frames > 10 || report.total > 0 else { return }
        let contextAtEnd = ScrollPerfContext.snapshot(now: CACurrentMediaTime())
        let context = ScrollPerfContext.describe(from: contextAtStart ?? contextAtEnd, to: contextAtEnd)
        let busySummary: String = {
            guard !busySamples.isEmpty else { return "" }
            let sorted = busySamples.sorted()
            let med = sorted[sorted.count / 2]
            let p90 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.90))]
            let mx = sorted[sorted.count - 1]
            return String(format: " busyMed=%.1f busyP90=%.1f busyMax=%.1f", med, p90, mx)
        }()
        let line = String(format: "[LISTPERF] %@ frames=%d hitches=%d overBudget=%d lostMs=%.0f worstMs=%.1f restLate=%d startMs=%.0f hz=%.0f%@ %@ %@ %@ %@ scroll=%.6f lateKept=%d lateOmitted=%d",
                          path, frames, hitches, overBudget, lostMs, worstMs, restLate, startMs, interval > 0 ? 1 / interval : 0, busySummary, ledger.summary(), context, extra?() ?? "", chrome,
                          beganAt, report.entries.count, report.omitted)
        log?("LOG: " + line)
        // Also kept in the perf journal, which an agent can read from a phone (16 November 2026).
        PerfJournal.append(report.entries + [PerfJournal.Entry(time: Date(), line: line)])
        writeRing()
    }

    /// Times each commit while a gesture is measured, as `HostLayoutTimer` does: enabled, the
    /// link's actions run only in the updates that happen anyway.
    private func watchCommits(_ on: Bool) {
        // UIUpdateLink does not exist on Mac Catalyst: there the commit goes untimed.
        #if !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, *) else { return }
        (commitLink as? UIUpdateLink)?.isEnabled = false
        commitLink = nil
        commitMs = 0
        commitStartedAt = 0
        commitEndedAt = 0
        nextFolds = []
        guard on, let scrollView else { return }
        let made = UIUpdateLink(view: scrollView)
        made.addAction(to: .beforeCATransactionCommit) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.commitStartedAt = CACurrentMediaTime() }
        }
        made.addAction(to: .afterCATransactionCommit) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.commitStartedAt > 0 else { return }
                let ended = CACurrentMediaTime()
                self.commitMs += (ended - self.commitStartedAt) * 1000
                self.commitStartedAt = 0
                self.commitEndedAt = ended
            }
        }
        made.isEnabled = true
        commitLink = made
        #endif
    }

    /// Record both endpoints and preserve all flags, including overlapping UIKit states.
    private static func phase(of scrollView: UIScrollView) -> ScrollHitchPhase {
        ScrollHitchPhase(tracking: scrollView.isTracking, dragging: scrollView.isDragging,
                         decelerating: scrollView.isDecelerating)
    }

    /// The gesture's ring as CSV, formatted and written off the main thread. The first line
    /// pairs the media clock with the wall clock, to place the frames against an Instruments
    /// trace.
    private func writeRing() {
        guard Self.recordsRing, ringCount > 0 else { return }
        let samples = Array(ring.prefix(ringCount))
        ringCount = 0
        let header = String(format: "# media=%.6f wall=%.6f path=%@\ncallback,timestamp,target,offset,shownOffset,busyMs,sleptAt,layouts,attaches,phase\n",
                            CACurrentMediaTime(), Date().timeIntervalSince1970, path)
        let name = String(format: "%@-%.0f.csv", path, Date().timeIntervalSince1970 * 1000)
        DispatchQueue.global(qos: .utility).async {
            var csv = header
            csv.reserveCapacity(header.utf8.count + samples.count * 96)
            for sample in samples {
                csv += String(format: "%.6f,%.6f,%.6f,%.2f,%.2f,%.2f,%.6f,%d,%d,%d\n", sample.callback, sample.timestamp, sample.target,
                              sample.offset, sample.shownOffset, sample.busyMs, sample.sleptAt, sample.layouts, sample.attaches,
                              Int(sample.phase))
            }
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("frame-rings")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? csv.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
}
#endif
#endif
