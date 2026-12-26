import CoreGraphics
import Foundation
import Observation
import SwiftUI
import RipulCmsCore

/// The five sections of `BugDetailView`.
public enum BugDetailTab: String, CaseIterable, Hashable, Sendable {
    case details
    case evidence
    case comments
    case resolution
    case followUp

    public var label: String {
        switch self {
        case .details: return "Details"
        case .evidence: return "Evidence"
        case .comments: return "Comments"
        case .resolution: return "Resolution"
        case .followUp: return "Follow up"
        }
    }
}

/// Layout calculations for `BugDetailView`.
public enum BugDetailLayout {
    /// Extra bottom padding needed to lift a docked composer `gap` points clear of a floating
    /// bottom tab bar (`ripulBottomBarFrame`) without double-counting host safe-area insets
    /// and collapsing back to 0 when the keyboard lifts the view above the bar.
    public static func commentBarBottomClearance(
        detailMaxY: CGFloat,
        bottomBarFrame: CGRect?,
        gap: CGFloat = 8
    ) -> CGFloat {
        guard let bar = bottomBarFrame, detailMaxY > 0 else { return 0 }
        let overlap = detailMaxY - (bar.minY - gap)
        return overlap > 0 ? overlap : 0
    }
}

/// First-class numbered bug tracker for Ripul Projects and standalone bugs
/// (`chrome-extension/packages/api/src/bugs/bugs.ts`).
/// Workflow: `open` -> `in_progress` -> `fixed` -> `verified` (+ `wont_fix`, `duplicate`).

public enum BugStatus: String, Codable, CaseIterable, Sendable {
    case open
    case inProgress = "in_progress"
    case fixed
    case verified
    case wontFix = "wont_fix"
    case duplicate

    public var label: String {
        switch self {
        case .open: return "Open"
        case .inProgress: return "In Progress"
        case .fixed: return "Fixed"
        case .verified: return "Verified"
        case .wontFix: return "Won't Fix"
        case .duplicate: return "Duplicate"
        }
    }

    public var icon: String {
        switch self {
        case .open: return "ladybug"
        case .inProgress: return "wrench.and.screwdriver"
        case .fixed: return "checkmark.circle"
        case .verified: return "checkmark.seal.fill"
        case .wontFix: return "minus.circle"
        case .duplicate: return "doc.on.doc"
        }
    }

    public var isActive: Bool {
        switch self {
        case .open, .inProgress, .fixed: return true
        case .verified, .wontFix, .duplicate: return false
        }
    }

    public var isClosed: Bool { !isActive }

    public var color: Color {
        switch self {
        case .open: return .ripul(.danger)
        case .inProgress: return .ripul(.info)
        case .fixed: return .ripul(.warning)
        case .verified: return .ripul(.success)
        case .wontFix, .duplicate: return .ripul(.textTertiary)
        }
    }

    /// Statuses a user is allowed to set on `bug`, matching server permissions in `bugs.ts`.
    public static func allowedTransitions(for bug: ProjectBug) -> [BugStatus] {
        if bug.canTriage { return BugStatus.allCases }
        guard bug.canVerify else { return [bug.status] }
        var options: [BugStatus] = [bug.status]
        if bug.status == .fixed { options.append(.verified) }
        if bug.status == .fixed || bug.status.isClosed {
            if !options.contains(.open) { options.append(.open) }
        }
        return options
    }
}

public enum BugSeverity: String, Codable, CaseIterable, Sendable {
    case critical
    case high
    case medium
    case low

    public var label: String {
        switch self {
        case .critical: return "Critical"
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }

    public var color: Color {
        switch self {
        case .critical: return .ripul(.danger)
        case .high: return .ripul(.warning)
        case .medium: return .ripul(.info)
        case .low: return .ripul(.textTertiary)
        }
    }
}

public enum BugKind: String, Codable, CaseIterable, Sendable {
    case bug
    case feature
    case improvement

