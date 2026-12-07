#if canImport(UIKit)
import QuartzCore
import SwiftUI
import UIKit

/// A hosting controller whose layouts `HostLayoutTimer` times under `timerName`, in Debug builds.
/// In a release build it is a plain `UIHostingController`.
///
/// The open's late frames on the 15 Pro Max were mostly SwiftUI updating its graph inside
/// `_UIHostingView.layoutSubviews` (43-47% of the main thread, fz2, 17 November 2026), and a
/// profile can't say which hosting view: the window's root, the Agents screen's own layer, or
/// the session list's. This one names itself.
open class TimedHostingController: UIHostingController<AnyView> {
    public var timerName = "host"

    #if DEBUG
    override open func viewWillLayoutSubviews() {
        HostLayoutTimer.enter(timerName)
        super.viewWillLayoutSubviews()
    }

    override open func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        HostLayoutTimer.exit(timerName)
    }
    #endif
}

#if DEBUG
/// Where the main thread goes in the 450 ms after a chat is opened from the list, split by
/// hosting view, to the perf journal (17 November 2026):
///
/// `[HOSTTIME] open busy=<ms> commit=<ms> agents=<ms> list=<ms> rest=<ms> | worst <ms>: commit= agents= list= rest=`
///
/// - `busy`: the main thread awake (run-loop iterations, from waking to waiting).
/// - `commit`: Core Animation's layout and commit, where every hosting view lays out and
///   SwiftUI renders: from `UIUpdateLink`'s `beforeCATransactionCommit` phase to its
///   `afterCATransactionCommit` (iOS 18 and later; 0 before). Two run-loop observers either
///   side of Core Animation's own (order 2000000) read 0 on iOS 26, whose UIKit commits in its
///   own update sequence (17 November 2026).
/// - `agents`, `list`: each `TimedHostingController`'s own layouts, its children's taken out,
///   as `ms/passes`.
/// - `rest`: commit less the timed hosts: the window's root hosting view (which can't be
///   subclassed) and UIKit's own layouts.
/// - `worst`: the same split for the single busiest iteration.
///
/// Public API only: a `UIHostingController` subclass and run-loop observers. No swizzling.
@MainActor
public enum HostLayoutTimer {
    private static let window: CFTimeInterval = 0.45

    private struct Totals {
        var busy: Double = 0
        var commit: Double = 0
        var hosts: [String: Double] = [:]
        /// Layout passes per host.
        var passes: [String: Int] = [:]

        mutating func add(_ other: Totals) {
            busy += other.busy
            commit += other.commit
            for (k, v) in other.hosts { hosts[k, default: 0] += v }
            for (k, v) in other.passes { passes[k, default: 0] += v }
        }

        func line() -> String {
            let timed = hosts.values.reduce(0, +)
            let names = hosts.keys.sorted().map {
                String(format: "%@=%.0f/%d", $0, hosts[$0]! * 1000, passes[$0] ?? 0)
            }
            return String(format: "busy=%.0f commit=%.0f ", busy * 1000, commit * 1000)
                + names.joined(separator: " ")
                + String(format: " rest=%.0f", max(0, commit - timed) * 1000)
        }
    }

    private static var label: String?
    private static var endsAt: CFTimeInterval = 0
    private static var total = Totals()
    private static var iteration = Totals()
    private static var worst = Totals()
    private static var wokeAt: CFTimeInterval = 0
    private static var commitStartedAt: CFTimeInterval = 0
    /// Hosts laying out now, outermost first, each with when it began and its children's time.
    private static var stack: [(name: String, start: CFTimeInterval, children: Double)] = []
    private static var observers: [CFRunLoopObserver] = []

    /// `ripul://perf?turnTimer=1`: each start, pause and end of the open chat's turn opens a
    /// window, for A/Bs of what a turn redraws (`composerTurnLeaf`). Off unless asked.
    public static var timesTurns = false

    /// A window for a turn change, when `timesTurns` is on.
    public static func turn(_ label: @autoclosure () -> String) {
        if timesTurns { begin(label()) }
    }

    /// Starts a window of `window` seconds; one already running is reported first.
    public static func begin(_ label: @autoclosure () -> String) {
        guard !DebugProbes.off else { return }
        if self.label != nil { report() }
        installObservers()
        self.label = label()
        endsAt = CACurrentMediaTime() + window
        total = Totals()
        iteration = Totals()
        worst = Totals()
        bodies = [:]
        steps = []
        windowStartedAt = CACurrentMediaTime()
        composerPasses = 0
        wokeAt = CACurrentMediaTime()
        watchCommit(true)
    }

    /// Marked bodies (`ChatSlideProbe.markBody`) run in the window: how many times, and what
    /// SwiftUI said changed the first time.
    private static var bodies: [String: (count: Int, first: String)] = [:]

    /// The window running now, if any (`tab home from agent`, `open`…), for a view that explains
    /// itself only inside one (`ListWhy`).
    static var activeLabel: String? { label }

    /// Values set while the window runs, in order, with their time from its start: for naming
    /// the passes one fold makes (Peter's Duo rendered the chat chrome two or three times a
    /// fold, 21 November 2026). Reported as one `[HOSTSTEPS]` line; at most 40.
    private static var steps: [String] = []
    private static var windowStartedAt: CFTimeInterval = 0

