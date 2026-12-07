import SwiftUI
import Combine

/// How a chat's model usage is billed:
/// - `metered`: pay-per-token (OpenRouter, API keys) — displays monetary `$` values.
/// - `subscription`: CLI subscription (Claude Max/Pro, Codex ChatGPT, Antigravity) — displays
///   account weekly rate-limit `%` in the top-bar badge and exact tokens/calls when expanded.
/// - `free`: local inference (`local/*`) — displays token totals only.
public enum ChatBillingMode: String, Equatable, Sendable {
    case metered
    case subscription
    case free
}

/// Cumulative monetary cost, token usage, and subscription rate-limit state for an
/// entire chat, kept in sync with the web forwarder's `chatCost` wire payloads
/// (`backfill`, `patch`, `cost`).
public struct NativeChatCostSummary: Equatable, Sendable {
    public let chatId: String
    public let totalUsd: Double
    public let turnCount: Int
    public let apiCallCount: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let source: String
    public let hasUnpricedCalls: Bool
    public let billingMode: ChatBillingMode
    public let rateLimit: ChatRateLimitSummary?

    public init(
        chatId: String,
        totalUsd: Double,
        turnCount: Int,
        apiCallCount: Int,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int,
        source: String = "actions",
        hasUnpricedCalls: Bool = false,
        billingMode: ChatBillingMode = .metered,
        rateLimit: ChatRateLimitSummary? = nil
    ) {
        self.chatId = chatId
        self.totalUsd = totalUsd
        self.turnCount = turnCount
        self.apiCallCount = apiCallCount
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.source = source
        self.hasUnpricedCalls = hasUnpricedCalls
        self.billingMode = billingMode
        self.rateLimit = rateLimit
    }

    public init?(wire: [String: Any], chatId: String) {
        let rawUsd = (wire["totalUsd"] as? NSNumber)?.doubleValue ?? 0
        guard rawUsd.isFinite, rawUsd >= 0 else { return nil }
        let parsedRateLimit = (wire["rateLimit"] as? [String: Any]).flatMap(ChatRateLimitSummary.init(wire:))
        let parsedMode: ChatBillingMode = {
            if let raw = wire["billingMode"] as? String, let mode = ChatBillingMode(rawValue: raw) {
                return mode
            }
            if rawUsd > 0 { return .metered }
            if parsedRateLimit != nil { return .subscription }
            return .metered
        }()
        let turnCount = (wire["turnCount"] as? NSNumber)?.intValue ?? 0
        let apiCallCount = (wire["apiCallCount"] as? NSNumber)?.intValue ?? 0
        let inputTokens = (wire["inputTokens"] as? NSNumber)?.intValue ?? 0
        let outputTokens = (wire["outputTokens"] as? NSNumber)?.intValue ?? 0
        let cacheReadTokens = (wire["cacheReadTokens"] as? NSNumber)?.intValue ?? 0
        let cacheWriteTokens = (wire["cacheWriteTokens"] as? NSNumber)?.intValue ?? 0
        let totalTokens = inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
        let hasContent: Bool = {
            switch parsedMode {
            case .metered:
                return rawUsd > 0
            case .subscription:
                return parsedRateLimit?.weeklyUsedPercent != nil || totalTokens > 0 || apiCallCount > 0
            case .free:
                return totalTokens > 0 || apiCallCount > 0
            }
        }()
        guard hasContent else { return nil }

        self.chatId = chatId
        self.totalUsd = rawUsd
        self.turnCount = turnCount
        self.apiCallCount = apiCallCount
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.source = (wire["source"] as? String) ?? "actions"
        self.hasUnpricedCalls = (wire["hasUnpricedCalls"] as? Bool) ?? false
        self.billingMode = parsedMode
        self.rateLimit = parsedRateLimit
    }

    public var totalTokens: Int {
        inputTokens + cacheReadTokens + cacheWriteTokens + outputTokens
    }

    public var hasDisplayableContent: Bool {
        switch billingMode {
        case .metered:
            return totalUsd > 0
        case .subscription:
            return rateLimit?.weeklyUsedPercent != nil || totalTokens > 0 || apiCallCount > 0
        case .free:
            return totalTokens > 0 || apiCallCount > 0
        }
    }

    /// Compact string for top-bar pills:
    /// - metered: `<$0.01`, `$0.19`, `$1.42`, `$124.5`
    /// - subscription: `42% wk` (or `1.2M tok` before quota loads)
    /// - free/local: `1.2M tok`
    public var compactText: String {
        switch billingMode {
        case .metered:
            return Self.formatCompact(totalUsd)
        case .subscription:
            if let wk = rateLimit?.weeklyUsedPercent, wk.isFinite {
                return "\(Int(wk.rounded()))% wk"
            }
            return totalTokens > 0 ? "\(Self.formatTokensShort(totalTokens)) tok" : ""
        case .free:
            return totalTokens > 0 ? "\(Self.formatTokensShort(totalTokens)) tok" : ""
        }
    }

