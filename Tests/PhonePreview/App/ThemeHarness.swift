import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// A public site open in Sites with the theme editor in hand, nothing saved anywhere, and driven by `-do`.
/// With `-server <address> -admin <token>` it is saved to the server's own code on this Mac (`SitesFlow.swift`),
/// and `-draft yes` opens the draft that is there:
///
///     wait <seconds>                     tool theme|blocks|none
///     pick item|colour <id>              what a click in the list does
///     tap <phone> <x> <y>                a real tap on a phone, in its own points
///     word <phone> <word>                the same on a word it says, spaces as _
///     hover <phone> <x> <y>              the pointer over it; `hover <phone>` takes it away
///     light item|colour <id>             the pointer on a row of the list; `light` takes it away
///     reach item|colour                  paint <#hex>      mix <#hex>      use <#hex>      link <colour>
///     drag <steps>                       a slider in hand, and how often the phones follow it
///     open yes|no                        the panel at its larger size;  back_to  puts what is picked back as it was
///     hold on|off                        undo      redo      scroll <phone> <points>      sheet versions|changes|none
///     again                              every phone starts again, as when somebody signs in
///     fresh <phone>                      whether what the editor saw of it is what is on it now
///     press <x> <y>                      in the app around the phones
///     saved                              until it is saved, by itself
///     publish      back      discard     publish the draft; put the site back as it was; throw the draft away
///     server                             what the server has for the colour in hand, live and in the draft
///     agent <colour> <#hex> [live]       someone else changes a colour, in the draft when there is one; `refresh` reads it
///     report                             what Publish says it would do
///     expect <count>                     how many changes it lists
///     keep <name>                        the live site's own words, into the folder given by `-out`
///     size <points>                      weight regular|medium|semibold|bold
///     names on|off                       a tag beside each thing on the phones
///     dark <phone>                       say      shot <name>      (into the folder given by `-out`)
struct ThemeHarness: View {
    @State private var workspace: SiteWorkspace?

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: setting("name", "Site"), close: {}, open: { _, _ in }) } else { ProgressView() }
        }
        #if targetEnvironment(macCatalyst)
        .frame(width: 1500, height: 860)
        #endif
        .task { await start() }
    }

    private func start() async {
        let site: SiteDocument, server: SiteServer
        var draft: SiteDraft?
        if setting("server").isEmpty {
            guard let found = await Self.site() else { return say("the site could not be read") }
            (site, server) = (found, MemoryServer(live: found, visitorKey: setting("key")))
        } else {
            let local = LocalServer(client: ThemeDriver.client(), visitorKey: setting("key"))
            guard let first = try? await local.sites().first else { return say("the server has no site") }
            if !setting("draft").isEmpty { draft = try? await local.drafts(of: first.id).first { !$0.isPublished } }
            guard let found = try? await local.site(draft?.id ?? first.id) else { return say("the site could not be read") }
            (site, server) = (found, local)
        }
        let editor = SiteEditor(site: site, draft: draft, server: server, saveDelay: .milliseconds(400))
        let made = SiteWorkspace(editor: editor, catalogue: await SiteBlockCatalogue.bundled(), clientConfig: CmsClientConfig(getToken: { nil }, origin: setting("origin"), visitorSendsSiteKey: true), visitorKey: setting("key"))
        for slug in setting("pages").split(separator: ",") { if let page = made.pages.first(where: { $0.slug == slug }) { made.open(page) } else { say("no page \(slug)") } }
        workspace = made
        await ThemeDriver(workspace: made).run(setting("do"))
    }

    private static func site() async -> SiteDocument? {
        // `-file`: a site as an admin's app reads it, whole.
        if let data = FileManager.default.contents(atPath: setting("file")), let site = try? SiteDocument(data: data) { return site }
        guard let url = URL(string: RipulDomain.demoURL),
              let config = await SiteKeyValidator.validate(siteKey: setting("key"), baseURL: url, origin: setting("origin")).configJSON,
              var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return nil }
        site["id"] = .string(setting("cms"))
        site["updatedAt"] = .string("2026-12-22T00:00:00.000Z")
        return SiteDocument(json: site)
    }
}

