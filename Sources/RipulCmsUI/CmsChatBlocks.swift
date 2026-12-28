import Foundation
import RipulCmsCore

// MARK: - Inline CMS blocks in chat streams (twin of packages/shared-types/src/cmsChatBlocks.ts)

public struct CmsChatChartBlock: Equatable {
    public enum ChartType: String, Equatable { case bar, line, pie }
    public enum LineCurve: String, Equatable { case monotone, linear, step, natural }

    public let chartType: ChartType
    public let title: String?
    public let subtitle: String?
    public let xColumn: String
    public let yColumns: [String]
    public let data: [[String: CmsJSON]]
    public let height: Double
    public let xAxisLabel: String?
    public let yAxisLabel: String?
    public let showLegend: Bool?
    public let showGrid: Bool?
    public let stacked: Bool?
    public let lineCurve: LineCurve?
    public let seriesColors: [String: String]?
}

public struct CmsChatKpiItem: Equatable {
    public let label: String
    public let value: CmsJSON
    public let format: String?
    public let subtitle: String?
    /// How much it has changed, as written or worked out from `previous`; what it is to reach (CmsKpiFigures).
    public var change: String? = nil
    public var previous: String? = nil
    public var rising: String? = nil
    public var goal: String? = nil
    public var goalLabel: String? = nil

    public var formattedValue: String {
        let raw = value.displayString
        guard !raw.isEmpty else { return "—" }
        if let format, !format.isEmpty {
            let formatted = CmsFormatValue.apply(raw, pattern: format)
            return formatted.isEmpty ? "—" : formatted
        }
        return raw
    }

    var changeShown: CmsKpiFigures.Change? {
        CmsKpiFigures.change(value: value.displayString, written: change ?? "", previous: previous ?? "", rising: rising)
    }

    var goalShown: (share: CmsKpiFigures.Goal, label: String)? {
        guard let goal, let share = CmsKpiFigures.goal(value: value.displayString, goal: goal) else { return nil }
        return (share, goalLabel ?? "Goal \(format.map { CmsFormatValue.apply(goal, pattern: $0) } ?? goal)")
    }

    /// The parts of a figure beyond its number, read the same way whatever the number is.
    mutating func readFigure(_ raw: [String: CmsJSON]) {
        func shown(_ key: String) -> String? {
            guard let v = raw[key], v != .null else { return nil }
            let text = v.displayString.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        (change, previous, goal, goalLabel) = (shown("change"), shown("previous"), shown("goal"), shown("goalLabel"))
        rising = shown("rising").flatMap { ["good", "bad", "neutral"].contains($0) ? $0 : nil }
    }
}

public struct CmsChatKpiStripBlock: Equatable {
    public enum Appearance: String, Equatable { case strip, tiles, band, slim }

    public let title: String?
    public let appearance: Appearance
    public let items: [CmsChatKpiItem]
    public let direction: String?
    public let divider: String?
    public let compact: Bool?
}

public struct CmsChatLayoutBlock: Equatable {
    public let title: String?
    public let root: CmsJSON
    public let row: [String: CmsJSON]?
    public let rows: [String: [[String: CmsJSON]]]?
}

public struct CmsChatBugFormBlock: Equatable {
    public let title: String?
    public let subtitle: String?
    public let bugId: String?
    public let bugTitle: String?
    public let description: String?
    public let kind: String?
    public let severity: String?
    public let priority: String?
    public let status: String?
    public let project: String?
    public let area: String?
    public let targetRelease: String?
    public let platform: String?
    public let component: String?
    public let reportedBy: String?
    public let repoKey: String?
    public let labels: [String]?
    public let files: [String]?
    public let fixedIn: String?
    public let resolution: String?
    public let submitLabel: String?
    public let allowAttachments: Bool?