    /// Detailed monetary string for metered bubble metadata panels: `$0.0042`, `$0.1894`, `$1.42`.
    public var detailedText: String {
        Self.formatDetailed(totalUsd)
    }

    public var expandedIconName: String {
        switch billingMode {
        case .metered: return "dollarsign.circle"
        case .subscription: return "speedometer"
        case .free: return "cpu"
        }
    }

    public var bubbleMetadataLabel: String {
        switch billingMode {
        case .metered: return "Chat total"
        case .subscription, .free: return "Chat usage"
        }
    }

    /// Concise weekly + 5-hour rate-limit detail line for bubble metadata panels.
    public var rateLimitDetailText: String? {
        guard billingMode == .subscription, let rl = rateLimit, let wk = rl.weeklyUsedPercent, wk.isFinite else {
            return nil
        }
        var parts = ["\(Int(wk.rounded()))% \(Self.shortWeeklyLabel(rl.windowLabel))"]
        if let fiveH = rl.fiveHourUsedPercent, fiveH.isFinite {
            parts.append("\(Int(fiveH.rounded()))% 5h")
        }
        if let resetText = Self.formatResetShort(rl.resetsAt) {
            parts.append("resets \(resetText)")
        }
        return parts.joined(separator: " · ")
    }

    /// Single-line (or compact two-line) summary for the expanded chat title lozenge.
    public var expandedMetadataText: String {
        switch billingMode {
        case .metered:
            var parts = ["\(compactText) chat total"]
            if apiCallCount > 0 {
                parts.append("\(apiCallCount) \(apiCallCount == 1 ? "call" : "calls")")
            }
            if totalTokens > 0 {
                parts.append("\(Self.formatTokensShort(totalTokens)) tokens")
            }
            let joined = parts.joined(separator: " · ")
            return hasUnpricedCalls ? "\(joined) (partial)" : joined

        case .subscription:
            var parts: [String] = []
            if let rl = rateLimit, let wk = rl.weeklyUsedPercent, wk.isFinite {
                parts.append("\(Int(wk.rounded()))% \(Self.shortWeeklyLabel(rl.windowLabel))")
                if let fiveH = rl.fiveHourUsedPercent, fiveH.isFinite {
                    parts.append("\(Int(fiveH.rounded()))% 5h")
                }
                if let resetText = Self.formatResetShort(rl.resetsAt) {
                    parts.append("resets \(resetText)")
                }
            }
            if totalTokens > 0 {
                parts.append("\(Self.formatTokensShort(totalTokens)) tokens")
            }
            if apiCallCount > 0 {
                parts.append("\(apiCallCount) \(apiCallCount == 1 ? "call" : "calls")")
            }
            return parts.joined(separator: " · ")

        case .free:
            var parts: [String] = []
            if totalTokens > 0 {
                parts.append("\(Self.formatTokensShort(totalTokens)) tokens")
            }
            if apiCallCount > 0 {
                parts.append("\(apiCallCount) \(apiCallCount == 1 ? "call" : "calls")")
            }
            let joined = parts.joined(separator: " · ")
            return joined.isEmpty ? "" : "\(joined) (local)"
        }
    }

    /// Value shown in the per-bubble metadata panel's whole-chat row.
    public var bubbleMetadataValue: String {
        switch billingMode {
        case .metered:
            if apiCallCount > 1 {
                return "\(detailedText) (\(apiCallCount) calls)"
            }
            return detailedText

        case .subscription:
            var parts: [String] = []
            if let wk = rateLimit?.weeklyUsedPercent, wk.isFinite {
                parts.append("\(Int(wk.rounded()))% weekly")
            }
            if totalTokens > 0 {
                let tok = "\(Self.formatTokensShort(totalTokens)) tokens"
                if apiCallCount > 1 {
                    parts.append("\(tok) (\(apiCallCount) calls)")
                } else {
                    parts.append(tok)
                }
            } else if apiCallCount > 0 {
                parts.append("\(apiCallCount) \(apiCallCount == 1 ? "call" : "calls")")
            }
            return parts.joined(separator: " · ")

        case .free:
            if totalTokens > 0 {
                let tok = "\(Self.formatTokensShort(totalTokens)) tokens"
                return apiCallCount > 1 ? "\(tok) (\(apiCallCount) calls)" : tok
            }
            return apiCallCount > 0 ? "\(apiCallCount) \(apiCallCount == 1 ? "call" : "calls")" : ""
        }
    }

    public var badgeAccessibilityLabel: String {
        switch billingMode {
        case .metered:
            return "Chat total cost \(compactText)"
        case .subscription:
            if let wk = rateLimit?.weeklyUsedPercent, wk.isFinite {
                return "Weekly rate limit \(Int(wk.rounded())) percent used"
            }
            return "Chat usage \(compactText)"
        case .free:
            return "Local chat usage \(compactText)"
        }
    }

