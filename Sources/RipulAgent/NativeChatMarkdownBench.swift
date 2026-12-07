#if DEBUG && canImport(UIKit)
import SwiftUI
import UIKit
import QuartzCore
import RipulThemeKit

/// `ripul://perf?bench=markdown` (Debug): how long a chat message's text takes to be
/// built and laid out in a hosting controller of its own, as the owned list measures a
/// row, by kind of text: Markdown with and without text selection against plain `Text`
/// with and without text selection. The arms take turns within each round, so a phone
/// warming up weighs on each alike, and one measurement runs per turn of the main queue.
/// Writes one `[MDBENCH]` line per sample to the perf journal (`device_perf_journal`,
/// query MDBENCH).
@MainActor
public enum NativeChatMarkdownBench {
    private enum Arm: String, CaseIterable {
        case selectable, markdown, plainSelectable, plain
    }

    private struct Sample {
        let name: String
        let text: String
    }

    private static var running = false

    public static func run(width: CGFloat = 400, rounds: Int = 5) {
        guard !DebugProbes.off else { return }
        guard !running else { return }
        running = true
        let samples = Self.samples
        var jobs: [(sample: Int, arm: Arm, round: Int)] = []
        for round in 0..<rounds {
            for sample in samples.indices {
                for arm in Arm.allCases { jobs.append((sample, arm, round)) }
            }
        }
        var cold: [String: [Double]] = [:]
        var warm: [String: [Double]] = [:]
        var heights: [Int: CGFloat] = [:]
        var plainHeights: [Int: CGFloat] = [:]
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let parentController = window?.rootViewController

        func attach(_ host: UIHostingController<AnyView>) {
            if let parentController {
                parentController.addChild(host)
                parentController.view.addSubview(host.view)
                host.didMove(toParent: parentController)
            } else {
                window?.addSubview(host.view)
            }
        }

        func detach(_ host: UIHostingController<AnyView>) {
            if host.parent != nil {
                host.willMove(toParent: nil)
            }
            host.view.removeFromSuperview()
            if host.parent != nil {
                host.removeFromParent()
            }
        }

        func finish() {
            running = false
            let thermal: String
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: thermal = "nominal"
            case .fair: thermal = "fair"
            case .serious: thermal = "serious"
            case .critical: thermal = "critical"
            @unknown default: thermal = "unknown"
            }
            for (index, sample) in samples.enumerated() {
                let arms = Arm.allCases.map { arm -> String in
                    let key = "\(index).\(arm.rawValue)"
                    let times = (cold[key] ?? []).sorted()
                    let again = (warm[key] ?? []).sorted()
                    guard !times.isEmpty else { return "\(arm.rawValue) -" }
                    return String(format: "%@ %.1fms (max %.1f, again %.1f)", arm.rawValue,
                                  times[times.count / 2], times.last ?? 0, again[again.count / 2])
                }
                PerfJournal.append(String(format: "[MDBENCH] %@ chars=%d height=%.0f plainHeight=%.0f width=%.0f rounds=%d thermal=%@ | %@",
                                          sample.name, sample.text.count, heights[index] ?? 0, plainHeights[index] ?? 0, width, rounds, thermal,
                                          arms.joined(separator: " · ")))
            }
        }

