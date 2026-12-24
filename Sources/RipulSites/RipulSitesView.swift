#if os(iOS)
import Combine
import SwiftUI
import RipulAgent

/// The Sites section: every site, and the one open for work, under the app's own bar.
public struct RipulSitesView: View {
    private let server: SiteServer
    private let clientConfig: CmsClientConfig
    /// Told which site is open, for the app to leave the left edge to its way back.
    @Binding private var openedSite: String?
    /// Told when a phone fills the screen, for the app to put its tabs away.
    @Binding private var fillsScreen: Bool
    /// The button at the left of the list's bar. Nil, there is none.
    private let openSidebar: (() -> Void)?
    /// What the bar has for help, by the screen's name.
    private let screenTip: ((String) -> AnyView)?
    @StateObject private var model: SitesModel

    public init(clientConfig: CmsClientConfig, openedSite: Binding<String?> = .constant(nil), fillsScreen: Binding<Bool> = .constant(false), server: SiteServer? = nil,
                openSidebar: (() -> Void)? = nil, screenTip: ((String) -> AnyView)? = nil) {
        let server = server ?? SitesClient(config: clientConfig)
        self.server = server
        self.clientConfig = clientConfig
        self.openSidebar = openSidebar
        self.screenTip = screenTip
        _openedSite = openedSite
        _fillsScreen = fillsScreen
        _model = StateObject(wrappedValue: SitesModel(server: server, clientConfig: clientConfig))
    }

    public var body: some View {
        content
            .onChange(of: model.isIn ? model.visit?.name : model.open?.site.name) { _, name in openedSite = name }
            .onReceive(model.bar.$now.map(\.isFilled).removeDuplicates()) { if fillsScreen != $0 { fillsScreen = $0 } }
            .task { await model.load() }
    }

    #if targetEnvironment(macCatalyst)
    private var content: some View {
        Group { if let open = model.open { workspace(open) } else { SitesHome(model: model) } }
            .ripulTopBarInset { if model.open == nil { SitesBar(model: model, state: model.bar, width: 0, openSidebar: openSidebar, screenTip: screenTip) } }
    }
    #else
    private var content: some View { SitesPages(model: model, state: model.bar, openSidebar: openSidebar, screenTip: screenTip) { workspace($0) } }
    #endif

    private func workspace(_ open: SitesModel.Open) -> some View {
        SiteWorkspaceView(workspace: open.workspace, name: open.site.name, close: { model.close() }) { site, draft in model.show(site ?? open.site, draft: draft) }
            .id(open.id)
    }
}

@MainActor
final class SitesModel: ObservableObject {
    struct Open: Identifiable { let id = UUID(); let site: SiteSummary; let workspace: SiteWorkspace }
    /// A site with drafts, asked which to carry on with.
    struct Choice: Identifiable { let site: SiteSummary; let drafts: [SiteDraft]; var id: String { site.id } }

    @Published private(set) var sites: [SiteSummary]? { didSet { shelf = SiteShelf(sites ?? []) } }
    private(set) var shelf = SiteShelf()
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
            sites = try await server.sites().sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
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

    func rename(_ site: SiteSummary, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != site.name else { return }
        Task {
            do {
                try await server.rename(site.id, to: name)
                await load()
            } catch { changeProblem = SiteWords.of(error) }
        }
    }

    /// Seen at once, and put right by the server's own list.
    func putAway(_ site: SiteSummary, _ isAway: Bool) {
        if let index = sites?.firstIndex(where: { $0.id == site.id }) { withAnimation(.snappy) { sites?[index].isAway = isAway } }
        Task {
            do { try await server.putAway(site.id, isAway) } catch { changeProblem = SiteWords.of(error) }
            await load()
        }
    }

    /// Asked first, with who would notice.
    func askToDelete(_ site: SiteSummary) {
        Task { removal = SiteRemoval(of: site, among: sites ?? [], keys: await keys()) }
    }

