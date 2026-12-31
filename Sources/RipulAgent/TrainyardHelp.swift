import Foundation

/// Deep-link target for opening a specific section of a Ripul Help article inside `HelpCenterSheet`.
public struct RipulHelpArticleTarget: Equatable, Identifiable {
    public let article: String
    public let section: String?

    public var id: String {
        if let section, !section.isEmpty { return "\(article)#\(section)" }
        return article
    }

    public init(article: String, section: String? = nil) {
        self.article = article
        let trimmed = section?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.section = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public var notificationUserInfo: [String: String] {
        var info: [String: String] = ["article": article]
        if let section { info["section"] = section }
        return info
    }

    public init?(_ note: Notification) {
        guard let rawArticle = note.userInfo?["article"] as? String else { return nil }
        let article = rawArticle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !article.isEmpty else { return nil }
        let section = note.userInfo?["section"] as? String
        self.init(article: article, section: section)
    }
}

public extension Notification.Name {
    /// Posted by chat cards (such as Trainyard notice/job cards) to open the host app's
    /// `HelpCenterSheet` directly at a deep-linked article section.
    static let ripulHelpArticleOpened = Notification.Name("ripulHelpArticleOpened")
}

/// Canonical section anchors in `website/content/helpContent.ts` (`trainyard-cards` article).
/// `website/tests/screen-help.ts` verifies that every raw value declared here exists as an `id`
/// in `website/public/help/trainyard-cards/index.html`.
public enum TrainyardHelpSection: String, CaseIterable, Equatable {
    case processReaper = "process-reaper"
    case processStopped = "process-stopped"
    case hostUpdateInterrupted = "host-update-interrupted"
    case stallHungChild = "stall-hung-child"
    case stallTurnRecovered = "stall-turn-recovered"
    case jobSucceeded = "job-succeeded"
    case jobFailed = "job-failed"
    case jobStopped = "job-stopped"
    case jobEnded = "job-ended"
    case jobWaiting = "job-waiting"
    case jobOverdue = "job-overdue"
    case jobSilent = "job-silent"
    case jobHighLoad = "job-high-load"
    case jobArtifactReady = "job-artifact-ready"
    case trainShipped = "train-shipped"
    case trainFailed = "train-failed"
    case trainCancelled = "train-cancelled"
    case trainWaitingUncommitted = "train-waiting-uncommitted"
    case trainWaitingRequirements = "train-waiting-requirements"
    case trainArrivalIssue = "train-arrival-issue"
    case requestDropped = "request-dropped"
    case requestWithdrawn = "request-withdrawn"
    case batchFinished = "batch-finished"
    case jobsDigest = "jobs-digest"
    case poolLeaseGranted = "pool-lease-granted"
    case internalDiskUsage = "internal-disk-usage"
    case warmSlotAutoParked = "warm-slot-auto-parked"
    case warmSlotReassigned = "warm-slot-reassigned"
    case weeklyRepoTidy = "weekly-repo-tidy"
    case liveJob = "live-job"
    case liveTrain = "live-train"
    case liveBatch = "live-batch"
    case livePoolWait = "live-pool-wait"
    case liveBuildSlot = "live-build-slot"
    case trainyardFileCopy = "trainyard-file-copy"

    public static let articleId = "trainyard-cards"

    public var label: String {
        switch self {
        case .processReaper: return "Process reaper"
        case .processStopped: return "Process stopped"
        case .hostUpdateInterrupted: return "Mac host update interrupted work"
        case .stallHungChild: return "Stall watchdog: hung child stopped"
        case .stallTurnRecovered: return "Stall watchdog: turn recovered"
        case .jobSucceeded: return "Background job succeeded"
        case .jobFailed: return "Background job failed"
        case .jobStopped: return "Background job stopped"
        case .jobEnded: return "Background job ended unexpectedly"
        case .jobWaiting: return "Background job waiting"
        case .jobOverdue: return "Background job overdue"
        case .jobSilent: return "Background job silent"
        case .jobHighLoad: return "Background job high local load"
        case .jobArtifactReady: return "Background job artifact ready"
        case .trainShipped: return "Train shipped"
        case .trainFailed: return "Train failed"
        case .trainCancelled: return "Train cancelled"
        case .trainWaitingUncommitted: return "Train waiting on uncommitted changes"
        case .trainWaitingRequirements: return "Train waiting on Mac requirements"
        case .trainArrivalIssue: return "Post-ship arrival step failed or dropped"
        case .requestDropped: return "Train request dropped"
        case .requestWithdrawn: return "Train request withdrawn"
        case .batchFinished: return "Batch finished"
        case .jobsDigest: return "Finished jobs digest"
        case .poolLeaseGranted: return "Device or pool lease granted"
        case .internalDiskUsage: return "Internal disk usage"
        case .warmSlotAutoParked: return "Warm slot auto-parked"
        case .warmSlotReassigned: return "Warm slot reassigned"
        case .weeklyRepoTidy: return "Weekly repo tidy"
        case .liveJob: return "Live background job"
        case .liveTrain: return "Live release train"
        case .liveBatch: return "Live distributed batch"
        case .livePoolWait: return "Waiting for a device or pool slot"
        case .liveBuildSlot: return "Build slot in use or waiting"
        case .trainyardFileCopy: return "Trainyard asks to copy missing files"
        }
    }

