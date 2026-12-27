#if os(iOS)
import Combine
import RipulCmsUI

/// Whose eyes the phones are looked at through: those of whoever opened the site, or of somebody signed in
/// at one of its websites. Then every row is that person's and so is every change: it is the real app.
@MainActor
final class SiteShowing: ObservableObject {
    /// What the phones run the site with. A phone starts afresh with each.
    struct Run: Identifiable {
        let id: Int
        let feed: CmsSiteFeed
        let config: CmsClientConfig
    }

    @Published private(set) var run: Run
    /// The website somebody is signed in at.
    @Published private(set) var door: SiteDoor? { didSet { weigh() } }
    /// The websites a session is held for, whether or not the phones show it: there is a way out of each.
    @Published private(set) var held: Set<SiteDoor.ID> = []
    /// Being signed in or out, or the last sign-in looked for.
    @Published private(set) var isChanging = false
    /// The last sign-in has been looked for, so whether anybody is in is known.
    private var hasLooked = false { didSet { weigh() } }
    /// Nobody is in, and the phones ask who it is before anything else, as the app does. Not of somebody who has said
    /// that they only change the pages.
    @Published private(set) var asks = false
    /// Why the last try let nobody in, and whether one is being answered now.
    @Published private(set) var trouble: String?
    @Published private(set) var isAnswering = false
    private var skips = false { didSet { weigh() } }
    /// A website somebody asked to sign in at, in private or with this device's browser. Whatever holds the phones
    /// opens it: a phone on the desk is no place to open a page from.
    let wanted = PassthroughSubject<(door: SiteDoor, inPrivate: Bool), Never>()
    /// Why nobody is signed in any more, when that was not asked for.
    @Published var problem: String?
    let doors: [SiteDoor]

    /// What the phones show without anybody signed in.
    private let own: (cmsId: String, config: CmsClientConfig, key: String?, visitorKey: String?, membership: CmsPortalMembership?)
    private let signIns: [SiteDoor.ID: CmsAccountSignIn]
    private var watching: [AnyCancellable] = []
    /// The site as it is now, to put on a new run.
    var site: () -> CmsSiteSnapshot? = { nil }

    init(cmsId: String, config: CmsClientConfig, key: String?, visitorKey: String?, membership: CmsPortalMembership?, doors: [SiteDoor] = [],
         freshToken: @escaping () async -> String? = { nil }) {
        own = (cmsId, config, key, visitorKey, membership)
        self.doors = doors
        let session = config.urlSession, store = CmsKeychainAccountSessionStore(owner: config.userEmail), getToken = config.getToken
        // The one kept may have run out while the site's own page was up, and a session waits a minute for it.
        let editor: @Sendable () async -> String? = { if let fresh = await freshToken() { fresh } else { await getToken() } }
        signIns = Dictionary(uniqueKeysWithValues: doors.map { door in
            (door.id, CmsAccountSignIn(form: door.form, siteKey: door.key, site: door.address, baseUrl: config.baseUrl, store: store, editor: editor) { try await session.data(for: $0) })
        })
        run = Run(id: 0, feed: Self.feed(cmsId, key, visitorKey, membership), config: config)
        for (id, signIn) in signIns {
            signIn.$session.map { $0 != nil }.removeDuplicates().sink { [weak self] isIn in
                if isIn { self?.held.insert(id) } else { self?.held.remove(id) }
            }.store(in: &watching)
            signIn.$problem.removeDuplicates().sink { [weak self] in self?.trouble = $0 }.store(in: &watching)
            signIn.$isBusy.removeDuplicates().sink { [weak self] in self?.isAnswering = $0 }.store(in: &watching)
        }
    }

    private static func feed(_ cmsId: String, _ key: String?, _ visitorKey: String?, _ membership: CmsPortalMembership?) -> CmsSiteFeed {
        let feed = CmsSiteFeed(cmsId: cmsId)
        (feed.publishableKey, feed.visitorKey, feed.membership) = (key, visitorKey, membership)
        return feed
    }

    func signIn(at door: SiteDoor) -> CmsAccountSignIn? { signIns[door.id] }

    /// Only the pages are wanted, whoever's data they would have.
    func skip() { skips = true }
    /// The app is to be used, and it asks who it is.
    func ask() { skips = false }
    private func weigh() {
        let next = !doors.isEmpty && hasLooked && door == nil && !skips
        if asks != next { asks = next }
    }

    /// Somebody still signed in from last time.
    func restore() async {
        defer { hasLooked = true }
        guard !doors.isEmpty else { return }
        isChanging = true
        defer { isChanging = false }
        for door in doors {
            guard self.door == nil, let signIn = signIns[door.id] else { return }
            await signIn.restore()
            if signIn.session != nil { await look(through: door) }
        }
    }

    /// Show the site to whoever is signed in there. A session its server has ended shows it as before.
    func look(through door: SiteDoor) async {
        guard let signIn = signIns[door.id], let token = signIn.session?.token else { return }
        isChanging = true
        defer { isChanging = false }
        var config = own.config
        config.siteKeyId = door.siteKeyId
        config.origin = door.address?.absoluteString ?? config.origin
        // Nothing of whoever opened the site goes with what this person does: a name or an email of theirs
        // would be written into the customer's own records.
        (config.userName, config.userEmail, config.userRole) = (nil, nil, nil)
        config.getToken = { nil }
        // This session and no other: a phone put away may have something still to send when the next signs in.
        config.portalTokenProvider = { await signIn.token().flatMap { $0 == token ? $0 : nil } }
        config.keepsNothing = true
        do {
            let person = try await CmsClient(config: config).fetchPortalMembership(siteKey: door.key)
            self.door = door
            skips = false
            problem = nil
            start(Self.feed(door.cmsId, door.key, nil, person), config)
        } catch CmsClientError.http(401, _) {
            await ended(signIn)
        } catch { problem = SiteWords.of(error) }
    }

    /// Whether the site still knows whoever is signed in: another sign-in to the same account may have ended this one.
    func check() async {
        guard let door, let signIn = signIns[door.id], !isChanging else { return }
        let asked = run
        do { _ = try await CmsClient(config: asked.config).fetchPortalMembership(siteKey: door.key) }
        catch CmsClientError.http(401, _), CmsClientError.noToken {
            // Somebody else may have signed in while it was asked.
            if run.id == asked.id { await ended(signIn) }
        } catch {}  // no connection is no reason to sign anybody out
    }

    func signOut(of door: SiteDoor) async {
        guard let signIn = signIns[door.id] else { return }
        isChanging = true
        defer { isChanging = false }
        hasLooked = true
        skips = false
        if self.door == door { showOwn() }
        await signIn.signOut()
    }

    private func ended(_ signIn: CmsAccountSignIn) async {
        await signIn.forget()
        showOwn()
        problem = "That sign-in has ended. Sign in again to see the site as that person."
    }

    private func showOwn() {
        door = nil
        start(Self.feed(own.cmsId, own.key, own.visitorKey, own.membership), own.config)
    }

    /// Every phone starts again, on this.
    func start(_ feed: CmsSiteFeed, _ config: CmsClientConfig) {
        if let site = site() { feed.show(site) }
        run = Run(id: run.id + 1, feed: feed, config: config)
    }
}
#endif
