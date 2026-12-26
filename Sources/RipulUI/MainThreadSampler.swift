#if os(iOS) && DEBUG
import Foundation
import Darwin
import QuartzCore

/// Names what the main thread is doing, for two questions the slide probe and
/// stall monitor cannot answer on their own.
///
/// 1. **Swipe stutter.** While a chat/list slide is measured (`arm`), any time
///    the main thread stays awake past 30ms a background thread samples its
///    call stack every few ms; when it goes idle one `[STALLSTACK]` line names
///    the frames present in most samples. Hitches with no probe mark (the
///    ~90ms one early in a drag) become attributable.
/// 2. **Thermals.** Always on: once a minute, `[PERFMIN]` reports process CPU
///    time, how much of the minute the main thread was awake, the thermal
///    state, body re-render and publish counts, and — from a 20ms sample of
///    the main thread whenever it is awake — where its time went.
///
/// Stack capture: suspend the main thread, copy raw return addresses into a
/// buffer allocated beforehand (no malloc, no locks while suspended — the main
/// thread may hold them), resume, and only then symbolicate. Debug builds only.
public final class MainThreadSampler: @unchecked Sendable {
    public static let shared = MainThreadSampler()

    private var mainPort: thread_act_t = 0
    private var stackLow: UInt = 0
    private var stackHigh: UInt = 0
    private let maxFrames = 48
    private let buffer: UnsafeMutablePointer<UInt>
    private var started = false

    // Written on main by the run loop observer, read by the sampler thread.
    // Aligned 8-byte loads/stores; exactness is not required for diagnostics.
    private let awakeSince = UnsafeMutablePointer<Double>.allocate(capacity: 1)
    private var armed = false

    // Main-thread only.
    private var busyMs: Double = 0
    private var counts: [String: Int] = [:]
    private var timings: [String: (runs: Int, totalMs: Double, maxMs: Double)] = [:]
    private var windowStart: CFTimeInterval = 0
    private var cpuAtWindowStart: Double = 0
    private var reportTimer: Timer?
    private var reportInterval: TimeInterval = 60
    private var windowGeneration: Int = 0

    // Sampler-thread only.
    private var stallSamples: [[UInt]] = []
    private var stallStartedAt: Double = 0
    private var stallLastSeenAt: Double = 0
    private var profile: [[UInt]] = []
    /// Guards `profile`, swapped out by the minute report on main. Taken only
    /// after the main thread has been resumed, so it cannot deadlock a capture.
    private let profileLock = NSLock()
    /// The tripwire's stalls this minute (under `profileLock`): all counted for
    /// `[PERFMIN]`, the first few written out, so a busy minute does not push
    /// hours of minutes out of the journal.
    private var minuteStalls = 0
    private var minuteWorstStallMs: Double = 0
    private static let stallLinesPerMinute = 6

    private init() {
        buffer = .allocate(capacity: maxFrames)
        awakeSince.pointee = 0
    }

    /// Start the per-minute report and the run loop observer. Call on main.
    public static func start() {
        MainActor.assumeIsolated { shared.startOnMain() }
    }

    /// Launched with `-perfStallStacks YES`: a `[STALLSTACK]` line for every
    /// time the main thread stays awake past 30ms, not only during a slide. It
    /// is how one tab switch is read as the blocks a person feels, each with
    /// its length and what filled it; a `sample` of the process gives totals
    /// with no order.
    private var alwaysArmed = ProcessInfo.processInfo.arguments.contains("-perfStallStacks")
    /// How long the main thread stays awake before an armed sampler names it.
    /// 30 ms by default; `ripul://perf?stallStacks=16` names a fling's single late
    /// frames too, which run 20-30 ms on a 120 Hz phone (12 November 2026).
    private var armedThresholdMs: Double = 30

    /// The same switch while the app runs, for a phone, which takes no launch
    /// arguments: the debug link `ripul://perf?stallStacks=on`, or `=<ms>` for a
    /// lower threshold than 30 ms.
    public static func setStallStacks(_ on: Bool, thresholdMs: Double? = nil) {
        guard !DebugProbes.off else { return }
        shared.armedThresholdMs = max(8, thresholdMs ?? 30)
        shared.alwaysArmed = on
    }