    package init(
        title: String?,
        subtitle: String?,
        bugId: String?,
        bugTitle: String?,
        description: String?,
        kind: String?,
        severity: String?,
        priority: String?,
        status: String?,
        project: String?,
        area: String?,
        targetRelease: String?,
        platform: String?,
        component: String?,
        reportedBy: String?,
        repoKey: String?,
        labels: [String]?,
        files: [String]?,
        fixedIn: String?,
        resolution: String?,
        submitLabel: String?,
        allowAttachments: Bool?
    ) {
        self.title = title
        self.subtitle = subtitle
        self.bugId = bugId
        self.bugTitle = bugTitle
        self.description = description
        self.kind = kind
        self.severity = severity
        self.priority = priority
        self.status = status
        self.project = project
        self.area = area
        self.targetRelease = targetRelease
        self.platform = platform
        self.component = component
        self.reportedBy = reportedBy
        self.repoKey = repoKey
        self.labels = labels
        self.files = files
        self.fixedIn = fixedIn
        self.resolution = resolution
        self.submitLabel = submitLabel
        self.allowAttachments = allowAttachments
    }
}

public struct CmsChatFindingBlock: Equatable {
    public let headline: String
    public let summary: String
    public let detail: String
    public let severity: String?
    public let category: String?
    public let files: [String]?
    public let nextStep: String?
    public let defaultExpanded: Bool?
}

public struct CmsChatTerminalBlock: Equatable {
    public let title: String?
    public let subtitle: String?
    public let command: String?
    public let cwd: String?
    public let machine: String?
    public let runLabel: String?
}

public enum CmsChatBlock: Equatable {
    case chart(CmsChatChartBlock)
    case kpiStrip(CmsChatKpiStripBlock)
    case layout(CmsChatLayoutBlock)
    case bugForm(CmsChatBugFormBlock)
    case finding(CmsChatFindingBlock)
    case terminal(CmsChatTerminalBlock)

    /// JSON dictionary representation matching `cmsChatBlocks.cases.json` expectations.
    public var caseJSON: [String: Any] {
        switch self {
        case .chart(let c):
            var out: [String: Any] = [
                "type": "chart",
                "chartType": c.chartType.rawValue,
                "xColumn": c.xColumn,
                "yColumns": c.yColumns,
                "data": c.data.map { row in row.mapValues { Self.anyValue($0) } },
                "height": Int(c.height.rounded()),
            ]
            if let v = c.title { out["title"] = v }
            if let v = c.subtitle { out["subtitle"] = v }
            if let v = c.xAxisLabel { out["xAxisLabel"] = v }
            if let v = c.yAxisLabel { out["yAxisLabel"] = v }
            if let v = c.showLegend { out["showLegend"] = v }
            if let v = c.showGrid { out["showGrid"] = v }
            if let v = c.stacked { out["stacked"] = v }
            if let v = c.lineCurve { out["lineCurve"] = v.rawValue }
            if let v = c.seriesColors { out["seriesColors"] = v }
            return out
        case .kpiStrip(let k):
            var out: [String: Any] = [
                "type": "kpiStrip",
                "appearance": k.appearance.rawValue,
                "items": k.items.map { item -> [String: Any] in
                    var d: [String: Any] = [
                        "label": item.label,
                        "value": Self.anyValue(item.value),
                    ]
                    if let f = item.format { d["format"] = f }
                    if let s = item.subtitle { d["subtitle"] = s }
                    return d
                },
            ]
            if let v = k.title { out["title"] = v }
            if let v = k.direction { out["direction"] = v }
            if let v = k.divider { out["divider"] = v }
            if let v = k.compact { out["compact"] = v }
            return out
        case .layout(let l):
            var out: [String: Any] = [
                "type": "layout",
                "root": Self.anyValue(l.root),
            ]
            if let v = l.title { out["title"] = v }
            if let v = l.row { out["row"] = v.mapValues { Self.anyValue($0) } }
            if let v = l.rows {
                out["rows"] = v.mapValues { list in list.map { row in row.mapValues { Self.anyValue($0) } } }
            }
            return out
        case .bugForm(let b):
            var out: [String: Any] = ["type": "bugForm"]
            if let v = b.title { out["title"] = v }
            if let v = b.subtitle { out["subtitle"] = v }
            if let v = b.bugId { out["bugId"] = v }
            if let v = b.bugTitle { out["bugTitle"] = v }
            if let v = b.description { out["description"] = v }
            if let v = b.kind { out["kind"] = v }
            if let v = b.severity { out["severity"] = v }
            if let v = b.priority { out["priority"] = v }
            if let v = b.status { out["status"] = v }
            if let v = b.project { out["project"] = v }
            if let v = b.area { out["area"] = v }
            if let v = b.targetRelease { out["targetRelease"] = v }
            if let v = b.platform { out["platform"] = v }
            if let v = b.component { out["component"] = v }
            if let v = b.reportedBy { out["reportedBy"] = v }
            if let v = b.repoKey { out["repoKey"] = v }
            if let v = b.labels { out["labels"] = v }
            if let v = b.files { out["files"] = v }
            if let v = b.fixedIn { out["fixedIn"] = v }
            if let v = b.resolution { out["resolution"] = v }
            if let v = b.submitLabel { out["submitLabel"] = v }
            if let v = b.allowAttachments { out["allowAttachments"] = v }
            return out
        case .finding(let f):
            var out: [String: Any] = [
                "type": "finding",
                "headline": f.headline,
                "summary": f.summary,
                "detail": f.detail,
            ]
            if let v = f.severity { out["severity"] = v }
            if let v = f.category { out["category"] = v }
            if let v = f.files { out["files"] = v }
            if let v = f.nextStep { out["nextStep"] = v }
            if let v = f.defaultExpanded { out["defaultExpanded"] = v }
            return out
        case .terminal(let t):
            var out: [String: Any] = ["type": "terminal"]
            if let v = t.title { out["title"] = v }
            if let v = t.subtitle { out["subtitle"] = v }
            if let v = t.command { out["command"] = v }
            if let v = t.cwd { out["cwd"] = v }
            if let v = t.machine { out["machine"] = v }
            if let v = t.runLabel { out["runLabel"] = v }
            return out
        }
    }