    public var target: RipulHelpArticleTarget {
        RipulHelpArticleTarget(article: Self.articleId, section: rawValue)
    }

    public func open() {
        NotificationCenter.default.post(
            name: .ripulHelpArticleOpened,
            object: nil,
            userInfo: target.notificationUserInfo
        )
    }
}

public extension NativeTrainyardJobNotice {
    /// Contextual help section for this background job notice card.
    var helpSection: TrainyardHelpSection {
        switch outcome {
        case .succeeded: return .jobSucceeded
        case .failed: return .jobFailed
        case .stopped: return .jobStopped
        case .unknown: return .jobEnded
        case .waiting: return .jobWaiting
        case .overdue: return .jobOverdue
        case .silent: return .jobSilent
        case .heavy: return .jobHighLoad
        case .artifactReady: return .jobArtifactReady
        }
    }
}

public extension NativeTrainyardNotice {
    /// Contextual help section for this Trainyard notice card.
    var helpSection: TrainyardHelpSection {
        let badgeLower = badge.lowercased()
        let titleLower = title.lowercased()
        let subtitleLower = subtitle?.lowercased() ?? ""
        let itemsHeadingLower = itemsHeading?.lowercased() ?? ""

        switch kind {
        case .process:
            if noticeId.hasPrefix("host-update:") || badgeLower == "interrupted" || titleLower.contains("host update") {
                return .hostUpdateInterrupted
            }
            if symbol == .stopped || badgeLower.hasPrefix("stopped") || titleLower == "process stopped" {
                return .processStopped
            }
            return .processReaper
        case .watchdog:
            if noticeId == "stall-child" || badgeLower == "child stopped" || titleLower.contains("hung child") {
                return .stallHungChild
            }
            return .stallTurnRecovered
        case .train:
            if badgeLower.hasPrefix("arrival ") || subtitleLower.contains("arrival") {
                return .trainArrivalIssue
            }
            if symbol == .waiting || badgeLower == "waiting" {
                if subtitleLower.contains("uncommitted") || itemsHeadingLower.contains("uncommitted") {
                    return .trainWaitingUncommitted
                }
                return .trainWaitingRequirements
            }
            if symbol == .shipped || badgeLower == "shipped" {
                return .trainShipped
            }
            if symbol == .stopped || badgeLower == "cancelled" {
                return .trainCancelled
            }
            return .trainFailed
        case .request:
            if symbol == .stopped || badgeLower == "withdrawn" {
                return .requestWithdrawn
            }
            return .requestDropped
        case .batch:
            if noticeId.hasPrefix("jobs-digest:") || subtitleLower.contains("mid-turn") {
                return .jobsDigest
            }
            return .batchFinished
        case .lease:
            return .poolLeaseGranted
        case .storage:
            if noticeId.hasPrefix("seat-park:") || badgeLower == "auto-parked" || titleLower.contains("auto-parked") {
                return .warmSlotAutoParked
            }
            if noticeId.hasPrefix("seat-reclaimed:") || badgeLower == "reassigned" || titleLower.contains("reassigned") {
                return .warmSlotReassigned
            }
            if noticeId.hasPrefix("repo-tidy:") || badgeLower == "weekly tidy" || titleLower.contains("repo tidy") {
                return .weeklyRepoTidy
            }
            return .internalDiskUsage
        }
    }
}

public extension ChatTrainyardItem {
    /// Contextual help section for this live Trainyard panel item.
    var helpSection: TrainyardHelpSection {
        switch kind {
        case .job: return .liveJob
        case .train: return .liveTrain
        case .batch: return .liveBatch
        case .poolWait: return .livePoolWait
        case .buildLease: return .liveBuildSlot
        }
    }
}
