import Foundation
import RipulAgent

/// Whether the words a colour draws, or that are drawn on it, can be read.
struct SiteThemeReading: Equatable, Sendable {
    enum Verdict: Equatable, Sendable {
        case well, whenLarge, poorly
        init(_ contrast: Double) { self = contrast >= 4.5 ? .well : contrast >= 3 ? .whenLarge : .poorly }
        var words: String {
            switch self {
            case .well: return "Reads well"
            case .whenLarge: return "Fine when large"
            case .poorly: return "Hard to read"
            }
        }
    }

    struct Check: Identifiable, Equatable, Sendable {
        /// "As words on a card".
        let title: String
        let ink: CmsRGBA
        let behind: CmsRGBA
        var contrast: Double { ink.contrast(on: behind) }
        var verdict: Verdict { Verdict(contrast) }
        var id: String { title }
    }

    let checks: [Check]
    /// The nearest shade of the same colour whose small words read everywhere it is used as words. Nil when it does already.
    let better: String?

    /// - Parameter use: how the site uses it. An item the site never names is judged as words, but for what is only ever behind them.
    init(_ item: String, map: SiteThemeMap, use: SiteThemeUses.Count, dark: Bool = false) {
        func colour(_ id: String, _ otherwise: String) -> CmsRGBA {
            CmsRGBA(css: map.colour(of: id)?.css) ?? CmsRGBA(css: otherwise) ?? CmsRGBA(r: 1, g: 1, b: 1)
        }
        guard let mine = CmsRGBA(css: map.colour(of: item)?.css) else { checks = []; better = nil; return }
        let card = colour("paper", dark ? "#121212" : "#FFFFFF"), page = colour("background", dark ? "#121212" : "#FFFFFF")
        if ["paper", "background", "surfaceMuted", "tint"].contains(item) {
            checks = [Check(title: "Words on it", ink: colour("text", dark ? "#FFFFFF" : "rgba(0,0,0,0.87)"), behind: mine),
                      Check(title: "Quiet words on it", ink: colour("mutedText", dark ? "rgba(255,255,255,0.7)" : "rgba(0,0,0,0.6)"), behind: mine)]
            better = nil
            return
        }
        guard item != "divider" else { checks = []; better = nil; return }
        let asWords = use.words > 0 || use.fills == 0
        var checks: [Check] = []
        if asWords {
            checks.append(Check(title: "As words on a card", ink: mine, behind: card))
            if page != card { checks.append(Check(title: "As words on the page", ink: mine, behind: page)) }
        }
        // Words on a fill are white or near-black, whichever reads: the renderer chooses.
        if use.fills > 0 { checks.append(Check(title: "Under words", ink: mine.contrastText, behind: mine)) }
        self.checks = checks
        let worst = checks.filter { $0.title != "Under words" }.min { $0.contrast < $1.contrast }
        better = worst.flatMap { $0.contrast < 4.5 ? mine.readable(on: $0.behind)?.css : nil }
    }
}
