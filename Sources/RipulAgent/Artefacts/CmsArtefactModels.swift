import Foundation
import RipulCmsCore

/// Feature switch for CMS Artefacts (`cms/v1`), on by default in v1.1 with instant kill-switch (`false`).
public enum CmsArtefactFeature {
    public static let defaultsKey = "ripul.artefacts.cmsV1.enabled"

    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    public static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: defaultsKey)
    }
}

public struct CmsArtefactWidgetHighlightData: Decodable, Equatable, Identifiable, Sendable {
    public let label: String
    public let value: String
    public let tone: String?
    public var id: String { label }
}

public struct CmsArtefactWidgetData: Decodable, Equatable, Sendable {
    public let headline: String?
    public let subtitle: String?
    public let highlights: [CmsArtefactWidgetHighlightData]?
    public let openLabel: String?
}

public struct CmsArtefactBlockData: Decodable, Equatable, Identifiable, @unchecked Sendable {
    public let id: String
    public let type: String
    public let props: [String: CmsJSON]
    public let children: [CmsArtefactBlockData]?
    public let tabKey: String?

    public init(
        id: String,
        type: String,
        props: [String: CmsJSON],
        children: [CmsArtefactBlockData]? = nil,
        tabKey: String? = nil
    ) {
        self.id = id
        self.type = type
        self.props = props
        self.children = children
        self.tabKey = tabKey
    }
}

public struct CmsArtefactDefinitionData: Decodable, Equatable, Sendable {
    public let runtime: String
    public let title: String
    public let description: String
    public let projectId: String?
    public let defaultAgentId: String?
    public let submitMode: String?
    public let surfaceInWaitingOnYou: Bool?
    public let widget: CmsArtefactWidgetData?
    public let blocks: [CmsArtefactBlockData]

    public var isInstantSubmit: Bool { submitMode == "instant" }
}

public struct CmsArtefactProjectRefData: Decodable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let coordinatorChatId: String?

    public init(id: String, name: String, coordinatorChatId: String? = nil) {
        self.id = id
        self.name = name
        self.coordinatorChatId = coordinatorChatId
    }
}

public struct CmsArtefactDraftEntryData: Codable, Equatable, Sendable {
    public var choice: String?
    public var choices: [String]?
    public var note: String?
    public var updatedAt: String?

    public init(choice: String? = nil, choices: [String]? = nil, note: String? = nil, updatedAt: String? = nil) {
        self.choice = choice
        self.choices = choices
        self.note = note
        self.updatedAt = updatedAt
    }
}

public struct CmsArtefactDraftData: Codable, Equatable, Sendable {
    public let artefactId: String
    public let revision: Int
    public var answers: [String: CmsArtefactDraftEntryData]
    public let updatedAt: String
}

public struct CmsArtefactDraftEnvelope: Decodable, Sendable {
    public let draft: CmsArtefactDraftData
}

public struct CmsArtefactCommitRecordData: Decodable, Equatable, Sendable {
    public let itemKey: String
    public let decisionId: String?
    public let decisionNumber: Int?
    public let questionAnswered: Bool?
    public let bugCommented: Bool?
    public let warning: String?
    public let awaitingSignOff: Bool?
    public let agreedCount: Int?
    public let requiredCount: Int?
    public let conflicting: Bool?
    public let signers: [String]?
}

public struct CmsArtefactCommitResultData: Decodable, Equatable, Sendable {
    public let committed: [CmsArtefactCommitRecordData]
    public let notifiedChatId: String?
    public let notified: Bool?
    public let remainingDraft: CmsArtefactDraftData
}

public struct CmsArtefactBugSummary: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let number: Int
    public let title: String
    public let description: String?
    public let status: String
    public let severity: String
    public let priority: String?
    public let platform: String?
    public let targetRelease: String?
    public let reportedBy: String?
    public let commentCount: Int?
    public let attachmentCount: Int?
}

public struct CmsArtefactBugEnvelope: Decodable, Sendable {
    public let bug: CmsArtefactBugSummary
}

public struct CmsArtefactBugsEnvelope: Decodable, Sendable {
    public let bugs: [CmsArtefactBugSummary]
}

public struct CmsArtefactBugComment: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let authorName: String?
    public let body: String
    public let createdAt: Double?
}

public struct CmsArtefactBugAttachment: Decodable, Equatable, Identifiable, Sendable {
    public let attachmentId: String?
    public let kind: String?
    public let mediaType: String?
    public let filename: String?
    public let url: String
    public let caption: String?
    public let width: Int?
    public let height: Int?
    public let durationMs: Double?
    public let createdAt: Double?
    public var id: String { attachmentId ?? url }

