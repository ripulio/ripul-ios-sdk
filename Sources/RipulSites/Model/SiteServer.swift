import Foundation
import RipulCmsCore

/// One site in the list: enough to show and choose it, without its pages.
public struct SiteSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var slug: String?
    public var summary: String?
    public var updatedAt: Date?
    public var pageCount: Int
    /// It has a tab bar, so it is an app as well as a website.
    public var isApp: Bool
    /// Drafts nobody has published yet.
    public var draftCount: Int
    /// The site whose pages it shows, when it is a wrapper: those are changed there.
    public var showsPagesOf: String?
    /// The site it only serves: a website of its pages, or what its server calls on. They are listed together.
    public var partOf: String?
    /// Kept, and out of the way.
    public var isAway: Bool
    /// The folder it is in. Nil at the top.
    public var folderId: SiteFolder.ID?
    /// The site's main colour, as its theme writes it.
    public var colour: String?

    init?(json: CmsJSON) {
        guard let object = json.objectValue, let id = object.string("id") else { return nil }
        self.id = id
        name = object.string("name") ?? object.string("slug") ?? id
        slug = object.string("slug")
        summary = object.string("description")
        updatedAt = SiteDates.date(object.string("updatedAt"))
        // The light list counts them; an older server sends the whole site.
        let site = SiteDocument(json: object)
        pageCount = object.double("pageCount").map(Int.init) ?? site.pageIds.count
        isApp = object.bool("isApp") ?? !site.tabs.isEmpty
        draftCount = object.double("draftCount").map(Int.init) ?? 0
        showsPagesOf = object.object("wrapperOf")?.string("baseCmsId") ?? object.object("wrapper")?.string("baseCmsId")
        partOf = object.string("partOf") ?? showsPagesOf
        isAway = object.bool("putAway") ?? false
        folderId = object.string("folderId")
        colour = object.string("colour") ?? json[["theme", "palette", "primary"]]?.stringValue
    }
}

/// A folder that sites are kept in, and other folders. It is everybody's who manages the sites.
public struct SiteFolder: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    /// The folder it is in. Nil at the top.
    public var parentId: String?

    init(id: String, name: String, parentId: String? = nil) { (self.id, self.name, self.parentId) = (id, name, parentId) }

    init?(json: CmsJSON?) {
        guard let object = json?.objectValue, let id = object.string("id"), let name = object.string("name") else { return nil }
        self.init(id: id, name: name, parentId: object.string("parentId"))
    }
}

/// Every site, and the folders they are kept in.
public struct SiteList: Equatable, Sendable {
    public var sites: [SiteSummary]
    public var folders: [SiteFolder]

    public init(sites: [SiteSummary] = [], folders: [SiteFolder] = []) { (self.sites, self.folders) = (sites, folders) }
}

/// A copy of a site being worked on: a branch, in the web designer's words.
public struct SiteDraft: Identifiable, Equatable, Sendable {
    /// The draft's own site id, which every CMS tool takes.
    public let id: String
    public let siteId: String
    public let name: String
    public let summary: String?
    public let slug: String?
    public let updatedAt: Date?
    public let createdBy: String?
    public let isPublished: Bool
    /// The live site has been saved since the draft last took its changes.
    public let isBehind: Bool
    /// The version of the live site it was made from.
    public let startedFrom: String?

    init?(json: CmsJSON?) {
        guard let object = json?.objectValue, let id = object.string("cmsId"), let siteId = object.string("parentCmsId") else { return nil }
        self.id = id
        self.siteId = siteId
        name = object.string("name") ?? "draft"
        summary = object.string("description")
        slug = object.string("slug")
        updatedAt = SiteDates.date(object.string("updatedAt") ?? object.string("createdAt"))
        createdBy = object.string("createdBy")
        isPublished = object.string("status") == "merged"
        isBehind = object.bool("behindMain") ?? false
        startedFrom = object.string("baseVersionId")
    }
}

