import Foundation
import Darwin

/// Off-main call-stack capture and symbolication for `ChatSlideProbe.watch`.
///
/// `Thread.callStackSymbols` symbolicated all 40-70 frames synchronously on the
/// main thread for every watched `ObservableObject.objectWillChange` mid-slide
/// (26% of a 365 ms stall on device). Instead, the main thread captures raw
/// instruction pointers with `backtrace` (~1 µs, no `dladdr` or string building)
/// and symbolication + demangling runs off main on `symbolicationQueue` with a
/// per-address cache so each return address is resolved at most once.
enum ChatSlideProbeStacks {
    struct Mark: Sendable {
        let at: CFTimeInterval
        let label: String
        let callerAddresses: [UInt]

        init(at: CFTimeInterval, label: String, callerAddresses: [UInt] = []) {
            self.at = at
            self.label = label
            self.callerAddresses = callerAddresses
        }

        /// True for marks representing app work rather than probe bookkeeping.
        var isAppWork: Bool {
            !label.hasPrefix("release ") && !label.hasPrefix("deferred ")
        }
    }

    private enum CachedFrame {
        case skip
        case appSymbol(String)
    }

    private typealias Demangle = @convention(c) (
        UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32
    ) -> UnsafeMutablePointer<CChar>?

    #if DEBUG || RIPUL_DEVELOPER_BUILD
    private static let demangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle")
        .map { unsafeBitCast($0, to: Demangle.self) }
    /// `-ripul.debug.noSlideProbeCallStacks YES`: skip capturing return addresses too.
    static let callStacksDisabled = UserDefaults.standard.bool(forKey: "ripul.debug.noSlideProbeCallStacks")
    #else
    /// Looked up by name, so not in store builds: names stay mangled there.
    private static let demangle: Demangle? = nil
    static let callStacksDisabled = false
    #endif

    static let symbolicationQueue = DispatchQueue(
        label: "io.ripul.chatSlideProbe.symbolicate",
        qos: .utility
    )

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var frameCache: [UInt: CachedFrame] = [:]

    private static let glueSubstrings = [
        "ChatSlideProbe", "objectWillChange", "thunk", "partial apply", "assumeIsolated",
        "withUnsafe", "withMemoryRebound", " in Swift."
    ]

    /// Cheap main-thread capture: raw return addresses only, no `dladdr`.
    @inline(never)
    static func captureCallerAddresses(maxFrames: Int32 = 28, dropFirst: Int = 2) -> [UInt] {
        guard !callStacksDisabled else { return [] }
        let limit = min(max(Int(maxFrames), 0), 32)
        guard limit > dropFirst else { return [] }
        var storage: (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
        ) = (
            nil, nil, nil, nil, nil, nil, nil, nil,
            nil, nil, nil, nil, nil, nil, nil, nil,
            nil, nil, nil, nil, nil, nil, nil, nil,
            nil, nil, nil, nil, nil, nil, nil, nil
        )
        return withUnsafeMutablePointer(to: &storage) { tuplePtr in
            tuplePtr.withMemoryRebound(to: UnsafeMutableRawPointer?.self, capacity: 32) { base in
                let count = Int(Darwin.backtrace(base, Int32(limit)))
                guard count > dropFirst else { return [] }
                var addresses: [UInt] = []
                addresses.reserveCapacity(count - dropFirst)
                for index in dropFirst..<count {
                    if let ptr = base[index] {
                        addresses.append(UInt(bitPattern: ptr))
                    }
                }
                return addresses
            }
        }
    }

    /// Resolve a mark's label off the main thread.
    static func resolve(_ mark: Mark) -> String {
        guard !mark.callerAddresses.isEmpty else { return mark.label }
        return "\(mark.label)<-\(callerSummary(addresses: mark.callerAddresses))"
    }

    /// Up to `limit` frames from the images whose names start with one of `prefixes`, any
    /// image when empty. For `[HOSTSTACK]`, which wants UIKit's and SwiftUI's frames too.
    static func frames(addresses: [UInt], prefixes: [String] = [], limit: Int = 12) -> String {
        var frames: [String] = []
        for address in addresses {
            if case .appSymbol(let symbol) = resolveAddress(address, allowedImagePrefixes: prefixes.isEmpty ? [""] : prefixes) {
                frames.append(String(symbol.prefix(90)))
                if frames.count == limit { break }
            }
        }
        return frames.joined(separator: " < ")
    }