    /// The stall tripwire (Peter, 5 November 2026: the main thread draws the
    /// screen and does nothing heavy, docs/main-thread.md). Always on in Debug
    /// builds: whenever the main thread stays awake this long, a `[STALL]`
    /// line naming what filled it goes to the log and to the perf journal
    /// (`device_perf_journal`), so a stall felt on a phone can be found after
    /// the fact. Sampling starts once a stall is this long, so the line names
    /// what was still running then.
    static let tripwireMs: Double = 50

    /// While a slide is measured: capture stacks for main-thread stalls.
    public static func arm() { if !DebugProbes.off { shared.armed = true } }
    public static func disarm() { if !DebugProbes.off { shared.armed = false } }

    /// Count an event for the next `[PERFMIN]` line (main thread).
    public static func count(_ name: @autoclosure () -> String) {
        guard !DebugProbes.off, Thread.isMainThread, shared.started else { return }
        shared.counts[name(), default: 0] += 1
    }

    /// Record a measured duration under `timed:` in the next `[PERFMIN]` line
    /// (main thread), as `time(_:_:)` does for a closure.
    public static func record(_ name: @autoclosure () -> String, ms: @autoclosure () -> Double) {
        guard !DebugProbes.off, Thread.isMainThread, shared.started else { return }
        let name = name()
        let ms = ms()
        var timing = shared.timings[name] ?? (runs: 0, totalMs: 0, maxMs: 0)
        timing.runs += 1
        timing.totalMs += ms
        timing.maxMs = max(timing.maxMs, ms)
        shared.timings[name] = timing
    }