    func delete(_ site: SiteSummary) async throws {
        try await server.delete(site.id)
        sites?.removeAll { $0.id == site.id }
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

/// Every site: recent ones first, found by name.
struct SitesHome: View {
    @ObservedObject var model: SitesModel
    @State private var words = ""
    @State private var newName = ""
    @State private var showsAway = false

    /// By name, each is there by itself, whatever it goes with and wherever it was put.
    private var found: [SiteShelf.Row]? {
        let asked = words.lowercased().split(separator: " ")
        guard !asked.isEmpty else { return nil }
        return (model.sites ?? []).filter { site in
            let text = [site.name, site.slug, site.summary].compactMap { $0?.lowercased() }.joined(separator: " ")
            return asked.allSatisfy { text.contains($0) }
        }.map { SiteShelf.Row(site: $0, parts: []) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                search
                if let problem = model.problem, model.sites == nil {
                    ContentUnavailableView {
                        RipulEmptyStateLabel("Couldn't read your sites", systemImage: "wifi.exclamationmark")
                    } description: { Text(verbatim: problem) } actions: { Button("Try Again") { Task { await model.load() } } }
                } else if model.sites == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let found {
                    if found.isEmpty { ContentUnavailableView(themed: "No site by that name", systemImage: "rectangle.3.group") } else { cards(found) }
                } else if model.shelf.out.isEmpty, model.shelf.away.isEmpty {
                    ContentUnavailableView(themed: "No sites yet", systemImage: "rectangle.3.group")
                } else {
                    cards(model.shelf.out)
                    if !model.shelf.away.isEmpty { away }
                }
            }
            .padding(16)
        }
        .background(Color.ripul(.surfaceSunken))
        .refreshable { await model.load() }
        // An iPhone's page says it itself while there is nothing else on it.
        .ripulAlert("Couldn't open it", isPresented: Binding(get: { model.openProblem != nil && (!model.isIn || model.shown != nil) }, set: { if !$0 { model.openProblem = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: model.openProblem ?? "") }
        #if targetEnvironment(macCatalyst)
        .ripulConfirmationDialog(model.choice.map { "\($0.site.name) has \($0.drafts.count == 1 ? "a draft" : "\($0.drafts.count) drafts")" } ?? "",
                                 isPresented: Binding(get: { model.choice != nil }, set: { if !$0 { model.choice = nil } }), titleVisibility: .visible) {
            if let choice = model.choice {
                ForEach(choice.drafts.prefix(6)) { draft in Button("Carry On With \(draft.name)") { model.show(choice.site, draft: draft) } }
                Button("Open the Live Site") { model.show(choice.site) }
            }
        }
        #endif
        .ripulAlert("Rename Site", isPresented: Binding(get: { model.renames != nil }, set: { if !$0 { model.renames = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let site = model.renames { model.rename(site, to: newName) } }
        } message: { Text("Its address stays as it is.") }
        .ripulAlert("Couldn't change it", isPresented: Binding(get: { model.changeProblem != nil }, set: { if !$0 { model.changeProblem = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: model.changeProblem ?? "") }
        .ripulSheet(item: $model.removal, size: .form) { removal in SiteRemovalView(removal: removal) { try await model.delete(removal.site) } }
        .accessibilityIdentifier("Sites.home")
    }

    private func cards(_ rows: [SiteShelf.Row]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: SiteCard.column), spacing: 14, alignment: .top)], spacing: 14) {
            ForEach(rows) { row in
                let site = row.site
                Button { model.choose(site) } label: { SiteCard(row: row, isOpening: model.opening == site.id || row.parts.contains { $0.id == model.opening }, visits: model.visits) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ForEach(row.parts) { part in Button("Open \(row.name(of: part))", systemImage: "square.on.square") { model.choose(part) } }
                        Button("Rename…", systemImage: "pencil") { newName = site.name; model.renames = site }
                        if site.isAway {
                            Button("Bring Back", systemImage: "tray.and.arrow.up") { model.putAway(site, false) }
                        } else {
                            Button("Put Away", systemImage: "archivebox") { model.putAway(site, true) }
                        }
                        Button("Delete…", systemImage: "trash", role: .destructive) { model.askToDelete(site) }
                    }
                    .accessibilityIdentifier("Sites.card.\(site.slug ?? site.id)")
            }
        }
    }

    /// Those that were put away, folded.
    private var away: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { withAnimation(.snappy) { showsAway.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Put Away").font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text))
                    Text(verbatim: "\(model.shelf.away.count)").font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary))
                    Image(systemName: "chevron.right").font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)).rotationEffect(.degrees(showsAway ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsAway ? Text("Open") : Text("Closed"))
            .accessibilityIdentifier("Sites.away")
            if showsAway { cards(model.shelf.away) }
        }
        .padding(.top, 6)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.ripul(.textTertiary))
            TextField("Find a site", text: $words).textFieldStyle(.plain).autocorrectionDisabled()
            if !words.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { words = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.ripul(.textTertiary)) }
        }
        .font(.ripul(SiteText.row))
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 10))
        .frame(maxWidth: 420)
    }
}

