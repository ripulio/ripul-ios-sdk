import Foundation

/// Credential-free quota information, scoped to one saved account on one host.
/// Timestamps are Unix seconds; absent windows mean the provider did not report them.
public struct CodingAccountUsage: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let label: String
        public let usedPercent: Double
        public let resetsAt: Double?

        public init(id: String, label: String, usedPercent: Double, resetsAt: Double? = nil) {
            self.id = id; self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt
        }
    }
    public var plan: String?
    public var windows: [Window]
    public var updatedAt: Double?
    public var error: String?
    /// Optional plain-text usage summary for pay-as-you-go providers without
    /// percentage windows (e.g. OpenRouter "$0.12 today · $1.85 this week").
    public var summary: String?

    public init(plan: String? = nil, windows: [Window] = [], updatedAt: Double? = nil, error: String? = nil, summary: String? = nil) {
        self.plan = plan; self.windows = windows; self.updatedAt = updatedAt; self.error = error; self.summary = summary
    }

    public static func planName(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        switch value.lowercased() {
        case "free", "free_workspace", "claude_free": return "Free"
        case "pro", "claude_pro", "default_claude_ai": return "Pro"
        case "plus", "chatgpt_plus": return "Plus"
        case "max", "claude_max": return "Max"
        case "max_5x", "default_claude_max_5x": return "Max 5×"
        case "max_20x", "default_claude_max_20x": return "Max 20×"
        case "team", "claude_team": return "Team"
        case "self_serve_business_prolite", "self_serve_business_usage_based": return "Business"
        case "enterprise", "claude_enterprise", "enterprise_cbp_usage_based", "enterprise_cbp_automation": return "Enterprise"
        case "edu", "education", "edu_plus", "edu_pro": return "Education"
        default: return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Select the weekly (and optional 5-hour) rate-limit window most relevant to
    /// a chat running `model`. Returns `nil` when no weekly window is present.
    public func weeklyRateLimitSummary(forModel model: String? = nil) -> ChatRateLimitSummary? {
        guard !windows.isEmpty else { return nil }
        let loweredModel = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let weeklyWindows = windows.filter { Self.isWeeklyWindow($0) }
        guard !weeklyWindows.isEmpty else { return nil }

        let fiveHourWindows = windows.filter { Self.isFiveHourWindow($0) }

        // Detect Antigravity-style per-group buckets ("Gemini · Weekly limit", "Claude & GPT · Weekly limit").
        let hasAntigravityBuckets = weeklyWindows.contains {
            let l = $0.label.lowercased()
            return l.hasPrefix("gemini ·") || l.hasPrefix("claude & gpt ·")
        }

        let selectedWeekly: Window
        let selectedFiveHour: Window?

        if hasAntigravityBuckets {
            let wantGemini = loweredModel.contains("gemini")
            let wantClaudeOrGpt = loweredModel.contains("claude") || loweredModel.contains("gpt")
                || loweredModel.contains("opus") || loweredModel.contains("sonnet")
                || loweredModel.contains("haiku") || loweredModel.contains("fable")
            if wantGemini, let match = weeklyWindows.first(where: { $0.label.lowercased().hasPrefix("gemini") }) {
                selectedWeekly = match
                selectedFiveHour = fiveHourWindows.first(where: { $0.label.lowercased().hasPrefix("gemini") })
            } else if wantClaudeOrGpt, let match = weeklyWindows.first(where: { $0.label.lowercased().hasPrefix("claude & gpt") }) {
                selectedWeekly = match
                selectedFiveHour = fiveHourWindows.first(where: { $0.label.lowercased().hasPrefix("claude & gpt") })
            } else {
                selectedWeekly = weeklyWindows.max(by: { $0.usedPercent < $1.usedPercent }) ?? weeklyWindows[0]
                selectedFiveHour = fiveHourWindows.first
            }
        } else {
            let overallWeekly = weeklyWindows.first { Self.isOverallWeeklyWindow($0) }
            var candidates: [Window] = []
            if let overallWeekly { candidates.append(overallWeekly) }
            if !loweredModel.isEmpty {
                for w in weeklyWindows {
                    guard !Self.isOverallWeeklyWindow(w) else { continue }
                    if Self.windowMatchesModel(w, loweredModel: loweredModel) {
                        candidates.append(w)
                    }
                }
            }
            if candidates.isEmpty {
                selectedWeekly = overallWeekly ?? weeklyWindows[0]
            } else {
                // Among applicable weekly caps (e.g. overall + model-specific cap), pick the
                // binding (highest utilization) one, breaking ties in favor of overall.
                selectedWeekly = candidates.reduce(candidates[0]) { best, next in
                    if next.usedPercent > best.usedPercent + 1e-6 { return next }
                    return best
                }
            }
            selectedFiveHour = fiveHourWindows.first(where: { $0.id == "five_hour" || $0.label.caseInsensitiveCompare("5-hour limit") == .orderedSame })
                ?? fiveHourWindows.first
        }

        return ChatRateLimitSummary(
            weeklyUsedPercent: selectedWeekly.usedPercent,
            fiveHourUsedPercent: selectedFiveHour?.usedPercent,
            windowLabel: selectedWeekly.label,
            resetsAt: selectedWeekly.resetsAt,
            plan: plan
        )
    }

    private static func isWeeklyWindow(_ w: Window) -> Bool {
        let id = w.id.lowercased()
        let label = w.label.lowercased()
        return id == "seven_day"
            || id.hasPrefix("seven_day_")
            || id.hasPrefix("model:")
            || id.hasSuffix(":weekly")
            || label.contains("weekly")
    }

    private static func isOverallWeeklyWindow(_ w: Window) -> Bool {
        let id = w.id.lowercased()
        let label = w.label.lowercased()
        return id == "seven_day" || label == "weekly limit"
    }

    private static func isFiveHourWindow(_ w: Window) -> Bool {
        let id = w.id.lowercased()
        let label = w.label.lowercased()
        return id == "five_hour" || id.hasSuffix(":5h") || label.contains("5-hour")
    }

    private static func windowMatchesModel(_ w: Window, loweredModel: String) -> Bool {
        let id = w.id.lowercased()
        if id == "seven_day_opus" { return loweredModel.contains("opus") }
        if id == "seven_day_sonnet" { return loweredModel.contains("sonnet") }
        if id == "seven_day_haiku" { return loweredModel.contains("haiku") }
        if id.hasPrefix("model:") {
            let token = String(id.dropFirst("model:".count)).split(separator: ":").first.map(String.init) ?? ""
            return !token.isEmpty && loweredModel.contains(token)
        }
        let labelPrefix = w.label.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if !labelPrefix.isEmpty && labelPrefix != "weekly limit" && labelPrefix != "oauth apps" {
            return loweredModel.contains(labelPrefix)
        }
        return false
    }
}

/// Compact rate-limit snapshot attached to subscription CLI chat usage summaries
/// so collapsed pills and expanded title panels can show account weekly quota %.
public struct ChatRateLimitSummary: Codable, Equatable, Sendable {
    public let weeklyUsedPercent: Double?
    public let fiveHourUsedPercent: Double?
    public let windowLabel: String?
    public let resetsAt: Double?
    public let plan: String?

    public init(
        weeklyUsedPercent: Double? = nil,
        fiveHourUsedPercent: Double? = nil,
        windowLabel: String? = nil,
        resetsAt: Double? = nil,
        plan: String? = nil
    ) {
        self.weeklyUsedPercent = weeklyUsedPercent
        self.fiveHourUsedPercent = fiveHourUsedPercent
        self.windowLabel = windowLabel
        self.resetsAt = resetsAt
        self.plan = plan
    }

    public init?(wire: [String: Any]) {
        let wk = (wire["weeklyUsedPercent"] as? NSNumber)?.doubleValue
        let fiveH = (wire["fiveHourUsedPercent"] as? NSNumber)?.doubleValue
        let validWk = wk.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let validFiveH = fiveH.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        guard validWk != nil || validFiveH != nil else { return nil }
        let resets = (wire["resetsAt"] as? NSNumber)?.doubleValue
        self.weeklyUsedPercent = validWk
        self.fiveHourUsedPercent = validFiveH
        let label = (wire["windowLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.windowLabel = (label?.isEmpty == false) ? label : nil
        self.resetsAt = resets.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let rawPlan = (wire["plan"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.plan = (rawPlan?.isEmpty == false) ? rawPlan : nil
    }

    public var dictionary: [String: Any] {
        var out: [String: Any] = [:]
        if let weeklyUsedPercent, weeklyUsedPercent.isFinite { out["weeklyUsedPercent"] = weeklyUsedPercent }
        if let fiveHourUsedPercent, fiveHourUsedPercent.isFinite { out["fiveHourUsedPercent"] = fiveHourUsedPercent }
        if let windowLabel, !windowLabel.isEmpty { out["windowLabel"] = windowLabel }
        if let resetsAt, resetsAt.isFinite, resetsAt > 0 { out["resetsAt"] = resetsAt }
        if let plan, !plan.isEmpty { out["plan"] = plan }
        return out
    }
}