    /// The first few app frames above Combine: the setter and whoever called it.
    static func callerSummary(addresses: [UInt], allowedImagePrefixes: [String] = ["Ripul", "Alice"]) -> String {
        guard !addresses.isEmpty else { return "?" }
        var frames: [String] = []
        frames.reserveCapacity(3)
        let usesDefaultPrefixes = allowedImagePrefixes == ["Ripul", "Alice"]
        for address in addresses {
            let resolved: CachedFrame
            if usesDefaultPrefixes, let cached = cachedFrame(for: address) {
                resolved = cached
            } else {
                let computed = resolveAddress(address, allowedImagePrefixes: allowedImagePrefixes)
                if usesDefaultPrefixes { storeCachedFrame(computed, for: address) }
                resolved = computed
            }
            if case .appSymbol(let symbol) = resolved {
                frames.append(symbol)
                if frames.count == 3 { break }
            }
        }
        return frames.isEmpty ? "?" : frames.joined(separator: " < ")
    }

    static func clearCacheForTesting() {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        frameCache.removeAll()
    }

    static func cachedFrameCountForTesting() -> Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return frameCache.count
    }

    private static func cachedFrame(for address: UInt) -> CachedFrame? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return frameCache[address]
    }

    private static func storeCachedFrame(_ frame: CachedFrame, for address: UInt) {
        cacheLock.lock()
        if frameCache.count > 4096 { frameCache.removeAll(keepingCapacity: true) }
        frameCache[address] = frame
        cacheLock.unlock()
    }

    private static func resolveAddress(_ address: UInt, allowedImagePrefixes: [String]) -> CachedFrame {
        guard let pointer = UnsafeRawPointer(bitPattern: address) else { return .skip }
        var info = Dl_info()
        guard dladdr(pointer, &info) != 0, let fname = info.dli_fname else { return .skip }
        let basePtr = strrchr(fname, 0x2f).map { UnsafePointer<CChar>($0.advanced(by: 1)) } ?? fname
        let image = String(cString: basePtr)
        guard allowedImagePrefixes.contains(where: { image.hasPrefix($0) }),
              let sname = info.dli_sname else {
            return .skip
        }
        var symbol: String
        if let demangle, let out = demangle(sname, strlen(sname), nil, nil, 0) {
            symbol = String(cString: out)
            free(out)
        } else {
            symbol = String(cString: sname)
        }
        if symbol.hasPrefix("Swift.") || glueSubstrings.contains(where: symbol.contains) { return .skip }
        symbol = symbol
            .replacingOccurrences(of: "RipulAgent.", with: "")
            .replacingOccurrences(of: "Ripul.", with: "")
        return .appSymbol(String(symbol.prefix(90)))
    }
}

#if canImport(UIKit)
import UIKit
import QuartzCore
import Combine

/// Frame-level probe for the chat <-> session-list slide.
///
/// `MainThreadStallMonitor` only reports gaps over 250ms; a slide stutter is one
/// or two dropped frames (10-60ms) and never shows there. This runs a display
/// link only while a slide is in flight — finger down through the settle
/// spring — and logs every frame that arrived late, with its time since release
/// and whatever `mark`s landed nearby. One `[SLIDEPROBE]` summary per slide, and
/// one `[SLIDEHITCH]` line per late frame.
///
/// `mark` is cheap and inert when no slide is running, so it can sit in body
/// evaluations and model setters that are suspected of landing mid-slide.
@MainActor
public final class ChatSlideProbe {
    public static let shared = ChatSlideProbe()

    private var link: CADisplayLink?
    private var startedAt: CFTimeInterval = 0
    private var releasedAt: CFTimeInterval = 0
    private var lastFrameAt: CFTimeInterval = 0
    private var stopWork: DispatchWorkItem?
    private var frames = 0
    private var hitches = 0
    private var worstGapMs: Double = 0
    /// The worst late frame our own code was marked in, while the finger or
    /// a scroll had things moving, and after the release: what the frame
    /// budget is held to (docs/main-thread.md). Unmarked late frames are the
    /// system's or the machine's, and are only reported.
    private var worstOursDragMs: Double = 0
    private var worstOursSettleMs: Double = 0
    private var finished = 0
    private var marks: [ChatSlideProbeStacks.Mark] = []

    /// Posted with each measured slide or scroll's result, for a frame-budget
    /// test to read (`result`).
    public static let resultNotification = Notification.Name("ChatSlideProbe.result")
    /// The last result: `n=<count>,frames=,late=,worst=,oursDrag=,oursSettle=` (whole ms).
    public private(set) var result = ""