    public var label: String {
        switch self {
        case .bug: return "Bug"
        case .feature: return "Feature Request"
        case .improvement: return "Improvement"
        }
    }

    public var shortLabel: String {
        switch self {
        case .bug: return "Bug"
        case .feature: return "Feature"
        case .improvement: return "Improvement"
        }
    }

    public var icon: String {
        switch self {
        case .bug: return "ladybug"
        case .feature: return "sparkles"
        case .improvement: return "arrow.up.circle"
        }
    }

    public var color: Color {
        switch self {
        case .bug: return .ripul(.danger)
        case .feature: return .ripul(.accent)
        case .improvement: return .ripul(.info)
        }
    }
}

public enum BugPriority: String, Codable, CaseIterable, Sendable {
    case urgent
    case high
    case normal
    case low

    public var label: String {
        switch self {
        case .urgent: return "Urgent"
        case .high: return "High"
        case .normal: return "Normal"
        case .low: return "Low"
        }
    }

    public var icon: String {
        switch self {
        case .urgent: return "flame.fill"
        case .high: return "arrow.up"
        case .normal: return "equal"
        case .low: return "arrow.down"
        }
    }

    public var color: Color {
        switch self {
        case .urgent: return .ripul(.danger)
        case .high: return .ripul(.warning)
        case .normal: return .ripul(.info)
        case .low: return .ripul(.textTertiary)
        }
    }
}

public enum BugPlatformPresets {
    public static let standard: [String] = ["iOS", "Android", "Web", "Mac", "Backend"]

    public static func merged(with extras: [String]) -> [String] {
        var result = standard
        for item in extras {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !result.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                result.append(trimmed)
            }
        }
        return result
    }
}

public struct ProjectBug: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var projectId: String? = nil
    public var projectName: String? = nil
    public let number: Int
    public let title: String
    public let description: String
    public var kind: BugKind? = nil
    public let status: BugStatus
    public let severity: BugSeverity
    public var priority: BugPriority? = nil
    public var targetRelease: String? = nil
    public var platform: String? = nil
    public var component: String? = nil
    public var areaId: String? = nil
    public var areaName: String? = nil
    public var repoKey: String? = nil
    public var files: [String]? = nil
    public var labels: [String]? = nil
    public var reportedBy: String? = nil
    public let reportedById: String
    public let reportedByName: String
    public let reportedByKind: String
    public var reportedByChatId: String? = nil
    public var assigneeId: String? = nil
    public var assigneeName: String? = nil
    public var assigneeKind: String? = nil
    public var fixedIn: String? = nil
    public var fixedByName: String? = nil
    public var fixedAt: Double? = nil
    public var verifiedById: String? = nil
    public var verifiedByName: String? = nil
    public var verifiedAt: Double? = nil
    public var duplicateOf: String? = nil
    public var resolution: String? = nil
    public var followUp: String? = nil
    public var sourceObservationId: String? = nil
    public var reopenCount: Int = 0
    public var commentCount: Int = 0
    public var attachmentCount: Int? = nil
    public var role: String = "owner"
    public var canEdit: Bool = true
    public var canTriage: Bool = true
    public var canVerify: Bool = true
    public let createdAt: Double
    public let updatedAt: Double

    public var isMember: Bool { role == "member" }
    public var keyLabel: String { "B\(number)" }
    public var resolvedKind: BugKind { kind ?? .bug }
    public var attachmentsTotal: Int { attachmentCount ?? 0 }
}