@MainActor struct ThemeDriver {
    let workspace: SiteWorkspace
    private var editor: SiteEditor { workspace.editor }
    private var tool: SiteThemeTool? { workspace.tools.lazy.compactMap { $0 as? SiteThemeTool }.first }
    private var studio: SiteThemeStudio? { tool?.studio }

    func run(_ steps: String) async {
        var before: SiteVersion?
        for step in steps.split(separator: ";").map({ $0.split(separator: " ").map(String.init) }) where !step.isEmpty {
            let numbers = step.dropFirst().compactMap(Double.init), last = step.last ?? ""
            let phone = numbers.first.flatMap { workspace.phones.indices.contains(Int($0)) ? workspace.phones[Int($0)] : nil }
            let started = CACurrentMediaTime()
            switch step[0] {
            case "wait": try? await Task.sleep(for: .seconds(numbers[0]))
            case "tool": workspace.use(last == "none" ? nil : last)
            case "pick": studio?.take(step[1] == "item" ? .item(last) : step[1] == "font" ? .font(last.replacingOccurrences(of: "_", with: " ")) : .colour(last))
            // Fonts: `pick font brand; see android; choose android; font Lato; fontsize android 104; everybody web on; forget android; follow brand; designed web`
            case "follow": studio?.follow(font: last)
            case "see": if let platform = CmsThemePlatform(rawValue: last) { studio?.see(platform) }
            case "choose": if let font = studio?.font, let platform = CmsThemePlatform(rawValue: last) { studio?.choose(for: font.name, on: platform) }
            case "font": studio?.use(font: last.replacingOccurrences(of: "_", with: " ")); studio?.sheet = nil
            case "fontsize": if let platform = CmsThemePlatform(rawValue: step[1]), let size = numbers.first { studio?.size(size / 100, on: platform) }
            case "everybody": if let platform = CmsThemePlatform(rawValue: step[1]) { studio?.forAll(last == "on", on: platform) }
            case "forget": if let platform = CmsThemePlatform(rawValue: last) { studio?.forget(on: platform) }
            case "designed": if let platform = CmsThemePlatform(rawValue: last) { studio?.design(on: platform) }
            case "fonts":
                guard let fonts = studio?.fonts else { break }
                for font in fonts.all { for platform in CmsThemePlatform.allCases { say("   \(SiteThemeFonts.title(font.name)) on \(platform): \(SiteThemeFonts.family(fonts.read.found(font.name, on: platform), on: platform)), \(fonts.why(font.name, on: platform, madeFor: studio?.madeFor(font.name, on: platform)))") } }
                say("   the phone shows \(workspace.active?.platform.rawValue ?? "none"), drawn in \(workspace.active?.places.runtime?.theme.drawnFont ?? "the system's")")
            case "light": studio?.light(step.count < 3 ? nil : step[1] == "item" ? .item(last) : .colour(last))
            case "tap":
                // On a Mac the phone is a window of its own; on an iPhone a view, drawn smaller.
                guard let glass = phone?.glass, let window = glass as? UIWindow ?? glass.window else { say("no phone"); break }
                let point = CGPoint(x: numbers[1], y: numbers[2])
                do { try await TouchSynthesizer.tap(at: glass === window ? point : glass.convert(point, to: window), in: window) } catch { say("could not tap: \(error)") }
            case "word":
                guard let phone, let glass = phone.glass, let window = glass as? UIWindow ?? glass.window,
                      let word = phone.words().first(where: { $0.isInSight && $0.text == last.replacingOccurrences(of: "_", with: " ") }) else { say("FAILED  no \(last) in sight"); break }
                let turn = studio?.turn, point = CGPoint(x: word.frame.midX, y: word.frame.midY)
                do { try await TouchSynthesizer.tap(at: glass === window ? point : glass.convert(point, to: window), in: window) } catch { say("could not tap: \(error)") }
                for _ in 0..<40 where studio?.turn == turn { try? await Task.sleep(for: .milliseconds(50)) }
                say((studio?.turn == turn ? "FAILED  " : "ok      ") + "\(last) at \(Int(point.x)),\(Int(point.y)): \(studio?.pick.flatMap { studio?.title(of: $0) } ?? "nothing")")
            case "press":
                guard let app else { say("no window"); break }
                do { try await TouchSynthesizer.tap(at: CGPoint(x: numbers[0], y: numbers[1]), in: app) } catch { say("could not press: \(error)") }
            case "hover": if let phone { workspace.tool?.hovered(numbers.count > 2 ? CGPoint(x: numbers[1], y: numbers[2]) : nil, on: phone, in: workspace) }
            case "reach": studio?.go(.init(id: last))
            case "open": studio?.isOpen = last != "no"
            case "back_to": studio?.putBack()
            case "paint": studio?.paint(last)
            case "mix": studio?.mix(last)
            case "use": studio?.use(last, called: "Deep")
            case "link": if let colour = studio?.map.colour(last) { studio?.link(to: colour) }
            case "hold": studio?.hold(last == "on")
            case "size": studio?.letter(size: numbers.first)
            case "weight": studio?.letter(weight: last)
            case "names": studio?.showsNames = last != "off"
            case "sheet": studio?.sheet = last == "versions" ? .versions : last == "changes" ? .changes : nil
            case "undo": workspace.editor.undo()
            case "redo": workspace.editor.redo()
            case "dark": phone?.look = .dark
            case "again": workspace.showing.start(workspace.showing.run.feed, workspace.showing.run.config)
            case "fresh": if let phone { await fresh(phone) }
            case "scroll": if let phone { scroll(phone, by: numbers[1]) }
            case "drag": await drag(numbers.first ?? 40)
            case "routes": await routes()
            case "mixing": mixing()
            case "saved":
                for _ in 0..<200 where editor.saveState != .saved { try? await Task.sleep(for: .milliseconds(50)) }
                say(editor.saveState == .saved ? "ok      saved by itself" : "FAILED  not saved: \(editor.saveState)")
            case "publish":
                do {
                    let review = try await editor.review()
                    say("   to publish: \(review.changes.map { "\($0.kind) \($0.label)" }), conflicts \(review.conflicts.map(\.label)), problems \(review.problems)")
                    before = try await editor.publish()
                    say(before == nil ? "FAILED  no version kept" : "ok      published")
                } catch { say("FAILED  not published: \(error)") }
            case "back":
                guard let version = before else { say("FAILED  nothing to go back to"); break }
                do { try await editor.restore(version); say("ok      gone back") } catch { say("FAILED  not gone back: \(error)") }
            case "discard":
                do { try await editor.discard(); say("ok      thrown away") } catch { say("FAILED  not thrown away: \(error)") }
            case "server": await server()
            case "agent": await someoneElse(step[1], step[2], inLive: step.count > 3)
            case "report":
                do {
                    let report = try await editor.report(workspace.catalogue)
                    for change in report.changes { say("   \(change.title): \(change.details)") }
                    for clash in report.clashes { say("   clash \(clash.title): mine \(clash.mine), live \(clash.live)") }
                } catch { say("FAILED  no report: \(error)") }
            case "refresh": await editor.refresh()
            case "expect":
                for _ in 0..<40 where studio?.changes.count != Int(last) { try? await Task.sleep(for: .milliseconds(50)) }
                let found = studio?.changes ?? []
                say((found.count == Int(last) ? "ok      " : "FAILED  ") + "\(found.count) listed: \(found.map(\.sentence))")
            case "keep": await keep(last)
            case "say": say(state())
            case "shot": shot(last)
            default: say("unknown \(step)")
            }
            if step[0] != "wait", step[0] != "say", step[0] != "shot" {
                say(String(format: "%@ (%.0f ms)", step.joined(separator: " "), (CACurrentMediaTime() - started) * 1000))
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        say("END")
    }

    static func client() -> SitesClient {
        let token = setting("admin")
        return SitesClient(config: CmsClientConfig(getToken: { token }, baseUrl: setting("server")))
    }

    /// What the server has, not what the editor thinks it has.
    private func server() async {
        guard let pick = studio?.pick else { return say("nothing picked") }
        func css(_ id: String) async -> String {
            guard let site = try? await Self.client().site(id) else { return "gone" }
            let map = SiteThemeMap(theme: site.themeJSON, dark: studio?.isDark ?? false)
            switch pick {
            case .item(let id): return "\(map.css(of: id) ?? "-") (\(map.path(from: id).joined(separator: " > ")))"
            case .colour(let id): return map.colour(id)?.css ?? "no \(id)"
            case .font(let name): return site.themeFonts.usual(name) ?? "no \(name)"
            }
        }
        say("   on the server: live \(await css(editor.siteId))" + (editor.draft == nil ? ", no draft" : ", draft \(await css(editor.draft!.id))") + "; here \(studio?.css(of: pick) ?? "-")")
    }

    private func someoneElse(_ colour: String, _ css: String, inLive: Bool) async {
        let client = Self.client(), id = inLive ? editor.siteId : editor.draft?.id ?? editor.siteId
        do {
            let was = try await client.site(id)
            var theirs = was
            theirs.recolour(colour, to: css)
            _ = try await client.save(id, theirs.parts(differingFrom: was), base: was.updatedAt)
            say("   someone else made \(colour) \(css) in the \(id == editor.siteId ? "live site" : "draft")")
        } catch { say("FAILED  someone else's change: \(error)") }
    }

    private func keep(_ name: String) async {
        var request = URLRequest(url: URL(string: "\(setting("server"))/admin/cms-definitions/\(editor.siteId)")!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Bearer \(setting("admin"))", forHTTPHeaderField: "Authorization")
        request.setValue(CmsBlockRegistry.capabilities.joined(separator: ","), forHTTPHeaderField: CmsPrimitives.capabilitiesHeader)
        do { try await URLSession.shared.data(for: request).0.write(to: URL(fileURLWithPath: setting("out")).appendingPathComponent("\(name).json")) } catch { say("FAILED  not kept: \(error)") }
    }

    private var app: UIWindow? {
        #if targetEnvironment(macCatalyst)
        windows.first { !($0 is RipulPhoneWindow) && $0.bounds.width > 600 }
        #else
        windows.first
        #endif
    }

    private var windows: [UIWindow] { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden } }

    private func scroll(_ phone: SitePhone, by points: Double) {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 40, scroll.bounds.height > 300 { return scroll }
            for inner in view.subviews { if let found = find(inner) { return found } }
            return nil
        }
        guard let scroll = phone.glass.flatMap(find) else { return say("nothing scrolls") }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + points), animated: true)
    }

