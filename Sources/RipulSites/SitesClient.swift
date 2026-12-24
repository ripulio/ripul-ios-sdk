import Foundation
import RipulAgent

/// The Sites section's server: the CMS's admin routes, as the signed-in person.
///
/// Everything is read and written as raw JSON (`SiteDocument` says why) and off the main
/// thread: a site can pass a megabyte.
public struct SitesClient: SiteServer, @unchecked Sendable {
    private let config: CmsClientConfig
    private let renew: (() async -> String?)?
    private let session: URLSession

    /// `freshToken` asks for a new sign-in token: the one `config` has runs out while an app sleeps.
    public init(config: CmsClientConfig, freshToken: (() async -> String?)? = nil, session: URLSession = .shared) {
        self.config = config
        renew = freshToken
        self.session = session
    }

    public func list() async throws -> SiteList {
        let json = try await call("/admin/cms-definitions?summary=true")
        func items(_ key: String) -> [CmsJSON] { json.objectValue?[key]?.arrayValue ?? [] }
        return SiteList(sites: items("cmsDefinitions").compactMap(SiteSummary.init), folders: items("folders").compactMap { SiteFolder(json: $0) })
    }

    public func site(_ id: String) async throws -> SiteDocument {
        guard let object = try await call(path(id)).objectValue else { throw SiteServerError.refused("The site could not be read.") }
        return SiteDocument(json: object)
    }

    public func lastChange(of id: String) async throws -> String? { try await call(path(id) + "/presence").objectValue?.string("updatedAt") }

    public func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String {
        var body = parts
        if let base { body["baseUpdatedAt"] = .string(base) }
        // These objects keep no order, and a site's do (style rules apply in theirs): the server puts it back.
        body["unorderedKeys"] = .bool(true)
        do {
            let saved = try await call(path(id), "PATCH", body)
            guard let time = saved.objectValue?.string("updatedAt") else { throw SiteServerError.refused("The save was not confirmed.") }
            return time
        } catch let error as Refusal where error.code == "cms_definition_conflict" {
            throw SiteServerError.changedElsewhere
        }
    }

    public func delete(_ siteId: String) async throws { _ = try await call(path(siteId), "DELETE") }

    // MARK: - Folders

    private static let folders = "/admin/cms-definitions/folders"

    public func makeFolder(named name: String, in parent: SiteFolder.ID?, holding sites: [SiteSummary.ID]) async throws -> SiteFolder {
        var body: [String: CmsJSON] = ["name": .string(name), "siteIds": .array(sites.map { .string($0) })]
        if let parent { body["parentId"] = .string(parent) }
        guard let folder = SiteFolder(json: try await call(Self.folders, "POST", body).objectValue?["folder"]) else { throw SiteServerError.refused("The folder could not be made.") }
        return folder
    }

    public func change(_ folder: SiteFolder) async throws {
        _ = try await call("\(Self.folders)/\(encoded(folder.id))", "PATCH", ["name": .string(folder.name), "parentId": folder.parentId.map { .string($0) } ?? .null])
    }

    public func delete(_ folder: SiteFolder) async throws { _ = try await call("\(Self.folders)/\(encoded(folder.id))", "DELETE") }

    public func move(_ sites: [SiteSummary.ID], to folder: SiteFolder.ID?) async throws {
        _ = try await call("\(Self.folders)/move", "POST", ["siteIds": .array(sites.map { .string($0) }), "folderId": folder.map { .string($0) } ?? .null])
    }

    // MARK: - Drafts

    public func drafts(of siteId: String) async throws -> [SiteDraft] {
        do {
            let json = try await call(path(siteId) + "/branches")
            return (json.objectValue?["branches"]?.arrayValue ?? []).compactMap { SiteDraft(json: $0) }
        } catch let error as Refusal where error.code == "cms_wrapper_not_branchable" || error.code == "cms_branch_not_parent" {
            return []  // a wrapper or a draft has none of its own
        }
    }

    public func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft {
        let json = try await call(path(siteId) + "/branches", "POST", ["name": .string(name), "description": .string("Made in Ripul's Sites")])
        guard let draft = SiteDraft(json: json.objectValue?["branch"]) else { throw SiteServerError.refused("The draft could not be made.") }
        return draft
    }