public struct BugAttachment: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let bugId: String
    public var commentId: String? = nil
    /// "image" or "video"
    public let kind: String
    public let mediaType: String
    public let filename: String
    public let url: String
    public let size: Int
    public var width: Int? = nil
    public var height: Int? = nil
    public var durationMs: Int? = nil
    public var caption: String? = nil
    public let uploadedById: String
    public let uploadedByName: String
    public let uploadedByKind: String
    public var canDelete: Bool? = nil
    public let createdAt: Double

    public var isVideo: Bool { kind == "video" }
    public var isImage: Bool { kind == "image" }

    public var sizeLabel: String {
        if size <= 0 { return "Link" }
        if size < 1024 { return "\(size) B" }
        if size < 1024 * 1024 { return "\(size / 1024) KB" }
        return String(format: "%.1f MB", Double(size) / (1024.0 * 1024.0))
    }

    public var durationLabel: String? {
        guard let durationMs, durationMs > 0 else { return nil }
        let total = Int((Double(durationMs) / 1000.0).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

public struct BugComment: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let bugId: String
    public let authorId: String
    public let authorName: String
    public let authorKind: String
    public var chatId: String? = nil
    public let kind: String
    public let body: String
    public let createdAt: Double
    public let updatedAt: Double

    public var isStatusChange: Bool { kind == "status_change" }
    public var isAgent: Bool { authorKind == "agent" }
}

public struct BugCounts: Codable, Equatable, Sendable {
    public let open: Int
    public let inProgress: Int
    public let fixed: Int
    public let verified: Int
    public let total: Int
}

public struct BugProjectOption: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let role: String
}

public struct BugListPage: Codable, Equatable, Sendable {
    public let bugs: [ProjectBug]
    public let counts: BugCounts
    public let projects: [BugProjectOption]
    public var releases: [String]? = nil
    public var platforms: [String]? = nil
    public var components: [String]? = nil
    public var reporters: [String]? = nil
    public var labels: [String]? = nil
}

public struct BugFilter: Equatable, Hashable, Sendable {
    public var project: String? = nil
    /// "active", "closed", "all", or a single status rawValue
    public var status: String = "active"
    public var severity: String? = nil
    public var kind: String? = nil
    public var priority: String? = nil
    public var targetRelease: String? = nil
    public var platform: String? = nil
    public var component: String? = nil
    public var reportedBy: String? = nil
    public var search: String = ""
    public var limit: Int? = nil

    public init(project: String? = nil, status: String = "active", severity: String? = nil,
                kind: String? = nil, priority: String? = nil, targetRelease: String? = nil,
                platform: String? = nil, component: String? = nil, reportedBy: String? = nil,
                search: String = "", limit: Int? = nil) {
        self.project = project
        self.status = status
        self.severity = severity
        self.kind = kind
        self.priority = priority
        self.targetRelease = targetRelease
        self.platform = platform
        self.component = component
        self.reportedBy = reportedBy
        self.search = search
        self.limit = limit
    }
}

public struct BugCreateInput: Encodable, Sendable {
    public let title: String
    public var description: String? = nil
    public var kind: BugKind = .bug
    public var severity: BugSeverity = .medium
    public var priority: BugPriority? = nil
    public var targetRelease: String? = nil
    public var platform: String? = nil
    public var component: String? = nil
    public var reportedBy: String? = nil
    public var repoKey: String? = nil
    public var projectId: String? = nil
    public var areaId: String? = nil
    public var files: [String]? = nil
    public var labels: [String]? = nil
    public var force: Bool? = nil

    public init(title: String, description: String? = nil, kind: BugKind = .bug, severity: BugSeverity = .medium,
                priority: BugPriority? = nil, targetRelease: String? = nil, platform: String? = nil,
                component: String? = nil, reportedBy: String? = nil, repoKey: String? = nil, projectId: String? = nil, areaId: String? = nil,
                files: [String]? = nil, labels: [String]? = nil, force: Bool? = nil) {
        self.title = title
        self.description = description
        self.kind = kind
        self.severity = severity
        self.priority = priority
        self.targetRelease = targetRelease
        self.platform = platform
        self.component = component
        self.reportedBy = reportedBy
        self.repoKey = repoKey
        self.projectId = projectId
        self.areaId = areaId
        self.files = files
        self.labels = labels
        self.force = force
    }
}

