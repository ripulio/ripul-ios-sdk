#if canImport(UIKit) && DEBUG
import UIKit

/// Scroll starts from rest, made by the app itself, for measuring the first frame after a pause
/// (16 November 2026). On the Duo unfolded, a scroll in Central Command that starts after about
/// 2 s at rest shows its first frame 20-55 ms late; measuring that by hand through device tools
/// gave three or four starts per arm in a recording, with a tool's delay in every pause and other
/// agents' work on the phone in between. This runs the arms itself, interleaved, with exact
/// pauses: for each round (the order reversed every other round) and each arm, `configure` sets
/// the arm up, the bench waits `rest` seconds with nothing moving, then flicks the chat with a
/// synthesized finger at the window's middle, alternating up and down, and waits for the coast
/// to end. Each finger landing goes to the perf journal as `[COLD] <arm> <CACurrentMediaTime>`,
/// to be matched to a Frame Lifetimes recording.
@MainActor
public enum ColdStartBench {
    private static var running: Task<Void, Never>?

    public static func run(arms: [String], rounds: Int, rest: TimeInterval,
                           configure: @escaping @MainActor (String) -> Void) {
        // Runs with probes off too: a bench drives the phone, and measuring the measuring needs it in both arms.
        running?.cancel()
        guard !arms.isEmpty, rounds > 0,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        running = Task { @MainActor in
            PerfJournal.append("[COLD] begin arms=\(arms.joined(separator: ",")) rounds=\(rounds) rest=\(rest)")
            var down = true
            for round in 0..<rounds {
                for arm in round % 2 == 0 ? arms : arms.reversed() {
                    if Task.isCancelled { return }
                    configure(arm)
                    try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                    if Task.isCancelled { return }
                    let bounds = window.bounds
                    let top = CGPoint(x: bounds.midX, y: bounds.height * 0.32)
                    let bottom = CGPoint(x: bounds.midX, y: bounds.height * 0.68)
                    PerfJournal.append(String(format: "[COLD] %@ %.4f", arm, CACurrentMediaTime()))
                    try? await TouchSynthesizer.drag(from: down ? top : bottom, to: down ? bottom : top,
                                                     in: window, duration: 0.15)
                    down.toggle()
                    // The coast of a 0.15 s flick ends within about 3 s.
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                }
            }
            configure("none")
            PerfJournal.append("[COLD] end")
        }
    }

    public static func cancel() {
        running?.cancel()
        running = nil
    }
}

/// A long read back through a chat's history, made by the app itself (`ripul://perf?historyBench=`):
/// `strokes` drags of the finger down the middle of the window at `speed` points a second, one
/// after another with a short lift between, so rows keep joining and leaving the window all the
/// way, as in Peter's long scroll on the Duo (19 November 2026: 3,435 frames, 148 rows attached,
/// 40 measured, layout spikes to 17 ms). `[COLD]` flicks alternate and travel no distance.
/// Writes `[HISTORY] <arm> <CACurrentMediaTime>` at its start and `[HISTORY] end` after.
/// `alternate` > 0 turns back after that many strokes and forward again as many, so a run keeps
/// text moving under the top bar instead of reaching the chat's top (the bar blur's A/B).
@MainActor
public enum HistorySweepBench {
    private static var running: Task<Void, Never>?

    public static func run(arm: String, strokes: Int, speed: CGFloat, pause: TimeInterval = 0.18,
                           alternate: Int = 0, startDown: Bool = false) {
        // Runs with probes off too: a bench drives the phone, and measuring the measuring needs it in both arms.
        running?.cancel()
        guard strokes > 0, speed > 0,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        running = Task { @MainActor in
            let bounds = window.bounds
            let top = CGPoint(x: bounds.midX, y: bounds.height * 0.22)
            let bottom = CGPoint(x: bounds.midX, y: bounds.height * 0.78)
            let duration = TimeInterval((bottom.y - top.y) / speed)
            PerfJournal.append(String(format: "[HISTORY] %@ %.4f strokes=%d speed=%.0f pause=%.2f", arm, CACurrentMediaTime(),
                                      strokes, speed, pause))
            for stroke in 0..<strokes {
                if Task.isCancelled { return }
                let phase = alternate <= 0 ? (startDown ? 1 : 0) : ((stroke / alternate) + (startDown ? 1 : 0)) % 2
                let back = phase == 0
                try? await TouchSynthesizer.drag(from: back ? top : bottom, to: back ? bottom : top, in: window,
                                                 duration: duration, hold: 0.03)
                // The lift between strokes: 0.18 s keeps the chat moving; a reader's pause (a second or
                // more) gives the list rest, when it builds and measures rows ahead.
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
            // Let the last coast end.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            PerfJournal.append("[HISTORY] end")
        }
    }

    public static func cancel() {
        running?.cancel()
        running = nil
    }
}
#endif