/// One thing a draft changes, in the server's words ("Block text “title”").
public struct SiteChange: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case added, modified, removed }
    public let id: String
    public let area: String
    public let label: String
    public let kind: Kind

    init?(json: CmsJSON) {
        guard let object = json.objectValue, let path = object.string("path") else { return nil }
        id = path
        area = object.string("area") ?? ""
        label = object.string("label") ?? path
        kind = Kind(rawValue: object.string("kind") ?? "") ?? .modified
    }
}

/// Something changed both in the draft and on the live site since.
public struct SiteConflict: Identifiable, Equatable, Sendable {
    /// Its path in the site, which a choice is given by.
    public let id: String
    public let label: String
    /// What each side has there now. Nil: that side took it away.
    public let mine: CmsJSON?
    public let live: CmsJSON?

    init?(json: CmsJSON) {
        guard let object = json.objectValue, let path = object.string("path") else { return nil }
        id = path
        label = object.string("label") ?? path
        mine = object["branch"]
        live = object["target"]
    }
}

/// What publishing a draft would do.
public struct SiteReview: Equatable, Sendable {
    public var changes: [SiteChange]
    public var conflicts: [SiteConflict]
    /// What the server would refuse, in its words.
    public var problems: [String]
    /// The version of the live site the draft was made from.
    public var startedFrom: String?
    public var isEmpty: Bool { changes.isEmpty && conflicts.isEmpty && problems.isEmpty }
}

/// A whole-site snapshot the server keeps.
public struct SiteVersion: Identifiable, Equatable, Sendable {
    public let id: String
    public let number: Int
    public let label: String?
    public let kind: String
    public let createdAt: Date?

    init?(json: CmsJSON?) {
        guard let object = json?.objectValue, let id = object.string("versionId") else { return nil }
        self.id = id
        number = object.double("seq").map(Int.init) ?? 0
        label = object.string("label")
        kind = object.string("kind") ?? "manual"
        createdAt = SiteDates.date(object.string("createdAt"))
    }

    /// What it is, for a list: the server's labels for the ones it keeps itself speak of branches and merges.
    public var title: String {
        func draft(_ mark: Character) -> String { label?.split(separator: mark).last.map { "“\($0.trimmingCharacters(in: .whitespaces))”" } ?? "a draft" }
        switch kind {
        case "branch_base": return "When \(draft(":")) was started"
        case "pre_merge": return "Before \(draft("\"")) was published"
        case "pre_restore": return label?.range(of: #"\d+$"#, options: .regularExpression).map { "Before going back to version \(label![$0])" } ?? "Before going back"
        default: return label ?? "Version \(number)"
        }
    }
}

public enum SiteServerError: Error, Equatable, LocalizedError {
    /// Someone else saved since this copy was read.
    case changedElsewhere
    /// Publishing hit changes made to the same things on the live site.
    case conflicts([SiteConflict])
    /// The server said no, and why.
    case refused(String)
    case notAllowed
    /// No sign-in that Ripul accepts, even a new one.
    case signedOut
    case unreachable

    public var errorDescription: String? {
        switch self {
        case .changedElsewhere: "This was changed somewhere else since you opened it."
        case .conflicts(let list): list.count == 1 ? "The live site has a newer version of one of your changes." : "The live site has newer versions of \(list.count) of your changes."
        case .refused(let why): why
        case .notAllowed: "Your account can't manage sites."
        case .signedOut: "Ripul couldn't check your sign-in. Try again, or sign in again."
        case .unreachable: "Ripul can't be reached. Check your connection."
        }
    }
}