public struct BugPatch: Encodable, Sendable {
    public var projectId: String? = nil
    public var title: String? = nil
    public var description: String? = nil
    public var kind: BugKind? = nil
    public var status: BugStatus? = nil
    public var severity: BugSeverity? = nil
    /// Priority raw value ("urgent", "high", "normal", "low"), or "" to clear.
    public var priority: String? = nil
    public var targetRelease: String? = nil
    public var platform: String? = nil
    public var component: String? = nil
    public var reportedBy: String? = nil
    public var repoKey: String? = nil
    public var areaId: String? = nil
    public var files: [String]? = nil
    public var labels: [String]? = nil
    public var fixedIn: String? = nil
    public var resolution: String? = nil
    public var followUp: String? = nil
    public var duplicateOf: String? = nil
    public var comment: String? = nil

    public init(projectId: String? = nil, title: String? = nil, description: String? = nil, kind: BugKind? = nil,
                status: BugStatus? = nil, severity: BugSeverity? = nil, priority: String? = nil,
                targetRelease: String? = nil, platform: String? = nil, component: String? = nil,
                reportedBy: String? = nil,
                repoKey: String? = nil, areaId: String? = nil, files: [String]? = nil, labels: [String]? = nil,
                fixedIn: String? = nil, resolution: String? = nil, followUp: String? = nil,
                duplicateOf: String? = nil, comment: String? = nil) {
        self.projectId = projectId
        self.title = title
        self.description = description
        self.kind = kind
        self.status = status
        self.severity = severity
        self.priority = priority
        self.targetRelease = targetRelease
        self.platform = platform
        self.component = component
        self.reportedBy = reportedBy
        self.repoKey = repoKey
        self.areaId = areaId
        self.files = files
        self.labels = labels
        self.fixedIn = fixedIn
        self.resolution = resolution
        self.followUp = followUp
        self.duplicateOf = duplicateOf
        self.comment = comment
    }
}

public enum BugCreateError: Error, Equatable, Sendable {
    case message(String)
    case lookAlike([ProjectBug], String)
}

