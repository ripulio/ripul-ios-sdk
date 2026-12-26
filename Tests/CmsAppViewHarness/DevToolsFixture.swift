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
            CmsAppView(cmsId: CmsAppViewHost.cmsId, clientConfig: CmsClientConfig(getToken: { nil }), visitorSiteKey: CmsAppViewHost.key,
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
                if CommandLine.arguments.contains("--themed") { Self.nameColours(of: &document) }
                server = MemoryServer(live: document, visitorKey: "")
            }
        }
    }

    /// Colours by name, for the theme editor to have something to follow.
    private static func nameColours(of site: inout SiteDocument) {
        guard let theme = try? SiteJSON.decode(Data(#"""
              {"primitives":{"plum":"#6F2D80","ink":"#2B2140","leaf":"#1E7A46","white":"#FFFFFF","mist":"#EFEAF4"},
               "palette":{"primary":"plum","text":"ink","background":"mist","paper":"white","accent":"leaf"},
               "components":{"tabBar.selected":"accent"}}
              """#.utf8)) else { return }
        site.set(["theme"], to: theme)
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