    /// The editor looks again by itself when a page changes. Looked at once more now, there should be nothing new.
    private func fresh(_ phone: SitePhone) async {
        guard let tool, let lens = tool.lens(of: phone), let (key, config) = await tool.flatTheme(for: phone) else { return say("FAILED  no lens") }
        func seen() -> [String] { lens.picture?.pieces.map { "\($0.item) \($0.frame)" } ?? [] }
        let had = seen()
        guard await lens.look(in: (key, config)) else { return say("FAILED  it isn't on screen") }
        let now = seen()
        say((had == now && !now.isEmpty ? "ok      " : "FAILED  ") + "\(had.count) pieces seen, \(now.count) there; \(Set(had).symmetricDifference(now).count) not where they were")
    }

    /// A slider in hand, a step for every frame: how often the phone in hand and the others are drawn again.
    private func drag(_ steps: Double) async {
        guard let studio, let css = studio.pick.flatMap(studio.css), let rgba = CmsRGBA(css: css) else { return say("nothing picked") }
        var colour = SiteColour(rgba), held: [Double] = [], seen: [SitePhone.ID: (last: CmsPortalThemeConfig?, count: Int)] = [:]
        studio.adjust(true)
        let start = CACurrentMediaTime()
        var ready = false
        for index in 0..<Int(steps) {
            colour.hue = (colour.hue + 3).truncatingRemainder(dividingBy: 360)
            let step = CACurrentMediaTime()
            studio.mix(colour.rgba.css)
            held.append((CACurrentMediaTime() - step) * 1000)
            try? await Task.sleep(for: .milliseconds(16))
            if index == Int(steps) - 1 { ready = studio.onMix(CmsRGBA(css: colour.rgba.css)) }
            for phone in workspace.phones {
                let now = phone.places.runtime?.themeConfig
                if let before = seen[phone.id], before.last == now { continue }
                seen[phone.id] = (now, (seen[phone.id]?.count ?? 0) + 1)
            }
        }
        let took = CACurrentMediaTime() - start
        let last = studio.pick.flatMap(studio.css)
        studio.adjust(false)
        let let_go = CACurrentMediaTime()
        await workspace.drawn()
        let s = held.sorted()
        say(String(format: "   %.0f steps in %.1f s; a step's own work %.1f ms, worst %.1f; %.0f a second, shown at once: ", steps, took, s[s.count / 2], s.last ?? 0, steps / took) + "\(ready); drawn for real, times a second: "
            + workspace.phones.map { phone in "\(phone.id == workspace.active?.id ? "in hand " : "")\(String(format: "%.0f", Double(seen[phone.id]?.count ?? 0) / took))" }.joined(separator: ", ")
            + String(format: "; in the draft %.0f ms after letting go", (CACurrentMediaTime() - let_go) * 1000) + "; it ended at \(last ?? "-") and the draft has \(studio.pick.flatMap(studio.css) ?? "-"); undo: \(workspace.editor.undoName ?? "none")")
    }

