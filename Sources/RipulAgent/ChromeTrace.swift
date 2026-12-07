#if canImport(UIKit) && DEBUG
import UIKit

/// `ripul://perf?chromeTrace=<seconds>`: for the next few seconds, every display frame, where the
/// chat's chrome is drawn: the top bar, the composer and the tab bar, each found afresh (a turn
/// replaces the composer's root) and read from its presentation layer, so an animation is seen
/// mid-flight. One `[CHROMETRACE]` line a frame. For judging a turn frame by frame without a
/// screen recording (`turnSettlesChatChromeOnce`, 22 November 2026): a bar that flies in from a
/// corner, or a second copy of one, shows as a frame no straight path explains.
@MainActor
public enum ChromeTrace {
    private static var link: CADisplayLink?
    private static var endsAt: CFTimeInterval = 0
    private static var startedAt: CFTimeInterval = 0
    private static let target = Target()

    private final class Target: NSObject {
        @objc func tick(_ link: CADisplayLink) { MainActor.assumeIsolated { ChromeTrace.frame() } }
    }

    public static func run(seconds: Double) {
        link?.invalidate()
        startedAt = CACurrentMediaTime()
        endsAt = startedAt + seconds
        // perf-ok: Debug-only trace, asked for by a perf link, ends after `seconds`
        let l = CADisplayLink(target: target, selector: #selector(Target.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        PerfJournal.append("[CHROMETRACE] begin \(seconds)s")
    }

    private static func frame() {
        let now = CACurrentMediaTime()
        guard now < endsAt, let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow) else {
            link?.invalidate(); link = nil
            PerfJournal.append("[CHROMETRACE] end")
            return
        }
        var found: [String: [String]] = [:]
        walk(window, in: window, into: &found)
        let parts = ["bar", "comp", "tab"].map { key in "\(key)=\((found[key] ?? ["-"]).joined(separator: "+"))" }
        PerfJournal.append(String(format: "[CHROMETRACE] t=%.3f win=%.0fx%.0f ", now - startedAt, window.bounds.width,
                                  window.bounds.height) + parts.joined(separator: " "))
    }

    private static func walk(_ view: UIView, in window: UIWindow, into found: inout [String: [String]]) {
        let id = view.accessibilityIdentifier ?? ""
        let key: String? = id == "GlassTopBar.outerBar" ? "bar"
            : id == "NativeChatInput.editor" && view is UITextView ? "comp"
            : view is UITabBar ? "tab" : nil
        if let key, !view.isHidden {
            found[key, default: []].append(describe(view, in: window))
        }
        for sub in view.subviews where !sub.isHidden { walk(sub, in: window, into: &found) }
    }

    /// The view's frame as drawn now (its layer's presentation, through its ancestors), and its
    /// opacity through them.
    private static func describe(_ view: UIView, in window: UIWindow) -> String {
        var alpha: Float = 1
        var node: CALayer? = view.layer
        while let current = node { alpha *= (current.presentation() ?? current).opacity; node = current.superlayer }
        let presented = view.layer.presentation() ?? view.layer
        let rect = presented.convert(presented.bounds, to: window.layer.presentation() ?? window.layer)
        return String(format: "%.0f,%.0f,%.0fx%.0f@%.2f", rect.minX, rect.minY, rect.width, rect.height, alpha)
    }
}
#elseif canImport(UIKit)
import UIKit
@MainActor public enum ChromeTrace { public static func run(seconds: Double) {} }
#endif