    public static func step(_ text: @autoclosure () -> String) {
        guard label != nil, steps.count < 40 else { return }
        steps.append(String(format: "+%.0f %@", (CACurrentMediaTime() - windowStartedAt) * 1000, text()))
    }

    /// Views whose every body in a window is a step with its reason, not just the first.
    private static let stepBodies: Set<String> = ["ContentView", "AgentScreen", "WorkspaceWindow"]

    static func noteBody(_ name: String, _ changes: () -> String) {
        guard label != nil else { return }
        if stepBodies.contains(name), steps.count < 40 {
            let said = changes()
            let reason = said.split(separator: ":", maxSplits: 1).last.map(String.init) ?? said
            step("\(name) body:\(reason.prefix(90))")
            if bodies[name] == nil { bodies[name] = (0, String(said.prefix(120))) }
        }
        if var known = bodies[name] {
            known.count += 1
            bodies[name] = known
        } else {
            bodies[name] = (1, String(changes().prefix(120)))
        }
    }

    static func enter(_ name: String) {
        guard label != nil else { return }
        stack.append((name, CACurrentMediaTime(), 0))
        // What lays the composer out mid-slide: its 10th pass of an open or swipe back.
        if name == "composer" {
            composerPasses += 1
            if composerPasses == 10 {
                let addresses = ChatSlideProbeStacks.captureCallerAddresses(maxFrames: 40, dropFirst: 3)
                let label = self.label ?? ""
                ChatSlideProbeStacks.symbolicationQueue.async {
                    let frames = ChatSlideProbeStacks.frames(addresses: addresses, limit: 16)
                    PerfJournal.append("[HOSTSTACK] \(label) composer: \(frames)")
                }
            }
        }
    }
    private static var composerPasses = 0

    static func exit(_ name: String) {
        guard label != nil, let top = stack.last, top.name == name else { return }
        stack.removeLast()
        let spent = CACurrentMediaTime() - top.start
        iteration.hosts[name, default: 0] += spent - top.children
        iteration.passes[name, default: 0] += 1
        if !stack.isEmpty { stack[stack.count - 1].children += spent }
    }

    private static func installObservers() {
        guard observers.isEmpty else { return }
        let main = CFRunLoopGetMain()
        func add(_ activities: CFRunLoopActivity, order: CFIndex, _ body: @escaping (CFRunLoopActivity) -> Void) {
            let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, order) { _, activity in
                MainActor.assumeIsolated { body(activity) }
            }!
            CFRunLoopAddObserver(main, observer, .commonModes)
            observers.append(observer)
        }
        add(.afterWaiting, order: CFIndex.min) { _ in wokeAt = CACurrentMediaTime() }
        add(.beforeWaiting, order: CFIndex.max) { _ in
            guard label != nil else { return }
            let now = CACurrentMediaTime()
            iteration.busy = now - wokeAt
            total.add(iteration)
            if iteration.busy > worst.busy { worst = iteration }
            iteration = Totals()
            if now >= endsAt { report() }
        }
    }

    /// The update link that brackets each commit while a window runs.
    private static var link: AnyObject?

    private static func watchCommit(_ on: Bool) {
        // UIUpdateLink does not exist on Mac Catalyst: there the commit goes untimed.
        #if !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, *) else { return }
        if on, link == nil,
           let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
               .flatMap(\.windows).first(where: \.isKeyWindow) {
            let made = UIUpdateLink(view: window)
            made.addAction(to: .beforeCATransactionCommit) { _, _ in
                MainActor.assumeIsolated { commitStartedAt = CACurrentMediaTime() }
            }
            made.addAction(to: .afterCATransactionCommit) { _, _ in
                MainActor.assumeIsolated {
                    guard label != nil, commitStartedAt > 0 else { return }
                    iteration.commit += CACurrentMediaTime() - commitStartedAt
                    commitStartedAt = 0
                }
            }
            link = made
        }
        // Enabled, it runs its actions only in the updates that happen anyway.
        (link as? UIUpdateLink)?.isEnabled = on
        #endif
    }

    private static func report() {
        guard let label else { return }
        PerfJournal.append(String(format: "[HOSTTIME] %@ %@ | worst %.0f: %@",
                                  label, total.line(), worst.busy * 1000, worst.line()))
        if !bodies.isEmpty {
            let list = bodies.sorted { $0.value.count > $1.value.count }
                .map { "\($0.key)×\($0.value.count){\($0.value.first)}" }
            PerfJournal.append("[HOSTBODIES] \(label) " + list.joined(separator: " "))
        }
        if !steps.isEmpty {
            PerfJournal.append("[HOSTSTEPS] \(label) " + steps.joined(separator: " | "))
        }
        self.label = nil
        stack = []
        watchCommit(false)
    }
}
#else
@MainActor
public enum HostLayoutTimer {
    public static var timesTurns = false
    public static func begin(_ label: @autoclosure () -> String) {}
    public static func turn(_ label: @autoclosure () -> String) {}
    public static func step(_ text: @autoclosure () -> String) {}
}
#endif
#endif

#if !canImport(UIKit)
/// The Mac has no host timer; steps are dropped.
@MainActor
public enum HostLayoutTimer {
    public static var timesTurns = false
    public static func turn(_ label: @autoclosure () -> String) {}
    public static func step(_ text: @autoclosure () -> String) {}
}
#endif
