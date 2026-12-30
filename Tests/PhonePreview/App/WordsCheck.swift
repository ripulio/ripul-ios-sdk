import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// Taps every word on every page of a site, as a person would, and says what each led to
/// (docs/sites.md, "A tap gives the words that were tapped").
///
/// It knows what to expect of any site: words the page's own settings have to the letter must lead to
/// a setting. The rest are its rows' and its app's, and are only counted.
@MainActor
enum WordsCheck {
    static func run(_ workspace: SiteWorkspace, on phone: SitePhone, settling: Duration = .seconds(1.2), say: (String) -> Void) async {
        var kinds: [String: (led: Int, all: Int)] = [:], missed = 0, all = 0, led = 0, foreign: [String: Int] = [:], times: [Duration] = []
        // `-part 0/4`: a quarter of them, for four to go through a large site at once.
        let part = setting("part", "0/1").split(separator: "/").compactMap { Int($0) }
        for (index, page) in workspace.pages.enumerated() where !page.isShell && index % part[1] == part[0] {
            workspace.show(page)
            for _ in 0..<40 where phone.places.page != page.id { try? await Task.sleep(for: .milliseconds(100)) }
            guard phone.places.page == page.id else { say("NOT OPENED \(page.slug)"); continue }
            try? await Task.sleep(for: settling)
            let written = Set(SitePhrase.all(in: workspace.editor.document.page(page.id).map(CmsJSON.object)).filter(\.mayBeWords).map { SiteSight.letters($0.text) })
            var here = (led: 0, all: 0), like: [String: Int] = [:]
            // Down the page a screen at a time, as a person goes: only what is in sight can be tapped.
            let scroll = scroll(of: phone), top = scroll.map { -$0.adjustedContentInset.top } ?? 0
            var y = top
            while true {
                if let scroll, y > top {
                    scroll.contentOffset.y = min(y, max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height))
                    try? await Task.sleep(for: .milliseconds(180))
                }
                for word in phone.words() where word.isInSight && !isCovered(word, on: phone, atTop: y == top) {
                    // A calendar's days and a list's rows are many of a kind: three of each will do.
                    let kind = word.text.replacing(/[0-9]+/, with: "9"), place = CGPoint(x: word.frame.midX, y: word.frame.midY)
                    like[kind, default: 0] += 1
                    guard like[kind, default: 0] < 4 else { continue }
                    workspace.editor.selection = nil
                    let start = ContinuousClock.now
                    workspace.pick(at: place, on: phone)
                    times.append(ContinuousClock.now - start)
                    let block = workspace.editor.selection.flatMap { workspace.editor.document.block($0)?.string("type") } ?? "nothing"
                    kinds[block, default: (0, 0)].all += 1
                    here.all += 1
                    if workspace.seen?.touched != nil { kinds[block, default: (0, 0)].led += 1; here.led += 1 }
                    // Whole, or as the start of one that is cut short.
                    else if case let said = SiteSight.letters(word.text), written.contains(said) || (said.count > 14 && written.contains { $0.hasPrefix(said.prefix(while: { $0 != "…" })) }) {
                        missed += 1
                        say("MISSED \(page.slug) | \(block) | \(SiteSight.plain(word.text)) | at \(Int(place.x)),\(Int(place.y)), picked \(workspace.editor.selectedPart.map { "\($0.path)" } ?? "the whole"), under the finger: \(under(place, on: phone))")
                    } else { foreign["\(block) | \(kind.prefix(70))", default: 0] += 1 }
                }
                guard let scroll, y + scroll.bounds.height < scroll.contentSize.height + scroll.adjustedContentInset.bottom, here.all < 400 else { break }
                y += scroll.bounds.height * 0.7
            }
            all += here.all
            led += here.led
            say("PAGE \(page.slug): \(here.led) of \(here.all) led to a setting")
        }
        for (kind, count) in kinds.sorted(by: { $0.value.all > $1.value.all }) { say("KIND \(kind): \(count.led) of \(count.all)") }
        for (words, count) in foreign.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) { say("NOT THE SITE'S \(count) × \(words)") }
        times.sort()
        func ms(_ time: Duration?) -> String { (time ?? .zero).formatted(.units(allowed: [.milliseconds])) }
        say("WORDS \(all) tapped, \(led) led to a setting, \(all - led - missed) not the site's, \(missed) missed. A tap took \(ms(times.isEmpty ? nil : times[times.count / 2])), the slowest \(ms(times.last))")
    }

    /// What is written around there now, nearest first, and how far off each is.
    private static func under(_ place: CGPoint, on phone: SitePhone) -> String {
        phone.words().map { (text: SiteSight.plain($0.text), away: Int($0.frame.distance(to: place)), $0.isInSight) }.filter { $0.away < 24 }
            .sorted { $0.away < $1.away }.prefix(3).map { "\($0.away) \($0.2 ? "" : "out of sight ")\"\($0.text.prefix(40))\"" }.joined(separator: ", ")
    }

    /// The page's own: the widest and tallest there is.
    static func scroll(of phone: SitePhone) -> UIScrollView? {
        var found: UIScrollView?
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height, scroll.bounds.width * scroll.bounds.height > (found.map { $0.bounds.width * $0.bounds.height } ?? 0) { found = scroll }
            view.subviews.forEach(visit)
        }
        if let glass = phone.glass { visit(glass) }
        return found
    }

    /// Under a bar, once the page has been scrolled.
    private static func isCovered(_ word: SiteSight.Seen, on phone: SitePhone, atTop: Bool) -> Bool {
        isTab(word, on: phone) || (!atTop && phone.isOnBar(CGPoint(x: word.frame.midX, y: word.frame.midY)))
    }

    /// A tab opens its page while a site is edited, as it does for people.
    private static func isTab(_ word: SiteSight.Seen, on phone: SitePhone) -> Bool {
        guard let glass = phone.glass else { return false }
        var view = glass.hitTest(CGPoint(x: word.frame.midX, y: word.frame.midY), with: nil)
        while let here = view, here !== glass {
            if here is UITabBar || (String(describing: type(of: here)).contains("TabBar") && here.bounds.height < glass.bounds.height * 0.9) { return true }
            view = here.superview
        }
        return false
    }
}

/// A public site to work on, by `-cms … -key … -origin …`: read as anyone may, and saved to memory only.
@MainActor func publicWorkspace() async -> SiteWorkspace? {
    guard let url = URL(string: RipulDomain.demoURL),
          let config = await SiteKeyValidator.validate(siteKey: setting("key"), baseURL: url, origin: setting("origin")).configJSON,
          var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return nil }
    site["id"] = .string(setting("cms"))
    site["updatedAt"] = .string("2026-12-22T00:00:00.000Z")
    let document = SiteDocument(json: site), server = MemoryServer(live: document, visitorKey: setting("key"))
    return SiteWorkspace(editor: SiteEditor(site: document, server: server), catalogue: await SiteBlockCatalogue.bundled(),
                         clientConfig: CmsClientConfig(getToken: { nil }, origin: setting("origin"), visitorSendsSiteKey: true), visitorKey: setting("key"))
}

/// `-mode words -cms … -key … -origin …`: that check on a public site, or with `-site` and `-rows` on one kept in a file, on the Mac's phone or an iPhone.
struct WordsCheckView: View {
    @State private var workspace: SiteWorkspace?

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: "", close: {}) { _, _ in } } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .task {
            guard let made = await askedWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let phone = made.active else { return say("no phone\nEND") }
            await WordsCheck.run(made, on: phone, say: say)
            say("END")
        }
    }
}
