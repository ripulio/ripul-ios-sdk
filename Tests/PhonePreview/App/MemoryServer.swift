import Foundation
@testable import RipulAgentCore
@testable import RipulUI
@testable import RipulCmsScreens
@testable import RipulCmsUI
import RipulCmsCore
@testable import RipulSites

/// Keeps sites in memory, and refuses a save made from an older copy as the real server does.
actor MemoryServer: SiteServer {
    private var store: [String: SiteDocument]
    private var open: [SiteDraft] = []
    private var kept: [String: SiteDocument] = [:]
    private var clock = 0
    private var folders: [SiteFolder] = []
    private var places: [SiteSummary.ID: SiteFolder.ID] = [:]
    nonisolated let visitorKey: String?

    init(live: SiteDocument, others: [SiteDocument] = [], visitorKey: String) {
        store = Dictionary(uniqueKeysWithValues: ([live] + others).map { ($0.id, $0) })
        self.visitorKey = visitorKey
    }

    private func now() -> String { clock += 1; return "2026-12-22T00:00:0\(clock % 10).\(100 + clock)Z" }

    func list() async throws -> SiteList {
        let sites = store.values.filter { site in !open.contains { $0.id == site.id } }.compactMap { site -> SiteSummary? in
            var summary = SiteSummary(json: .object(site.json))
            summary?.folderId = places[site.id]
            return summary
        }
        return SiteList(sites: sites, folders: folders)
    }
    func makeFolder(named name: String, in parent: SiteFolder.ID?, holding sites: [SiteSummary.ID]) async throws -> SiteFolder {
        guard !folders.contains(where: { $0.name == name && $0.parentId == parent }) else { throw SiteServerError.refused("There is already a folder called “\(name)” there.") }
        let folder = SiteFolder(id: "fld_\(now())", name: name, parentId: parent)
        folders.append(folder)
        try await move(sites, to: folder.id)
        return folder
    }
    func change(_ folder: SiteFolder) async throws { folders = folders.map { $0.id == folder.id ? folder : $0 } }
    func delete(_ folder: SiteFolder) async throws {
        folders = folders.filter { $0.id != folder.id }.map { $0.parentId == folder.id ? SiteFolder(id: $0.id, name: $0.name, parentId: folder.parentId) : $0 }
        places = places.compactMapValues { $0 == folder.id ? folder.parentId : $0 }
    }
    func move(_ sites: [SiteSummary.ID], to folder: SiteFolder.ID?) async throws { sites.forEach { places[$0] = folder } }
    func site(_ id: String) async throws -> SiteDocument {
        guard let site = store[id] else { throw SiteServerError.refused("No such site") }
        return site
    }
    func lastChange(of id: String) async throws -> String? { store[id]?.updatedAt }
    /// Somebody else changes words on it, an agent in a chat say.
    func change(_ words: String, to others: String, in id: String) async throws {
        guard let pages = store[id]?[["pages"]], let text = String(data: try SiteJSON.encode(pages), encoding: .utf8) else { return }
        _ = try await save(id, ["pages": try SiteJSON.decode(Data(text.replacingOccurrences(of: words, with: others).utf8))], base: store[id]?.updatedAt)
    }
    func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String {
        guard var site = store[id] else { throw SiteServerError.refused("No such site") }
        guard site.updatedAt == base else { throw SiteServerError.changedElsewhere }
        for (key, value) in parts { site.set([.key(key)], to: value == .null ? nil : value) }
        let time = now()
        site.set(["updatedAt"], to: .string(time))
        store[id] = site
        say("SAVED \(id) \(parts.keys.sorted())")
        return time
    }
    func drafts(of siteId: String) async throws -> [SiteDraft] { open }
    func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft {
        var copy = store[siteId]!
        let id = "draft-\(open.count + 1)"
        copy.set(["id"], to: .string(id))
        store[id] = copy
        let draft = SiteDraft(json: .object(["cmsId": .string(id), "parentCmsId": .string(siteId), "name": .string(name), "status": .string("open")]))!
        open.append(draft)
        say("DRAFT \(name)")
        return draft
    }
    func review(_ draft: SiteDraft) async throws -> SiteReview {
        let same = store[draft.id]?["pages"] == store[draft.siteId]?["pages"]
        // Each saved action by itself, as the real server has them: a form is kept with the one that saves it.
        let mine = actions(of: draft.id), live = actions(of: draft.siteId)
        let forms = Set(mine.keys).union(live.keys).filter { mine[$0] != live[$0] }.sorted()
        return SiteReview(changes: (same ? [] : [change("pages", "Pages")]) + forms.map { change("mutations.\($0)", "Mutation \"\($0)\"") }, conflicts: [], problems: [])
    }
    private func change(_ path: String, _ label: String) -> SiteChange { SiteChange(json: .object(["path": .string(path), "label": .string(label), "kind": .string("modified")]))! }
    private func actions(of site: String) -> [String: CmsJSON] {
        (store[site]?["mutations"]?.arrayValue ?? []).reduce(into: [:]) { all, one in if let slug = one[["slug"]]?.stringValue { all[slug] = one } }
    }
    func site(_ siteId: String, asOf version: String) async throws -> SiteDocument { try kept[version] ?? { throw SiteServerError.refused("No such version") }() }
    func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion? {
        kept["v1"] = store[draft.siteId]
        var live = store[draft.siteId]!
        for key in ["pages", "theme", "mutations"] as [SiteKey] { live.set([key], to: store[draft.id]![[key]]) }
        live.set(["updatedAt"], to: .string(now()))
        store[draft.siteId] = live
        try await discard(draft)
        say("PUBLISHED")
        return SiteVersion(json: .object(["versionId": .string("v1"), "seq": .number(1)]))
    }
    func discard(_ draft: SiteDraft) async throws { open.removeAll { $0.id == draft.id }; store[draft.id] = nil }
    func versions(of siteId: String) async throws -> [SiteVersion] {
        kept.keys.sorted().compactMap { SiteVersion(json: .object(["versionId": .string($0), "seq": .number(1), "label": .string("Before the last one was published"), "createdAt": .string("2026-12-22T00:00:00.000Z")])) }
    }
    func keepVersion(of siteId: String, label: String) async throws -> SiteVersion? { nil }
    func restore(_ version: SiteVersion, of siteId: String) async throws { store[siteId] = kept[version.id] }
    func delete(_ siteId: String) async throws { store[siteId] = nil; say("DELETED \(siteId)") }
}

private extension SiteDocument { subscript(_ key: SiteKey) -> CmsJSON? { self[[key]] } }