    /// How this screen mixes colours: known ones under known shades, read back in several spaces.
    private func mixing() {
        guard let glass = workspace.phones.first?.glass else { return say("no phone") }
        let board = UIView(frame: CGRect(x: 40, y: 200, width: 320, height: 200)), bases: [UInt32] = [0x10F810, 0xF810F8, 0x1010F8, 0xF81010, 0xF8F810, 0x6F2D80]
        func colour(_ rgb: UInt32) -> UIColor { UIColor(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1) }
        let shades: [(String, UIColor, Float)] = [("as it is", .clear, 0), ("black 10%", .black, 0.1), ("black 25%", .black, 0.25), ("black 50%", .black, 0.5), ("white 50%", .white, 0.5), ("9428E8 50%", colour(0x9428E8), 0.5)]
        for (y, base) in bases.enumerated() {
            for (x, shade) in shades.enumerated() {
                let tile = CALayer(), over = CALayer()
                tile.frame = CGRect(x: x * 40, y: y * 30, width: 40, height: 30); tile.backgroundColor = colour(base).cgColor
                over.frame = tile.bounds; over.backgroundColor = shade.1.cgColor; over.opacity = shade.2
                tile.addSublayer(over); board.layer.addSublayer(tile)
            }
        }
        board.layer.zPosition = 95_000
        glass.addSubview(board)
        for (name, space) in [("sRGB", CGColorSpace.sRGB), ("P3", CGColorSpace.displayP3), ("2020", CGColorSpace.itur_2020), ("linear sRGB", CGColorSpace.linearSRGB)] {
            let context = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.translateBy(x: 0, y: 200); context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            board.drawHierarchy(in: board.bounds, afterScreenUpdates: true)
            UIGraphicsPopContext()
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            for y in bases.indices {
                say("MIX \(name) \(String(format: "%06X", bases[y])) " + shades.indices.map { x in let at = (y * 30 + 15) * 1280 + (x * 40 + 20) * 4; return "\(bytes[at]),\(bytes[at + 1]),\(bytes[at + 2])" }.joined(separator: " "))
            }
        }
        board.removeFromSuperview()
        say("screen \(glass.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond) Hz, gamut \(UIScreen.main.traitCollection.displayGamut.rawValue), scale \(UIScreen.main.scale)")
    }