/// Everything the Sites section asks of the server.
public protocol SiteServer: Sendable {
    /// Read rows as anyone with this site key would, instead of as the person signed in. Nil for the real server.
    var visitorKey: String? { get }
    /// The sign-in of whoever is working on the sites, asked for afresh. Nil when there is no asking.
    func freshToken() async -> String?
    func list() async throws -> SiteList
    func site(_ id: String) async throws -> SiteDocument
    /// When a site was last changed, by anybody: cheap to ask, where the site itself is not. Nil when it can't be told.
    func lastChange(of id: String) async throws -> String?
    /// Saves the parts given, and returns when. Refuses (`changedElsewhere`) when the site is newer than `base`.
    func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String
    func drafts(of siteId: String) async throws -> [SiteDraft]
    func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft
    func review(_ draft: SiteDraft) async throws -> SiteReview
    /// Puts the draft on the live site and removes the draft. `keeping` settles what changed on both, by the
    /// conflict's id; one it doesn't settle is thrown (`conflicts`). Returns the version that undoes it.
    func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion?
    func discard(_ draft: SiteDraft) async throws
    /// The site as a version kept it.
    func site(_ siteId: String, asOf version: String) async throws -> SiteDocument
    func versions(of siteId: String) async throws -> [SiteVersion]
    func keepVersion(of siteId: String, label: String) async throws -> SiteVersion?
    func restore(_ version: SiteVersion, of siteId: String) async throws
    /// Takes a site away for good, its drafts with it. Refuses one whose pages another site shows.
    func delete(_ siteId: String) async throws

    /// Makes a folder in another, or at the top, with sites in it.
    func makeFolder(named name: String, in parent: SiteFolder.ID?, holding sites: [SiteSummary.ID]) async throws -> SiteFolder
    /// Gives a folder its name, and its place, as they are here.
    func change(_ folder: SiteFolder) async throws
    /// Takes a folder away. What is in it goes to where the folder was.
    func delete(_ folder: SiteFolder) async throws
    /// Puts sites in a folder, or at the top. It is no change to them.
    func move(_ sites: [SiteSummary.ID], to folder: SiteFolder.ID?) async throws
}

extension SiteServer {
    public var visitorKey: String? { nil }
    public func freshToken() async -> String? { nil }
    public func lastChange(of id: String) async throws -> String? { nil }
    public func sites() async throws -> [SiteSummary] { try await list().sites }

    /// Gives a site another name, and leaves everything else as whoever saved last has it.
    public func rename(_ siteId: String, to name: String) async throws {
        _ = try await save(siteId, ["name": .string(name)], base: try await site(siteId).updatedAt)
    }

    /// Puts a site out of the way in the list, or back in it. Nothing changes for whoever uses it.
    public func putAway(_ siteId: String, _ isAway: Bool) async throws {
        _ = try await save(siteId, ["putAway": .bool(isAway)], base: try await site(siteId).updatedAt)
    }
}

public enum SitePreference: String, Sendable { case mine = "branch", live = "main" }

enum SiteDates {
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")))
    }
}

/// One tab of the app a site is.
public struct SiteTab: Equatable, Sendable {
    public let label: String
    public let symbol: String?
    public let pageSlug: String?
}

extension SiteDocument {
    /// The tab bar's block, on the site's shell page.
    var tabBar: (ref: SiteBlockRef, block: [String: CmsJSON])? {
        let pages = [json.string("shellPageId")].compactMap { $0 } + pageIds
        for id in pages {
            var found: [String: CmsJSON]?
            walk(id) { _, blocks in
                found = blocks.lazy.compactMap(\.objectValue).first { $0.string("type") == "tabBar" }
                return found == nil
            }
            if let found, let blockId = found.string("id") { return (SiteBlockRef(pageId: id, blockId: blockId), found) }
        }
        return nil
    }

    public var tabs: [SiteTab] {
        (tabBar?.block.object("props")?["items"]?.arrayValue ?? []).compactMap(\.objectValue).map {
            SiteTab(label: $0.string("label") ?? "", symbol: $0.string("icon"), pageSlug: $0.string("targetPageSlug"))
        }
    }

    /// The top-level parts that differ from `other`: what a save sends. One taken away is sent as null.
    func parts(differingFrom other: SiteDocument) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for key in Self.editedParts where json[key] != other.json[key] { out[key] = json[key] ?? .null }
        return out
    }

    /// What the editor may change. The rest (queries, tables, connections) belongs to other tools. Of the site's saved actions it
    /// changes the forms (`SiteForm`).
    static let editedParts = ["pages", "theme", "landingPageId", "loginPageId", "shellPageId", "name", "description", "mutations"]

    mutating func markSaved(at time: String) { set(["updatedAt"], to: .string(time)) }
}