    private init() {}

    private var slideHeld = false

    /// Finger down (idempotent across `.changed` frames).
    public func begin() {
        stopWork?.cancel()
        stopWork = nil
        guard !slideHeld else { return }
        slideHeld = true
        guard !DebugProbes.off else { return }
        MainThreadSampler.arm()
        startedAt = CACurrentMediaTime()
        releasedAt = 0
        lastFrameAt = 0
        frames = 0
        hitches = 0
        worstGapMs = 0
        worstOursDragMs = 0
        worstOursSettleMs = 0
        marks = []
        let link = CADisplayLink(target: Target(self), selector: #selector(Target.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Finger up; keep measuring through the settle animation.
    public func release(settle: TimeInterval = 0.7, label: String) {
        guard slideHeld else { return }
        if !DebugProbes.off {
            releasedAt = CACurrentMediaTime()
            mark("release \(label)")
        }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.finish() } }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settle, execute: work)
    }

    private var watched: [ObjectIdentifier: AnyCancellable] = [:]

    /// Optional listener used by `LayerMotionTracer` (`layer_animations` action
    /// `trace`) so any animation trace captures SwiftUI `_printChanges()` body
    /// evaluations and watched `ObservableObject` setter stacks.
    var externalMarkSink: ((ChatSlideProbeStacks.Mark) -> Void)?
    /// The chat list's frames while a finger or a coast moves it (`NativeChatScrollFrames`),
    /// so a late frame's `[LISTHITCH]` line names the marked work that ran in it. Apart
    /// from `externalMarkSink`, which a trace holds at the same time.
    var listMarkSink: ((ChatSlideProbeStacks.Mark) -> Void)?

    private var isRecording: Bool { link != nil || externalMarkSink != nil || listMarkSink != nil }

    /// Mark every `objectWillChange` of `object` that fires mid-slide, naming
    /// the setter that caused it. Views re-render because an object they
    /// observe published; this names which property it was, so a stall can be
    /// traced to its source instead of guessed at. Idempotent per object.
    public func watch<O: ObservableObject>(_ object: O, as name: String) {
        guard !DebugProbes.off else { return }
        let id = ObjectIdentifier(object)
        guard watched[id] == nil else { return }
        watched[id] = object.objectWillChange.sink { _ in
            // objectWillChange fires synchronously from the property's willSet,
            // so the caller is on this stack. Capture raw return addresses here
            // (~1 µs) and symbolicate off main when logging.
            guard Thread.isMainThread else { return }
            MainThreadSampler.count("\(name).pub")
            MainActor.assumeIsolated {
                guard ChatSlideProbe.shared.isRecording else { return }
                let addresses = ChatSlideProbeStacks.captureCallerAddresses(dropFirst: 2)
                ChatSlideProbe.shared.recordMark(label: name, callerAddresses: addresses)
            }
        }
    }

    public static func mark(_ label: @autoclosure () -> String) {
        guard !DebugProbes.off, shared.isRecording else { return }
        shared.mark(label())
    }

    private var deferred: [String: () -> Void] = [:]
    /// Scrolls the person is driving, by key (`holdForScroll`).
    private var scrolls: Set<String> = []

    /// A scroll the person is driving (Home's, the Agents list's): while any
    /// is moving, `afterSlide` work waits as it does for a slide, and runs when
    /// the last one comes to rest. Live agent activity saved the session list's
    /// recency and redrew both lists about every two seconds, a 90 ms stall
    /// mid-scroll on an iPhone Duo (5 November 2026). Measures nothing.
    public static func holdForScroll(_ key: String, _ scrolling: Bool) {
        if scrolling {
            shared.scrolls.insert(key)
            shared.restFlush?.cancel()
            shared.restFlush = nil
        } else if shared.scrolls.remove(key) != nil, shared.scrolls.isEmpty, shared.link == nil {
            // After a moment's rest, not at once: a reader working down a chat flicks
            // again as one fling settles, and the work let go then landed on the next
            // fling's first frames (Home redrawn under the finger, a 42 ms frame on
            // Peter's Duo, 13 November 2026). A new scroll within it keeps holding.
            shared.restFlush?.cancel()
            let flush = DispatchWorkItem {
                MainActor.assumeIsolated {
                    let probe = ChatSlideProbe.shared
                    probe.restFlush = nil
                    guard probe.scrolls.isEmpty, probe.link == nil else { return }
                    probe.flushDeferred()
                }
            }
            shared.restFlush = flush
            DispatchQueue.main.asyncAfter(deadline: .now() + restBeforeFlush, execute: flush)
        }
    }

    /// How long a scroll must rest before the work it held is let go (`holdForScroll`).
    static let restBeforeFlush: TimeInterval = 0.4
    /// The flush waiting out that rest.
    private var restFlush: DispatchWorkItem?

    #if DEBUG
    /// `-ripul.debug.noScrollHolds YES`: nothing waits for a slide or scroll,
    /// to measure what the holds keep from under the finger and to see when
    /// they are no longer needed (docs/main-thread.md).
    private static let holdsOff = UserDefaults.standard.bool(forKey: "ripul.debug.noScrollHolds")
    #endif

    /// Whether `afterSlide` work waits now: a slide is in flight or a scroll held. For
    /// work that runs in steps of its own (a chat list building rows) and should pause.
    public static var isHolding: Bool {
        #if DEBUG
        if holdsOff { return false }
        #endif
        return shared.slideHeld || !shared.scrolls.isEmpty || shared.restFlush != nil
    }

    /// Run `work` now, or — while a chat/list slide is in flight (finger down
    /// through the settle) or a scroll is held (`holdForScroll`) — once it has
    /// settled. Later requests under the same key replace earlier ones, so a
    /// burst collapses to one run. For state no one needs mid-swipe (the
    /// session list rebuilt by live agent activity), whose publish would
    /// otherwise re-render the whole shell during the drag. A fallback flush
    /// caps the wait if a gesture ends without a release.
    public static func afterSlide(_ key: String, _ work: @escaping () -> Void) {
        #if DEBUG
        if holdsOff { work(); return }
        #endif
        guard Self.isHolding else { work(); return }
        let first = shared.deferred.isEmpty
        shared.deferred[key] = work
        shared.mark("deferred \(key)")
        if first { shared.flushLater(after: 3, waited: 0) }
    }

    /// The fallback flush. While a scroll is still held it waits for the
    /// scroll to rest, ten seconds at most in all, so the work does not land
    /// under the finger after all.
    private func flushLater(after delay: TimeInterval, waited: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                let shared = ChatSlideProbe.shared
                if !shared.scrolls.isEmpty, waited + delay < 10 {
                    shared.flushLater(after: 0.5, waited: waited + delay)
                } else {
                    shared.flushDeferred()
                }
            }
        }
    }

    #if DEBUG
    /// What the last flush ran, when, and how long it took: a chat's `[SCROLLEND]` line
    /// names the work its scroll's end let go.
    public private(set) static var lastFlush: (keys: [String], at: CFTimeInterval, ms: Double) = ([], 0, 0)
    #endif

    private func flushDeferred() {
        let pending = deferred
        deferred = [:]
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        for work in pending.values { work() }
        #if DEBUG
        if let started {
            Self.lastFlush = (pending.keys.sorted(), started, (CACurrentMediaTime() - started) * 1000)
        }
        #endif
    }

    /// Mark a body evaluation and, in debug builds, WHY it ran: SwiftUI's own
    /// `_printChanges()` report ("ContentView: _selectedTab changed."). That
    /// names re-render sources `watch` cannot see — view @State, @Observable
    /// models, environment values. It prints to stdout, so stdout is briefly
    /// redirected into a pipe around the call. Only while a slide is measured.
    #if DEBUG
    private static let logsEveryBody = UserDefaults.standard.bool(forKey: "perfBodyChanges")

    /// What `_printChanges()` printed, read back from stdout through a pipe.
    static func changes(_ printChanges: () -> Void) -> String {
        var fds: [Int32] = [0, 0]
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        guard saved >= 0, pipe(&fds) == 0 else { return "" }
        dup2(fds[1], STDOUT_FILENO)
        printChanges()
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        close(fds[1])
        let data = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true).readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " / ")
    }
    #endif

    /// When each composer body's cause was last read (`markBody`).
    private static var lastWhy: [String: CFTimeInterval] = [:]

    public static func markBody(_ name: String, _ printChanges: () -> Void) {
        guard !DebugProbes.off else { return }
        MainThreadSampler.count("\(name).body")
        #if DEBUG
        ScrollChromeCounts.noteBody(name, why: { changes(printChanges) })
        #else
        ScrollChromeCounts.noteBody(name)
        #endif
        SlideResizeWatch.note(name)
        #if DEBUG && canImport(UIKit)
        // Counted into an open's `[HOSTTIME]` line, with what changed the first time.
        HostLayoutTimer.noteBody(name) { changes(printChanges) }
        #endif
        #if DEBUG
        // The composer's redraws by cause, in the minute's `[PERFMIN]` counts: Peter's Duo
        // counted 148 in a minute of a busy room (17 November 2026) against 61 status messages.
        // Sampled: reading SwiftUI's change report pipes stdout, and taken on every body it
        // was most of a 91 ms stall on the 15 Pro Max (17 November 2026). One every 5 s: about
        // 2 ms a second in a busy room, and still 12 samples a minute.
        if name == "ChatComposer" || name == "NativeChatInput" || name == "AgentView" || name == "AgentScreen" {
            let now = CACurrentMediaTime()
            if now - (lastWhy[name] ?? 0) >= 5 {
                lastWhy[name] = now
                let why = changes(printChanges).replacingOccurrences(of: "\(name): ", with: "")
                MainThreadSampler.count("\(name).why{\(why.prefix(70))}")
            }
        }
        #endif
        #if DEBUG
        // `-perfBodyChanges YES` at launch: every evaluation and its cause goes
        // to the log as `[BODY] …`, slide or no slide. For finding why one tap
        // (a tab switch) re-evaluates a screen several times.
        if !shared.isRecording, logsEveryBody {
            NSLog("%@", "[BODY] \(name){\(changes(printChanges).prefix(300))}")
            return
        }
        #endif
        guard !DebugProbes.off, shared.isRecording else { return }
        #if DEBUG
        var fds: [Int32] = [0, 0]
        fflush(stdout)
        let saved = dup(STDOUT_FILENO)
        guard saved >= 0, pipe(&fds) == 0 else { shared.mark("\(name).body"); return }
        dup2(fds[1], STDOUT_FILENO)
        printChanges()
        fflush(stdout)
        dup2(saved, STDOUT_FILENO)
        close(saved)
        close(fds[1])
        let data = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true).readDataToEndOfFile()
        let report = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " / ")
        shared.mark(report.isEmpty ? "\(name).body" : "\(name).body{\(report.prefix(240))}")
        #else
        shared.mark("\(name).body")
        #endif
    }

    private func mark(_ label: String) {
        guard !DebugProbes.off else { return }
        recordMark(label: label, callerAddresses: [])
    }

    private func recordMark(label: String, callerAddresses: [UInt]) {
        let recorded = ChatSlideProbeStacks.Mark(
            at: CACurrentMediaTime(),
            label: label,
            callerAddresses: callerAddresses
        )
        if link != nil {
            marks.append(recorded)
        }
        externalMarkSink?(recorded)
        listMarkSink?(recorded)
    }

    nonisolated private static func relative(_ t: CFTimeInterval, startedAt: CFTimeInterval, releasedAt: CFTimeInterval) -> String {
        let base = releasedAt > 0 ? releasedAt : startedAt
        let tag = releasedAt > 0 ? "rel" : "start"
        return String(format: "%@%+.0fms", tag, (t - base) * 1000)
    }

    fileprivate func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastFrameAt = now }
        guard lastFrameAt > 0 else { return }
        frames += 1
        let expected = max(link.duration, 1.0 / 120.0)
        let gap = now - lastFrameAt
        guard gap > expected * 1.6 else { return }
        hitches += 1
        let gapMs = gap * 1000
        worstGapMs = max(worstGapMs, gapMs)
        // Marks inside (or just before) the late frame are the suspects.
        let nearby = marks.filter { $0.at >= lastFrameAt - expected && $0.at <= now }
        // Work of ours, not the probe's own notes (a release, a deferral).
        if nearby.contains(where: \.isAppWork) {
            if releasedAt > 0 && lastFrameAt >= releasedAt {
                worstOursSettleMs = max(worstOursSettleMs, gapMs)
            } else {
                worstOursDragMs = max(worstOursDragMs, gapMs)
            }
        }
        let rel = Self.relative(lastFrameAt, startedAt: startedAt, releasedAt: releasedAt)
        let phase = releasedAt > 0 && lastFrameAt >= releasedAt ? "settle" : "drag"
        let framesLost = gap / expected
        ChatSlideProbeStacks.symbolicationQueue.async {
            let resolved = nearby.map(ChatSlideProbeStacks.resolve).joined(separator: ", ")
            NSLog("%@", String(format: "[SLIDEHITCH] %@ gap=%.1fms (%.1f frames) phase=%@ marks=[%@]",
                rel, gapMs, framesLost, phase, resolved))
        }
    }

    private func finish() {
        slideHeld = false
        defer { flushDeferred() }
        guard !DebugProbes.off else {
            stopWork = nil
            return
        }
        link?.invalidate()
        link = nil
        stopWork = nil
        MainThreadSampler.disarm()
        let capturedMarks = marks
        let capturedStartedAt = startedAt
        let capturedReleasedAt = releasedAt
        let capturedFrames = frames
        let capturedHitches = hitches
        let capturedWorst = worstGapMs
        finished += 1
        result = String(format: "n=%d,frames=%d,late=%d,worst=%.0f,oursDrag=%.0f,oursSettle=%.0f",
                        finished, frames, hitches, worstGapMs, worstOursDragMs, worstOursSettleMs)
        NotificationCenter.default.post(name: Self.resultNotification, object: nil)
        ChatSlideProbeStacks.symbolicationQueue.async {
            let timeline = capturedMarks.map {
                "\(Self.relative($0.at, startedAt: capturedStartedAt, releasedAt: capturedReleasedAt)) \(ChatSlideProbeStacks.resolve($0))"
            }.joined(separator: " | ")
            NSLog("%@", String(format: "[SLIDEPROBE] frames=%d hitches=%d worst=%.1fms timeline: %@",
                capturedFrames, capturedHitches, capturedWorst, timeline))
        }
    }

    /// CADisplayLink retains its target; this breaks the cycle.
    private final class Target: NSObject {
        weak var probe: ChatSlideProbe?
        init(_ probe: ChatSlideProbe) { self.probe = probe }
        @objc func frame(_ link: CADisplayLink) {
            MainActor.assumeIsolated { probe?.frame(link) }
        }
    }
}
#else
/// No slide to measure on AppKit; `mark` stays callable from shared code.
@MainActor
public enum ChatSlideProbe {
    public static func mark(_ label: @autoclosure () -> String) {}
    public static func markBody(_ name: String, _ printChanges: () -> Void) {}
    public static func afterSlide(_ key: String, _ work: @escaping () -> Void) { work() }
    public static func holdForScroll(_ key: String, _ scrolling: Bool) {}
    public static var isHolding: Bool { false }
}
#endif

