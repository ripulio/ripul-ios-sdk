import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode pages -site <file> -rows <file> -out <folder> [-dark 1] [-part 0/4] [-pages home,job]`: every page of a site kept in a
/// file, from its top to its end, a picture for each screen of it (`home-0.png`, `home-1.png`…). Two copies of a site pictured
/// this way say what a change to one of them shows: `run.sh pages <before> <after> <rows>` compares them. `-names 1`: what the
/// theme editor says coloured each word on the first screen of each page, with no pictures; `-names 2`: and the page as it
/// was read, in its flat colours. `-tags 1`: each page as *Show names* has it.
struct PagesCheckView: View {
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
            if !setting("dark").isEmpty { phone.look = .dark }
            let part = setting("part", "0/1").split(separator: "/").compactMap { Int($0) }, asked = Set(setting("pages").split(separator: ",").map(String.init))
            var pictures = 0
            for (index, page) in made.pages.enumerated() where index % part[1] == part[0] && !page.isShell && (asked.isEmpty || asked.contains(page.slug)) {
                made.show(page)
                for _ in 0..<60 where phone.places.page != page.id { try? await Task.sleep(for: .milliseconds(100)) }
                guard phone.places.page == page.id else { say("NOT OPENED \(page.slug)"); continue }
                // Nothing the editor draws over the page.
                made.editor.selection = nil
                try? await Task.sleep(for: .seconds(1.5))
                if !setting("names").isEmpty { await names(page, of: made, on: phone); continue }
                if !setting("tags").isEmpty { await tags(page, of: made, on: phone); continue }
                let screens = await picture(page.slug, on: phone)
                pictures += screens
                say("PAGE \(page.slug): \(screens)")
            }
            say("PICTURES \(pictures)\nEND")
        }
    }

    /// Looked at as the theme editor does (`SiteThemeLens`), and each word asked about where it stands.
    private func names(_ page: SiteWorkspace.Page, of made: SiteWorkspace, on phone: SitePhone) async {
        let site = made.editor.document, around = [page.id, site.json.string("shellPageId")].compactMap { id in id.flatMap { site.page($0) }.map(CmsJSON.object) }
        let key = SiteColourKey(theme: site.themeJSON, page: around)
        guard let config = await SiteThemeStudio.config(key.theme), let seen = SiteThemeCamera.reading(of: phone, wearing: config) else { return say("NOT SEEN \(page.slug)") }
        let small = seen.small
        let picture = SiteColourPicture(pixels: small.pixels, width: small.width, height: small.height, scale: 1, key: key, space: seen.space, glass: seen.glass)
        if setting("names") == "2", let flat = seen.space.image(small.pixels, width: small.width, height: small.height, .noneSkipLast) {
            try? UIImage(cgImage: flat).pngData()?.write(to: URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("flat-\(page.slug).png"))
            say("COLOURS \(page.slug) | \(zip(key.ids, SiteColourKey.flat).map { "\($0) \(String(format: "%06X", $1))" }.joined(separator: ", "))")
        }
        for word in phone.words() where word.isInSight {
            say("NAME \(page.slug) | \(SiteSight.plain(word.text).prefix(60)) | \(picture.piece(at: CGPoint(x: word.frame.midX, y: word.frame.midY))?.item ?? "nobody")")
        }
    }

    /// The page with the theme editor in hand and the names on it, and what each of them says.
    private func tags(_ page: SiteWorkspace.Page, of made: SiteWorkspace, on phone: SitePhone) async {
        made.use("theme")
        guard let tool = made.tool as? SiteThemeTool else { return say("no theme tool") }
        tool.studio?.showsNames = true
        for _ in 0..<30 where tool.lens(of: phone)?.isCurrent != true { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(500))
        shotOfPhone("tags-\(page.slug)", phone)
        for tag in tool.lens(of: phone)?.tags ?? [] {
            say("TAG \(page.slug) | \(tag.item) | \(tag.words.name)\(tag.words.follows.map { " -> " + $0 } ?? "") | \(tag.side) | \(Int(tag.piece.frame.minX)),\(Int(tag.piece.frame.minY)) \(Int(tag.piece.frame.width))x\(Int(tag.piece.frame.height))")
        }
    }

    /// Down the page most of a screen at a time, so that what a bar covers in one picture is clear of it in the next.
    private func picture(_ slug: String, on phone: SitePhone) async -> Int {
        let scroll = WordsCheck.scroll(of: phone), top = scroll.map { -$0.adjustedContentInset.top } ?? 0
        var count = 0
        while count < 24 {
            shotOfPhone("\(slug)-\(count)", phone)
            count += 1
            guard let scroll else { break }
            let end = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            guard scroll.contentOffset.y < end - 1 else { break }
            scroll.contentOffset.y = min(end, scroll.contentOffset.y + scroll.bounds.height * 0.7)
            try? await Task.sleep(for: .milliseconds(350))
        }
        return count
    }
}
