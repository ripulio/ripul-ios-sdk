#if os(iOS)
import SwiftUI
import RipulCmsCore

/// What a list beside a Mac's desk lists, with a button to add one and a box to find one in, over the list and there while
/// it scrolls: Ripul's `site_list_head` page.
struct SiteListHead: View {
    struct Adding { let words: String; var name = ""; let act: () -> Void }
    struct Finding { let hint: String; let name: String; let words: Binding<String> }

    let title: String
    var adding: Adding?
    var finding: Finding?

    var body: some View {
        SitesPage(slug: "site_list_head", rows: ["host:site_list_head": [[
            "title": .string(title), "adds": .string(adding?.words ?? ""), "finds": .string(finding?.hint ?? ""), "canFind": SiteSettingsRows.yes(finding != nil),
            "q": .string(finding?.words.wrappedValue ?? ""), "testId": .string(adding?.name ?? finding?.name ?? ""),
        ]]], within: EdgeInsets(top: 12, leading: 16, bottom: 0, trailing: 16)) { name, said in
            switch name {
            case "list.add": adding?.act()
            case "list.find": finding?.words.wrappedValue = said.string("q") ?? ""
            default: break
            }
        }
    }
}

extension View {
    /// Under its heading on a Mac. An iPhone's list is in a sheet, whose bar says what it is and adds to it.
    func siteList(_ title: String, adding: SiteListHead.Adding? = nil, finding: SiteListHead.Finding? = nil) -> some View {
        #if targetEnvironment(macCatalyst)
        VStack(spacing: 0) {
            SiteListHead(title: title, adding: adding, finding: finding)
            clipped()
        }
        #else
        self
        #endif
    }
}
#endif
