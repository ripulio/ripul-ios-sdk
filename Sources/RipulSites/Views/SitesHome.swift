#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import RipulAgentCore
import RipulCmsUI

/// Every site, or those in one folder: Ripul's `sites` page, over what the model has.
struct SitesHome: View {
    @ObservedObject var model: SitesModel
    /// Nil: the top, where they are also found by name.
    var folder: SiteFolder.ID?
    @State private var words = ""
    @State private var pictures: [SiteSummary.ID: String] = [:]
    @State private var rows: [String: SitesListRows.Rows] = [:]

    private var given: SitesListRows {
        #if targetEnvironment(macCatalyst)
        let widths = (small: 230.0, large: 380.0)
        #else
        let widths = (small: 158.0, large: 300.0)
        #endif
        return SitesListRows(shelf: model.shelf, folder: folder, words: words, view: model.layout.rawValue, widths: widths, isRead: model.list != nil,
                             problem: model.problem, opening: model.opening, pictures: pictures)
    }

    var body: some View {
        SitesPage(slug: "sites", rows: rows, refresh: { await model.load() }, act: act)
            // What was brought into a folder's page can be let go of anywhere on it.
            .modifier(SitesGround(model: model, folder: folder))
            .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
            .onChange(of: given, initial: true) { _, given in withAnimation(rows.isEmpty ? nil : .snappy) { rows = given.rows() } }
            .task(id: Pictured(sites: model.sites?.map(\.id) ?? [], layout: model.layout, visits: model.visits)) { await draw() }
            .accessibilityIdentifier("Sites.home")
    }

    private struct Pictured: Equatable { let sites: [SiteSummary.ID], layout: RipulCollectionLayout, visits: Int }

    /// No larger than each is drawn.
    private func draw() async {
        let width: CGFloat = switch model.layout { case .list: 40; case .grid: 112; case .large: 236 }
        var drawn: [SiteSummary.ID: String] = [:]
        for site in model.sites ?? [] { drawn[site.id] = await SitePictures.shared.words(of: site.id, width: width) }
        if !Task.isCancelled { pictures = drawn }
    }

    /// What a card on the page, or its menu, asks for.
    private func act(_ name: String, _ said: [String: CmsJSON]) {
        func words(_ key: String) -> String { said.string(key) ?? "" }
        let site = model.sites?.first { $0.id == words("id") }, folder = model.shelf.folder(words("id"))
        switch name {
        case "sites.find": self.words = words("q")
        case "sites.retry": Task { await model.load() }
        case "sites.open": if let site { model.choose(site) }
        case "sites.openFolder", "sites.goTo": model.go(to: words("id").isEmpty ? nil : words("id"))
        case "sites.rename": model.renames = site
        case "sites.putAway": if let site { model.putAway(site, words("away") == "true") }
        case "sites.delete": if let site { model.askToDelete(site) }
        case "sites.move":
            guard let site else { return }
            if words("to") == SitesListRows.newFolder { model.naming = .init(parent: model.shelf.place(of: site.id), sites: [site.id]) }
            else { model.move(site.id, to: words("to").isEmpty ? nil : words("to")) }
        case "sites.renameFolder": if let folder { model.naming = .init(folder: folder) }
        case "sites.moveFolder": if let folder { model.move(folder, to: words("to").isEmpty ? nil : words("to")) }
        case "sites.deleteFolder": if let folder { model.askToDelete(folder) }
        case "sites.drop":
            if let thing = SiteShelf.Thing(text: words("payload")), let spot = SiteShelf.Spot(text: words("onto")), let landing = model.shelf.landing(of: thing, on: spot) { model.land(thing, landing) }
        default: break
        }
    }
}

/// The page of a folder takes what is let go of beside its cards.
private struct SitesGround: ViewModifier {
    let model: SitesModel
    let folder: SiteFolder.ID?

    func body(content: Content) -> some View {
        content.onDrop(of: folder == nil ? [] : [.utf8PlainText], delegate: Drop(model: model, spot: .folder(folder)))
    }

    private struct Drop: DropDelegate {
        let model: SitesModel
        let spot: SiteShelf.Spot

        private var landing: (thing: SiteShelf.Thing, on: SiteShelf.Landing)? {
            guard let thing = CmsDragged.text.flatMap(SiteShelf.Thing.init), let landing = model.shelf.landing(of: thing, on: spot) else { return nil }
            return (thing, landing)
        }

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.utf8PlainText]) }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: landing == nil ? .cancel : .move) }

        func performDrop(info: DropInfo) -> Bool {
            guard let landing, let carried = info.itemProviders(for: [.utf8PlainText]).first else { return false }
            _ = carried.loadObject(ofClass: NSString.self) { text, _ in
                // Words dragged in from another app are none of these.
                guard (text as? String) == landing.thing.text else { return }
                Task { @MainActor in model.land(landing.thing, landing.on) }
            }
            return true
        }
    }
}
#endif