    public var isVideo: Bool {
        kind == "video" || (mediaType?.lowercased().hasPrefix("video/") == true)
    }

    enum CodingKeys: String, CodingKey {
        case attachmentId = "id"
        case kind, mediaType, filename, url, caption, width, height, durationMs, createdAt
    }
}

public struct CmsArtefactBugDetailEnvelope: Decodable, Sendable {
    public let bug: CmsArtefactBugSummary
    public let comments: [CmsArtefactBugComment]?
    public let attachments: [CmsArtefactBugAttachment]?
}

public struct CmsArtefactDecisionSummary: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let projectId: String
    public let number: Int
    public let level: String
    public let title: String
    public let decision: String
    public let optionsNotTaken: [String]?
    public let decidedBy: String?
    public let sourceQuestionId: String?
    public let state: String
}

public struct CmsArtefactDecisionsEnvelope: Decodable, Sendable {
    public let decisions: [CmsArtefactDecisionSummary]
}

public struct CmsArtefactStanceData: Decodable, Equatable, Identifiable, Sendable {
    public let itemKey: String
    public let userId: String
    public let userName: String
    public let choice: String
    public let choices: [String]?
    public let note: String?
    public let updatedAt: String
    public var id: String { "\(itemKey):\(userId)" }
}

public struct CmsArtefactChecklistItemState: Decodable, Equatable, Sendable {
    public let blockId: String
    public let itemId: String
    public let checked: Bool
    public let checkedById: String?
    public let checkedByName: String?
    public let checkedByKind: String?
    public let note: String?
    public let updatedAt: String
}

public struct CmsArtefactChecklistMutationEnvelope: Decodable, Sendable {
    public let item: CmsArtefactChecklistItemState
    public let checklists: [String: [String: CmsArtefactChecklistItemState]]
}

public struct CmsArtefactLiveSummary: Decodable, Equatable, Sendable {
    public let totalQuestions: Int
    public let decidedQuestions: Int
    public let openQuestions: Int
    public let checklistTotal: Int
    public let checklistDone: Int
    public let openBugs: Int?
    public let discussedItems: Int?
}

public struct CmsArtefactStateEnvelope: Decodable, Sendable {
    public let artefactId: String
    public let latestRevision: Int
    public let version: Int?
    public let updatedAt: String?
    public let project: CmsArtefactProjectRefData?
    public let summary: CmsArtefactLiveSummary
    public let stances: [String: [CmsArtefactStanceData]]
    public let checklists: [String: [String: CmsArtefactChecklistItemState]]
    public let threadCounts: [String: Int]?
}

public struct CmsArtefactObservationSummary: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String?
    public let severity: String
    public let category: String
    public let kind: String?
    public let status: String
    public let files: [String]?
    public let resolution: String?
}

public struct CmsArtefactBuildDetail: Decodable, Equatable, Sendable {
    public let track: String?
    public let outcome: String?
    public let commit: String?
    public let error: String?
    public let machine: String?
}

public struct CmsArtefactBuildSummary: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let key: String?
    public let title: String
    public let chatId: String?
    public let at: Double
    public let detail: CmsArtefactBuildDetail?
}

public struct CmsArtefactProjectProgressEnvelope: Decodable, Sendable {
    public let observations: [CmsArtefactObservationSummary]?
    public let builds: [CmsArtefactBuildSummary]?
}

public struct CmsArtefactRevisionSnapshot: Decodable, Sendable {
    public let revision: Int
    public let definition: CmsArtefactDefinitionData
}

public struct CmsArtefactDetailReloadEnvelope: Decodable, Sendable {
    public let revision: CmsArtefactRevisionSnapshot
}

public struct CmsArtefactHeaderData: Decodable, Sendable {
    public let id: String
    public let title: String
    public let latestRevision: Int
}

public struct CmsArtefactAccessData: Decodable, Sendable {
    public let read: Bool
    public let run: Bool
}

public struct CmsArtefactDetailCardEnvelope: Decodable, Sendable {
    public let artefact: CmsArtefactHeaderData
    public let access: CmsArtefactAccessData
    public let project: CmsArtefactProjectRefData?
    public let revision: CmsArtefactRevisionSnapshot
}

/// Extract all `ripulQuestion` blocks from a `cms/v1` block tree in presentation order.
public func collectCmsArtefactQuestionBlocks(from blocks: [CmsArtefactBlockData]) -> [CmsArtefactBlockData] {
    var out: [CmsArtefactBlockData] = []
    for b in blocks {
        if b.type == "ripulQuestion" { out.append(b) }
        if let children = b.children {
            out.append(contentsOf: collectCmsArtefactQuestionBlocks(from: children))
        }
    }
    return out
}
