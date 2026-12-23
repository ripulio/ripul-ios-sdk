import Foundation
import RipulAgent

/// A website whose people have accounts of their own to sign in with: the site's, or that of one that
/// shows its pages. WAC Next's app has none, and the website that shows the same pages does.
struct SiteDoor: Identifiable, Equatable, Sendable {
    let siteKeyId: String
    /// The site key's publishable key.
    let key: String
    /// The site whose server side reads and changes things for whoever is signed in there.
    let cmsId: String
    let name: String
    /// Where its website is.
    let address: URL?
    let form: CmsAccountSignInForm
    var id: String { siteKeyId }

    /// Every one a site can be looked at through, its own first.
    static func all(of site: SiteSummary, among sites: [SiteSummary], keys: [CmsSiteKeySummary]) -> [SiteDoor] {
        let shown = [site] + sites.filter { $0.showsPagesOf == site.id }
        return shown.flatMap { site in
            keys.filter { $0.cmsDefinitionId == site.id && $0.enabled != false }.compactMap { key in
                guard let form = key.accountSignIn, let publishable = key.publishableKey else { return nil }
                let host = key.customDomains?.first ?? key.slug.map { "\($0).\(RipulDomain.rootDomain)" }
                return SiteDoor(siteKeyId: key.id, key: publishable, cmsId: site.id, name: key.customDomains?.first ?? key.name ?? site.name, address: host.flatMap(address), form: form)
            }
        }
    }

    private static func address(_ host: String) -> URL? { URL(string: (host.hasPrefix("localhost") ? "http://" : "https://") + host) }
}
