#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulCmsUI
import RipulAgentCore
import RipulSites

/// What the card opens, and what it leaves running in the app: an editor, until it is stopped.
@MainActor
final class DevTools: ObservableObject {
    let cmsId: String
    let settingsPage: String
    let overlay = CmsSiteOverlay()
    let account: DevAccount

    @Published var isOpen = false
    /// The site is being fetched for editing.
    @Published private(set) var isStarting = false
    @Published var problem: String?
    /// Work on the site nobody has published, newest first.
    @Published private(set) var drafts: [SiteDraft] = []
    private var editing: SiteAppEditing?
    private let server: SiteServer

    init(cmsId: String, settingsPage: String, account given: DevAccount? = nil, server: SiteServer? = nil) {
        let account = given ?? DevAccount()
        self.cmsId = cmsId
        self.settingsPage = settingsPage
        self.account = account
        self.server = server ?? SitesClient(config: CmsClientConfig(getToken: { await account.token() }), freshToken: { await account.token(isFresh: true) })
        overlay.actions[DevToolsCard.action] = { [weak self] in self?.isOpen = true }
        showCard()
    }

    /// Edit the site in the app, from here or on from a draft.
    func edit(_ draft: SiteDraft? = nil) {
        guard !isStarting else { return }
        isStarting = true
        problem = nil
        let next = SiteAppEditing(app: overlay, siteId: cmsId, server: server) { [weak self] published in
            self?.editing = nil
            self?.showCard(over: published)
        }
        Task {
            defer { isStarting = false }
            do {
                try await next.begin(with: draft, isShown: false)
                editing = next
                // The bar comes once the tools are out of the way: a tap on the page before then is lost.
                if isOpen { isOpen = false } else { closed() }
            } catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }

    /// The tools' page has gone.
    func closed() { editing?.show() }

    func stopEditing() { editing?.end() }

    func findDrafts() async {
        guard case .signedIn = account.state else { drafts = []; return }
        drafts = ((try? await server.drafts(of: cmsId)) ?? []).filter { !$0.isPublished }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    /// The live site with the card on it. What was just `published` from here is newer than the copy the
    /// app holds, so it stands in for that one until the app has fetched the next.
    private func showCard(over published: CmsSiteSnapshot? = nil) {
        var before: String?
        overlay.redraw = { [settingsPage] live in
            if before == nil { before = live.digest }
            let site = before == live.digest ? published ?? live : live
            return DevToolsCard.added(to: site, page: settingsPage)
        }
    }
}
#endif
