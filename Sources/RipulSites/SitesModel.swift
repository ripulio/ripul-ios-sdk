#if os(iOS)
import Combine
import SwiftUI
import RipulAgent

/// The list of sites, what of it is open, and what is asked about it.
@MainActor
final class SitesModel: ObservableObject {
    struct Open: Identifiable { let id = UUID(); let site: SiteSummary; let workspace: SiteWorkspace }
    /// A site with drafts, asked which to carry on with.
    struct Choice: Identifiable { let site: SiteSummary; let drafts: [SiteDraft]; var id: String { site.id } }

    /// Nil until it has been read.
    @Published private(set) var list: SiteList? { didSet { shelf = SiteShelf(list ?? SiteList()) } }
    private(set) var shelf = SiteShelf()
    var sites: [SiteSummary]? { list?.sites }
    /// In rows or as pictures, on this device.
    @Published var layout = UserDefaults.standard.string(forKey: "sites.layout").flatMap(RipulCollectionLayout.init) ?? .grid {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "sites.layout") }
    }
    @Published private(set) var problem: String?
    @Published private(set) var open: Open? { didSet { bar.follow(open?.workspace); follow(open) } }
    /// The site being fetched, and why the last one didn't open.
    @Published private(set) var opening: String?
    @Published var openProblem: String?
    @Published private(set) var visits = 0
    @Published var choice: Choice?
    /// The site being given another name, and the one asked to be deleted.
    @Published var renames: SiteSummary?
    @Published var removal: SiteRemoval?
    @Published var changeProblem: String?
    /// The folder being given a name, and the one asked to be deleted.
    @Published var naming: FolderNaming?
    @Published var folderRemoval: SiteFolder?
    /// What a finger or a pointer picked up last (`SitesSpot`).
    var lifted: SiteShelf.Thing?

    /// The folders gone into, the outermost first. On an iPhone each has a page, which slides in over the one before.
    struct FolderPage: Identifiable, Equatable {
        let id = UUID()
        let folder: SiteFolder.ID
        var isIn = true
    }
    @Published private(set) var pages: [FolderPage] = []

    // On an iPhone a site has a page of its own, which slides in over the list.
    /// The site whose page it is, from the moment it is asked for until the page has slid away.
    @Published private(set) var visit: SiteSummary?
    /// The page is in, over the list.
    @Published var isIn = false
    /// What is on it, once it is there.
    var shown: Open? { open?.site.id == visit?.id ? open : nil }
    /// The drafts the open site has, to go to from its name.
    @Published private(set) var versions: [SiteDraft] = []
    let bar = SitesBarState()
    private var loading: Task<Void, Never>?
    private var following: AnyCancellable?

    private let server: SiteServer
    private let clientConfig: CmsClientConfig
    private var siteKeys: [CmsSiteKeySummary]?

    init(server: SiteServer, clientConfig: CmsClientConfig) {
        self.server = server
        self.clientConfig = clientConfig
    }

    func load() async {
        do {
            var next = try await server.list()
            next.sites.sort { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
            // What was changed here meanwhile is newer.
            guard changes == 0 else { return }
            if list == nil { list = next } else if list != next { withAnimation(.snappy) { list = next } }
            pages.filter { shelf.folder($0.folder) == nil }.forEach { leave($0.id) }
            problem = nil
        } catch is CancellationError {
        } catch { problem = SiteWords.of(error) }
    }

    /// Open a site. A Mac asks which of its drafts; an iPhone goes to the one that was open last, and the others are
    /// under the site's name.
    func choose(_ site: SiteSummary) {
        #if !targetEnvironment(macCatalyst)
        turn(to: site) { [weak self] in await self?.lastDraft(of: site) }
        #else
        guard site.draftCount > 0 else { show(site); return }
        guard opening == nil else { return }
        opening = site.id
        Task {
            let drafts = await drafts(of: site)
            opening = nil
            if drafts.isEmpty { show(site) } else { choice = Choice(site: site, drafts: drafts) }
        }
        #endif
    }

    /// Open a site, or carry on with a draft of it.
    func show(_ site: SiteSummary, draft: SiteDraft? = nil) {
        #if !targetEnvironment(macCatalyst)
        turn(to: site) { draft }
        #else
        guard opening == nil else { return }
        opening = site.id
        Task {
            defer { opening = nil }
            do { arrive(at: site, with: try await workspace(for: site, draft: draft)) } catch { openProblem = SiteWords.of(error) }
        }
        #endif
    }

    private func workspace(for site: SiteSummary, draft: SiteDraft?) async throws -> SiteWorkspace {
        #if !targetEnvironment(macCatalyst)
        // Its phone is over the app, and that is the same work: two of it would each save over the other.
        if let floated = SitePhoneFloat.shared.floated, floated.site.id == site.id, floated.workspace.editor.draft?.id == draft?.id { return floated.workspace }
        #endif
        async let document = server.site(draft?.id ?? site.id)
        async let catalogue = SiteBlockCatalogue.bundled()
        let key = await siteKey(for: site.id)
        let editor = SiteEditor(site: try await document, draft: draft, server: server)
        let base = site.showsPagesOf.flatMap { base in sites?.first { $0.id == base } }
        return SiteWorkspace(editor: editor, catalogue: await catalogue, clientConfig: clientConfig, siteKey: key.key, membership: key.membership,
                             visitorKey: server.visitorKey, doors: SiteDoor.all(of: site, among: sites ?? [], keys: siteKeys ?? []),
                             freshToken: { [server] in await server.freshToken() }, borrowsFrom: base)
    }

    private func arrive(at site: SiteSummary, with workspace: SiteWorkspace) {
        // Another version of the same site has its phones.
        open?.workspace.keepPhones()
        workspace.site = site
        open = Open(site: site, workspace: workspace)
        Task { await workspace.showing.restore() }
    }

    #if !targetEnvironment(macCatalyst)
    // MARK: - A page of its own

    /// The page slides in at once, and the site follows. When it is another version of the site already on it, that one
    /// stays until this is there.
    private func turn(to site: SiteSummary, _ draft: @escaping () async -> SiteDraft?) {
        loading?.cancel()
        let slides = !isIn
        if visit?.id != site.id { versions = [] }
        (visit, openProblem, opening, isIn) = (site, nil, site.id, true)
        loading = Task {
            // Phones drawn for the first time would hold the slide up.
            let slid = Task { if slides { try? await Task.sleep(for: .milliseconds(400)) } }
            do {
                let workspace = try await workspace(for: site, draft: await draft())
                await slid.value
                try Task.checkCancellation()
                arrive(at: site, with: workspace)
            } catch { if !Task.isCancelled { openProblem = SiteWords.of(error) } }
            if !Task.isCancelled { opening = nil }
        }
    }

    /// Back from a phone that was over the app, to the site it is of, as it was left.
    func come(back floated: SitePhoneFloat.Floated) {
        loading?.cancel()
        if open?.workspace !== floated.workspace {
            open?.workspace.keepPhones()
            open = Open(site: floated.site, workspace: floated.workspace)
        }
        (visit, opening, openProblem, isIn) = (floated.site, nil, nil, true)
    }

    /// The page has slid away. What was on it goes, and the list may have changed.
    func left() {
        guard !isIn, visit != nil else { return }
        loading?.cancel()
        (visit, open, opening, openProblem, versions) = (nil, nil, nil, nil, [])
        visits += 1
        Task { await load() }
    }

    private static func place(of site: SiteSummary.ID) -> String { "ripul.sites.draft.\(site)" }

    /// The draft of a site that was open when it was last left on this phone.
    private func lastDraft(of site: SiteSummary) async -> SiteDraft? {
        guard let id = UserDefaults.standard.string(forKey: Self.place(of: site.id)) else { return nil }
        return await drafts(of: site).first { $0.id == id }
    }

    /// Which version is open is kept for next time, and the others are read again: the first change makes a draft, and
    /// publishing ends one.
    private func follow(_ open: Open?) {
        following = open.map { open in
            open.workspace.editor.$draft.map(\.?.id).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] draft in
                UserDefaults.standard.set(draft, forKey: Self.place(of: open.site.id))
                Task { [weak self] in
                    guard let drafts = await self?.drafts(of: open.site), self?.open?.id == open.id else { return }
                    self?.versions = drafts
                }
            }
        }
    }
    #else
    private func follow(_ open: Open?) {}
    #endif

    // MARK: - Changing the list

    /// Those the server hasn't answered yet.
    private var changes = 0

    /// Seen at once, and put right by the server's own list.
    private func change(_ seen: (inout SiteList) -> Void, _ ask: @escaping () async throws -> Void) {
        if var next = list { seen(&next); withAnimation(.snappy) { list = next } }
        changes += 1
        Task {
            do { try await ask() } catch { changeProblem = SiteWords.of(error) }
            changes -= 1
            if changes == 0 { await load() }
        }
    }

    func rename(_ site: SiteSummary, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != site.name else { return }
        change { $0.with(site.id) { $0.name = name } } _: { [server] in try await server.rename(site.id, to: name) }
    }

    func putAway(_ site: SiteSummary, _ isAway: Bool) {
        change { $0.with(site.id) { $0.isAway = isAway } } _: { [server] in try await server.putAway(site.id, isAway) }
    }

    /// Put a site in a folder, or at the top. One that was put away is out again.
    func move(_ id: SiteSummary.ID, to folder: SiteFolder.ID?) {
        let wasAway = sites?.first { $0.id == id }?.isAway ?? false
        change { $0.with(id) { ($0.folderId, $0.isAway) = (folder, false) } } _: { [server] in
            try await server.move([id], to: folder)
            if wasAway { try await server.putAway(id, false) }
        }
    }

    // MARK: - Folders

    /// A new folder, with what goes in it, or one there is.
    struct FolderNaming: Identifiable {
        let id = UUID()
        var folder: SiteFolder?
        var parent: SiteFolder.ID?
        var sites: [SiteSummary.ID] = []
    }

    /// The folder on screen. Nil: the list of everything.
    var folder: SiteFolder.ID? { pages.last(where: \.isIn)?.folder }

    /// Go into a folder, or back out to one, or to the list.
    func go(to folder: SiteFolder.ID?) {
        let way = shelf.path(to: folder).map(\.id)
        pages.filter { $0.isIn && !way.contains($0.folder) }.forEach { leave($0.id) }
        for next in way where !pages.contains(where: { $0.isIn && $0.folder == next }) { pages.append(FolderPage(folder: next)) }
    }

    func goBack() { if let page = pages.last(where: \.isIn) { leave(page.id) } }

    func leave(_ page: FolderPage.ID) {
        #if targetEnvironment(macCatalyst)
        pages.removeAll { $0.id == page }
        #else
        if let index = pages.firstIndex(where: { $0.id == page }) { pages[index].isIn = false }
        #endif
    }

    /// It has slid away.
    func left(_ page: FolderPage.ID) { pages.removeAll { $0.id == page && !$0.isIn } }

    func name(_ naming: FolderNaming, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if var folder = naming.folder {
            guard folder.name != name else { return }
            folder.name = name
            change(folder)
        } else {
            change({ _ in }) { [weak self, server] in
                let made = try await server.makeFolder(named: name, in: naming.parent, holding: naming.sites)
                withAnimation(.snappy) {
                    self?.list?.folders.append(made)
                    naming.sites.forEach { self?.list?.with($0) { $0.folderId = made.id } }
                }
            }
        }
    }

    /// Put a folder in another, or at the top.
    func move(_ folder: SiteFolder, to parent: SiteFolder.ID?) {
        var moved = folder
        moved.parentId = parent
        change(moved)
        // The way back out of it is another one now.
        if pages.contains(where: { $0.isIn && $0.folder == folder.id }) { go(to: self.folder) }
    }

    private func change(_ folder: SiteFolder) {
        change { list in list.folders = list.folders.map { $0.id == folder.id ? folder : $0 } } _: { [server] in try await server.change(folder) }
    }

    /// One with something in it is asked about first.
    func askToDelete(_ folder: SiteFolder) {
        if shelf.folders(in: folder.id).isEmpty, shelf.rows(in: folder.id).isEmpty { delete(folder) } else { folderRemoval = folder }
    }

    /// What is in it goes to where it was.
    func delete(_ folder: SiteFolder) {
        pages.filter { $0.isIn && $0.folder == folder.id }.forEach { leave($0.id) }
        change { list in
            list.folders = list.folders.filter { $0.id != folder.id }.map { $0.parentId == folder.id ? SiteFolder(id: $0.id, name: $0.name, parentId: folder.parentId) : $0 }
            for index in list.sites.indices where list.sites[index].folderId == folder.id { list.sites[index].folderId = folder.parentId }
        } _: { [server] in try await server.delete(folder) }
    }

    /// Do what letting go of something there does.
    func land(_ thing: SiteShelf.Thing, _ landing: SiteShelf.Landing) {
        switch (thing, landing) {
        case (.site(let id), .into(let folder)): move(id, to: folder)
        case (.site(let id), .together(let other)): naming = FolderNaming(parent: shelf.place(of: other), sites: [other, id])
        case (.site(let id), .away): if let site = sites?.first(where: { $0.id == id }) { putAway(site, true) }
        case (.folder(let id), .into(let parent)): if let folder = shelf.folder(id) { move(folder, to: parent) }
        case (.folder, _): break
        }
    }

    // MARK: - Deleting a site

    /// Asked first, with who would notice.
    func askToDelete(_ site: SiteSummary) {
        Task { removal = SiteRemoval(of: site, among: sites ?? [], keys: await keys()) }
    }

    func delete(_ site: SiteSummary) async throws {
        try await server.delete(site.id)
        list?.sites.removeAll { $0.id == site.id }
        siteKeys = nil
    }

    func close() {
        #if targetEnvironment(macCatalyst)
        open = nil
        visits += 1
        Task { await load() }
        #else
        isIn = false
        #endif
    }

    func drafts(of site: SiteSummary) async -> [SiteDraft] { ((try? await server.drafts(of: site.id)) ?? []).filter { !$0.isPublished } }

    private func keys() async -> [CmsSiteKeySummary]? {
        if siteKeys == nil { siteKeys = try? await CmsClient(config: clientConfig).listSiteKeys() }
        return siteKeys
    }

    /// The key a site is reached by decides which rows its pages show, and who the person looking is to it.
    private func siteKey(for id: String) async -> (key: CmsSiteKeySummary?, membership: CmsPortalMembership?) {
        let client = CmsClient(config: clientConfig)
        guard let key = await keys()?.first(where: { $0.cmsDefinitionId == id }) else { return (nil, nil) }
        guard let publishable = key.publishableKey else { return (key, nil) }
        return (key, try? await client.fetchPortalMembership(siteKey: publishable))
    }
}

private extension SiteList {
    mutating func with(_ id: SiteSummary.ID, _ change: (inout SiteSummary) -> Void) {
        if let index = sites.firstIndex(where: { $0.id == id }) { change(&sites[index]) }
    }
}
#endif