/// What the chat's chrome did while a list gesture was measured, for its `[LISTPERF]` line:
/// how many times each marked view's body ran (`ChatSlideProbe.markBody` and the bars' own
/// marks) and which page messages arrived, by type. Live only from a gesture's start to its
/// line, so idle screens pay one comparison. For deciding which of the composer's and top
/// bar's updates can wait until the list stops (16 November 2026).
@MainActor
public enum ScrollChromeCounts {
    private static var active = false
    private static var bodies: [String: Int] = [:]
    private static var messages: [String: Int] = [:]
    /// What SwiftUI said changed, for each view's first two bodies in the gesture (debug
    /// builds): for naming what redraws the top bar and the window while a list moves (Peter's
    /// Duo lost 83% of its scroll time in scrolls where they redrew, 20 November 2026). Reading
    /// the change report pipes stdout, so only two a view.
    private static var whys: [String: [String]] = [:]

    public static func begin() {
        guard !DebugProbes.off else { return }
        active = true
        bodies.removeAll(keepingCapacity: true)
        messages.removeAll(keepingCapacity: true)
        whys.removeAll(keepingCapacity: true)
    }

    public static func noteBody(_ name: String) {
        guard active else { return }
        bodies[name, default: 0] += 1
    }

    public static func noteBody(_ name: String, why: () -> String) {
        guard active else { return }
        bodies[name, default: 0] += 1
        if bodies[name, default: 0] <= 2 {
            let said = why().replacingOccurrences(of: "\(name): ", with: "")
            whys[name, default: []].append(String(said.prefix(90)))
        }
    }

    public static func noteMessage(_ type: String) {
        guard active else { return }
        messages[type, default: 0] += 1
    }

    /// `bodies=[A:3,B:1] msgs=[x:2]`, the most first, and stops counting.
    public static func finish() -> String {
        active = false
        func list(_ counts: [String: Int]) -> String {
            counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { "\($0.key):\($0.value)" }.joined(separator: ",")
        }
        let why = whys.sorted { $0.key < $1.key }.map { "\($0.key){\($0.value.joined(separator: " | "))}" }
        return "bodies=[\(list(bodies))] msgs=[\(list(messages))]" + (why.isEmpty ? "" : " why=[\(why.joined(separator: " "))]")
    }
}