    /// Three ways for a colour to reach the phones, timed to when the main thread is free again.
    private func routes() async {
        guard let studio, let css = studio.pick.flatMap(studio.css), let rgba = CmsRGBA(css: css), case .colour(let name) = studio.pick else { return say("pick a colour first") }
        func time(_ what: String, _ step: (Int) async -> Void) async {
            var all: [Double] = []
            for index in 0..<12 {
                let start = CACurrentMediaTime()
                await step(index)
                CATransaction.flush()
                await withCheckedContinuation { done in DispatchQueue.main.async { DispatchQueue.main.async { done.resume() } } }
                all.append((CACurrentMediaTime() - start) * 1000)
                try? await Task.sleep(for: .milliseconds(60))
            }
            let s = all.sorted()
            say(String(format: "   %@: %.0f ms, worst %.0f", what, s[s.count / 2], s.last ?? 0))
        }
        func config(_ step: Int) async -> CmsPortalThemeConfig? {
            var colour = SiteColour(rgba), site = workspace.editor.document
            colour.hue = (colour.hue + Double(step) * 6 + 3).truncatingRemainder(dividingBy: 360)
            site.recolour(name, to: colour.rgba.css)
            return await SiteThemeStudio.config(site.themeJSON)
        }
        let runtimes = workspace.phones.compactMap(\.places.runtime)
        await time("the theme read, off the main thread") { _ = await config($0) }
        await time("the theme put on every phone") { step in let next = await config(step); for runtime in runtimes { runtime.useTheme(next) } }
        await time("the theme put on one phone") { step in let next = await config(step); runtimes.first?.useTheme(next) }
        await time("the whole site put on every phone") { step in
            var colour = SiteColour(rgba)
            colour.hue = (colour.hue + Double(step) * 6 + 3).truncatingRemainder(dividingBy: 360)
            studio.paint(colour.rgba.css)
            await workspace.drawn()
        }
        workspace.editor.undo()
        await time("only the editor's own screen") { studio.under = $0 % 2 == 0 ? "accent" : nil }
    }

