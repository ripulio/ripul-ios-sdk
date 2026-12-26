import Foundation
import RipulCmsUI

/// A site about to be deleted: what goes with it, and what stands in the way.
struct SiteRemoval: Identifiable, Equatable {
    let site: SiteSummary
    /// Where people open it. Each shows nothing once the site is gone. Nil: that couldn't be looked up.
    let addresses: [String]?
    /// The sites that show its pages, which the server doesn't leave without any.
    let shownBy: [String]
    var id: String { site.id }

    init(of site: SiteSummary, among sites: [SiteSummary], keys: [CmsSiteKeySummary]?) {
        self.site = site
        addresses = keys?.filter { $0.cmsDefinitionId == site.id && $0.enabled != false }
            .compactMap { $0.customDomains?.first ?? $0.slug.map { "\($0).\(RipulDomain.rootDomain)" } }
        shownBy = sites.filter { $0.showsPagesOf == site.id }.map(\.name)
    }

    var canGo: Bool { shownBy.isEmpty }
    /// One that people may be using goes only by its name, typed.
    var asksForItsName: Bool { canGo && addresses != [] }

    func isAgreed(_ typed: String) -> Bool {
        canGo && (!asksForItsName || typed.trimmingCharacters(in: .whitespaces).localizedCaseInsensitiveCompare(site.name.trimmingCharacters(in: .whitespaces)) == .orderedSame)
    }

    var question: String { canGo ? "Delete “\(site.name)”?" : "“\(site.name)” has to stay" }

    /// All there is to say as it is asked about.
    var words: String { [warning, canGo ? contents : nil, asksForItsName ? "To delete it, type its name." : nil].compactMap { $0 }.joined(separator: "\n\n") }

    /// What it is, for whoever is about to lose it.
    var contents: String {
        func some(_ count: Int, _ word: String) -> String? { count == 0 ? nil : count == 1 ? "1 \(word)" : "\(count) \(word)s" }
        let things = [some(site.pageCount, "page"), some(site.draftCount, "draft")].compactMap { $0 }
        let what = things.isEmpty ? "It has no pages. It" : "\(things.formatted(.list(type: .and))) \(site.pageCount + site.draftCount == 1 ? "goes" : "go") with it, and"
        return "\(what) can't be brought back here. Pictures kept with it stay on the server."
    }

    /// Who would notice.
    var warning: String? {
        guard canGo else {
            return "\(shownBy.formatted(.list(type: .and))) \(shownBy.count == 1 ? "shows" : "show") its pages. Delete \(shownBy.count == 1 ? "that one" : "those") first."
        }
        guard let addresses else { return "Ripul couldn't check whether it has an address people open it at." }
        return addresses.isEmpty ? nil : "People open it at \(addresses.formatted(.list(type: .and))). Nothing will be there any more."
    }
}