    private static func anyValue(_ json: CmsJSON) -> Any {
        switch json {
        case .string(let s): return s
        case .number(let n):
            if n == n.rounded() && abs(n) < Double(Int.max) { return Int(n) }
            return n
        case .bool(let b): return b
        case .null: return NSNull()
        case .array(let arr): return arr.map(anyValue)
        case .object(let obj): return obj.mapValues(anyValue)
        }
    }
}

public enum CmsChatBlockParseResult: Equatable {
    case preparing
    case ok(CmsChatBlock)
    case invalid(String)
}

public enum CmsChatBlocks {
    public static let language = "cms-block"
    public static let maxSourceBytes = 65_536
    public static let maxChartRows = 200
    public static let maxChartSeries = 6
    public static let minChartHeight: Double = 140
    public static let maxChartHeight: Double = 420
    public static let defaultChartHeight: Double = 220
    public static let maxKpiItems = 12
    public static let maxLayoutRows = 50
    public static let maxFindingFiles = 20
    public static let maxTerminalCommandBytes = 16_384

    private static let paletteNames: Set<String> = Set(CmsPaletteRole.allCases.map(\.rawValue))
    private static let hexRegex = try! NSRegularExpression(pattern: #"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$"#)

    public static func isValidColor(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if paletteNames.contains(trimmed) { return true }
        let range = NSRange(location: 0, length: (trimmed as NSString).length)
        return hexRegex.firstMatch(in: trimmed, range: range) != nil
    }

    public static func parse(_ source: String, streaming: Bool = false) -> CmsChatBlockParseResult {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.utf8.count > maxSourceBytes {
            return .invalid("Block exceeds 64 KB limit")
        }

        guard let data = trimmed.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(CmsJSON.self, from: data) // main-thread-ok: called off-main from NativeCmsBlockParser actor
        else {
            if streaming || (trimmed.hasPrefix("{") && !trimmed.hasSuffix("}")) {
                return .preparing
            }
            return .invalid("Invalid JSON")
        }

        guard case .object(let raw) = decoded else {
            return .invalid("Block payload must be a JSON object")
        }

        switch raw.string("type") {
        case "chart":
            return parseChart(raw)
        case "kpiStrip":
            return parseKpiStrip(raw)
        case "layout":
            return parseLayout(raw)
        case "bugForm":
            return parseBugForm(raw)
        case "finding":
            return parseFinding(raw)
        case "terminal":
            return parseTerminal(raw)
        default:
            return .invalid("Unsupported block type: \(raw.string("type") ?? "")")
        }
    }

    private static func nonEmpty(_ v: CmsJSON?) -> String? {
        guard case .string(let s)? = v else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func clampHeight(_ v: CmsJSON?) -> Double {
        guard case .number(let n)? = v, n.isFinite else { return defaultChartHeight }
        return min(maxChartHeight, max(minChartHeight, n)).rounded()
    }

    public static func stripPrimitiveActions(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .array(let arr):
            return .array(arr.map(stripPrimitiveActions))
        case .object(let dict):
            var out: [String: CmsJSON] = [:]
            for (k, v) in dict {
                if k == "tap" || k == "longPress" { continue }
                out[k] = stripPrimitiveActions(v)
            }
            return .object(out)
        default:
            return json
        }
    }

    private static func parseChart(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        guard let typeStr = raw.string("chartType"),
              let chartType = CmsChatChartBlock.ChartType(rawValue: typeStr)
        else { return .invalid("chartType must be bar, line, or pie") }

        guard let xColumn = nonEmpty(raw["xColumn"]) else {
            return .invalid("xColumn is required")
        }

        guard case .array(let rawY)? = raw["yColumns"] else {
            return .invalid("yColumns must be an array")
        }
        let yColumns = Array(rawY.compactMap(nonEmpty).prefix(maxChartSeries))
        guard !yColumns.isEmpty else {
            return .invalid("At least one yColumn is required")
        }

        guard case .array(let rawData)? = raw["data"], !rawData.isEmpty else {
            return .invalid("data must be a non-empty array")
        }

        var data: [[String: CmsJSON]] = []
        for entry in rawData.prefix(maxChartRows) {
            guard case .object(let obj) = entry else { continue }
            var clean: [String: CmsJSON] = [:]
            for (k, v) in obj {
                switch v {
                case .string, .null:
                    clean[k] = v
                case .number(let n) where n.isFinite:
                    clean[k] = v
                default:
                    continue
                }
            }
            data.append(clean)
        }
        guard !data.isEmpty else {
            return .invalid("data must contain at least one row object")
        }

        var seriesColors: [String: String]?
        if case .object(let rawColors)? = raw["seriesColors"] {
            var clean: [String: String] = [:]
            for (k, v) in rawColors {
                if case .string(let s) = v, isValidColor(s) {
                    clean[k] = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if !clean.isEmpty { seriesColors = clean }
        }

        let lineCurve = raw.string("lineCurve").flatMap { CmsChatChartBlock.LineCurve(rawValue: $0) }

        return .ok(.chart(CmsChatChartBlock(
            chartType: chartType,
            title: nonEmpty(raw["title"]),
            subtitle: nonEmpty(raw["subtitle"]),
            xColumn: xColumn,
            yColumns: yColumns,
            data: data,
            height: clampHeight(raw["height"]),
            xAxisLabel: nonEmpty(raw["xAxisLabel"]),
            yAxisLabel: nonEmpty(raw["yAxisLabel"]),
            showLegend: raw.bool("showLegend"),
            showGrid: raw.bool("showGrid"),
            stacked: raw.bool("stacked"),
            lineCurve: lineCurve,
            seriesColors: seriesColors
        )))
    }

    private static func parseKpiStrip(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        guard case .array(let rawItems)? = raw["items"], !rawItems.isEmpty else {
            return .invalid("items must be a non-empty array")
        }
        var items: [CmsChatKpiItem] = []
        for entry in rawItems.prefix(maxKpiItems) {
            guard case .object(let obj) = entry,
                  let label = nonEmpty(obj["label"]),
                  let val = obj["value"]
            else { continue }
            let value: CmsJSON
            switch val {
            case .number(let n) where n.isFinite: value = .number(n)
            case .string(let s) where !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                value = .string(s.trimmingCharacters(in: .whitespacesAndNewlines))
            default: continue
            }
            var item = CmsChatKpiItem(label: label, value: value, format: nonEmpty(obj["format"]), subtitle: nonEmpty(obj["subtitle"]))
            item.readFigure(obj)
            items.append(item)
        }
        guard !items.isEmpty else {
            return .invalid("items must contain at least one valid KPI")
        }

        let appearance = raw.string("appearance").flatMap { CmsChatKpiStripBlock.Appearance(rawValue: $0) } ?? .tiles
        let direction = raw.string("direction").flatMap { $0 == "row" || $0 == "column" ? $0 : nil }
        let divider = raw.string("divider").flatMap { $0 == "none" || $0 == "line" ? $0 : nil }

        return .ok(.kpiStrip(CmsChatKpiStripBlock(
            title: nonEmpty(raw["title"]),
            appearance: appearance,
            items: items,
            direction: direction,
            divider: divider,
            compact: raw.bool("compact")
        )))
    }

    private static func parseLayout(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        guard case .object(let rootObj)? = raw["root"],
              let kind = nonEmpty(rootObj["kind"]),
              !kind.isEmpty
        else {
            return .invalid("layout requires a root primitive object with kind")
        }

        let sanitizedRoot = stripPrimitiveActions(.object(rootObj))
        let row = raw["row"]?.objectValue

        var rowsMap: [String: [[String: CmsJSON]]]?
        if case .object(let rawRows)? = raw["rows"] {
            var out: [String: [[String: CmsJSON]]] = [:]
            for (slug, val) in rawRows {
                guard case .array(let list) = val else { continue }
                out[slug] = Array(list.prefix(maxLayoutRows).compactMap(\.objectValue))
            }
            if !out.isEmpty { rowsMap = out }
        }

        let rowsLookup: (String) -> CmsPrimitiveRows = { slug in
            guard let rowsMap else { return .loading }
            return .ready(rowsMap[slug] ?? [])
        }
        let resolved = CmsPrimitives.resolve(sanitizedRoot, row: row, rows: rowsLookup)
        guard resolved.root != nil else {
            return .invalid("layout root resolved to nothing")
        }

        return .ok(.layout(CmsChatLayoutBlock(
            title: nonEmpty(raw["title"]),
            root: sanitizedRoot,
            row: row,
            rows: rowsMap
        )))
    }

    private static let allowedBugKinds: Set<String> = ["bug", "feature", "improvement"]
    private static let allowedBugSeverities: Set<String> = ["critical", "high", "medium", "low"]
    private static let allowedBugPriorities: Set<String> = ["urgent", "high", "normal", "low"]
    private static let allowedBugStatuses: Set<String> = ["open", "in_progress", "fixed", "verified", "wont_fix", "duplicate"]
    private static let allowedFindingSeverities: Set<String> = ["critical", "high", "medium", "low", "info"]
    private static let allowedFindingCategories: Set<String> = [
        "bug", "performance", "security", "enhancement", "tech-debt",
        "ux", "docs", "tests", "architecture", "analysis",
    ]

    private static func cleanStringList(_ raw: CmsJSON?, maxItems: Int = 20) -> [String]? {
        guard case .array(let list)? = raw else { return nil }
        let items = Array(list.compactMap(nonEmpty).prefix(maxItems))
        return items.isEmpty ? nil : items
    }

    private static func parseBugForm(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        var kind: String?
        if let rawKind = raw["kind"], rawKind != .null {
            guard case .string(let s) = rawKind, allowedBugKinds.contains(s) else {
                return .invalid("kind must be bug, feature, or improvement")
            }
            kind = s
        }

        var severity: String?
        if let rawSeverity = raw["severity"], rawSeverity != .null {
            guard case .string(let s) = rawSeverity, allowedBugSeverities.contains(s) else {
                return .invalid("severity must be critical, high, medium, or low")
            }
            severity = s
        }

        var priority: String?
        if let rawPriority = raw["priority"], rawPriority != .null {
            guard case .string(let s) = rawPriority, allowedBugPriorities.contains(s) else {
                return .invalid("priority must be urgent, high, normal, or low")
            }
            priority = s
        }

        var status: String?
        if let rawStatus = raw["status"], rawStatus != .null {
            guard case .string(let s) = rawStatus, allowedBugStatuses.contains(s) else {
                return .invalid("status must be open, in_progress, fixed, verified, wont_fix, or duplicate")
            }
            status = s
        }

        return .ok(.bugForm(CmsChatBugFormBlock(
            title: nonEmpty(raw["title"]),
            subtitle: nonEmpty(raw["subtitle"]),
            bugId: nonEmpty(raw["bugId"]),
            bugTitle: nonEmpty(raw["bugTitle"]),
            description: nonEmpty(raw["description"]),
            kind: kind,
            severity: severity,
            priority: priority,
            status: status,
            project: nonEmpty(raw["project"]),
            area: nonEmpty(raw["area"]),
            targetRelease: nonEmpty(raw["targetRelease"]),
            platform: nonEmpty(raw["platform"]),
            component: nonEmpty(raw["component"]),
            reportedBy: nonEmpty(raw["reportedBy"]),
            repoKey: nonEmpty(raw["repoKey"]),
            labels: cleanStringList(raw["labels"]),
            files: cleanStringList(raw["files"]),
            fixedIn: nonEmpty(raw["fixedIn"]),
            resolution: nonEmpty(raw["resolution"]),
            submitLabel: nonEmpty(raw["submitLabel"]),
            allowAttachments: raw.bool("allowAttachments")
        )))
    }

    private static func parseFinding(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        guard let headline = nonEmpty(raw["headline"]) else {
            return .invalid("headline is required")
        }
        guard let summary = nonEmpty(raw["summary"]) else {
            return .invalid("summary is required")
        }
        guard let detail = nonEmpty(raw["detail"]) else {
            return .invalid("detail is required")
        }

        var severity: String?
        if let rawSeverity = raw["severity"], rawSeverity != .null {
            guard case .string(let s) = rawSeverity, allowedFindingSeverities.contains(s) else {
                return .invalid("severity must be critical, high, medium, low, or info")
            }
            severity = s
        }

        var category: String?
        if let rawCategory = raw["category"], rawCategory != .null {
            guard case .string(let s) = rawCategory, allowedFindingCategories.contains(s) else {
                return .invalid("category must be bug, performance, security, enhancement, tech-debt, ux, docs, tests, architecture, or analysis")
            }
            category = s
        }

        return .ok(.finding(CmsChatFindingBlock(
            headline: headline,
            summary: summary,
            detail: detail,
            severity: severity,
            category: category,
            files: cleanStringList(raw["files"], maxItems: maxFindingFiles),
            nextStep: nonEmpty(raw["nextStep"]),
            defaultExpanded: raw.bool("defaultExpanded")
        )))
    }

    private static func parseTerminal(_ raw: [String: CmsJSON]) -> CmsChatBlockParseResult {
        var command: String?
        if let rawCommand = raw["command"], rawCommand != .null {
            guard case .string(let s) = rawCommand else {
                return .invalid("command must be a string")
            }
            if s.utf8.count > maxTerminalCommandBytes {
                return .invalid("command exceeds 16 KB limit")
            }
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                command = trimmed
            }
        }

        return .ok(.terminal(CmsChatTerminalBlock(
            title: nonEmpty(raw["title"]),
            subtitle: nonEmpty(raw["subtitle"]),
            command: command,
            cwd: nonEmpty(raw["cwd"]),
            machine: nonEmpty(raw["machine"]),
            runLabel: nonEmpty(raw["runLabel"])
        )))
    }
}