    /// Time a piece of main-thread work for the next `[PERFMIN]` line, as
    /// `name=<runs>x <total>ms max <worst>ms` under `timed:`: how long the
    /// session list's arrangement takes on a busy device, not only how often
    /// it runs (docs/main-thread.md).
    @discardableResult
    public static func time<T>(_ name: @autoclosure () -> String, _ work: () throws -> T) rethrows -> T {
        guard !DebugProbes.off, Thread.isMainThread, shared.started else { return try work() }
        let name = name()
        let started = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - started) * 1000
            var timing = shared.timings[name] ?? (runs: 0, totalMs: 0, maxMs: 0)
            timing.runs += 1
            timing.totalMs += ms
            timing.maxMs = max(timing.maxMs, ms)
            shared.timings[name] = timing
        }
        return try work()
    }

    @MainActor private func startOnMain() {
        startThermalLog()
        // A baseline measured without the probes (`DebugProbes`): no suspensions of the
        // main thread, no run loop observer, no per-minute report.
        guard !started, !DebugProbes.off else { return }
        started = true
        mainPort = mach_thread_self()
        let main = pthread_self()  // startOnMain runs on the main thread
        stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(main))
        stackLow = stackHigh - UInt(pthread_get_stacksize_np(main))
        windowStart = CACurrentMediaTime()
        cpuAtWindowStart = Self.processCPUSeconds()

        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.max) { [unowned self] _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting {
                self.awakeSince.pointee = now
            } else {
                let since = self.awakeSince.pointee
                if since > 0 { self.busyMs += (now - since) * 1000 }
                self.awakeSince.pointee = 0
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)

        let thread = Thread { [unowned self] in self.samplerLoop() }
        thread.name = "ripul.main-sampler"
        thread.qualityOfService = .userInteractive
        thread.start()

        // Name what writes UserDefaults: every write re-evaluates @AppStorage
        // views and costs cfprefsd traffic. Diff snapshots per notification, on a
        // queue of their own: on the main thread, the instrument copied and compared
        // the whole domain for every write in the app, twenty to thirty a minute
        // while agents work, whatever the frame (15 November 2026).
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [unowned self] note in
            nonisolated(unsafe) let defaults = note.object as? UserDefaults
            self.defaultsQueue.async { self.noteDefaultsChange(defaults) }
            // A measured scroll's late frame says a write's observers ran in it
            // (`@AppStorage` views redraw on any write to a key never set).
            DispatchQueue.main.async { ChatSlideProbe.mark("defaults written") }
        }

        // Every 20 s under a frame-budget test, whose runs last about a minute,
        // so each has its own lines; once a minute otherwise.
        reportInterval = UserDefaults.standard.bool(forKey: "ripul.debug.frameBudget") ? 20 : 60
        scheduleReportTimer()
    }

    @MainActor private func scheduleReportTimer() {
        reportTimer?.invalidate()
        let timer = Timer(timeInterval: reportInterval, repeats: true) { [unowned self] _ in
            MainActor.assumeIsolated {
                let gen = self.windowGeneration
                if ChatSlideProbe.isHolding {
                    ChatSlideProbe.afterSlide("sampler.reportMinute") { [weak self] in
                        guard let self, self.windowGeneration == gen else { return }
                        self.reportMinute()
                    }
                } else {
                    self.reportMinute()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reportTimer = timer
    }

    // MARK: Sampler thread

    private func samplerLoop() {
        var lastProfileSample = CACurrentMediaTime()
        while true {
            // Twice as often while armed below 30 ms, so a 20-30 ms block gets samples.
            usleep(alwaysArmed && armedThresholdMs < 30 ? 2_000 : 4_000)
            let now = CACurrentMediaTime()
            let since = awakeSince.pointee
            let awakeMs = since > 0 ? (now - since) * 1000 : 0

            let watching = armed || alwaysArmed
            if awakeMs > (watching ? (alwaysArmed ? armedThresholdMs : 30) : Self.tripwireMs) {
                if stallStartedAt != since { flushStall(); stallStartedAt = since }
                stallLastSeenAt = now
                if stallSamples.count < (alwaysArmed ? 200 : 60), let stack = captureMain() { stallSamples.append(stack) }
            } else if !stallSamples.isEmpty && stallStartedAt != since {
                flushStall()
            }

            if since > 0 && now - lastProfileSample >= 0.02 {
                lastProfileSample = now
                if let stack = captureMain() {
                    profileLock.lock()
                    if profile.count < 4000 { profile.append(stack) }
                    profileLock.unlock()
                }
            }
        }
    }

    private func captureMain() -> [UInt]? {
        #if arch(arm64)
        guard mainPort != 0, thread_suspend(mainPort) == KERN_SUCCESS else { return nil }
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
                thread_get_state(mainPort, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &count)
            }
        }
        var n = 0
        if kr == KERN_SUCCESS {
            buffer[0] = Self.strip(UInt(state.__pc)); n = 1
            buffer[1] = Self.strip(UInt(state.__lr)); n = 2
            var fp = UInt(state.__fp)
            while n < maxFrames, fp >= stackLow, fp + 16 <= stackHigh, fp & 7 == 0 {
                let frame = UnsafePointer<UInt>(bitPattern: fp)!
                let next = frame[0]
                let ret = Self.strip(frame[1])
                if ret == 0 { break }
                buffer[n] = ret; n += 1
                if next <= fp { break }
                fp = next
            }
        }
        thread_resume(mainPort)
        guard n > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: buffer, count: n))
        #else
        // An Intel simulator, which a build for any simulator includes: no stacks, the times are still kept.
        return nil
        #endif
    }

    private static func strip(_ address: UInt) -> UInt { address & 0x0000_000F_FFFF_FFFF }

    private func flushStall() {
        defer { stallSamples = []; stallStartedAt = 0 }
        guard stallSamples.count >= 2 else { return }
        // From when the main thread woke to when it was last seen awake. Counting
        // samples read short: taking one costs time on top of the 4ms between them.
        let measured = (stallLastSeenAt - stallStartedAt) * 1000
        if measured >= Self.tripwireMs {
            profileLock.lock()
            minuteStalls += 1
            minuteWorstStallMs = max(minuteWorstStallMs, measured)
            // A long one is always written: a minute's first few can be the launch's.
            let writes = minuteStalls <= Self.stallLinesPerMinute || measured >= 200
            profileLock.unlock()
            if writes {
                let summary = Self.summarize(stallSamples, top: 10, minShare: 0.2)
                // The most common frames of a SwiftUI update or layout are all
                // SwiftUI's; ours, at any share, say which view it was.
                let ours = Self.summarize(stallSamples, top: 6, minShare: 0.05, ownCodeOnly: true)
                let line = String(format: "[STALL] ~%.0fms | %@%@", measured, summary,
                                  ours == "-" ? "" : " | ours: \(ours)")
                DispatchQueue.main.async { NSLog("%@", line) }
                PerfJournal.append(line)
            }
        }
        guard armed || alwaysArmed else { return }
        let ms = alwaysArmed ? measured : Double(stallSamples.count) * 4 + 30
        // Always on, a block holds several pieces of work in turn: show the smaller shares too.
        let summary = Self.summarize(stallSamples, top: alwaysArmed ? 18 : 10, minShare: alwaysArmed ? 0.15 : 0.4)
        // As `[STALL]` does: the system's frames name no view, ours at any share do.
        let ours = Self.summarize(stallSamples, top: 6, minShare: 0.05, ownCodeOnly: true)
        let line = String(format: "[STALLSTACK] ~%.0fms samples=%d | %@%@", ms, stallSamples.count, summary,
                          ours == "-" ? "" : " | ours: \(ours)")
        DispatchQueue.main.async { NSLog("%@", line) }
    }

    // MARK: Defaults writers (`defaultsQueue`)

    private let defaultsQueue = DispatchQueue(label: "io.ripul.mainSampler.defaults", qos: .utility)
    /// `defaultsQueue` only.
    private var defaultsSnapshots: [ObjectIdentifier: [String: Any]] = [:]
    /// Under `defaultsLock`: counted on `defaultsQueue`, taken by the minute report on main.
    private var defaultsWrites: [String: Int] = [:]
    private let defaultsLock = NSLock()

    private func noteDefaultsChange(_ defaults: UserDefaults?) {
        guard let defaults else { return }
        let id = ObjectIdentifier(defaults)
        let now = defaults.dictionaryRepresentation()
        var changed: [String] = []
        if let before = defaultsSnapshots[id] {
            for (key, value) in now where !(before[key].map { ($0 as AnyObject).isEqual(value) } ?? false) {
                changed.append(key)
            }
            for key in before.keys where now[key] == nil { changed.append(key) }
        } else {
            changed.append("(first-snapshot)")
        }
        defaultsSnapshots[id] = now
        guard !changed.isEmpty else { return }
        defaultsLock.lock()
        for key in changed { defaultsWrites[key, default: 0] += 1 }
        defaultsLock.unlock()
    }

    // MARK: Minute report (main)

    private struct WindowSnapshot: Sendable {
        let wall: CFTimeInterval
        let header: String
        let samples: [[UInt]]
        let capturedAt: Date
    }

    /// Close the active `[PERFMIN]` bucket before appending a `[MARK]` line, then start a
    /// fresh window from `now`. Keeps pre-mark activity (cold boot, setup, previous screen)
    /// out of the marked screen's `[PERFMIN]` bucket and guarantees every marked window emits
    /// its own pure counts when the closing mark arrives.
    @MainActor public static func flushWindowForMark(thenAppend markLine: String) {
        shared.flushWindowForMarkOnMain(thenAppend: markLine)
    }

    @MainActor private func flushWindowForMarkOnMain(thenAppend markLine: String) {
        guard started, !DebugProbes.off else {
            PerfJournal.append(markLine)
            return
        }
        let snap = snapshotAndResetWindow()
        scheduleReportTimer()
        if snap.wall >= 1.5 {
            // Enqueue the completed window's [PERFMIN] ahead of [MARK] on PerfJournal's
            // serial queue (skipping off-main stack symbolication so [MARK] never races
            // subsequent [OFFSCREEN]/[LAYERS]/[LISTPERF] lines).
            let line = "\(snap.header) | main: -"
            PerfJournal.append([
                PerfJournal.Entry(time: snap.capturedAt, line: line),
                PerfJournal.Entry(time: snap.capturedAt, line: markLine),
            ])
            DispatchQueue.global(qos: .utility).async { NSLog("%@", line) }
        } else {
            PerfJournal.append(markLine)
        }
    }

    @MainActor private func snapshotAndResetWindow() -> WindowSnapshot {
        let now = CACurrentMediaTime()
        let wall = now - windowStart
        let cpu = Self.processCPUSeconds()
        let cpuUsed = cpu - cpuAtWindowStart
        windowStart = now
        cpuAtWindowStart = cpu
        windowGeneration &+= 1
        let busy = busyMs
        busyMs = 0
        let snapshot = counts.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        counts = [:]
        defaultsLock.lock()
        let written = defaultsWrites
        defaultsWrites = [:]
        defaultsLock.unlock()
        let writes = written.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key)x\($0.value)" }.joined(separator: " ")
        let timed = timings.sorted { $0.value.totalMs > $1.value.totalMs }
            .map { String(format: "%@=%dx %.0fms max %.0fms", $0.key, $0.value.runs, $0.value.totalMs, $0.value.maxMs) }
            .joined(separator: " ")
        timings = [:]
        let thermal = Self.thermalName(ProcessInfo.processInfo.thermalState)
        profileLock.lock()
        let samples = profile
        profile = []
        let stalls = minuteStalls
        let worstStall = minuteWorstStallMs
        minuteStalls = 0
        minuteWorstStallMs = 0
        profileLock.unlock()
        let header = String(format: "[PERFMIN] %.0fs cpu=%.1fs(%.0f%%) main-awake=%.0f%% stalls=%d worst=%.0fms thermal=%@ samples=%d | counts: %@ | timed: %@ | defaults: %@",
                            wall, cpuUsed, cpuUsed / max(wall, 1) * 100, busy / max(wall * 1000, 1) * 100,
                            stalls, worstStall, thermal, samples.count, snapshot, timed.isEmpty ? "-" : timed,
                            writes.isEmpty ? "-" : writes)
        return WindowSnapshot(wall: wall, header: header, samples: samples, capturedAt: Date())
    }

    @MainActor private func reportMinute() {
        let snap = snapshotAndResetWindow()
        // Symbolicating ~1,800 samples took 234ms on the main thread — the
        // instrument's own stall. Do it off main; only the counts are taken here.
        DispatchQueue.global(qos: .utility).async {
            let hot = Self.summarize(snap.samples, top: 12, minShare: 0.03)
            let line = "\(snap.header) | main: \(hot)"
            NSLog("%@", line)
            PerfJournal.append([PerfJournal.Entry(time: snap.capturedAt, line: line)])
        }
    }

    private var thermalLogStarted = false

    /// The moment the phone's thermal state changes, with the time, kept where a page
    /// restart or a relaunch does not lose it (PerfJournal). On with the probes off too
    /// (`DebugProbes`): it costs nothing between changes, and a measured run needs it to
    /// tell a hot phone from a render server that is merely slow (Codex, 15 November 2026).
    @MainActor private func startThermalLog() {
        guard !thermalLogStarted else { return }
        thermalLogStarted = true
        #if DEBUG
        ScrollPerfContext.launchedAt = CACurrentMediaTime()
        #endif
        PerfJournal.append("[THERMAL] launched, state \(Self.thermalName(ProcessInfo.processInfo.thermalState))\(DebugProbes.off ? " (probes off)" : "")")
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            PerfJournal.append("[THERMAL] now \(Self.thermalName(ProcessInfo.processInfo.thermalState))")
        }
    }

    private static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "?"
        }
    }

    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    // MARK: Symbolication

    private typealias Demangle = @convention(c) (
        UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32
    ) -> UnsafeMutablePointer<CChar>?
    private static let demangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle")
        .map { unsafeBitCast($0, to: Demangle.self) }

    private static var symbolCache: [UInt: String] = [:]
    private static let symbolLock = NSLock()

    /// "image`symbol" for an address, demangled and shortened.
    private static func symbol(_ address: UInt) -> String {
        symbolLock.lock(); defer { symbolLock.unlock() }
        if let cached = symbolCache[address] { return cached }
        var info = Dl_info()
        var name = "?"
        if dladdr(UnsafeRawPointer(bitPattern: address > 0 ? address - 1 : address), &info) != 0 {
            let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "?" } ?? "?"
            var sym = info.dli_sname.map { String(cString: $0) } ?? "?"
            if let demangle, let out = sym.withCString({ demangle($0, strlen($0), nil, nil, 0) }) {
                sym = String(cString: out)
                free(out)
            }
            sym = sym.replacingOccurrences(of: "RipulAgent.", with: "").replacingOccurrences(of: "Ripul.", with: "")
            if sym == "<redacted>" || sym == "?", let base = info.dli_fbase {
                // On a phone the system's own functions are unnamed: the offset in the
                // library, which `atos` turns into a name against the OS build's symbols
                // (a UIKit stall at the end of real scrolls, 12 November 2026, had only this).
                name = "\(image)+0x\(String(address - UInt(bitPattern: base), radix: 16))"
            } else {
                name = "\(image)`\(sym.prefix(110))"
            }
        }
        symbolCache[address] = name
        return name
    }

    /// Frames present in at least `minShare` of samples, most common first,
    /// skipping run loop / dispatch plumbing that is present in every stack.
    /// - Parameter ownCodeOnly: only frames in the app's own images (`Ripul…`).
    private static func summarize(_ samples: [[UInt]], top: Int, minShare: Double, ownCodeOnly: Bool = false) -> String {
        guard !samples.isEmpty else { return "-" }
        let plumbing = ["CFRunLoop", "__CFRunLoop", "_CFRunLoop", "__CFRUNLOOP_IS", "__CFMachPortPerform",
                        "_dispatch", "dispatch_", "UIApplicationMain", "GSEventRun",
                        "start", "main", "UIApplication _run", "_pthread", "thread_start", "?",
                        // The app's entry, under every sample, and the update cycle's own steps.
                        "dyld", "__debug_main_executable", "static RipulAppApp.$main", "SwiftUI.runApp",
                        "static (extension in SwiftUI):SwiftUI.App.main", "closure #1 (Swift.UnsafeMutablePointer",
                        "_ZN2UC10DriverCore", "schedulerStep", "_UIUpdateSequenceRunNext", "__swift_closure_destructor"]
        var tally: [String: Int] = [:]
        for stack in samples {
            var seen = Set<String>()
            for address in stack {
                let name = symbol(address)
                if ownCodeOnly && !name.hasPrefix("Ripul") { continue }
                let bare = name.split(separator: "`").last.map(String.init) ?? name
                if plumbing.contains(where: { bare.hasPrefix($0) }) { continue }
                if seen.insert(name).inserted { tally[name, default: 0] += 1 }
            }
        }
        let floor = Int((Double(samples.count) * minShare).rounded(.up))
        return tally.filter { $0.value >= floor }
            .sorted { $0.value > $1.value }
            .prefix(top)
            .map { "\(Int(Double($0.value) / Double(samples.count) * 100))% \($0.key)" }
            .joined(separator: " | ")
    }
}
#else
/// Debug-only instrument; release and macOS builds keep the call sites.
public enum MainThreadSampler {
    public static func start() {}
    public static func arm() {}
    public static func disarm() {}
    public static func setStallStacks(_ on: Bool, thresholdMs: Double? = nil) {}
    public static func count(_ name: @autoclosure () -> String) {}
    public static func record(_ name: @autoclosure () -> String, ms: @autoclosure () -> Double) {}
    @discardableResult
    public static func time<T>(_ name: @autoclosure () -> String, _ work: () throws -> T) rethrows -> T { try work() }
    @MainActor public static func flushWindowForMark(thenAppend markLine: String) {
        PerfJournal.append(markLine)
    }
}
#endif