        func step(_ next: Int) {
            guard next < jobs.count else {
                finish()
                return
            }
            let job = jobs[next]
            // A different text each round, so no cache answers for an earlier one.
            let text = samples[job.sample].text + "\n\nRound \(job.round)."
            let key = "\(job.sample).\(job.arm.rawValue)"
            let fitting = CGSize(width: width, height: .greatestFiniteMagnitude)
            let view: AnyView
            switch job.arm {
            case .selectable:
                view = AnyView(NativeChatMarkdownBody(content: text, selectable: true))
            case .markdown:
                view = AnyView(NativeChatMarkdownBody(content: text, selectable: false))
            case .plainSelectable:
                view = AnyView(Text(text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled))
            case .plain:
                view = AnyView(Text(text).frame(maxWidth: .infinity, alignment: .leading))
            }
            let host = UIHostingController(rootView: view)
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.alpha = 0
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 10)
            var started = CACurrentMediaTime()
            attach(host)
            let size = host.sizeThatFits(in: fitting)
            let first = (CACurrentMediaTime() - started) * 1000
            started = CACurrentMediaTime()
            _ = host.sizeThatFits(in: fitting)
            let second = (CACurrentMediaTime() - started) * 1000
            detach(host)
            cold[key, default: []].append(first)
            warm[key, default: []].append(second)
            if job.arm == .markdown { heights[job.sample] = size.height }
            if job.arm == .plain { plainHeights[job.sample] = size.height }
            DispatchQueue.main.async { step(next + 1) }
        }

        step(0)
    }

    /// A long reply like an agent's (headings, lists, code, a table), a long notice of
    /// plain paragraphs like Trainyard's, and a short message.
    private static var samples: [Sample] {
        let paragraph = "The list measures each row as it comes near the screen, and a row's text is laid out by MarkdownUI in a hosting controller of its own. Long replies take the most time, so this paragraph is long enough to wrap over several lines at a phone's width, with **bold**, *emphasis* and `inline code` in it."
        let reply = """
        ## What changed

        \(paragraph)

        \(paragraph)

        - The passes stop at the first that changes nothing, measured with `[LISTSLOW]`.
        - Rows near the screen are placed once a layout, far ones keep their frames.
        - Positions come from an array in the rows' order, built once per change of rows.
        - Rows past 200 are dropped two a layout, not forty at once.
        - Text is parsed once per message and kept in a cache of 128 messages.
        - The thermal state is read every minute and written to the journal.

        | | Before | After |
        |---|---|---|
        | Layout a frame | 1.16 ms | 0.50 ms |
        | Positions a layout | 2.6 ms | 0.2 ms |
        | Worst frame | 82 ms | 25 ms |

        ```swift
        for _ in 0..<6 {
            guard let pass = layoutPass(placing: false) else { break }
            last = pass.geometry
            if !pass.changed { break }
        }
        ```

        \(paragraph)
        """
        let noticeParagraph = "Trainyard: the ios train you asked for has arrived. The commit shipped. Built and published on Macbook: it had more room (load 0.19 per core, 16 of 36 GB in use, against load 0.66 per core here), and its build folder is warm."
        let notice = [noticeParagraph, noticeParagraph, "This is an automatic notice from Trainyard, not from a person or another agent, and it needs no reply. If something was waiting on this train, carry on with it; if nothing was, there is nothing to do.", noticeParagraph, noticeParagraph].joined(separator: "\n\n")
        // One kind of block each, about the same amount of text, to see which of
        // MarkdownUI's blocks cost most over the same text drawn plain.
        let paragraphs = [paragraph, paragraph, paragraph, paragraph, paragraph].joined(separator: "\n\n")
        let list = (1...16).map { "- Item \($0): the rows near the screen are placed once a layout, with `code` and **bold** in it." }
            .joined(separator: "\n")
        let table = "| Part | Before | After |\n|---|---|---|\n" + (1...14).map { "| Layout part \($0) | \($0 * 3).2 ms | \($0).1 ms |" }
            .joined(separator: "\n")
        let code = "```swift\n" + (1...30).map { "let value\($0) = ledger.prefix[index + \($0)] + origin // line \($0)" }
            .joined(separator: "\n") + "\n```"
        return [
            Sample(name: "reply", text: reply),
            Sample(name: "notice", text: notice),
            Sample(name: "short", text: "Thanks, that's done: the build is on the phone."),
            Sample(name: "paragraphs", text: paragraphs),
            Sample(name: "list", text: list),
            Sample(name: "table", text: table),
            Sample(name: "code", text: code),
        ]
    }
}
#endif
