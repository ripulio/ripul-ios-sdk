import Foundation
import RipulCmsCore

/// Pure host-data adapter translating a room's `[QuestionThreadRecord]` topics
/// into the `host:topics_*` datasets consumed by the `ripul-app` CMS
/// `room_topics` page (`filterScope` + `richList`, reusing the exact same
/// underlying dynamic list component as the Agents screen).
package enum RoomTopicsCmsHostDataBuilder {
    package struct Inputs: Equatable {
        package var topics: [QuestionThreadRecord]
        /// Selected tab value from `filterPills` (`""` = Open, `"pinned"`, `"resolved"`, `"all"`).
        package var activeTab: String
        package var searchQuery: String
        package var loaded: Bool
        package var resetToken: Int = 0
        package var nowMs: Double

        package init(
            topics: [QuestionThreadRecord],
            activeTab: String,
            searchQuery: String,
            loaded: Bool,
            resetToken: Int = 0,
            nowMs: Double
        ) {
            self.topics = topics
            self.activeTab = activeTab
            self.searchQuery = searchQuery
            self.loaded = loaded
            self.resetToken = resetToken
            self.nowMs = nowMs
        }
    }

    struct LiveStatus: Equatable {
        let shortLabel: String
        let detail: String
        let icon: String
        let material: String
        let pulseIcon: String
        let pulseMaterial: String
    }

    static func formatActiveStatus(state: String?, goal: String?) -> LiveStatus? {
        guard let raw = state?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        let trimmedGoal = goal?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasGoal = trimmedGoal.map { !$0.isEmpty } ?? false
        switch raw {
        case "working":
            return LiveStatus(
                shortLabel: "Working",
                detail: hasGoal ? trimmedGoal! : "Working…",
                icon: "sparkles",
                material: "sparkles",
                pulseIcon: "sparkles",
                pulseMaterial: "sparkles"
            )
        case "queued":
            return LiveStatus(
                shortLabel: "Queued",
                detail: hasGoal ? trimmedGoal! : "Queued behind current task…",
                icon: "clock",
                material: "schedule",
                pulseIcon: "clock",
                pulseMaterial: "schedule"
            )
        case "steered":
            return LiveStatus(
                shortLabel: "Steered",
                detail: hasGoal ? trimmedGoal! : "Steered into current task…",
                icon: "bolt.fill",
                material: "bolt",
                pulseIcon: "bolt.fill",
                pulseMaterial: "bolt"
            )
        case "paused":
            return LiveStatus(
                shortLabel: "Paused",
                detail: hasGoal ? trimmedGoal! : "Waiting — agent is paused",
                icon: "pause.circle",
                material: "pause",
                pulseIcon: "pause.circle",
                pulseMaterial: "pause"
            )
        case "waiting":
            return LiveStatus(
                shortLabel: "Waiting",
                detail: hasGoal ? trimmedGoal! : "Waiting for input",
                icon: "clock",
                material: "schedule",
                pulseIcon: "clock",
                pulseMaterial: "schedule"
            )
        default:
            return nil
        }
    }

    static func formatRelativeTime(updatedAtMs: Double, nowMs: Double) -> String {
        let diffSec = max(0, Int((nowMs - updatedAtMs) / 1000))
        if diffSec < 60 { return "now" }
        let mins = diffSec / 60
        if mins < 60 { return "\(mins)m" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h" }
        return "\(hrs / 24)d"
    }

    package static func build(_ inputs: Inputs) -> [String: [[String: CmsJSON]]] {
        let allTopics = QuestionThreadRules.roomTopics(from: inputs.topics, includeClosed: true)
        let openTopics = allTopics.filter { $0.status != "closed" }
        let pinnedTopics = openTopics.filter { $0.isPinned }
        let resolvedTopics = allTopics.filter { $0.status == "closed" }

        // Tabs for the segmented `filterPills` bar. Empty value `""` is the default
        // active segment (`Open`), matching `agents_tags`'s convention.
        var tabRows: [[String: CmsJSON]] = [
            [
                "value": .string(""),
                "label": .string(openTopics.isEmpty ? "Open" : "Open · \(openTopics.count)"),
            ],
        ]
        if !pinnedTopics.isEmpty {
            tabRows.append([
                "value": .string("pinned"),
                "label": .string("Pinned · \(pinnedTopics.count)"),
            ])
        }
        if !resolvedTopics.isEmpty {
            tabRows.append([
                "value": .string("resolved"),
                "label": .string("Resolved · \(resolvedTopics.count)"),
            ])
        }
        tabRows.append([
            "value": .string("all"),
            "label": .string("All"),
        ])

        // Filter by active tab (fall back to Open if a conditional tab emptied out).
        let effectiveTab: String
        switch inputs.activeTab {
        case "pinned":
            effectiveTab = pinnedTopics.isEmpty ? "" : "pinned"
        case "resolved":
            effectiveTab = resolvedTopics.isEmpty ? "" : "resolved"
        case "all":
            effectiveTab = "all"
        default:
            effectiveTab = ""
        }

        let tabFiltered: [QuestionThreadRecord]
        switch effectiveTab {
        case "pinned": tabFiltered = pinnedTopics
        case "resolved": tabFiltered = resolvedTopics
        case "all": tabFiltered = allTopics
        default: tabFiltered = openTopics
        }

        let needle = inputs.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [QuestionThreadRecord]
        if needle.isEmpty {
            filtered = tabFiltered
        } else {
            filtered = tabFiltered.filter { topic in
                topic.title.lowercased().contains(needle)
                    || (topic.summary?.lowercased().contains(needle) ?? false)
                    || (topic.defaultAgentTitle?.lowercased().contains(needle) ?? false)
                    || (topic.lastMessagePreview?.lowercased().contains(needle) ?? false)
                    || (topic.lastSenderName?.lowercased().contains(needle) ?? false)
            }
        }

        let rows: [[String: CmsJSON]] = filtered.map { topic in
            buildRow(topic: topic, nowMs: inputs.nowMs)
        }

        let emptyText: String
        if !needle.isEmpty {
            emptyText = "No matching topics"
        } else {
            switch effectiveTab {
            case "pinned": emptyText = "No pinned topics"
            case "resolved": emptyText = "No resolved topics"
            default: emptyText = "No open topics — type below and agents organise parallel conversations automatically."
            }
        }

        let stateRow: [String: CmsJSON] = [
            "loading": .string(inputs.loaded ? "false" : "true"),
            "showsSearch": .string((allTopics.count >= 4 || !needle.isEmpty) ? "true" : "false"),
            "emptyText": .string(emptyText),
            "openCount": .number(Double(openTopics.count)),
            "closedCount": .number(Double(resolvedTopics.count)),
            "pinnedCount": .number(Double(pinnedTopics.count)),
            "resetToken": .string(String(inputs.resetToken)),
        ]

        return [
            "host:topics_rows": rows,
            "host:topics_tabs": tabRows,
            "host:topics_state": [stateRow],
        ]
    }

    private static func buildRow(topic: QuestionThreadRecord, nowMs: Double) -> [String: CmsJSON] {
        let isClosed = topic.status == "closed"
        let isPinned = topic.isPinned
        let isForked = topic.isForked
        let live = isClosed ? nil : formatActiveStatus(state: topic.activeState, goal: topic.activeGoal)
        let isLive = live != nil
        let agentName = topic.defaultAgentTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasAgent = !agentName.isEmpty

        // Leading icon + tint color (material keys match chrome-extension NAV_ICONS)
        let icon: String
        let material: String
        let color: String
        if isClosed {
            icon = "checkmark.circle.fill"
            material = "check"
            color = "success"
        } else if isLive {
            icon = "sparkles"
            material = "sparkles"
            color = isForked ? "warning" : "primary"
        } else if isPinned {
            icon = "pin.fill"
            material = "push_pin"
            color = "warning"
        } else {
            icon = "bubble.left.and.text.bubble.right"
            material = "chat"
            color = hasAgent ? "primary" : "mutedText"
        }

        // Secondary corner badge on leading icon when combined states apply
        let badgeIcon: String
        let badgeMaterial: String
        let badgeTone: String
        let badgeLabel: String
        if isForked && !isClosed {
            badgeIcon = "arrow.triangle.branch"
            badgeMaterial = "account_tree"
            badgeTone = "warning"
            badgeLabel = "Forked"
        } else if isPinned && isLive {
            badgeIcon = "pin.fill"
            badgeMaterial = "push_pin"
            badgeTone = "warning"
            badgeLabel = "Pinned"
        } else {
            badgeIcon = ""
            badgeMaterial = ""
            badgeTone = ""
            badgeLabel = ""
        }

        // Title pills ("accent" tints identically on iOS and web RichListBlock)
        let countPill = topic.messageCount > 0 ? "\(topic.messageCount)" : ""
        let countPillTone = isLive ? "accent" : "mutedText"
        let countPillLabel = topic.messageCount > 0
            ? "\(topic.messageCount) \(topic.messageCount == 1 ? "message" : "messages")"
            : ""

        let trailingPill: String
        let trailingPillTone: String
        if isClosed {
            trailingPill = "Resolved"
            trailingPillTone = "mutedText"
        } else if isForked {
            trailingPill = "Forked"
            trailingPillTone = "accent"
        } else {
            trailingPill = ""
            trailingPillTone = ""
        }

        // Subtitle line 1 — mirrors Agents richList convention:
        //   • Live topic → colored status lozenge + detail ("Agent · Goal")
        //   • Idle / resolved topic → crisp metadata segments (owning agent · Pinned)
        let lozengeText: String
        let lozengeIcon: String
        let lozengeMaterial: String
        let lozengeColor: String
        let lozengeDetail: String
        var segments: [CmsJSON] = []

        if let live {
            lozengeText = live.shortLabel
            lozengeIcon = live.icon
            lozengeMaterial = live.material
            lozengeColor = isForked ? "warning" : "primary"
            if hasAgent && live.detail != "\(live.shortLabel)…" {
                lozengeDetail = "\(agentName) · \(live.detail)"
            } else if hasAgent {
                lozengeDetail = agentName
            } else {
                lozengeDetail = live.detail
            }
        } else {
            lozengeText = ""
            lozengeIcon = ""
            lozengeMaterial = ""
            lozengeColor = ""
            lozengeDetail = ""
            if hasAgent {
                segments.append(.object([
                    "icon": .string("sparkles"),
                    "material": .string("sparkles"),
                    "text": .string(agentName),
                    "color": .string(isClosed ? "mutedText" : "primary"),
                    "priority": .number(1),
                ]))
            } else {
                segments.append(.object([
                    "icon": .string("person.2"),
                    "material": .string("group"),
                    "text": .string("Group"),
                    "color": .string("mutedText"),
                    "priority": .number(1),
                ]))
            }
            if isPinned && !isClosed {
                segments.append(.object([
                    "separatorBefore": .bool(true),
                    "icon": .string("pin.fill"),
                    "material": .string("push_pin"),
                    "text": .string("Pinned"),
                    "color": .string("warning"),
                    "priority": .number(0.5),
                ]))
            }
        }

        // Subtitle line 2: 2-line preview snippet (topic summary first, else latest message preview)
        let cleanedSummary = topic.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedPreview = (topic.lastMessagePreview ?? "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet: String
        if !cleanedSummary.isEmpty {
            snippet = cleanedSummary
        } else if !cleanedPreview.isEmpty {
            if let sender = topic.lastSenderName?.trimmingCharacters(in: .whitespacesAndNewlines), !sender.isEmpty {
                snippet = "\(sender): \(cleanedPreview)"
            } else {
                snippet = cleanedPreview
            }
        } else {
            snippet = ""
        }

        // Trailing: relative timestamp + pulsing live symbol (never set busyLabel for live
        // activity — richList reserves busyLabel for in-flight row archive/delete mutations).
        let liveTone = isForked ? "warning" : "primary"
        let pulseIcon = live?.pulseIcon ?? ""
        let pulseMaterial = live?.pulseMaterial ?? ""
        let pulseColor = isLive ? liveTone : ""
        let pulseLabel = live?.detail ?? ""
        let trailing = formatRelativeTime(updatedAtMs: topic.updatedAt, nowMs: nowMs)

        return [
            "id": .string(topic.id),
            "icon": .string(icon),
            "material": .string(material),
            "color": .string(color),
            "badgeIcon": .string(badgeIcon),
            "badgeMaterial": .string(badgeMaterial),
            "badgeTone": .string(badgeTone),
            "badgeLabel": .string(badgeLabel),
            "title": .string(topic.title),
            "isActiveOrLive": .string((isLive || isPinned) && !isClosed ? "true" : "false"),
            "countPill": .string(countPill),
            "countPillTone": .string(countPillTone),
            "countPillLabel": .string(countPillLabel),
            "trailingPill": .string(trailingPill),
            "trailingPillTone": .string(trailingPillTone),
            "lozengeText": .string(lozengeText),
            "lozengeIcon": .string(lozengeIcon),
            "lozengeMaterial": .string(lozengeMaterial),
            "lozengeColor": .string(lozengeColor),
            "lozengeDetail": .string(lozengeDetail),
            "segments": .array(segments),
            "subtitleSnippet": .string(snippet),
            "subtitleBadge": .string(""),
            "subtitleBadgeTone": .string("mutedText"),
            "trailing": .string(trailing),
            "busyLabel": .string(""),
            "busyTone": .string(""),
            "pulseIcon": .string(pulseIcon),
            "pulseMaterial": .string(pulseMaterial),
            "pulseColor": .string(pulseColor),
            "pulseLabel": .string(pulseLabel),
            "isOpen": .string(isClosed ? "false" : "true"),
            "isClosed": .string(isClosed ? "true" : "false"),
            "canPin": .string((!isClosed && !isPinned) ? "true" : "false"),
            "canUnpin": .string((!isClosed && isPinned) ? "true" : "false"),
        ]
    }
}
