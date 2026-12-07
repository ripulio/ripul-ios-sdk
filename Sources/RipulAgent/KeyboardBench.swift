#if canImport(UIKit) && DEBUG
import UIKit

/// The keyboard up in a chat, then the swipe back from the left edge, made by the app itself, for
/// the edge-touch switch's A/B (`NativeChatPerformance.resignKeyboardOnEdgeTouch`, 19 November
/// 2026). Tests drive the app by levers, never by Peter's taps. Each round opens the next chat by
/// id, waits `dwell`, focuses the composer (`ComposerFrames.focusComposer`), waits for the keyboard
/// to be up, swipes back over 0.35 s with a synthesized finger (the real touch path, so the edge
/// touch-down reaches `handleEdgeTouch` as a finger's does), and waits `rest`. Each step goes to the
/// perf journal as `[KEYBENCH] … <CACurrentMediaTime>`, with a `[HOSTTIME]` window on the swipe.
@MainActor
public enum KeyboardBench {
    private static var running: Task<Void, Never>?
    private static var keyboardShown = false
    private static var observers: [NSObjectProtocol] = []

    public static func run(chats: [String], rounds: Int, dwell: TimeInterval, rest: TimeInterval) {
        // Runs with probes off too: a bench drives the phone, and measuring the measuring needs it in both arms.
        running?.cancel()
        guard rounds > 0, !chats.isEmpty,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { keyboardShown = true }
                },
                center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { keyboardShown = false }
                },
            ]
        }
        running = Task { @MainActor in
            PerfJournal.append("[KEYBENCH] begin rounds=\(rounds) dwell=\(dwell) rest=\(rest) resignOnEdge=\(NativeChatPerformance.isEnabled(.resignKeyboardOnEdgeTouch))")
            for round in 0..<rounds {
                if Task.isCancelled { return }
                RipulOpenSessionRequest.open(sessionId: chats[round % chats.count])
                try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
                let focused = ComposerFrames.focusComposer()
                // Up to a second for the keyboard to finish coming up.
                for _ in 0..<20 where !keyboardShown {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                PerfJournal.append(String(format: "[KEYBENCH] keyboard focused=%@ shown=%@ %.4f",
                                          focused ? "1" : "0", keyboardShown ? "1" : "0", CACurrentMediaTime()))
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
                let y = window.bounds.height * 0.4
                PerfJournal.append(String(format: "[KEYBENCH] back %.4f", CACurrentMediaTime()))
                HostLayoutTimer.begin("keyboard back")
                try? await TouchSynthesizer.drag(from: CGPoint(x: 4, y: y), to: CGPoint(x: window.bounds.width * 0.88, y: y),
                                                 in: window, duration: 0.35)
                try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                PerfJournal.append(String(format: "[KEYBENCH] rested keyboard=%@", keyboardShown ? "1" : "0"))
            }
            PerfJournal.append("[KEYBENCH] end")
        }
    }
}
#endif
