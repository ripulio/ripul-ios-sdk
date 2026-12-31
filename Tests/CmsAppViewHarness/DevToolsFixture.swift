import SwiftUI
import WebKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulDevTools
@testable import RipulSites

func say(_ text: String) { print(text) }

/// The scratch site as an app's dev build has it: the developer tools' card on its Settings page. The
/// site it saves to is in this app's memory, and its Ripul sign-in page lets anyone in.
struct DevToolsFixture: View {
    @State private var server: MemoryServer?

    var body: some View {
        if let server {
            CmsAppView(cmsId: CmsAppViewHost.cmsId, clientConfig: Self.client, visitorSiteKey: CmsAppViewHost.key,
                       initialPageSlug: CmsAppViewHost.page)
                .modifier(SiteDeveloperTools(tools: DevTools(cmsId: CmsAppViewHost.cmsId, settingsPage: "settings", account: Self.account, server: server)))
        } else {
            ProgressView().task {
                guard let url = URL(string: RipulDomain.demoURL),
                      let config = await SiteKeyValidator.validate(siteKey: CmsAppViewHost.key, baseURL: url, origin: nil).configJSON,
                      var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return }
                site["id"] = .string(CmsAppViewHost.cmsId)
                site["name"] = .string("Scratch")
                site["updatedAt"] = .string("2026-12-22T00:00:00.000Z")
                var document = SiteDocument(json: site)
                Self.pinHeader(on: "home", of: &document)
                Self.addChoices(on: "settings", of: &document)
                if CommandLine.arguments.contains("--jobs") { Self.addJobs(on: "settings", of: &document) }
                if CommandLine.arguments.contains("--designs") { Self.addDesigns(on: "settings", of: &document) }
                if CommandLine.arguments.contains("--themed") { Self.nameColours(of: &document) }
                if CommandLine.arguments.contains("--forms") { Self.addForms(on: "settings", of: &document) }
                server = MemoryServer(live: document, visitorKey: "")
            }
        }
    }

    /// Colours by name, for the theme editor to have something to follow.
    static func nameColours(of site: inout SiteDocument) {
        guard let theme = try? SiteJSON.decode(Data(#"""
              {"primitives":{"plum":"#6F2D80","ink":"#2B2140","leaf":"#1E7A46","white":"#FFFFFF","mist":"#EFEAF4"},
               "palette":{"primary":"plum","text":"ink","mutedText":"text","background":"mist","paper":"white","accent":"leaf"},
               "semantic":{"inviteNote":{"light":"mutedText","size":15,"weight":"medium"},"inviteTitle":{"light":"accent","size":20,"weight":"bold"}},"components":{"tabBar.selected":"accent"},
               "typography":{"fontFamily":"Avenir Next, sans-serif"}}
              """#.utf8)) else { return }
        site.set(["theme"], to: theme)
        // A text with a name of its own, as WAC Next's have.
        if let home = site.page(slug: "home"), let id = home.string("id"), let blocks = home["blocks"]?.setting(["items", 3, "props", "root", "children", 1, "color"], to: .string("color.inviteNote")) { _ = site.setPage(id, ["blocks"], to: blocks) }
    }

    /// Home as WAC Next's is: a header its cards scroll up over, which the page draws in layers, with
    /// its greeting in a layout of its own. Then words kept each in another way.
    private static func pinHeader(on slug: String, of site: inout SiteDocument) {
        guard let id = site.page(slug: slug)?.string("id"),
              let made = try? SiteJSON.decode(Data(#"""
              {"layout":"list","items":[
                {"id":"pinned_header","slug":"pinned_header","type":"cards","name":"Pinned header","frame":{"pin":"behind","bleed":true,"overlap":44,"pinKeep":0,"pinCover":"sheet"},
                 "props":{"display":"stack","items":[{"card":{"id":"hello","eyebrow":"{today|EEEE}","value":"Good {timeOfDay}",
                   "layout":{"kind":"stack","gap":"sm","minHeight":107,"children":[{"kind":"text","id":"date","style":"subheadline","text":"{today|EEEE}"},{"kind":"text","id":"greeting","style":"largeTitle","text":"Good {timeOfDay}"}]}}}]}},
                {"id":"pinned_cards","slug":"pinned_cards","type":"cards","name":"Pinned cards",
                 "props":{"display":"stack","items":[{"card":{"id":"first","title":"First card","body":"Under the header"}},{"card":{"id":"second","title":"Second card"}},
                    {"card":{"id":"link","title":"Open shift detail","tap":{"open":{"page":"shift-detail"}}}}]}},
                {"id":"strip","slug":"strip","type":"kpiStrip","name":"Figures","props":{"items":[{"label":"Worked","value":"12h"},{"label":"Earned","value":"£140"}]}},
                {"id":"invite","slug":"invite","type":"layout","name":"Invite","props":{"root":{"kind":"stack","gap":"xs","children":[{"kind":"text","id":"headline","style":"headline","text":"Invite a friend"},{"kind":"text","id":"detail","text":"Both of you get a month"}]}}},
                {"id":"more","slug":"more","type":"linkList","name":"More","props":{"items":[{"label":"Support articles","description":"Answers to most things","targetPageSlug":"shift-detail"}]}}]}
              """#.utf8)) else { return }
        _ = site.setPage(id, ["blocks"], to: made)
        _ = site.setPage(id, ["titleDisplay"], to: .string("hidden"))
    }

    /// Cards to tap one after another, on a page that scrolls its blocks itself: one with no pinned header.
    private static func addChoices(on slug: String, of site: inout SiteDocument) {
        guard let id = site.page(slug: slug)?.string("id"),
              let made = try? SiteJSON.decode(Data(#"""
              {"id":"choices","slug":"choices","type":"cards","name":"Choices","props":{"display":"stack","items":[
                {"card":{"id":"timing","title":"Shift timing","body":"How a shift is rounded"}},{"card":{"id":"alerts","title":"Reminders","body":"When to clock in"}}]}}
              """#.utf8)).objectValue else { return }
        site.insert(made, in: SitePlace(pageId: id), at: 1)
    }

    /// A card for each row of a list, whose rows are made up here (`JobTotals`).
    private static func addJobs(on slug: String, of site: inout SiteDocument) {
        guard let id = site.page(slug: slug)?.string("id"),
              let made = try? SiteJSON.decode(Data(#"""
              {"id":"jobs","slug":"jobs","type":"cards","name":"Jobs","props":{"display":"stack","items":[{"rows":{"query":"my_job_totals","key":"id","card":{"title":"{name}","body":"{role_label}"}}}]}}
              """#.utf8)).objectValue else { return }
        addList(to: &site)
        site.insert(made, in: SitePlace(pageId: id), at: 1)
    }

    private static func addList(to site: inout SiteDocument) {
        site.set(["queries"], to: .array((site.json["queries"]?.arrayValue ?? []) + [.object(["id": .string("q_jobs"), "slug": .string("my_job_totals"), "name": .string("my job totals")])]))
    }

    /// The same rows with a design for each kind, whose texts are there for some of them only. Then a card that isn't there now.
    private static func addDesigns(on slug: String, of site: inout SiteDocument) {
        guard let id = site.page(slug: slug)?.string("id"),
              let made = try? SiteJSON.decode(Data(#"""
              {"id":"designs","slug":"designs","type":"cards","name":"Jobs by kind","props":{"display":"stack","items":[{"rows":{"query":"my_job_totals","key":"id","cardsBy":{"column":"status","cards":{
                "active":{"title":"{name}","layout":{"kind":"stack","gap":"xs","children":[{"kind":"text","style":"headline","text":"{name}"},
                  {"kind":"badge","text":"Overtime rules added","when":{"column":"has_rules","equals":true}},{"kind":"text","style":"footnote","text":"No overtime rules","when":{"column":"has_rules","equals":false}}]}},
                "archived":{"title":"{name}","body":"Archived"}}}}},
                {"card":{"id":"tax","title":"Tax year ended","body":"See what changed","query":"my_job_totals","when":{"column":"tax_ended","equals":true}}}]}}
              """#.utf8)).objectValue else { return }
        addList(to: &site)
        site.insert(made, in: SitePlace(pageId: id), at: 1)
    }

    /// Two cards that each open a form filled in from them: one as a page, laid out in cards as WAC's are, and one as a sheet.
    private static func addForms(on slug: String, of site: inout SiteDocument) {
        guard let id = site.page(slug: slug)?.string("id"), let made = try? SiteJSON.decode(Data(#"""
              {"id":"forms","slug":"forms","type":"cards","name":"Forms","props":{"display":"stack","items":[
                {"card":{"id":"job","title":"Change my job","tap":{"open":{"form":{"mutationSlug":"edit_job","values":{"name":"Tesco","kind":"part"}}}}}},
                {"card":{"id":"note","title":"Write a note","tap":{"open":{"form":{"mutationSlug":"add_note"}}}}}]}}
              """#.utf8)).objectValue, let forms = try? SiteJSON.decode(Data(#"""
              [{"id":"m_job","slug":"edit_job","name":"Change a job","sql":"select 1","action":{"enabled":true,"operation":"update","inputs":[
                  {"name":"name","label":"Workplace","type":"string","required":true},
                  {"name":"kind","label":"Job type","type":"string","choiceStyle":"inline","options":{"strict":true,"choices":[{"value":"full","label":"Full-time"},{"value":"part","label":"Part-time"}]}},
                  {"name":"hours","label":"Hours a week","type":"integer","showWhen":{"input":"kind","in":["full"]}},
                  {"name":"rate","label":"Hourly rate","type":"float","prefix":"£","description":"Before tax"}],
                "form":{"title":"{name}","style":"cards","presentation":"page","sections":[{"items":["name"]},{"items":["kind","hours"]},{"heading":"Your pay","items":["rate"]}]}}},
               {"id":"m_note","slug":"add_note","name":"A note","sql":"select 1","action":{"enabled":true,"operation":"insert","inputs":[{"name":"note","label":"Your note","type":"string"}],
                "form":{"title":"Write a note","presentation":"sheet","sections":[{"items":["note"]}]}}}]
              """#.utf8)).arrayValue else { return }
        site.set(["mutations"], to: .array((site.json["mutations"]?.arrayValue ?? []) + forms))
        site.insert(made, in: SitePlace(pageId: id), at: 1)
    }

    private static let client: CmsClientConfig = {
        var config = CmsClientConfig(getToken: { nil })
        let session = URLSessionConfiguration.default
        session.protocolClasses = [JobTotals.self] + (session.protocolClasses ?? [])
        config.urlSession = URLSession(configuration: session)
        return config
    }()

    /// Answers as Ripul's own sign-in page does, for whoever taps its button.
    private static var account: DevAccount {
        UserDefaults.standard.removeObject(forKey: "ripul.devTools.wasSignedIn")
        return DevAccount { page, url in
            page.loadHTMLString("""
            <meta name="viewport" content="width=device-width"><button style="font-size:24px;margin:80px 40px" onclick="enter()">Let me in</button><script>
            window.Clerk = { loaded: true, session: null, user: { firstName: 'Tester' }, signOut: async () => { window.Clerk.session = null } };
            function enter() { window.Clerk.session = { getToken: async () => 'token' }; webkit.messageHandlers.signInComplete.postMessage({ signedIn: true }); }
            </script>
            """, baseURL: url)
        }
    }
}

/// Answers one list, and leaves everything else to the network.
private final class JobTotals: URLProtocol {
    /// With a kind and a yes or no of its own for each, where a design asks for them.
    private static var rows: [[String: Any]] {
        guard CommandLine.arguments.contains("--designs") else { return totals }
        return totals.enumerated().map { index, row in row.merging(["status": "active", "has_rules": index == 1]) { $1 } }
    }

    private static let totals: [[String: Any]] = [
        ["id": 101, "user_id": "u_1", "name": "KFC", "color": "#C2410C", "role_label": "Team Member", "shifts": 12, "hours": 96.5, "pay": 1103.2, "last_shift": "2026-12-27T17:30:00"],
        ["id": 102, "user_id": "u_1", "name": "Harbour Café", "color": "#0F766E", "role_label": "Barista", "shifts": 4, "hours": 31, "pay": 412, "last_shift": "2026-12-20T09:00:00"],
    ]

    override class func canInit(with request: URLRequest) -> Bool { request.url?.path.contains("/queries/my_job_totals/") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let body = try? JSONSerialization.data(withJSONObject: ["ok": true, "rows": Self.rows] as [String: Any]),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
