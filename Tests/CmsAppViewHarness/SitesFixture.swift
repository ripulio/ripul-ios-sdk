import SwiftUI
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// The Sites section on the scratch site, saved to this app's memory, with a website its people sign in at
/// (`PretendWebsite`).
struct SitesFixture: View {
    @State private var server: MemoryServer?
    @State private var fills = false
    @State private var tab = "sites"

    private var config: CmsClientConfig {
        var config = CmsClientConfig(getToken: { "admin" }, userEmail: "admin@example.invalid", origin: RipulDomain.demoURL)
        config.urlSession = PretendWebsite.session
        return config
    }

    var body: some View {
        if let server {
            // Over the app's tabs, and under its bar, as in Ripul.
            TabView(selection: $tab) {
                RipulSitesView(clientConfig: config, fillsScreen: $fills, server: server, openSidebar: {})
                    // As Ripul's shell tells each of its screens.
                    .environment(\.screenIsShown, tab == "sites")
                    .toolbar(fills ? .hidden : .automatic, for: .tabBar)
                    .tabItem { Label("Sites", systemImage: "rectangle.3.group") }
                    .tag("sites")
                Elsewhere(server: server).tabItem { Label("Elsewhere", systemImage: "ellipsis") }.tag("elsewhere")
            }
            .modifier(OwnBar())
            .ripulFloatingSitePhone(allowed: true) { tab = "sites" }
            .overlay(alignment: .topLeading) { if CommandLine.arguments.contains("--count") { Counts() } }
        } else {
            ProgressView().task {
                PretendWebsite.kept = nil
                PretendPage.serve()
                // `--as-left`: what this device remembers of the sites is kept from the last test.
                if !CommandLine.arguments.contains("--as-left") {
                    UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("ripul.sites.") || $0.hasPrefix("ripul.floatedSite") || $0 == "sites.layout" }.forEach(UserDefaults.standard.removeObject(forKey:))
                }
                await Task.detached { CmsKeychainAccountSessionStore.forgetAll() }.value
                guard let url = URL(string: RipulDomain.demoURL),
                      let config = await SiteKeyValidator.validate(siteKey: CmsAppViewHost.key, baseURL: url, origin: nil).configJSON,
                      var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return }
                site["id"] = .string(CmsAppViewHost.cmsId)
                site["name"] = .string("Scratch")
                site["updatedAt"] = .string("2026-12-23T00:00:00.000Z")
                // A card for each row of a query that only somebody signed in may read.
                site["queries"] = .array((site["queries"]?.arrayValue ?? []) + [.object(["id": .string("q_mine"), "slug": .string("mine"), "name": .string("Mine"), "sql": .string("select 1")])])
                var document = SiteDocument(json: site)
                // `--starts-light`: light whatever the device is, until somebody says otherwise on it.
                if CommandLine.arguments.contains("--starts-light") {
                    document.set(["theme", "mode"], to: .string("light"))
                    document.set(["theme", "modeViewerChoice"], to: .bool(true))
                }
                if let home = document.page(slug: "home")?.string("id"), let mine = try? SiteJSON.decode(Data(#"""
                    {"id":"mine","slug":"mine","type":"cards","name":"Mine","props":{"display":"stack","items":[{"rows":{"query":"mine","key":"id","card":{"title":"{name}"}}}]}}
                    """#.utf8)).objectValue { document.insert(mine, in: SitePlace(pageId: home), at: 0) }
                // `--together`: at the head of the home page, a count kept on the server and a button that adds to it, another that
                // only changes the card, and a box to type in; and further down, two more cards. Each phone has its own.
                if CommandLine.arguments.contains("--together") {
                    document.set(["queries"], to: .array((document.json["queries"]?.arrayValue ?? []) + [.object(["id": .string("q_presses"), "slug": .string("presses"), "name": .string("Presses"), "sql": .string("select 1")])]))
                    document.set(["mutations"], to: .array((document.json["mutations"]?.arrayValue ?? []) + [.object(["id": .string("m_press"), "slug": .string("press"), "name": .string("Press"), "sql": .string("select 1"), "invalidateQueries": .array([.string("presses")])])]))
                    if let home = document.page(slug: "home")?.string("id") {
                        for block in [#"{"id":"words","slug":"words","type":"textEntry","name":"Words","props":{"label":"Words","placeholder":"Type here"}}"#, #"""
                            {"id":"presses","slug":"presses_card","type":"cards","name":"Presses","props":{"display":"stack","items":[{"rows":{"query":"presses","key":"id",
                              "card":{"title":"Pressed {count}","buttons":[{"label":"Press","run":"press"},{"label":"Show more","show":"more"}],
                              "variants":[{"name":"more","title":"Shown more"}]}}}]}}
                            """#] {
                            if let block = try? SiteJSON.decode(Data(block.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: 0) }
                        }
                        // And two that are only seen further down.
                        let rows = document.page(slug: "home")?.object("blocks")?["items"]?.arrayValue?.firstIndex { $0.objectValue?.string("slug") == "text_12" }
                        if let rows, let block = try? SiteJSON.decode(Data(#"""
                            {"id":"below","slug":"below","type":"cards","name":"Below","props":{"display":"stack","items":[
                              {"card":{"id":"one","title":"Further down","buttons":[{"label":"Show the rest","show":"more"}],"variants":[{"name":"more","title":"All of it"}]}},
                              {"card":{"id":"two","title":"Further still","buttons":[{"label":"Open it","show":"more"}],"variants":[{"name":"more","title":"Opened"}]}}]}}
                            """#.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: rows) }
                    }
                }
                // `--ask`: at the head of the home page, a form that is one of its blocks.
                if CommandLine.arguments.contains("--ask"), let home = document.page(slug: "home")?.string("id"), let form = try? SiteJSON.decode(Data(#"""
                    {"id":"m_ask","slug":"ask_us","name":"Ask us","sql":"select 1","action":{"enabled":true,"operation":"insert","inputs":[{"name":"question","label":"Question","type":"string"},{"name":"reply","label":"Reply to","type":"string"}],
                      "form":{"submitLabel":"Send","sections":[{"title":"Anything at all","items":["question","reply"]}]}}}
                    """#.utf8)), let block = try? SiteJSON.decode(Data(#"{"id":"ask","slug":"ask","type":"recordForm","name":"Ask","props":{"mutationSlug":"ask_us","submitLabel":"Send"}}"#.utf8)).objectValue {
                    document.set(["mutations"], to: .array((document.json["mutations"]?.arrayValue ?? []) + [form]))
                    document.insert(block, in: SitePlace(pageId: home), at: 0)
                }
                // `--pressed`: on the home page, cards with buttons made in two ways, one of them on a card that is there on no day.
                if CommandLine.arguments.contains("--pressed"), let home = document.page(slug: "home")?.string("id"), let block = try? SiteJSON.decode(Data(#"""
                    {"id":"offers","slug":"offers","type":"cards","name":"Offers","props":{"display":"stack","items":[
                      {"card":{"id":"take","title":"An offer","buttons":[{"label":"Take it","look":"filled","show":"more"},{"label":"Not now","look":"outlined","show":"more"}],"variants":[{"name":"more","title":"Taken"}]}},
                      {"card":{"id":"winter","title":"Winter","until":"2020-01-01","layout":{"kind":"stack","children":[{"kind":"text","text":"Long gone"},
                        {"kind":"row","align":"center","background":"error","radius":"md","minHeight":44,"tap":{"show":"more"},"children":[{"kind":"text","text":"Only in winter","color":"onFill","style":"headline","align":"center","width":"fill"}]}]}}}]}}
                    """#.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: min(1, document.count(in: SitePlace(pageId: home)) ?? 0)) }
                // `--hub`: at the head of the home page, a block of cards as an account page has it, one of them for some days only.
                if CommandLine.arguments.contains("--hub"), let home = document.page(slug: "home")?.string("id"), let block = try? SiteJSON.decode(Data(#"""
                    {"id":"hub","slug":"hub","type":"cards","name":"Hub","props":{"display":"stack","items":[{"card":{"id":"jobs","title":"Jobs","body":"Manage your jobs"}},
                      {"card":{"id":"settings","title":"Settings","body":"Manage your account"}},{"card":{"id":"winter","title":"Winter","body":"Long gone","until":"2020-01-01"}},{"card":{"id":"papers","title":"Papers","body":"Keep them in one place"}}]}}
                    """#.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: 0) }
                // `--themed`: colours and fonts by name, for the theme editor to have something to list.
                if CommandLine.arguments.contains("--themed") { DevToolsFixture.nameColours(of: &document) }
                // `--outlined`: at the head of the home page, two blocks with names, and between them one that holds another.
                if CommandLine.arguments.contains("--outlined"), let home = document.page(slug: "home")?.string("id") {
                    for block in [#"{"id":"last","slug":"last_words","type":"text","name":"Last","props":{"text":"Words of the last"}}"#, #"""
                        {"id":"group","slug":"group","type":"section","name":"Group","props":{"title":"In a group"},"children":{"layout":"list","items":[
                          {"id":"inside","slug":"inside","type":"text","name":"Inside","props":{"text":"Words of the one inside"}}]}}
                        """#, #"{"id":"first","slug":"first_words","type":"text","name":"First","props":{"text":"Words of the first"}}"#] {
                        if let block = try? SiteJSON.decode(Data(block.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: 0) }
                    }
                }
                // `--opens`: on the home page, what a site opens over everything: a round button's menu, as long as WAC's; a picture;
                // a day's details; and a count down once something is saved.
                if CommandLine.arguments.contains("--opens"), let home = document.page(slug: "home")?.string("id") {
                    document.set(["queries"], to: .array((document.json["queries"]?.arrayValue ?? []) + [.object(["id": .string("q_days"), "slug": .string("days"), "name": .string("Days"), "sql": .string("select 1")])]))
                    document.set(["mutations"], to: .array((document.json["mutations"]?.arrayValue ?? []) + [.object(["id": .string("m_begin"), "slug": .string("press"), "name": .string("Begin"), "sql": .string("select 1"),
                                                                                                                     "action": .object(["enabled": .bool(true), "after": .object(["countdown": .number(4), "countdownText": .string("Get ready")])])])]))
                    if let form = try? SiteJSON.decode(Data(#"""
                        {"id":"m_shift","slug":"add_shift","name":"Add a shift","sql":"select 1","action":{"enabled":true,"operation":"insert","inputs":[
                          {"name":"title","label":"Title","type":"string"},{"name":"place","label":"Place","type":"string"},
                          {"name":"kind","label":"Kind","type":"string","choiceStyle":"list","choicePresentation":"fullScreen","options":{"choices":[{"value":"early","label":"Early"},{"value":"late","label":"Late"}]}},
                          {"name":"day","label":"Day","type":"date","picker":"floating","defaultOffset":{"value":0,"unit":"day"}},
                          {"name":"breaks","label":"Breaks","type":"list","addLabel":"Add a break","fields":[{"name":"note","label":"Note","type":"string"}]}],
                          "form":{"title":"Add a shift","submitLabel":"Save","presentation":"sheet","sections":[{"title":"What","items":["title","place","kind"]},{"title":"When","items":["day","breaks"]}]}}}
                        """#.utf8)) { document.set(["mutations"], to: .array((document.json["mutations"]?.arrayValue ?? []) + [form])) }
                    for asks in [#"{"id":"m_holiday","slug":"holiday","name":"Holiday","sql":"select 1","confirmTitle":"Book this holiday?","confirmMessage":"Your manager is told at once.","confirmLabel":"Book it","invalidateQueries":["mine"],"action":{"enabled":true}}"#,
                                 #"{"id":"m_refused","slug":"refused","name":"Multi-add","sql":"select 1","action":{"enabled":true}}"#] {
                        if let one = try? SiteJSON.decode(Data(asks.utf8)) { document.set(["mutations"], to: .array((document.json["mutations"]?.arrayValue ?? []) + [one])) }
                    }
                    for block in [#"""
                        {"id":"add","slug":"add","type":"actionButton","name":"Add","props":{"label":"Add","icon":"plus","placement":"floating","actionType":"navigatePage","targetPageSlug":"shifts","menu":{
                          "items":[{"label":"Add a shift","media":{"symbol":"clock"},"actionType":"mutation","mutationSlug":"add_shift"},{"label":"Sick day","media":{"symbol":"face.dashed"},"placeholder":true},
                            {"label":"Holiday","media":{"symbol":"sun.max"},"actionType":"mutation","mutationSlug":"holiday"},{"label":"Multi-add","media":{"symbol":"square.grid.2x2"},"actionType":"mutation","mutationSlug":"refused"},
                            {"label":"Bulk import","media":{"symbol":"square.and.arrow.down.on.square"},"placeholder":true},
                            {"label":"To the jobs","media":{"symbol":"briefcase"},"actionType":"navigatePage","pageSlug":"jobs"}],
                          "primary":{"label":"Add an entry","subtitle":"Worked or scheduled"}}}}
                        """#, #"""
                        {"id":"pictures","slug":"pictures","type":"gallery","name":"Pictures","props":{"items":[
                          {"src":"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAADwAAAAoCAIAAAAt2Q6oAAAAQklEQVR4nO3OAQkAIBAAMeOYyUyGNob3MFiArX3POOv7QDpMWlo6QFpaOkBaWjpAWlo6QFpaOkBaWjpAWlo6YGT6Ae4h48gA3wnmAAAAAElFTkSuQmCC","alt":"A green picture"},
                          {"src":"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAACgAAAA8CAIAAACb22+3AAAAOElEQVR4nO3NQQkAAAgEsItjOnMayxgiDPZfputExGKxWCwWi8VisVgsFovFYrFYLBaLxWLxp3gBuP3R9c1JVdcAAAAASUVORK5CYII=","alt":"An orange picture"}]}}
                        """#, #"""
                        {"id":"days","slug":"days_calendar","type":"simpleCalendar","name":"Days","props":{"view":"week","querySlug":"days","dateColumn":"date","onDayTap":"details",
                          "dayDetails":{"title":"On this day","row":{"title":"{name}"},"tiles":{"titleColumn":"name","iconColumn":"symbol"}}}}
                        """#, #"{"id":"begin","slug":"begin","type":"actionButton","name":"Begin","props":{"label":"Begin","actionType":"mutation","mutationSlug":"press"}}"#] {
                        if let block = try? SiteJSON.decode(Data(block.utf8)).objectValue { document.insert(block, in: SitePlace(pageId: home), at: 0) }
                    }
                }
                // One that nobody opens, for the list to be cleared of.
                let old = SiteDocument(json: ["id": .string("cms_old"), "name": .string("Old copy"), "updatedAt": .string("2026-10-31T00:00:00.000Z"), "pages": .array([])])
                // `--with-website`: and one that shows the site's pages, which goes with it.
                let web = SiteDocument(json: ["id": .string("cms_web"), "name": .string("Scratch · Web Portal"), "updatedAt": .string("2026-11-01T00:00:00.000Z"), "wrapper": .object(["baseCmsId": .string(CmsAppViewHost.cmsId)])])
                server = MemoryServer(live: document, others: CommandLine.arguments.contains("--with-website") ? [old, web] : [old], visitorKey: CmsAppViewHost.key)
            }
        }
    }
}

/// `--count`: each second, how long the app was busy at a time, and what the phones were made to do.
private struct Counts: View {
    @MainActor private static let work = Work()

    var body: some View {
        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
            .onAppear { Self.work.start() }
            .task { await Self.sweep.run() }
    }

    @MainActor private static let sweep = Sweep()

    /// Once four phones stand side by side, the row is moved from end to end as a finger would, a frame at a time, with nobody
    /// at the app from outside.
    @MainActor
    private final class Sweep: NSObject {
        private var link: CADisplayLink?
        private weak var row: UIScrollView?
        private var began: CFTimeInterval = 0

        func run() async {
            while row == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                row = find(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
            }
            try? await Task.sleep(for: .seconds(6))
            guard let row else { return }
            Foundation.NSLog("[SITETRY] sweep begins, %.0f wide of %.0f", row.bounds.width, row.contentSize.width)
            began = CACurrentMediaTime()
            link = CADisplayLink(target: self, selector: #selector(move))
            link?.add(to: .main, forMode: .common)
        }

        private func find(_ view: UIView?) -> UIScrollView? {
            guard let view, !view.isHidden else { return nil }
            if let scroll = view as? UIScrollView, scroll.contentSize.width > max(760, scroll.bounds.width * 1.6), scroll.bounds.height > 300 { return scroll }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }

        @objc private func move() {
            let time = CACurrentMediaTime() - began
            guard let row, time < 8 else {
                link?.invalidate()
                Foundation.NSLog("[SITETRY] sweep ends")
                return
            }
            // There and back in two seconds.
            let far = abs((time / 2).truncatingRemainder(dividingBy: 1) * 2 - 1), eased = far * far * (3 - 2 * far)
            row.setContentOffset(CGPoint(x: (row.contentSize.width - row.bounds.width) * eased, y: row.contentOffset.y), animated: false)
        }
    }

    /// Each turn of the main run loop, from waking to waiting again: one longer than a frame is a frame that came late.
    @MainActor
    private final class Work {
        private var observer: CFRunLoopObserver?
        private var woke: CFTimeInterval = 0, second: CFTimeInterval = 0
        private var turns = 0, long = 0, busy: CFTimeInterval = 0, worst: CFTimeInterval = 0

        func start() {
            guard observer == nil else { return }
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { [weak self] _, activity in
                MainActor.assumeIsolated { self?.saw(activity) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        private func saw(_ activity: CFRunLoopActivity) {
            let now = CACurrentMediaTime()
            if activity == .afterWaiting { woke = now }
            guard activity == .beforeWaiting, woke > 0 else { return }
            let took = now - woke
            (turns, busy, worst, woke) = (turns + 1, busy + took, max(worst, took), 0)
            if took > 0.025 { long += 1 }
            guard now - second >= 1 else { return }
            if turns > 8 { Foundation.NSLog("[SITETRY] second %.0f: busy %d ms in %d turns, %d late, worst %d ms, layouts %d, margins %d", now, Int(busy * 1000), turns, long, Int(worst * 1000), SiteCounts.layouts, SiteCounts.insets) }
            (second, turns, long, busy, worst, SiteCounts.layouts, SiteCounts.insets) = (now, 0, 0, 0, 0, 0, 0)
        }
    }
}

/// Another of the app's screens, for a phone to float over: a button that counts, and one that changes the site as an agent
/// in a chat would.
private struct Elsewhere: View {
    let server: MemoryServer
    @State private var presses = 0

    var body: some View {
        VStack(spacing: 24) {
            Button("Pressed \(presses)") { presses += 1 }.accessibilityIdentifier("Elsewhere.press")
            // As the device does at sunset, with the app on.
            Button("Turn Dark") { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.overrideUserInterfaceStyle = .dark }
            // As the website does when the same person signs in somewhere else.
            Button("End Their Sign-In") { PretendWebsite.kept = nil }
            Button("Change the Site") { Task { try? await server.change("Open shift detail", to: "Changed by an agent", in: CmsAppViewHost.cmsId) } }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.bottom, 30)
        .padding(.leading, 20)
    }
}

/// `--own-bar`: as Ripul has it on a phone, iOS's bar is put away and one of the app's stands in its place. It says
/// whether iOS's is still away, and how often it came back.
private struct OwnBar: ViewModifier {
    @State private var said = ""

    func body(content: Content) -> some View {
        if CommandLine.arguments.contains("--own-bar") {
            content
                .background { Watch(said: $said) }
                .overlay(alignment: .bottom) {
                    Text(verbatim: said).font(.footnote).padding(10).background(.thinMaterial, in: .capsule).padding(.bottom, 2) // theme-exempt: a test's own bar
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("OwnBar.said")
                }
        } else { content }
    }

    private struct Watch: UIViewRepresentable {
        @Binding var said: String

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                func find(_ controller: UIViewController?) -> UITabBarController? {
                    guard let controller else { return nil }
                    return controller as? UITabBarController ?? controller.children.lazy.compactMap(find).first
                }
                guard #available(iOS 18, *), let tabs = find(view.window?.rootViewController) else { said = "no tabs"; return }
                tabs.isTabBarHidden = true
                said = "iOS's bar is away"
                context.coordinator.count = 0
                context.coordinator.watch = tabs.observe(\.isTabBarHidden, options: [.old, .new]) { tabs, change in
                    guard change.oldValue != change.newValue else { return }
                    var by: [String] = []
                    for (index, line) in Thread.callStackSymbols.enumerated() where index > 2 && index < 30 {
                        let words = line.components(separatedBy: " ").filter { !$0.isEmpty }
                        by.append(words.count > 3 ? words[1] + ":" + words[3] : line)
                    }
                    let isHidden = tabs.isTabBarHidden
                    Foundation.NSLog("[SITETRY] hidden=%@ by %@", isHidden ? "yes" : "no", by.joined(separator: " | "))
                    if !tabs.isTabBarHidden { context.coordinator.count += 1 }
                    let words = tabs.isTabBarHidden ? "iOS's bar is away" : "iOS's bar came back"
                    DispatchQueue.main.async { said = words + ", \(context.coordinator.count)" }
                }
            }
            return view
        }
        func updateUIView(_ view: UIView, context: Context) {}
        func makeCoordinator() -> Coordinator { Coordinator() }
        final class Coordinator { var watch: NSKeyValueObservation?; var count = 0 }
    }
}

/// A website with one person: 07700 900000, and the code 123456. It answers as Ripul's server does for a
/// site whose people have accounts of their own; everything else asked goes on to the real server.
///
/// A second one, on a port of this simulator's own, signs in with Google alone, on its own page (`PretendPage`).
final class PretendWebsite: URLProtocol {
    static let key = "pk_pretend"
    /// The session it gave out, while it stands.
    nonisolated(unsafe) static var kept: String?
    /// How often anybody has pressed the button of `--together`, as the server counts it.
    nonisolated(unsafe) static var presses = 0
    nonisolated(unsafe) static var isBooked = false

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PretendWebsite.self]
        return URLSession(configuration: config)
    }()

    override class func canInit(with request: URLRequest) -> Bool {
        let path = request.url?.path ?? ""
        return path == "/admin/site-keys" || path.hasPrefix("/v1/portal/site-sign-in") || path == "/v1/site-key/me" || request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer rss_") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body) = answer()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func answer() -> (Int, String) {
        let path = request.url?.path ?? "", bearer = request.value(forHTTPHeaderField: "Authorization") ?? ""
        switch path {
        // `--own-page`: the site has one website, and that signs in on its own page alone, as WAC's does.
        case "/admin/site-keys" where CommandLine.arguments.contains("--own-page"):
            return (200, """
            {"siteKeys":[{"id":"sk_page","name":"Page","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["\(PretendPage.host)"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","providers":[{"id":"google"}],"fields":[]}}}]}
            """)
        case "/admin/site-keys":
            return (200, """
            {"siteKeys":[{"id":"sk_pretend","name":"Pretend","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["pretend.example"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","submitLabel":"Send code","providers":[{"id":"google"}],
                "fields":[{"name":"phone","label":"Mobile number","type":"tel","placeholder":"07700 900000","helperText":"We'll text you a code."}]}}},
             {"id":"sk_page","name":"Page","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["\(PretendPage.host)"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","providers":[{"id":"google"}],"fields":[]}}}]}
            """)
        case "/v1/site-key/me":
            guard bearer == "Bearer admin" || bearer == Self.kept.map({ "Bearer " + $0 }) else { return (401, #"{"error":"Signed out"}"#) }
            return (200, #"{"isMember":true,"role":"member"}"#)
        case "/v1/portal/site-sign-in/app/exchange":
            let asked = body()
            guard request.value(forHTTPHeaderField: "Origin") == "http://\(PretendPage.host)" else { return (403, #"{"error":"Sign in from the site itself."}"#) }
            guard bearer == "Bearer admin" else { return (403, #"{"error":"Sign in to Ripul with an account that can work on sites."}"#) }
            guard asked["code"] as? String == PretendPage.code, let verifier = asked["verifier"] as? String, CmsPKCE.challenge(for: verifier) == PretendPage.challenge else {
                return (400, #"{"error":"That sign-in could not be finished; please sign in again."}"#)
            }
            Self.kept = "rss_" + UUID().uuidString
            return (200, #"{"done":true,"token":"\#(Self.kept!)","expiresAt":"2099-01-01T00:00:00.000Z","sub":"pretend:7"}"#)
        case "/v1/portal/site-sign-in":
            guard request.httpMethod == "POST" else { Self.kept = nil; return (200, #"{"signedOut":true}"#) }
            guard request.value(forHTTPHeaderField: "Origin") == "https://pretend.example" else { return (403, #"{"error":"Sign in from the site itself."}"#) }
            let asked = body()
            func code(_ error: String?) -> String {
                """
                {\(error.map { "\"error\":\"\($0)\"," } ?? "")"flow":"\(UUID().uuidString)","prompt":{"message":"Enter the 6-digit code we sent to 07700 900000.","resendAfterSeconds":30,"submitLabel":"Sign in",
                  "field":{"name":"code","label":"Code","pattern":"^[0-9]{6}$","patternMessage":"The code has six digits."}}}
                """
            }
            if let answer = asked["answer"] as? String {
                guard answer == "123456" else { return (401, code("That code isn't right.")) }
                Self.kept = "rss_" + UUID().uuidString
                return (200, #"{"done":true,"token":"\#(Self.kept!)","expiresAt":"2099-01-01T00:00:00.000Z","sub":"pretend:7"}"#)
            }
            if asked["resend"] != nil { return (200, code(nil)) }
            guard ((asked["fields"] as? [String: String])?["phone"] ?? "").filter(\.isNumber) == "07700900000" else { return (400, #"{"error":"We don't know that number."}"#) }
            return (200, code(nil))
        default:
            // Asked as the person: only their session gets here.
            guard bearer == Self.kept.map({ "Bearer " + $0 }) else { return (401, #"{"error":"Signed out"}"#) }
            if path.hasSuffix("/queries/presses/run") { return (200, #"{"ok":true,"rows":[{"id":1,"count":\#(Self.presses)}],"schema":[{"name":"id","type":"number"},{"name":"count","type":"number"}]}"#) }
            if path.hasSuffix("/queries/days/run") {
                let today = Date().formatted(.iso8601.year().month().day())
                return (200, #"{"ok":true,"rows":[{"id":1,"name":"Early shift","symbol":"sunrise","date":"\#(today)"},{"id":2,"name":"Late shift","symbol":"moon","date":"\#(today)"}],"schema":[{"name":"id","type":"number"},{"name":"name","type":"string"},{"name":"symbol","type":"string"},{"name":"date","type":"date"}]}"#)
            }
            if path.hasSuffix("/mutations/refused/run") { return (422, #"{"ok":false,"error":"The rota is closed for that week."}"#) }
            if path.hasSuffix("/mutations/holiday/run") { Self.isBooked = true; return (200, #"{"ok":true,"affectedRows":1}"#) }
            if path.hasSuffix("/mutations/add_shift/run") { return (200, #"{"ok":true,"affectedRows":1}"#) }
            if path.hasSuffix("/mutations/press/run") { Self.presses += 1; return (200, #"{"ok":true,"affectedRows":1}"#) }
            guard path.hasSuffix("/queries/mine/run") else { return (200, #"{"ok":true,"rows":[],"schema":[]}"#) }
            return (200, #"{"ok":true,"rows":[{"id":1,"name":"Ada's own \#(Self.isBooked ? "holiday" : "shift")"}],"schema":[{"name":"id","type":"number"},{"name":"name","type":"string"}]}"#)
        }
    }

    private func body() -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var some = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&some, maxLength: some.count), count > 0 { data.append(contentsOf: some.prefix(count)) }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