    public static func formatCompact(_ usd: Double) -> String {
        guard usd.isFinite, usd > 0 else { return "" }
        if usd < 0.01 { return "<$0.01" }
        if usd < 100 { return String(format: "$%.2f", usd) }
        return String(format: "$%.1f", usd)
    }

    public static func formatDetailed(_ usd: Double) -> String {
        guard usd.isFinite, usd > 0 else { return "$0.00" }
        if usd < 1 { return String(format: "$%.4f", usd) }
        return String(format: "$%.2f", usd)
    }

    private static func shortWeeklyLabel(_ label: String?) -> String {
        guard let label, !label.isEmpty else { return "weekly limit" }
        let parts = label.components(separatedBy: " · ")
        if parts.count >= 2 {
            let prefix = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                return "\(prefix) weekly"
            }
        }
        return "weekly limit"
    }

    private static func formatResetShort(_ epochSeconds: Double?, now: Date = Date()) -> String? {
        guard let epochSeconds, epochSeconds.isFinite, epochSeconds > 0 else { return nil }
        let date = Date(timeIntervalSince1970: epochSeconds)
        let delta = date.timeIntervalSince(now)
        guard delta > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if delta < 24 * 3600 {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "EEE"
        }
        return formatter.string(from: date)
    }

    private static func formatTokensShort(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return "\(Int((Double(n) / 1_000.0).rounded()))k" }
        return "\(n)"
    }
}

/// Leaf `ObservableObject` holding cumulative whole-chat costs & subscription usage,
/// kept OFF `AgentBridge`'s `@Published` properties so updates never re-render
/// `AgentWebView` or the chat scroller.
@MainActor
public final class NativeChatCostStore: ObservableObject {
    @Published public private(set) var current: NativeChatCostSummary? = nil
    private var byKey: [String: NativeChatCostSummary] = [:]

    public init() {}

    public func apply(wire: [String: Any]?, chatId: String?) {
        guard let chatId, !chatId.isEmpty else {
            if current != nil { current = nil }
            return
        }
        let canonical = UnifiedSession.canonicalKey(chatId)
        if let wire, let parsed = NativeChatCostSummary(wire: wire, chatId: chatId) {
            byKey[chatId] = parsed
            byKey[canonical] = parsed
            if current != parsed {
                current = parsed
            }
        } else {
            byKey.removeValue(forKey: chatId)
            byKey.removeValue(forKey: canonical)
            if current?.chatId == chatId || current.map({ UnifiedSession.canonicalKey($0.chatId) == canonical }) == true {
                current = nil
            }
        }
    }

    public func summary(for chatId: String?) -> NativeChatCostSummary? {
        guard let chatId, !chatId.isEmpty else { return current }
        if let exact = byKey[chatId] { return exact }
        let canonical = UnifiedSession.canonicalKey(chatId)
        if let match = byKey[canonical] { return match }
        if let cur = current, cur.chatId == chatId || UnifiedSession.canonicalKey(cur.chatId) == canonical {
            return cur
        }
        return nil
    }

    public func clear() {
        if current != nil { current = nil }
    }
}

/// Compact glanceable `$0.19` / `42% wk` / `1.2M tok` readout mounted inside
/// the chat top-bar title lozenge. Observing `NativeChatCostStore` in its own
/// leaf view keeps `RipulAgentScreen` untouched when a turn finishes.
@available(iOS 15.0, macOS 13.0, *)
struct ChatCostLozengeBadge: View {
    @ObservedObject var store: NativeChatCostStore
    let chatId: String?
    let expanded: Bool

    var body: some View {
        if let summary = store.summary(for: chatId), !summary.compactText.isEmpty {
            Text(summary.compactText)
                .font(.ripul(.caption2, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.ripul(.textSecondary))
                .lineLimit(1)
                .fixedSize()
                .padding(.top, expanded ? 2 : 0)
                .accessibilityLabel(summary.badgeAccessibilityLabel)
                .uiKitIdentifier("RipulAgentScreen.chatCostBadge")
        }
    }
}

/// Metadata line inside the expanded chat title lozenge showing either cumulative
/// metered cost or subscription weekly rate-limit % plus exact chat tokens & calls.
@available(iOS 15.0, macOS 13.0, *)
struct ChatCostExpandedRow: View {
    @ObservedObject var store: NativeChatCostStore
    let chatId: String?

    var body: some View {
        if let summary = store.summary(for: chatId), summary.hasDisplayableContent, !summary.expandedMetadataText.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: summary.expandedIconName)
                    .font(.ripulIcon(size: 10))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: 14, alignment: .center)
                    .padding(.top, 2)
                Text(summary.expandedMetadataText)
                    .font(.ripul(.caption2))
                    .monospacedDigit()
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .uiKitIdentifier("ExpandedChatTitleContent.metadataRow.\(summary.expandedIconName)")
        }
    }
}
