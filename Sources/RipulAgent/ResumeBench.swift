#if canImport(UIKit) && DEBUG
import UIKit

/// The first seconds after the app comes back, measured on every return while armed (20 November
/// 2026). On Peter's Duo the scrolls right after a return lost 1.3-2.1 s of frames: the chat's
/// cover put up again, catch-ups of chats off screen, a long commit. Something outside the app
/// sends it away and brings it back (another app launched, then Ripul again: `simctl launch`, or
/// `devicectl device process launch`); this marks each return in the perf journal, opens a
/// `[HOSTTIME] resume` window from the moment the app will enter the foreground, and
/// `flickAfter` seconds after it is active flicks the open chat with a synthesized finger, as a
/// person reaching for it would. `[RESUME] foreground|active|flick|end <arm> <CACurrentMediaTime>`.
@MainActor
public enum ResumeBench {
    private static var arm: String?
    private static var flickAfter: TimeInterval = 0.6
    private static var observers: [NSObjectProtocol] = []
    private static var down = true

    public static func arm(_ label: String, flickAfter: TimeInterval) {
        guard !DebugProbes.off else { return }
        arm = label
        self.flickAfter = flickAfter
        PerfJournal.append("[RESUME] armed \(label) flickAfter=\(flickAfter)")
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { foreground() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { active() }
            },
            // Going away measured too, with what each marked body says changed ([HOSTBODIES]): every
            // trip to the background gave the chat's screen a new root to render, about 240 ms on the
            // Test iPhone 12 (24 November 2026, obs_mwucomk7).
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard let arm else { return }
                    PerfJournal.append(String(format: "[RESUME] resign %@ %.4f", arm, CACurrentMediaTime()))
                    HostLayoutTimer.begin("resign \(arm)")
                }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard let arm else { return }
                    PerfJournal.append(String(format: "[RESUME] background %@ %.4f", arm, CACurrentMediaTime()))
                    HostLayoutTimer.begin("background \(arm)")
                }
            },
        ]
    }

    /// `-ripul.resumeBench <arm>` (and `-ripul.resumeBench.flickAfter <s>`) at launch: armed with
    /// no perf link, for a simulator that isn't on the relay or a script that relaunches the app
    /// for each arm of an A/B.
    public static func armFromLaunchArguments() {
        let defaults = UserDefaults.standard
        guard arm == nil, let label = defaults.string(forKey: "ripul.resumeBench"), label != "off" else { return }
        let after = defaults.object(forKey: "ripul.resumeBench.flickAfter") as? Double
            ?? Double(defaults.string(forKey: "ripul.resumeBench.flickAfter") ?? "") ?? 0.6
        arm(label, flickAfter: after)
    }

    public static func disarm() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let arm { PerfJournal.append("[RESUME] disarmed \(arm)") }
        arm = nil
    }

    private static func foreground() {
        guard let arm else { return }
        PerfJournal.append(String(format: "[RESUME] foreground %@ %.4f", arm, CACurrentMediaTime()))
        HostLayoutTimer.begin("resume \(arm)")
    }

    private static func active() {
        guard let arm else { return }
        PerfJournal.append(String(format: "[RESUME] active %@ %.4f", arm, CACurrentMediaTime()))
        let after = flickAfter
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
            guard self.arm == arm,
                  let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                      .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
            let bounds = window.bounds
            let top = CGPoint(x: bounds.midX, y: bounds.height * 0.32)
            let bottom = CGPoint(x: bounds.midX, y: bounds.height * 0.68)
            PerfJournal.append(String(format: "[RESUME] flick %@ %.4f", arm, CACurrentMediaTime()))
            try? await TouchSynthesizer.drag(from: down ? top : bottom, to: down ? bottom : top, in: window, duration: 0.15)
            down.toggle()
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            PerfJournal.append(String(format: "[RESUME] end %@ %.4f", arm, CACurrentMediaTime()))
        }
    }
}
#endif