    public func review(_ draft: SiteDraft) async throws -> SiteReview {
        let json = try await call(path(draft) + "/diff")
        func list(_ key: String) -> [CmsJSON] { json.objectValue?[key]?.arrayValue ?? [] }
        return SiteReview(changes: list("changes").compactMap(SiteChange.init), conflicts: list("conflicts").compactMap(SiteConflict.init),
                          problems: list("validationIssues").compactMap(\.stringValue), startedFrom: json.objectValue?.object("branch")?.string("baseVersionId"))
    }

    public func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion? {
        var body: [String: CmsJSON] = ["deleteBranch": .bool(true)]
        if !keeping.isEmpty { body["resolutions"] = .object(keeping.mapValues { .string($0.rawValue) }) }
        do {
            return SiteVersion(json: try await call(path(draft) + "/merge", "POST", body).objectValue?["safetySnapshot"])
        } catch let error as Refusal where error.code == "cms_branch_merge_conflict" {
            throw SiteServerError.conflicts((error.details["conflicts"]?.arrayValue ?? []).compactMap(SiteConflict.init))
        } catch let error as Refusal where error.code == "cms_definition_conflict" {
            throw SiteServerError.changedElsewhere
        }
    }

    public func discard(_ draft: SiteDraft) async throws { _ = try await call(path(draft), "DELETE") }

    // MARK: - Versions

    public func versions(of siteId: String) async throws -> [SiteVersion] {
        (try await call(path(siteId) + "/versions").objectValue?["versions"]?.arrayValue ?? []).compactMap { SiteVersion(json: $0) }
    }

    public func site(_ siteId: String, asOf version: String) async throws -> SiteDocument {
        guard let site = try await call(path(siteId) + "/versions/\(encoded(version))").objectValue?.object("definition") else { throw SiteServerError.refused("That version could not be read.") }
        return SiteDocument(json: site)
    }

    public func keepVersion(of siteId: String, label: String) async throws -> SiteVersion? {
        SiteVersion(json: try await call(path(siteId) + "/versions", "POST", ["label": .string(label)]))
    }

    public func restore(_ version: SiteVersion, of siteId: String) async throws {
        _ = try await call(path(siteId) + "/versions/\(encoded(version.id))/restore", "POST", [:])
    }

    // MARK: - Requests

    private func path(_ id: String) -> String { "/admin/cms-definitions/\(encoded(id))" }
    private func path(_ draft: SiteDraft) -> String { "\(path(draft.siteId))/branches/\(encoded(draft.id))" }
    public func freshToken() async -> String? { if let renew { await renew() } else { await config.getToken() } }

    private func encoded(_ part: String) -> String { part.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? part }

    /// A refusal with its code, for the callers that act on one.
    private struct Refusal: LocalizedError {
        let code: String?
        let message: String
        let details: [String: CmsJSON]
        var errorDescription: String? { message }
    }

    private func call(_ path: String, _ method: String = "GET", _ body: [String: CmsJSON]? = nil) async throws -> CmsJSON {
        guard let url = URL(string: config.baseUrl + path) else { throw SiteServerError.refused("Bad address") }
        // Never a copy kept from before: a save is made from the copy read here.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        // Without it a theme's own colours come written out, and a save would write them back that way.
        request.setValue(CmsBlockRegistry.capabilities.joined(separator: ","), forHTTPHeaderField: CmsPrimitives.capabilitiesHeader)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try SiteJSON.encode(.object(body))
        }
        var (data, status) = try await send(request, as: await config.getToken())
        // Turned away before anything was done, so it can be asked again.
        if status == 401, let renew { (data, status) = try await send(request, as: await renew()) }
        let json = data.isEmpty ? .null : (try? SiteJSON.decode(data)) ?? .null
        guard (200..<300).contains(status) else {
            if status == 401 { throw SiteServerError.signedOut }
            if status == 403 { throw SiteServerError.notAllowed }
            let details = json.objectValue?.object("error") ?? [:]
            throw Refusal(code: details.string("code"), message: details.string("message") ?? json.objectValue?.string("error") ?? "Ripul answered \(status).", details: details)
        }
        return json
    }

    private func send(_ request: URLRequest, as token: String?) async throws -> (Data, Int) {
        guard let token, !token.isEmpty else { return (Data(), 401) }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw SiteServerError.unreachable
        }
    }
}