    private func state() -> String {
        guard let studio else { return "no studio" }
        let pick = studio.pick.map { "\($0) \(studio.title(of: $0)) \(studio.css(of: $0) ?? "-")" } ?? "nothing"
        let seen = studio.pick.flatMap { studio.find(studio.ids(of: $0), .both) }
        return "picked \(pick); behind \(studio.behind); reach \(studio.reach); \(studio.pick.map { pick -> String in switch pick { case .item(let id), .colour(let id), .font(let id): return SiteThemeRows(studio).reach(of: id) } } ?? "")"
            + "\n   seen \(seen?.pieces.count ?? 0) times on \(seen.flatMap { workspace.page($0.phone.pageId)?.title } ?? "no phone"); under \(studio.under ?? "-"); missed \(studio.missed != nil); dark \(studio.isDark)"
            + "\n   changes \(studio.changes.map(\.sentence)); draft \(workspace.editor.saveState); undo \(workspace.editor.undoName ?? "-")"
    }

    /// The app with its phones over it, as they stand, and what is up over it.
    private func shot(_ name: String) {
        guard let app else { return say("no window") }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        func save(_ image: UIImage, _ name: String) { try? image.pngData()?.write(to: URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("\(name).png")) }
        save(UIGraphicsImageRenderer(bounds: app.bounds, format: format).image { context in
            app.drawHierarchy(in: app.bounds, afterScreenUpdates: true)
            for window in windows.sorted(by: { $0.windowLevel < $1.windowLevel }) where window !== app && window.bounds.width > 1 {
                context.cgContext.saveGState()
                let visible = (window.layer.mask?.frame).map { $0.applying(window.transform.translatedBy(x: -window.bounds.midX, y: -window.bounds.midY)).offsetBy(dx: window.center.x, dy: window.center.y) } ?? window.frame
                UIBezierPath(roundedRect: visible, cornerRadius: window.layer.mask == nil ? window.layer.cornerRadius * window.transform.a : 0).addClip()
                window.drawHierarchy(in: window.frame, afterScreenUpdates: true)
                context.cgContext.restoreGState()
            }
        }, name)
        // On a Mac a sheet has a window of its own.
        var up = app.rootViewController?.presentedViewController, count = 0
        while let sheet = up {
            count += 1
            if let view = sheet.view, view.window !== app { save(UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: true) }, "\(name)-sheet\(count == 1 ? "" : "\(count)")") }
            up = sheet.presentedViewController
        }
    }
}