/// A site as its home page last looked here, or its letter until it has been opened.
struct SiteCard: View {
    let row: SiteShelf.Row
    let isOpening: Bool
    /// Counts the sites closed since the list appeared: each may have left a new picture.
    let visits: Int
    @State private var picture: UIImage?

    private var site: SiteSummary { row.site }
    private var colour: Color { site.colour.flatMap { CmsCss.color($0) } ?? Color.ripul(.accent) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            phone
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: site.name).font(.ripul(SiteText.name, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(SiteText.nameLines, reservesSpace: true)
                HStack(spacing: 8) {
                    Label(site.isApp ? "App" : "Website", systemImage: site.isApp ? "iphone" : "globe")
                    Text(verbatim: site.pageCount == 1 ? "1 page" : "\(site.pageCount) pages")
                    if site.showsPagesOf != nil { Label("Wrapper", systemImage: "square.on.square").labelStyle(.iconOnly).help("It shows another site's pages") }
                }
                if !row.parts.isEmpty { Text(verbatim: row.parts.count == 1 ? "With \(row.name(of: row.parts[0]))" : "With \(row.parts.count) others") }
                if let date = site.updatedAt { Text(date, format: .relative(presentation: .named)) }
            }
            .font(.ripul(SiteText.small))
            .foregroundStyle(.ripul(.textSecondary))
            .lineLimit(1)
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.ripul(.surface), in: .rect(cornerRadius: 14))
        .contentShape(Rectangle())
        .help(site.summary ?? "")
        .task(id: visits) { picture = await SitePictures.shared.picture(of: site.id) }
    }

    /// The top of a phone, standing on the site's own colour.
    private var phone: some View {
        ZStack(alignment: .top) {
            colour.opacity(0.16)
            Group {
                if let picture {
                    Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(colour.gradient)
                        Text(verbatim: site.name.prefix(1).uppercased()).font(.ripul(.largeTitle, weight: .semibold)).foregroundStyle(.white) // theme-exempt: a letter on the site's own colour
                    }
                }
            }
            .frame(width: Self.width, height: Self.height + 40, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) // scroll-ok: one small picture to a card
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(white: 0.07), lineWidth: 3) } // theme-exempt: the colour of a phone's edge
            .padding(.top, 16)
            if isOpening { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ripul(.surface).opacity(0.6)) }
        }
        .frame(height: Self.height, alignment: .top)
        .frame(maxWidth: .infinity)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if site.draftCount > 0 {
                Text(verbatim: site.draftCount == 1 ? "Draft" : "\(site.draftCount) drafts")
                    .font(.ripul(SiteText.tiny, weight: .semibold))
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.ripul(.surface), in: .capsule)
                    .padding(8)
            }
        }
    }

    #if targetEnvironment(macCatalyst)
    static let column: CGFloat = 230, width: CGFloat = 140, height: CGFloat = 168
    #else
    static let column: CGFloat = 158, width: CGFloat = 112, height: CGFloat = 132
    #endif
}
#endif