extension PendingQuestionStore {
    public func listBugs(_ filter: BugFilter = BugFilter()) async -> BugListPage? {
        guard let token = historyToken() else { return nil }
        var query: [URLQueryItem] = [URLQueryItem(name: "status", value: filter.status)]
        if let project = filter.project { query.append(URLQueryItem(name: "project", value: project)) }
        if let severity = filter.severity { query.append(URLQueryItem(name: "severity", value: severity)) }
        if let kind = filter.kind { query.append(URLQueryItem(name: "kind", value: kind)) }
        if let priority = filter.priority { query.append(URLQueryItem(name: "priority", value: priority)) }
        if let targetRelease = filter.targetRelease { query.append(URLQueryItem(name: "targetRelease", value: targetRelease)) }
        if let platform = filter.platform { query.append(URLQueryItem(name: "platform", value: platform)) }
        if let component = filter.component { query.append(URLQueryItem(name: "component", value: component)) }
        if let reportedBy = filter.reportedBy { query.append(URLQueryItem(name: "reportedBy", value: reportedBy)) }
        if let limit = filter.limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty { query.append(URLQueryItem(name: "q", value: String(search.prefix(200)))) }
        guard let (status, data) = await Self.projectsCall("bugs", query: query, token: token), status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) { Self.decodeBugListPage(data) }.value
    }

    public func bugMetadataSuggestions(projectId: String? = nil) async -> (releases: [String], platforms: [String], components: [String], reporters: [String], labels: [String]) {
        guard let page = await listBugs(BugFilter(project: projectId, status: "all", limit: 1)) else {
            return ([], BugPlatformPresets.standard, [], [], [])
        }
        return (
            page.releases ?? [],
            BugPlatformPresets.merged(with: page.platforms ?? []),
            page.components ?? [],
            page.reporters ?? [],
            page.labels ?? []
        )
    }

    public func bugDetail(_ id: String) async -> (bug: ProjectBug, comments: [BugComment], attachments: [BugAttachment])? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("bugs/\(Self.pathPart(id))", token: token), status == 200 else { return nil }
        guard let reply = await Task.detached(priority: .userInitiated, operation: { Self.decodeBugDetailReply(data) }).value else {
            return nil
        }
        return (reply.bug, reply.comments, reply.attachments ?? [])
    }

    public func createBug(_ input: BugCreateInput) async -> Result<ProjectBug, BugCreateError> {
        guard let token = historyToken() else { return .failure(.message("Sign in to file bugs.")) }
        guard let (status, data) = await Self.projectsSend("bugs", method: "POST", body: input, token: token) else {
            return .failure(.message("Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status),
           let bug = await Task.detached(priority: .userInitiated, operation: { Self.decodeBugReply(data)?.bug }).value {
            return .success(bug)
        }
        if status == 409,
           let conflict = await Task.detached(priority: .userInitiated, operation: { Self.decodeLookAlikeReply(data) }).value,
           let matches = conflict.error?.lookAlike, !matches.isEmpty {
            return .failure(.lookAlike(matches, conflict.error?.message ?? "Similar active bugs already exist."))
        }
        return .failure(.message(Self.decodeErrorReply(data) ?? "Could not file bug. Try again."))
    }

    public func updateBug(_ id: String, _ patch: BugPatch) async -> Result<ProjectBug, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to update bugs.")) }
        guard let (status, data) = await Self.projectsSend("bugs/\(Self.pathPart(id))", method: "PATCH", body: patch, token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status),
           let bug = await Task.detached(priority: .userInitiated, operation: { Self.decodeBugReply(data)?.bug }).value {
            return .success(bug)
        }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "Could not update bug. Try again."))
    }

    public func addBugComment(_ bugId: String, body: String) async -> Result<BugComment, ProjectRequestError> {
        struct Body: Encodable, Sendable { let body: String }
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to comment.")) }
        guard let (status, data) = await Self.projectsSend("bugs/\(Self.pathPart(bugId))/comments", method: "POST", body: Body(body: body), token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status),
           let comment = await Task.detached(priority: .userInitiated, operation: { Self.decodeCommentReply(data)?.comment }).value {
            return .success(comment)
        }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "Could not post comment. Try again."))
    }

    public func deleteBug(_ id: String) async -> Result<Void, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to delete bugs.")) }
        guard let (status, data) = await Self.projectsCall("bugs/\(Self.pathPart(id))", method: "DELETE", token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status) { return .success(()) }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "Could not delete bug. Try again."))
    }

    public func promoteObservationToBug(_ observationId: String, projectId: String? = nil) async -> Result<(bug: ProjectBug, existing: Bool), ProjectRequestError> {
        struct Body: Encodable, Sendable { let observationId: String; let projectId: String? }
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to promote observations.")) }
        guard let (status, data) = await Self.projectsSend("bugs/from-observation", method: "POST", body: Body(observationId: observationId, projectId: projectId), token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status),
           let reply = await Task.detached(priority: .userInitiated, operation: { Self.decodePromoteReply(data) }).value {
            return .success((reply.bug, reply.existing ?? false))
        }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "Could not promote observation. Try again."))
    }

    public func uploadBugAttachment(
        bugId: String,
        data: Data,
        mediaType: String,
        filename: String,
        commentId: String? = nil,
        caption: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationMs: Int? = nil
    ) async -> Result<BugAttachment, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to upload evidence.")) }
        if let standaloneTransport = PendingQuestionStore.standaloneApiTransport {
            let fullPath = Self.attachmentUploadPath(
                bugId: bugId, filename: filename, commentId: commentId, caption: caption,
                width: width, height: height, durationMs: durationMs
            )
            guard let (status, replyData) = await standaloneTransport("POST", fullPath, ["Content-Type": mediaType], data) else {
                return .failure(ProjectRequestError(message: "Upload failed: Mac could not be reached."))
            }
            return Self.parseAttachmentStatus(status, data: replyData)
        }
        guard let request = Self.attachmentUploadRequest(
            bugId: bugId, mediaType: mediaType, filename: filename, size: data.count,
            commentId: commentId, caption: caption, width: width, height: height, durationMs: durationMs,
            token: token, timeout: 120
        ) else {
            return .failure(ProjectRequestError(message: "Invalid attachment upload URL."))
        }
        do {
            let (replyData, response) = try await URLSession.shared.upload(for: request, from: data)
            return Self.parseAttachmentResponse(replyData, response: response)
        } catch {
            return .failure(ProjectRequestError(message: "Upload failed: \(error.localizedDescription)"))
        }
    }

    public func uploadBugAttachmentFile(
        bugId: String,
        fileURL: URL,
        mediaType: String,
        filename: String,
        size: Int,
        commentId: String? = nil,
        caption: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationMs: Int? = nil
    ) async -> Result<BugAttachment, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to upload evidence.")) }
        if let standaloneTransport = PendingQuestionStore.standaloneApiTransport {
            let fullPath = Self.attachmentUploadPath(
                bugId: bugId, filename: filename, commentId: commentId, caption: caption,
                width: width, height: height, durationMs: durationMs
            )
            let fileData: Data
            do {
                fileData = try await Task.detached(priority: .utility) { try Data(contentsOf: fileURL) }.value
            } catch {
                return .failure(ProjectRequestError(message: "Video upload failed: \(error.localizedDescription)"))
            }
            guard let (status, replyData) = await standaloneTransport("POST", fullPath, ["Content-Type": mediaType], fileData) else {
                return .failure(ProjectRequestError(message: "Video upload failed: Mac could not be reached."))
            }
            return Self.parseAttachmentStatus(status, data: replyData)
        }
        guard let request = Self.attachmentUploadRequest(
            bugId: bugId, mediaType: mediaType, filename: filename, size: size,
            commentId: commentId, caption: caption, width: width, height: height, durationMs: durationMs,
            token: token, timeout: 300
        ) else {
            return .failure(ProjectRequestError(message: "Invalid attachment upload URL."))
        }
        do {
            let (replyData, response) = try await URLSession.shared.upload(for: request, fromFile: fileURL)
            return Self.parseAttachmentResponse(replyData, response: response)
        } catch {
            return .failure(ProjectRequestError(message: "Video upload failed: \(error.localizedDescription)"))
        }
    }

    public func deleteBugAttachment(bugId: String, attachmentId: String) async -> Result<Void, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to delete attachments.")) }
        let path = "bugs/\(Self.pathPart(bugId))/attachments/\(Self.pathPart(attachmentId))"
        guard let (status, data) = await Self.projectsCall(path, method: "DELETE", token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if (200...299).contains(status) { return .success(()) }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "Could not delete attachment."))
    }

    nonisolated private static func attachmentUploadPath(
        bugId: String, filename: String, commentId: String?, caption: String?, width: Int?, height: Int?, durationMs: Int?
    ) -> String {
        var components = URLComponents()
        components.path = "/v1/bugs/\(pathPart(bugId))/attachments"
        var items: [URLQueryItem] = [URLQueryItem(name: "filename", value: filename)]
        if let commentId, !commentId.isEmpty { items.append(URLQueryItem(name: "commentId", value: commentId)) }
        if let caption, !caption.isEmpty { items.append(URLQueryItem(name: "caption", value: caption)) }
        if let width, width > 0 { items.append(URLQueryItem(name: "width", value: String(width))) }
        if let height, height > 0 { items.append(URLQueryItem(name: "height", value: String(height))) }
        if let durationMs, durationMs > 0 { items.append(URLQueryItem(name: "durationMs", value: String(durationMs))) }
        components.queryItems = items
        return components.string ?? "/v1/bugs/\(pathPart(bugId))/attachments"
    }

    nonisolated private static func attachmentUploadRequest(
        bugId: String, mediaType: String, filename: String, size: Int,
        commentId: String?, caption: String?, width: Int?, height: Int?, durationMs: Int?,
        token: String, timeout: TimeInterval
    ) -> URLRequest? {
        guard var components = URLComponents(string: "\(RipulDomain.llmProxyURL)/v1/bugs/\(pathPart(bugId))/attachments") else {
            return nil
        }
        var items: [URLQueryItem] = [URLQueryItem(name: "filename", value: filename)]
        if let commentId, !commentId.isEmpty { items.append(URLQueryItem(name: "commentId", value: commentId)) }
        if let caption, !caption.isEmpty { items.append(URLQueryItem(name: "caption", value: caption)) }
        if let width, width > 0 { items.append(URLQueryItem(name: "width", value: String(width))) }
        if let height, height > 0 { items.append(URLQueryItem(name: "height", value: String(height))) }
        if let durationMs, durationMs > 0 { items.append(URLQueryItem(name: "durationMs", value: String(durationMs))) }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaType, forHTTPHeaderField: "Content-Type")
        request.setValue(String(size), forHTTPHeaderField: "Content-Length")
        request.timeoutInterval = timeout
        return request
    }

    nonisolated private static func parseAttachmentStatus(_ status: Int, data: Data) -> Result<BugAttachment, ProjectRequestError> {
        if (200...299).contains(status), let att = decodeAttachmentReply(data)?.attachment {
            return .success(att)
        }
        return .failure(ProjectRequestError(message: decodeErrorReply(data) ?? "Upload failed (HTTP \(status))."))
    }

    nonisolated private static func parseAttachmentResponse(_ data: Data, response: URLResponse) -> Result<BugAttachment, ProjectRequestError> {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return parseAttachmentStatus(status, data: data)
    }

    struct BugReply: Decodable { let bug: ProjectBug }
    struct BugDetailReply: Decodable { let bug: ProjectBug; let comments: [BugComment]; let attachments: [BugAttachment]? }
    struct BugAttachmentReply: Decodable { let attachment: BugAttachment }
    struct BugCommentReply: Decodable { let comment: BugComment }
    struct PromoteReply: Decodable { let bug: ProjectBug; let existing: Bool? }
    struct LookAlikeReply: Decodable {
        struct Inner: Decodable { let message: String?; let lookAlike: [ProjectBug]? }
        let error: Inner?
    }

    nonisolated static func decodeBugListPage(_ data: Data) -> BugListPage? {
        try? JSONDecoder().decode(BugListPage.self, from: data)
    }

    nonisolated static func decodeBugDetailReply(_ data: Data) -> BugDetailReply? {
        try? JSONDecoder().decode(BugDetailReply.self, from: data)
    }

    nonisolated static func decodeAttachmentReply(_ data: Data) -> BugAttachmentReply? {
        try? JSONDecoder().decode(BugAttachmentReply.self, from: data)
    }

    nonisolated static func decodeBugReply(_ data: Data) -> BugReply? {
        try? JSONDecoder().decode(BugReply.self, from: data)
    }

    nonisolated static func decodeCommentReply(_ data: Data) -> BugCommentReply? {
        try? JSONDecoder().decode(BugCommentReply.self, from: data)
    }

    nonisolated static func decodePromoteReply(_ data: Data) -> PromoteReply? {
        try? JSONDecoder().decode(PromoteReply.self, from: data)
    }

    nonisolated static func decodeLookAlikeReply(_ data: Data) -> LookAlikeReply? {
        try? JSONDecoder().decode(LookAlikeReply.self, from: data)
    }
}
