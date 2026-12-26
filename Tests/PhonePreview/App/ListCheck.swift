#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulUI
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulSites

/// `-mode list -out <folder> [-dark 1]`: the Mac's list of sites, made up, in each of its views, and the page of a folder.
struct ListCheckView: View {
    @StateObject private var model = SitesModel(server: ListCheckView.server(), clientConfig: CmsClientConfig(getToken: { nil }))

    var body: some View {
        // As `RipulSitesView` has it on a Mac.
        SitesHome(model: model, folder: model.folder).id(model.folder)
            .ripulTopBarInset { SitesBar(model: model, state: model.bar, width: 0, openSidebar: nil, screenTip: nil) }
            .modifier(SitesQuestions(model: model))
            .modifier(HarnessSize())
            .preferredColorScheme(setting("dark").isEmpty ? .light : .dark)
            .task {
                await model.load()
                for layout in RipulCollectionLayout.allCases {
                    model.layout = layout
                    try? await Task.sleep(for: .seconds(1))
                    shotOfApp("list-\(layout.rawValue)\(setting("dark").isEmpty ? "" : "-dark")")
                }
                model.layout = .grid
                for (name, folder) in [("folder", "work"), ("deep", "old"), ("empty", "none")] {
                    model.go(to: folder)
                    try? await Task.sleep(for: .seconds(1))
                    shotOfApp("list-\(name)\(setting("dark").isEmpty ? "" : "-dark")")
                }
                say("LIST \(model.shelf.contents(of: nil))\nEND")
            }
    }

    private static func server() -> SiteServer {
        func site(_ id: String, _ name: String, _ colour: String, day: Int, in folder: String? = nil, away: Bool = false) -> SiteSummary {
            var json: [String: CmsJSON] = ["id": .string(id), "name": .string(name), "updatedAt": .string("2026-12-\(day)T09:00:00.000Z"), "pageCount": .number(Double(day)), "isApp": .bool(day % 2 == 0), "colour": .string(colour), "draftCount": .number(day == 20 ? 2 : 0)]
            if let folder { json["folderId"] = .string(folder) }
            if away { json["putAway"] = .bool(true) }
            return SiteSummary(json: .object(json))!
        }
        return ListServer(kept: SiteList(sites: [
            site("a", "Museum · opening times and tickets", "#7c3aed", day: 23), site("b", "Bookings", "#0f766e", day: 20), site("c", "Playground", "#b45309", day: 14),
            site("d", "Clinic", "#be123c", day: 22, in: "work"), site("e", "Bakery", "#1d4ed8", day: 21, in: "work"), site("f", "Garden centre", "#15803d", day: 12, in: "work"),
            site("g", "Library", "#334155", day: 11, in: "old"), site("h", "Last year's fair", "#a16207", day: 10, away: true),
        ], folders: [SiteFolder(id: "work", name: "Customers"), SiteFolder(id: "old", name: "Finished", parentId: "work"), SiteFolder(id: "none", name: "Ideas")]))
    }
}

/// Only its list is asked for.
private struct ListServer: SiteServer {
    let kept: SiteList
    func list() async throws -> SiteList { kept }
    func site(_ id: String) async throws -> SiteDocument { throw SiteServerError.unreachable }
    func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String { throw SiteServerError.unreachable }
    func drafts(of siteId: String) async throws -> [SiteDraft] { [] }
    func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft { throw SiteServerError.unreachable }
    func review(_ draft: SiteDraft) async throws -> SiteReview { throw SiteServerError.unreachable }
    func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion? { nil }
    func discard(_ draft: SiteDraft) async throws {}
    func site(_ siteId: String, asOf version: String) async throws -> SiteDocument { throw SiteServerError.unreachable }
    func versions(of siteId: String) async throws -> [SiteVersion] { [] }
    func keepVersion(of siteId: String, label: String) async throws -> SiteVersion? { nil }
    func restore(_ version: SiteVersion, of siteId: String) async throws {}
    func delete(_ siteId: String) async throws {}
    func makeFolder(named name: String, in parent: SiteFolder.ID?, holding sites: [SiteSummary.ID]) async throws -> SiteFolder { throw SiteServerError.unreachable }
    func change(_ folder: SiteFolder) async throws {}
    func delete(_ folder: SiteFolder) async throws {}
    func move(_ sites: [SiteSummary.ID], to folder: SiteFolder.ID?) async throws {}
}
#endif
