#if canImport(UIKit) && DEBUG
import UIKit

/// Opens a chat and swipes back, made by the app itself, for measuring the slides (17 November
/// 2026). Driven by tool calls, a tap, a rest and a swipe ran when the tools ran them, with a
/// tool's delay in every rest. Here each round taps the window at `tap` (a session row) with a
/// synthesized finger, waits `dwell` seconds with the chat open, swipes back from the left edge
/// over 0.35 s, and waits `rest`. Each tap and each swipe goes to the perf journal as
/// `[SLIDE] open|back <arm> <CACurrentMediaTime>`, to be matched to a Frame Lifetimes recording.
@MainActor
public enum SlideBench {
    private static var running: Task<Void, Never>?

    /// What the bench does once the swipe back has landed (`after`), `afterDelay` seconds after
    /// the finger lifts: a flick down the list, or a tap on a row (`afterTap`). Made by the app,
    /// to the millisecond: tool calls took about a second each (17 November 2026).
    public enum After: String { case flick, tap }

    /// `hold`: how long the finger rests on the edge before the swipe moves; `accelerates`: the
    /// swipe starts from rest and speeds up, as a finger does, rather than at a steady speed.
    /// `chatShowing` tells a tap after landing whether it opened a chat.
    public static func run(arm: String, tap: CGPoint, rounds: Int, dwell: TimeInterval, rest: TimeInterval,
                           hold: TimeInterval = 0, accelerates: Bool = false,
                           after: After? = nil, afterDelay: TimeInterval = 0.3, afterTap: CGPoint? = nil,
                           chatShowing: (() -> Bool)? = nil, chats: [String] = [],
                           alternate: NativeChatPerformance.Option? = nil, flickHold: TimeInterval = 0,
                           cancelReach: CGFloat? = nil) {
        // Runs with probes off too: a bench drives the phone, and measuring the measuring needs it in both arms.
        running?.cancel()
        guard rounds > 0,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        running = Task { @MainActor in
            PerfJournal.append("[SLIDE] begin arm=\(arm) rounds=\(rounds) dwell=\(dwell) rest=\(rest) hold=\(hold) ease=\(accelerates)")
            for round in 0..<rounds {
                if Task.isCancelled { return }
                // `alternate=<option>`: that switch on for even rounds and off for odd ones, so
                // both arms share one recording, interleaved.
                if let alternate {
                    UserDefaults.standard.set(round % 2 == 0, forKey: NativeChatPerformance.key(alternate))
                    NativeChatPerformance.notifyChanged()
                    PerfJournal.append("[SLIDE] arm \(alternate.rawValue)=\(round % 2 == 0 ? "on" : "off")")
                }
                PerfJournal.append(String(format: "[SLIDE] open %@ %.4f", arm, CACurrentMediaTime()))
                if chats.isEmpty {
                    try? await TouchSynthesizer.tap(at: tap, in: window)
                } else {
                    // By id, through the list's own open (the path a row tap takes), so a list
                    // that reorders under a fixed tap point cannot send the bench elsewhere.
                    let chat = chats[round % chats.count]
                    PerfJournal.append("[SLIDE] open \(arm) chat=\(chat)")
                    // A finger's rest before the tap, as a 60 ms tap gives it: laid out at 45 ms,
                    // lifted 15 ms later (`ChatRestPrebuild`; does nothing with its switch off).
                    ChatRestPrebuild.begin()
                    if RipulChatLayerState.shared.chatPrebuiltAt != nil {
                        try? await Task.sleep(nanoseconds: 15_000_000)
                    }
                    RipulOpenSessionRequest.open(sessionId: chat)
                    ChatRestPrebuild.release(scroll: nil)
                }
                try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
                if Task.isCancelled { return }
                let y = window.bounds.height * 0.54
                // `cancel=<fraction>`: first a swipe that goes that far across, slowly, and lets go
                // short of the back's commit, so the chat springs home; then the swipe back.
                if let cancelReach {
                    PerfJournal.append(String(format: "[SLIDE] cancel %@ %.4f", arm, CACurrentMediaTime()))
                    HostLayoutTimer.begin("cancel \(arm)")
                    try? await TouchSynthesizer.drag(from: CGPoint(x: 4, y: y),
                                                     to: CGPoint(x: window.bounds.width * cancelReach, y: y),
                                                     in: window, duration: 0.6, hold: hold, accelerates: accelerates)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if Task.isCancelled { return }
                }
                PerfJournal.append(String(format: "[SLIDE] back %@ %.4f", arm, CACurrentMediaTime()))
                HostLayoutTimer.begin("back \(arm)")
                try? await TouchSynthesizer.drag(from: CGPoint(x: 4, y: y), to: CGPoint(x: window.bounds.width * 0.88, y: y),
                                                 in: window, duration: 0.35, hold: hold, accelerates: accelerates) {
                    PerfJournal.append(String(format: "[SLIDE] moving %@ %.4f", arm, CACurrentMediaTime()))
                }
                if let after {
                    try? await Task.sleep(nanoseconds: UInt64(afterDelay * 1_000_000_000))
                    if Task.isCancelled { return }
                    PerfJournal.append(String(format: "[SLIDE] after %@ %@ +%.1f %.4f", after.rawValue, arm,
                                              afterDelay, CACurrentMediaTime()))
                    switch after {
                    case .flick:
                        // Down the list, as a thumb scrolling for a chat.
                        let x = window.bounds.width * 0.5
                        try? await TouchSynthesizer.drag(from: CGPoint(x: x, y: window.bounds.height * 0.72),
                                                         to: CGPoint(x: x, y: window.bounds.height * 0.32),
                                                         in: window, duration: 0.12, hold: flickHold)
                    case .tap:
                        let tappedAt = CACurrentMediaTime()
                        try? await TouchSynthesizer.tap(at: afterTap ?? tap, in: window)
                        // Up to 3 s: an open prepares the chat on its Mac before it slides in, and
                        // a 1 s check counted slow opens as taps that opened nothing.
                        var opened = false
                        // Checked every frame, so the time is the open's slide starting (the list
                        // mode flips as it starts), to about 16 ms.
                        while CACurrentMediaTime() - tappedAt < 3 {
                            try? await Task.sleep(nanoseconds: 16_000_000)
                            if chatShowing?() == true { opened = true; break }
                        }
                        PerfJournal.append(opened
                            ? String(format: "[SLIDE] after tap %@ opened a chat in %.0f ms", arm, (CACurrentMediaTime() - tappedAt) * 1000)
                            : "[SLIDE] after tap \(arm) opened nothing in 3 s")
                        if opened {
                            // Back to the list for the next round, not measured.
                            try? await TouchSynthesizer.drag(from: CGPoint(x: 4, y: y),
                                                             to: CGPoint(x: window.bounds.width * 0.88, y: y),
                                                             in: window, duration: 0.35)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
            }
            PerfJournal.append("[SLIDE] end arm=\(arm)")
        }
    }
}
#endif
