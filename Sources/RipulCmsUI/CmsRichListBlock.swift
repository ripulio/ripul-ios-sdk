import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Rich List Specification (native twin of chrome-extension/packages/shared-types/src/cmsRichList.ts)

struct CmsRichListSpec: Equatable {
    struct Leading: Equatable {
        var iconColumn: String?
        var glyphColumn: String?
        var colorColumn: String?
        var badgeIconColumn: String?
        var badgeToneColumn: String?
        var badgeLabelColumn: String?
        var temporaryIconColumn: String?
        var temporaryKeyColumn: String?
        var temporaryColorColumn: String?
        var temporaryDurationMs: Int

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            iconColumn = o.nonEmptyString("iconColumn")
            glyphColumn = o.nonEmptyString("glyphColumn")
            colorColumn = o.nonEmptyString("colorColumn")
            badgeIconColumn = o.nonEmptyString("badgeIconColumn")
            badgeToneColumn = o.nonEmptyString("badgeToneColumn")
            badgeLabelColumn = o.words("badgeLabel")
            temporaryIconColumn = o.nonEmptyString("temporaryIconColumn")
            temporaryKeyColumn = o.nonEmptyString("temporaryKeyColumn")
            temporaryColorColumn = o.nonEmptyString("temporaryColorColumn")
            temporaryDurationMs = max(0, Int(o.double("temporaryDurationMs") ?? 8000))
        }
    }

    struct Title: Equatable {
        var textColumn: String
        var toneColumn: String?
        var boldColumn: String?
        var countPillColumn: String?
        var countPillToneColumn: String?
        var countPillLabelColumn: String?
        var trailingPillColumn: String?
        var trailingPillToneColumn: String?
        var trailingPillLabelColumn: String?

        init(_ json: CmsJSON?) {
            let o = json?.objectValue ?? [:]
            textColumn = o.words("text") ?? "title"
            toneColumn = o.nonEmptyString("toneColumn")
            boldColumn = o.nonEmptyString("boldColumn")
            countPillColumn = o.words("countPill")
            countPillToneColumn = o.nonEmptyString("countPillToneColumn")
            countPillLabelColumn = o.words("countPillLabel")
            trailingPillColumn = o.words("trailingPill")
            trailingPillToneColumn = o.nonEmptyString("trailingPillToneColumn")
            trailingPillLabelColumn = o.words("trailingPillLabel")
        }
    }

    struct Subtitle: Equatable {
        var segmentsColumn: String?
        var textColumn: String?
        var tagsColumn: String?
        var lozengeTextColumn: String?
        var lozengeIconColumn: String?
        var lozengeColorColumn: String?
        var lozengeDetailColumn: String?
        var lozengeDebounceMs: Int
        var badgeColumn: String?
        var badgeToneColumn: String?
        var snippetColumn: String?

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            segmentsColumn = o.nonEmptyString("segmentsColumn")
            textColumn = o.words("text")
            tagsColumn = o.nonEmptyString("tagsColumn")
            lozengeTextColumn = o.words("lozengeText")
            lozengeIconColumn = o.nonEmptyString("lozengeIconColumn")
            lozengeColorColumn = o.nonEmptyString("lozengeColorColumn")
            lozengeDetailColumn = o.words("lozengeDetail")
            lozengeDebounceMs = max(0, Int(o.double("lozengeDebounceMs") ?? 0))
            badgeColumn = o.words("badge")
            badgeToneColumn = o.nonEmptyString("badgeToneColumn")
            snippetColumn = o.words("snippet")
        }
    }

    struct Trailing: Equatable {
        var textColumn: String?
        var actionLabelColumn: String?
        var actionToneColumn: String?
        var spinnerColumn: String?
        var busyLabelColumn: String?
        var busyToneColumn: String?
        var pulseIconColumn: String?
        var pulseColorColumn: String?
        var pulseLabelColumn: String?
        var badgeCountColumn: String?
        var iconsColumn: String?

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            textColumn = o.words("text")
            actionLabelColumn = o.words("actionLabel")
            actionToneColumn = o.nonEmptyString("actionToneColumn")
            spinnerColumn = o.nonEmptyString("spinnerColumn")
            busyLabelColumn = o.words("busyLabel")
            busyToneColumn = o.nonEmptyString("busyToneColumn")
            pulseIconColumn = o.nonEmptyString("pulseIconColumn")
            pulseColorColumn = o.nonEmptyString("pulseColorColumn")
            pulseLabelColumn = o.words("pulseLabel")
            badgeCountColumn = o.nonEmptyString("badgeCountColumn")
            iconsColumn = o.nonEmptyString("iconsColumn")
        }
    }

    /// A card with two sides (`row.flip`). The other one is another row of the list (`sideOf`: a row with something in this column is the other side
    /// of the row whose key it holds), or other columns of the same one (`columnMap`). `{ flip: true }` on a part of the row's design turns it over.
    struct Flip: Equatable {
        var whenColumn: String?
        var flagKey: String
        var sideOf: String?
        var columnMap: [String: String]

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            whenColumn = o.nonEmptyString("whenColumn")
            flagKey = o.nonEmptyString("flagKey") ?? "__flipped"
            sideOf = o.nonEmptyString("sideOf")
            columnMap = (o.object("columnMap") ?? [:]).compactMapValues(\.stringValue)
        }

        /// The rows that are cards of their own, each with its other side. One that says whose other side it is goes with that one. Where that one
        /// isn't listed, or has another already, it stays a card.
        func cards(_ rows: [[String: CmsJSON]], rowKey: String) -> [(row: [String: CmsJSON], other: [String: CmsJSON]?)] {
            func holds(_ row: [String: CmsJSON]) -> Bool { whenColumn.map { CmsRichListRow.bool(row, $0) } ?? true }
            guard let sideOf else {
                return rows.map { row in (row, holds(row) ? row.merging(columnMap.compactMapValues { row[$0] }) { $1 } : nil) }
            }
            var alone = Set(rows.filter { CmsRichListRow.string($0, sideOf).isEmpty }.map { CmsRichListRow.string($0, rowKey) })
            var sides: [String: [String: CmsJSON]] = [:]
            let cards = rows.filter { row in
                let owner = CmsRichListRow.string(row, sideOf)
                guard !owner.isEmpty, alone.remove(owner) != nil else { return true }
                sides[owner] = row
                return false
            }
            return cards.map { row in (row, CmsRichListRow.string(row, sideOf).isEmpty && holds(row) ? sides[CmsRichListRow.string(row, rowKey)] : nil) }
        }
    }

    struct Fold: Equatable {
        // Earlier renderers may need the full label in one column.
        func headerText(_ rawLabel: String, detail rawDetail: String?) -> (label: String, detail: String?) {
            let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let detail = rawDetail?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !detail.isEmpty, label != detail else { return (label, nil) }
            let suffix = "  " + detail
            if label.hasSuffix(suffix) {
                let prefix = label.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty { return (prefix, detail) }
            }
            return (label, detail)
        }

        var detailColumn: String?
        var chevronPlacement: String
        var style: String
        var iconColumn: String?
        var labelColumn: String?
        var accessibilityLabelColumn: String?

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            detailColumn = o.words("detail")
            chevronPlacement = o.nonEmptyString("chevronPlacement") == "trailing" ? "trailing" : "leading"
            style = o.nonEmptyString("style") == "section" ? "section" : "compact"
            iconColumn = o.nonEmptyString("iconColumn")
            labelColumn = o.words("label")
            accessibilityLabelColumn = o.words("accessibilityLabel")
        }
    }

    struct Disclosure: Equatable {
        var column: String
        var expandedColumn: String
        var action: CmsCardAction
        var accessibilityLabelColumn: String?

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue,
                  let col = o.nonEmptyString("column"),
                  let exp = o.nonEmptyString("expandedColumn"),
                  let act = CmsCardAction(o["action"])
            else { return nil }
            column = col
            expandedColumn = exp
            action = act
            accessibilityLabelColumn = o.words("accessibilityLabel")
        }
    }

    struct Grouping: Equatable {
        var sliceColumn: String?
        var joinsNextColumn: String?
        var rowKindColumn: String?
        var revealTokenColumn: String?
        var sectionColumn: String?
        var sectionTitleColumn: String?
        var sectionFooterColumn: String?
        var sectionHeaderHidden: Bool
        var disclosure: Disclosure?

        /// The columns that say where among the others a row stands.
        var columns: [String] {
            [sliceColumn, joinsNextColumn, rowKindColumn, revealTokenColumn, sectionColumn, sectionTitleColumn, sectionFooterColumn]
                .compactMap { $0 }.filter { !$0.hasPrefix("=") }
        }

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            sliceColumn = o.nonEmptyString("sliceColumn")
            joinsNextColumn = o.nonEmptyString("joinsNextColumn")
            rowKindColumn = o.nonEmptyString("rowKindColumn")
            revealTokenColumn = o.nonEmptyString("revealTokenColumn")
            sectionColumn = o.nonEmptyString("sectionColumn")
            sectionTitleColumn = o.words("sectionTitle")
            sectionFooterColumn = o.words("sectionFooter")
            sectionHeaderHidden = o.bool("sectionHeaderHidden") ?? false
            disclosure = Disclosure(o["disclosure"])
        }
    }

    struct Pagination: Equatable {
        var stateQuery: String
        var hasMoreColumn: String
        var loadingColumn: String
        var action: CmsCardAction
        var label: String
        var autoTrigger: Bool

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue,
                  let stateQuery = o.nonEmptyString("stateQuery"),
                  let action = CmsCardAction(o["action"])
            else { return nil }
            self.stateQuery = stateQuery
            self.hasMoreColumn = o.nonEmptyString("hasMoreColumn") ?? "hasMore"
            self.loadingColumn = o.nonEmptyString("loadingColumn") ?? "loading"
            self.action = action
            self.label = o.nonEmptyString("label") ?? "Show More"
            self.autoTrigger = o.bool("autoTrigger") ?? false
        }
    }

    struct MenuSubmenu: Equatable {
        var optionsColumn: String
        var valueKey: String
        var labelKey: String
        var iconKey: String
        var selectedKey: String
        var action: CmsCardAction

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue,
                  let col = o.nonEmptyString("optionsColumn"),
                  let act = CmsCardAction(o["action"])
            else { return nil }
            optionsColumn = col
            valueKey = o.nonEmptyString("valueKey") ?? "value"
            labelKey = o.nonEmptyString("labelKey") ?? "label"
            iconKey = o.nonEmptyString("iconKey") ?? "icon"
            selectedKey = o.nonEmptyString("selectedKey") ?? "selected"
            action = act
        }
    }

    struct MenuItem: Equatable, Identifiable {
        var id: String
        var label: String
        var icon: String?
        var destructive: Bool
        var dividerBefore: Bool
        var whenColumn: String?
        var whenEquals: String?
        var whenFalsy: Bool
        var action: CmsCardAction?
        var children: [MenuItem]
        var submenu: MenuSubmenu?

        init?(_ json: CmsJSON, index: Int) {
            guard let o = json.objectValue,
                  let label = o.nonEmptyString("label")
            else { return nil }
            let act = CmsCardAction(o["action"])
            let sub = MenuSubmenu(o["submenu"])
            let kids = (o["children"]?.arrayValue ?? []).enumerated().compactMap { MenuItem($1, index: $0) }
            guard act != nil || sub != nil || !kids.isEmpty else { return nil }
            self.id = o.nonEmptyString("id") ?? "menu-\(index)-\(label)"
            self.label = label
            self.icon = o.nonEmptyString("icon")
            self.destructive = o.bool("destructive") ?? false
            self.dividerBefore = o.bool("dividerBefore") ?? false
            self.whenColumn = o.nonEmptyString("whenColumn")
            self.whenEquals = o.string("whenEquals")
            self.whenFalsy = o.bool("whenFalsy") ?? false
            self.action = act
            self.children = kids
            self.submenu = sub
        }

        func isVisible(for row: [String: CmsJSON]) -> Bool {
            if let col = whenColumn {
                if let expected = whenEquals {
                    guard CmsRichListRow.string(row, col) == expected else { return false }
                } else {
                    let truthy = CmsRichListRow.bool(row, col)
                    guard (whenFalsy ? !truthy : truthy) else { return false }
                }
            }
            if let sub = submenu {
                let opts = row[sub.optionsColumn]?.arrayValue ?? []
                if opts.isEmpty { return false }
            }
            if !children.isEmpty && action == nil && submenu == nil {
                if !children.contains(where: { $0.isVisible(for: row) }) { return false }
            }
            return true
        }
    }

    struct DoubleTap: Equatable {
        var whenColumn: String?
        var action: CmsCardAction

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue, let action = CmsCardAction(o["action"]) else { return nil }
            self.whenColumn = o.nonEmptyString("whenColumn")
            self.action = action
        }
    }

    struct FooterAppear: Equatable {
        var whenColumn: String?
        var action: CmsCardAction

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue, let action = CmsCardAction(o["action"]) else { return nil }
            self.whenColumn = o.nonEmptyString("whenColumn")
            self.action = action
        }
    }

    struct Selection: Equatable {
        var mode: String?
        var enabledColumn: String?
        var selectedColumn: String?
        var selectableColumn: String?
        var selectableWhen: [CmsRowCondition]
        var toggleAction: CmsCardAction?
        var selectLabel: String?
        var doneLabel: String?
        var longPressToSelect: Bool
        var activeColumn: String?
        var activeTokenColumn: String?
        var selectedCountColumn: String?

        var isLocal: Bool {
            if mode == "local" { return true }
            if mode == "host" { return false }
            return enabledColumn == nil && toggleAction == nil && (!selectableWhen.isEmpty || selectableColumn != nil)
        }

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            let mode = o.nonEmptyString("mode")
            let toggle = CmsCardAction(o["toggleAction"])
            let enabled = o.nonEmptyString("enabledColumn")
            let selectableCol = o.nonEmptyString("selectableColumn")
            let selectableWhen = CmsRichListBatchExecutor.parseConditions(o["selectableWhen"])
            guard toggle != nil || mode == "local" || !selectableWhen.isEmpty || selectableCol != nil else { return nil }
            self.mode = mode
            self.enabledColumn = enabled
            self.selectedColumn = o.nonEmptyString("selectedColumn")
            self.selectableColumn = selectableCol
            self.selectableWhen = selectableWhen
            self.toggleAction = toggle
            self.selectLabel = o.nonEmptyString("selectLabel")
            self.doneLabel = o.nonEmptyString("doneLabel")
            self.longPressToSelect = o.bool("longPressToSelect") ?? true
            self.activeColumn = o.nonEmptyString("activeColumn")
            self.activeTokenColumn = o.nonEmptyString("activeTokenColumn")
            self.selectedCountColumn = o.nonEmptyString("selectedCountColumn")
        }
    }

    typealias BatchAction = CmsRichListBatchActionSpec

    struct DragDrop: Equatable {
        var enabledColumn: String?
        var payloadColumn: String
        var canDropColumn: String?
        var dragGroup: String?
        var onDrop: CmsCardAction

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue,
                  let payload = o.nonEmptyString("payloadColumn"),
                  let onDrop = CmsCardAction(o["onDrop"])
            else { return nil }
            enabledColumn = o.nonEmptyString("enabledColumn")
            payloadColumn = payload
            canDropColumn = o.nonEmptyString("canDropColumn")
            dragGroup = o.nonEmptyString("dragGroup")
            self.onDrop = onDrop
        }
    }

    struct Reorder: Equatable {
        var enabledColumn: String?
        var action: CmsCardAction

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue, let action = CmsCardAction(o["action"]) else { return nil }
            self.enabledColumn = o.nonEmptyString("enabledColumn")
            self.action = action
        }
    }

    struct Interactions: Equatable {
        var tap: CmsCardAction?
        var doubleTap: DoubleTap?
        var foldTap: CmsCardAction?
        var footerAppear: FooterAppear?
        var selection: Selection?
        var batchActions: [BatchAction]
        var dragDrop: DragDrop?
        var contextMenu: [MenuItem]
        var swipeActions: CmsJSON?
        var reorder: Reorder?

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            tap = CmsCardAction(o["tap"])
            doubleTap = DoubleTap(o["doubleTap"])
            foldTap = CmsCardAction(o["foldTap"])
            footerAppear = FooterAppear(o["footerAppear"])
            selection = Selection(o["selection"])
            batchActions = (o["batchActions"]?.arrayValue ?? []).enumerated().compactMap { BatchAction($1, index: $0) }
            dragDrop = DragDrop(o["dragDrop"])
            contextMenu = (o["contextMenu"]?.arrayValue ?? []).enumerated().compactMap { MenuItem($1, index: $0) }
            swipeActions = o["swipeActions"]
            reorder = Reorder(o["reorder"])
        }
    }

    struct Grid: Equatable {
        var columns: Int?
        var minWidth: CGFloat?
        var minWidthColumn: String?
        var gap: CGFloat
        var rowGap: CGFloat
        var fillsRowHeight: Bool

        /// Reduces fixed-column tile grids at Accessibility Dynamic Type sizes so
        /// card titles and descriptions never break mid-word on narrow phone widths.
        static func effectiveColumns(requested: Int, dynamicTypeSize: DynamicTypeSize) -> Int {
            let base = Swift.max(1, requested)
            guard dynamicTypeSize.isAccessibilitySize else { return base }
            if dynamicTypeSize >= .accessibility3 { return 1 }
            return Swift.min(base, 2)
        }

        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue else { return nil }
            columns = o.double("columns").flatMap { d in
                guard d.isFinite, d >= 1 else { return nil }
                return Swift.min(6, Swift.max(1, Int(d.rounded())))
            }
            minWidth = o.double("minWidth").flatMap { $0 > 0 ? CGFloat($0) : nil }
            minWidthColumn = o.nonEmptyString("minWidthColumn")
            gap = CGFloat(o.double("gap") ?? 14)
            rowGap = CGFloat(o.double("rowGap") ?? 16)
            fillsRowHeight = o.bool("fillsRowHeight") ?? false
        }
    }

    var querySlug: String
    var rowKey: String
    /// Which of the site's list styles the cards have their shadow from; unset, the theme's own.
    var listStyle: String?
    var scroll: String
    var height: CGFloat
    var surface: String
    /// Between the rows of a list with a card for each.
    var rowGap: CGFloat
    var showSeparators: Bool
    var rowPadding: String
    var separatorInset: CGFloat?
    var grid: Grid?
    var density: String
    var emptyText: String?
    var stateQuery: String?
    var loadingColumn: String
    var emptyTextColumn: String?
    var surfaceColumn: String?
    var pagination: Pagination?
    var testId: String?
    var leading: Leading?
    var title: Title
    var subtitle: Subtitle?
    var trailing: Trailing?
    var fold: Fold?
    var flip: Flip?
    var rowLayout: CmsJSON?
    var grouping: Grouping?
    var interactions: Interactions?

    /// What a section's heading can be pressed in, with the room over it.
    static let headingHeight: CGFloat = 44

    /// How far a section's heading in a site's list goes up into the gap over it, which is then part of what is pressed and not room
    /// besides. Its words, at the foot of it, are never nearer what is over them than the list's own gap.
    func headingLift(_ entry: CmsRichListEntry, theme: CmsPortalTheme) -> CGFloat {
        guard fold?.style == "section", !theme.isHostTheme, CmsRichListRow.string(entry.row, grouping?.rowKindColumn) == "fold" else { return 0 }
        return min(rowGap, Self.headingHeight - 20)
    }

    /// Where a row of a card with two sides keeps the one it doesn't show, for a form opened from it to turn to (`CmsRecordFormRequest.turned`).
    static let otherSide = "__other_side"

    /// The rows as their cards stand, each on the side it shows, and which side that is on one with two. It stays the row it is, where it is.
    func showing(_ rows: [[String: CmsJSON]], flipped: Set<String>) -> [[String: CmsJSON]] {
        guard let flip else { return rows }
        let place = [rowKey] + (grouping?.columns ?? [])
        return flip.cards(rows, rowKey: rowKey).map { row, other in
            guard var back = other else { return row }
            var front = row
            for column in place { back[column] = row[column] }
            (front[flip.flagKey], back[flip.flagKey]) = (.bool(false), .bool(true))
            if flipped.contains(CmsRichListRow.string(row, rowKey)) { swap(&front, &back) }
            front[Self.otherSide] = .object(back)
            return front
        }
    }

    init(props: [String: CmsJSON]) {
        querySlug = props.nonEmptyString("querySlug") ?? ""
        rowKey = props.nonEmptyString("rowKey") ?? "id"
        listStyle = props.nonEmptyString("listStyle")
        let rawScroll = props.nonEmptyString("scroll") ?? "page"
        scroll = (rawScroll == "self" || rawScroll == "fill") ? rawScroll : "page"
        height = CGFloat(props.double("height") ?? 480)
        let rawSurface = props.nonEmptyString("surface") ?? "card"
        surface = (rawSurface == "plain" || rawSurface == "cards" || rawSurface == "panel") ? rawSurface : "card"
        rowGap = props.double("rowGap").map { CGFloat(min(max($0, 0), 40)) } ?? 12
        showSeparators = props.bool("showSeparators") ?? true
        rowPadding = props.nonEmptyString("rowPadding") == "none" ? "none" : "default"
        separatorInset = props.double("separatorInset").flatMap { $0.isFinite && $0 >= 0 ? CGFloat($0) : nil }
        grid = Grid(props["grid"])
        let rawDensity = props.nonEmptyString("density") ?? "adaptive"
        density = (rawDensity == "compact" || rawDensity == "comfortable") ? rawDensity : "adaptive"
        emptyText = props.nonEmptyString("emptyText")
        pagination = Pagination(props["pagination"])
        stateQuery = props.nonEmptyString("stateQuery") ?? pagination?.stateQuery
        loadingColumn = props.nonEmptyString("loadingColumn") ?? "loading"
        emptyTextColumn = props.nonEmptyString("emptyTextColumn")
        surfaceColumn = props.nonEmptyString("surfaceColumn")
        testId = props.nonEmptyString("testId")
        let rowObj = props["row"]?.objectValue ?? [:]
        leading = Leading(rowObj["leading"])
        title = Title(rowObj["title"])
        subtitle = Subtitle(rowObj["subtitle"])
        trailing = Trailing(rowObj["trailing"])
        fold = Fold(rowObj["fold"])
        flip = Flip(rowObj["flip"])
        rowLayout = rowObj["layout"]?.objectValue != nil ? rowObj["layout"] : nil
        grouping = Grouping(props["grouping"])
        interactions = Interactions(props["interactions"])
    }
}

// MARK: - Row Field Helpers

enum CmsRichListRow {
    struct SubtitleSegment: Equatable {
        var text: String?
        var icon: String?
        var color: String?
        var separatorBefore: Bool
        var priority: Double
    }

    struct TagItem: Equatable {
        var text: String
        var color: String?
    }

    struct TrailingIcon: Equatable {
        var icon: String
        var color: String?
        var label: String?
        var placement: String? = nil
    }

    /// What a row has in a column, or the words it says where a setting has some with its values among them (`CmsRowWords`).
    static func string(_ row: [String: CmsJSON], _ column: String?) -> String {
        if let column, column.hasPrefix("=") { return CmsRowWords.says(column, row) }
        guard let column, !column.isEmpty, let v = row[column] else { return "" }
        switch v {
        case .string(let s): return s
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e12 { return String(Int(n)) }
            return String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return ""
        }
    }

    static func bool(_ row: [String: CmsJSON], _ column: String?) -> Bool {
        guard let column, !column.isEmpty, let v = row[column] else { return false }
        switch v {
        case .bool(let b): return b
        case .number(let n): return n.isFinite && n != 0
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !t.isEmpty && t != "false" && t != "0" && t != "no" && t != "null"
        default: return false
        }
    }

    static func int(_ row: [String: CmsJSON], _ column: String?) -> Int {
        guard let column, !column.isEmpty, let v = row[column] else { return 0 }
        switch v {
        case .number(let n): return n.isFinite ? Int(n.rounded()) : 0
        case .string(let s): return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        default: return 0
        }
    }

    static func groupSlice(_ row: [String: CmsJSON], _ column: String?) -> GlassRowGroupSlice? {
        switch string(row, column) {
        case "top": return .top
        case "middle": return .middle
        case "bottom": return .bottom
        default: return nil
        }
    }

    static func segments(_ row: [String: CmsJSON], _ column: String?) -> [SubtitleSegment] {
        guard let column, !column.isEmpty, let arr = row[column]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            guard let o = entry.objectValue else { return nil }
            let text = o.nonEmptyString("text")
            let icon = o.nonEmptyString("icon")
            guard text != nil || icon != nil else { return nil }
            return SubtitleSegment(
                text: text,
                icon: icon,
                color: o.nonEmptyString("color"),
                separatorBefore: o.bool("separatorBefore") ?? false,
                priority: o.double("priority") ?? 0
            )
        }
    }

    static func tags(_ row: [String: CmsJSON], _ column: String?) -> [TagItem] {
        guard let column, !column.isEmpty, let arr = row[column]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            switch entry {
            case .string(let s):
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : TagItem(text: trimmed, color: nil)
            case .object(let o):
                guard let text = o.nonEmptyString("text") else { return nil }
                return TagItem(text: text, color: o.nonEmptyString("color"))
            default:
                return nil
            }
        }
    }

    static func trailingIcons(_ row: [String: CmsJSON], _ column: String?) -> [TrailingIcon] {
        guard let column, !column.isEmpty, let arr = row[column]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            guard let o = entry.objectValue, let icon = o.nonEmptyString("icon") else { return nil }
            return TrailingIcon(
                icon: icon,
                color: o.nonEmptyString("color"),
                label: o.nonEmptyString("label"),
                placement: o.nonEmptyString("placement")
            )
        }
    }

    static func fillTemplate(_ template: String, row: [String: CmsJSON]) -> String {
        guard template.contains("{") else { return template }
        return CmsPrimitives.fill(template) { col, _ in string(row, col) } ?? template
    }

    /// Resolves palette roles, semantic system tint names, or `#RRGGBB` hex strings.
    static func resolveColor(_ raw: String?, theme: CmsPortalTheme, fallback: Color) -> Color {
        guard let raw else { return fallback }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        if trimmed.hasPrefix("#") {
            return Color(hex: trimmed) // theme-exempt: dynamic row-supplied brand/model data colour
        }
        switch trimmed {
        case "text": return theme.textPrimary
        case "mutedText": return theme.textSecondary
        case "primary", "accent": return theme.primary
        case "secondary": return theme.secondary
        case "success": return theme.success
        case "warning": return theme.warning
        case "error", "danger": return theme.error
        case "blue": return .blue // theme-exempt: semantic CMS accent tint
        case "indigo": return .indigo // theme-exempt: semantic CMS accent tint
        case "purple": return .purple // theme-exempt: semantic CMS accent tint
        case "orange": return .orange // theme-exempt: semantic CMS accent tint
        case "teal": return .teal // theme-exempt: semantic CMS accent tint
        case "cyan": return .cyan // theme-exempt: semantic CMS accent tint
        case "green": return .green // theme-exempt: semantic CMS accent tint
        case "pink": return .pink // theme-exempt: semantic CMS accent tint
        case "mint": return .mint // theme-exempt: semantic CMS accent tint
        case "yellow": return .yellow // theme-exempt: semantic CMS accent tint
        case "brown": return .brown // theme-exempt: semantic CMS accent tint
        case "gray": return .gray // theme-exempt: semantic CMS accent tint
        case "red": return .red // theme-exempt: semantic CMS accent tint
        default:
            return theme.lookup("color.\(trimmed)")?.color ?? theme.resolve(trimmed) ?? fallback
        }
    }
}

private extension Dictionary where Key == String, Value == CmsJSON {
    func nonEmptyString(_ key: String) -> String? {
        guard let s = self[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

// MARK: - Block View

/// Native twin of `richList` (`RichListBlock.tsx`): renders a dense, grouped/
/// hierarchical item list from a saved query, view, or `host:<slug>` live dataset.
///
/// Uses an O(1) `queryVersion`-gated `Equatable` body + per-row `Equatable` cells,
/// non-clipping `CmsRoundedSurface` / `GlassRowGroupBackground` / `CapsulePillSurface`
/// layers (`roundedClip=0`), and Core Animation `RenderServerPulsingSymbol` so live
/// updates and 120 Hz scrolling stay hitch-free.
struct CmsRichListBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL
    @StateObject private var runner = CmsItemActionRunner()
    @StateObject private var localBulk = CmsRichListLocalBulkState()
    @State private var pendingTap = CmsRichListPendingTap()
    /// The cards that show their other side, by row.
    @State private var flipped: Set<String> = []

    var body: some View {
        let props = runtime.resolvedProps(for: block)
        let spec = CmsRichListSpec(props: props)
        let querySlug = spec.querySlug
        let state = runtime.state(for: querySlug)
        let rows: [[String: CmsJSON]] = {
            if case .ok(let res) = state { return spec.showing(res.rows, flipped: flipped) }
            return []
        }()
        let isLoading: Bool = {
            if case .loading = state { return true }
            return false
        }()
        let errorMessage: String? = {
            if case .error(let msg) = state { return msg }
            return nil
        }()
        let queryVersion = runtime.queryVersion(for: querySlug)
        let isHostQuery = CmsRuntime.isHostQuery(querySlug)
        let stateRow: [String: CmsJSON]? = {
            guard let sq = spec.stateQuery, !sq.isEmpty, case .ok(let res) = runtime.state(for: sq) else { return nil }
            return res.rows.first
        }()
        let stateQueryVersion = spec.stateQuery.map { runtime.queryVersion(for: $0) } ?? 0
        let stateLoading = stateRow.map { CmsRichListRow.bool($0, spec.loadingColumn) } ?? false
        let effectiveLoading = isLoading || stateLoading
        let dynamicEmptyText = stateRow.flatMap { row in spec.emptyTextColumn.map { col in CmsRichListRow.string(row, col) } }
        let effectiveEmptyText = (dynamicEmptyText?.isEmpty == false) ? dynamicEmptyText : spec.emptyText
        let surfaceOverride = stateRow.flatMap { row in spec.surfaceColumn.map { col in CmsRichListRow.string(row, col) } }
        let effectiveSurface = (surfaceOverride == "plain" || surfaceOverride == "card" || surfaceOverride == "cards" || surfaceOverride == "panel") ? surfaceOverride! : spec.surface
        let gridMinWidth: CGFloat? = {
            guard let grid = spec.grid else { return nil }
            if let sr = stateRow, let col = grid.minWidthColumn {
                let raw = CmsRichListRow.string(sr, col)
                if let n = Double(raw), n > 0 { return CGFloat(n) }
            }
            return grid.minWidth ?? 150
        }()
        let paginationHasMore = spec.pagination.flatMap { p in stateRow.map { CmsRichListRow.bool($0, p.hasMoreColumn) } } ?? false
        let paginationLoading = spec.pagination.flatMap { p in stateRow.map { CmsRichListRow.bool($0, p.loadingColumn) } } ?? false
        let reorderActive: Bool = {
            guard let reorder = spec.interactions?.reorder else { return false }
            if let col = reorder.enabledColumn {
                return stateRow.map { CmsRichListRow.bool($0, col) } ?? false
            }
            return true
        }()

        CmsRichListBody(
            blockId: block.id,
            spec: spec,
            rows: rows,
            isLoading: effectiveLoading,
            errorMessage: errorMessage,
            emptyText: effectiveEmptyText,
            effectiveSurface: effectiveSurface,
            flipped: flipped,
            cardShadow: CmsListCardShadow(CmsResolvedListStyle(config: runtime.themeConfig, block: spec.listStyle, theme: runtime.theme)),
            gridMinWidth: gridMinWidth,
            paginationHasMore: paginationHasMore,
            paginationLoading: paginationLoading,
            reorderActive: reorderActive,
            stateRow: stateRow,
            queryVersion: queryVersion,
            stateQueryVersion: stateQueryVersion,
            usesVersionGate: isHostQuery && !runtime.isDesignMode,
            themeVersion: runtime.themeVersion,
            theme: runtime.theme,
            runtime: runtime,
            scrollToRow: runtime.scrollToRow,
            pendingTap: pendingTap,
            localBulk: localBulk,
            isLocalSelecting: localBulk.isSelecting,
            localSelectionVersion: localBulk.selectionVersion,
            localBulkRunning: localBulk.isRunning,
            localBulkProgress: localBulk.progressText,
            perform: { action, label, destructive, row in
                if case .flip = action { return turnOver(row, spec: spec) }
                runner.perform(
                    action,
                    label: label,
                    destructive: destructive,
                    row: row,
                    query: querySlug,
                    runtime: runtime,
                    openURL: { openURL($0) }
                )
            },
            swipeBuilder: spec.interactions?.swipeActions.flatMap { config -> (([String: CmsJSON]) -> GlassSwipeSet)? in
                guard config.objectValue != nil else { return nil }
                let theme = runtime.theme
                return { row in
                    let key = CmsSwipeRowKey.of(row)
                    return CmsSwipe.glassSet(CmsSwipe.resolve(config, row: row), theme: theme, key: key) { swipeAction in
                        if swipeAction.destructive, let queueId = CmsRichListBatchExecutor.offlineQueueId(for: row) {
                            localBulk.requestOfflineDiscard(
                                queueId: queueId,
                                label: swipeAction.label,
                                confirmMessage: swipeAction.confirm,
                                runtime: runtime
                            )
                            return
                        }
                        runner.perform(swipeAction, row: row, query: querySlug, runtime: runtime, openURL: { openURL($0) })
                    }
                }
            },
            atWork: runner.atWork
        )
        .equatable()
        .task(id: querySlug) {
            if !querySlug.isEmpty { runtime.ensureLoaded(querySlug) }
            if let sq = spec.stateQuery, !sq.isEmpty { runtime.ensureLoaded(sq) }
        }
        .onReceive(runtime.cardTurned) { row in
            // A form opened from a card with two sides was turned to the other one's: the card shows the side that was last open.
            let key = CmsRichListRow.string(row, spec.rowKey)
            guard let flip = spec.flip, case .bool(let turned)? = row[flip.flagKey], !key.isEmpty else { return }
            if turned { flipped.insert(key) } else { flipped.remove(key) }
        }
        .onDisappear {
            pendingTap.cancel()
            if runtime.floatingBatchBar?.id == block.id {
                runtime.floatingBatchBar = nil
            }
        }
        .modifier(CmsItemActionRunnerPresenter(runner: runner, runtime: runtime))
        .modifier(CmsRichListBulkAlertModifier(bulk: localBulk, blockId: block.id, stateRow: stateRow))
        .cmsInspectorID(spec.testId ?? "Cms.richList.\(block.slug ?? block.id)")
    }

    private func turnOver(_ row: [String: CmsJSON], spec: CmsRichListSpec) {
        let key = CmsRichListRow.string(row, spec.rowKey)
        guard let flip = spec.flip, row[flip.flagKey] != nil, !key.isEmpty else { return }
        if flipped.remove(key) == nil { flipped.insert(key) }
    }

    /// True when this `richList` block currently renders as an active native
    /// EditMode reorder `List`, so `CmsPageBody` can let it own the viewport
    /// directly without nesting it inside a scrolling page.
    @MainActor
    static func isActiveReorderList(block: CmsBlock, runtime: CmsRuntime) -> Bool {
        guard block.type == "richList" else { return false }
        let spec = CmsRichListSpec(props: runtime.resolvedProps(for: block))
        guard let reorder = spec.interactions?.reorder else { return false }
        if let col = reorder.enabledColumn {
            guard let sq = spec.stateQuery, !sq.isEmpty,
                  case .ok(let res) = runtime.state(for: sq),
                  let row = res.rows.first else { return false }
            return CmsRichListRow.bool(row, col)
        }
        return true
    }
}

/// Reference-backed tap/double-tap disambiguator so arming/cancelling never invalidates SwiftUI view bodies.
@MainActor
private final class CmsRichListPendingTap {
    private var rowKey: String?
    private var task: Task<Void, Never>?
    private static let doubleTapWindow: Duration = .milliseconds(240)

    func handleTap(
        rowKey: String,
        canDoubleTap: Bool,
        onSingleTap: @escaping () -> Void,
        onDoubleTap: @escaping () -> Void
    ) {
        if canDoubleTap, self.rowKey == rowKey, task != nil {
            cancel()
            onDoubleTap()
            return
        }
        cancel()
        guard canDoubleTap else {
            onSingleTap()
            return
        }
        self.rowKey = rowKey
        task = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: Self.doubleTapWindow) } catch { return }
            guard let self, self.rowKey == rowKey else { return }
            self.rowKey = nil
            self.task = nil
            onSingleTap()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        rowKey = nil
    }
}

/// An action can return asynchronously. Animate only the next structural
/// change that still contains the tapped control, never initial data or a
/// late result after the person has navigated away.
final class CmsRichListMotion {
    static let duration = 0.24
    static let animation = Animation.easeInOut(duration: duration)
    static let travel = 0.72
    static let fade = 1 - travel

    /// An expanding sibling eases out, so by a given fraction of travel
    /// at least that fraction of the gap is clear. Reverse for collapse.
    static func fadeDelay(_ row: CGRect, band: CGRect, opening: Bool) -> Double {
        guard !band.isNull, band.height > 0 else { return opening ? travel : 0 }
        let cleared = min(1, max(0, Double((row.maxY - band.minY) / band.height)))
        return travel * (opening ? cleared : 1 - cleared)
    }
    private var pending: (id: String, deadline: TimeInterval)?

    func arm(_ id: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        pending = (id, now + 1.5)
    }

    func reset() { pending = nil }

    func active(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let pending else { return false }
        return now <= pending.deadline
    }

    func consume(changed: Bool, reduced: Bool, contains: (String) -> Bool) -> Bool {
        guard changed, let current = pending else { return false }
        defer { reset() }
        return !reduced && active() && contains(current.id)
    }
}

/// Moves the rows of a fold the person asked for, and no other change to the list: a refresh, a search or
/// a row the host animates itself keeps the transaction it came with.
private struct CmsRichListFoldMotion: ViewModifier {
    let motion: CmsRichListMotion
    let count: Int
    let reduced: Bool

    func body(content: Content) -> some View {
        content.transaction(value: count) { transaction in
            if !reduced && motion.active() { transaction.animation = CmsRichListMotion.animation }
        }
    }
}

// MARK: - Equatable O(1) Body

private struct CmsRichListBody: View, Equatable {
    let blockId: String
    let spec: CmsRichListSpec
    let rows: [[String: CmsJSON]]
    let isLoading: Bool
    let errorMessage: String?
    let emptyText: String?
    let effectiveSurface: String
    let flipped: Set<String>
    let cardShadow: CmsListCardShadow
    let gridMinWidth: CGFloat?
    let paginationHasMore: Bool
    let paginationLoading: Bool
    let reorderActive: Bool
    let stateRow: [String: CmsJSON]?
    let queryVersion: Int
    let stateQueryVersion: Int
    let usesVersionGate: Bool
    let themeVersion: Int
    let theme: CmsPortalTheme
    let runtime: CmsRuntime
    let scrollToRow: CmsRuntime.ScrollToRowRequest?
    let pendingTap: CmsRichListPendingTap
    let localBulk: CmsRichListLocalBulkState
    let isLocalSelecting: Bool
    let localSelectionVersion: Int
    let localBulkRunning: Bool
    let localBulkProgress: String?
    let perform: (CmsCardAction, String, Bool, [String: CmsJSON]) -> Void
    let swipeBuilder: (([String: CmsJSON]) -> GlassSwipeSet)?
    let atWork: CmsRowAtWork

    @StateObject private var swipeCoordinator = CmsSwipeCoordinator()

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.cmsViewportWidth) private var viewportWidth
    @Environment(\.cmsHostRefreshAction) private var hostRefreshAction
    @Environment(\.cmsScrollPerfPath) private var scrollPerfPath
    #if os(iOS)
    @Environment(\.cmsInsideSectionScrollHost) private var insideSectionScrollHost
    @Environment(\.cmsListInPageScroll) private var listInPageScroll
    /// The page scrolls and not the list: its section host, or for a site's list a plain scroll view around the
    /// page's blocks. An app's own list keeps to the section host.
    private var listScrollsWithPage: Bool { drawsAsPagesOwn || (listInPageScroll && !theme.isHostTheme) }
    @Environment(\.cmsListsAreHeldByHost) private var listsAreHeldByHost
    /// Never in a lazy stack: a few rows are all there, and many come and go by the list's own hand.
    private var drawsAsPagesOwn: Bool { insideSectionScrollHost || listsAreHeldByHost }
    @Environment(\.cmsSectionWidth) private var cmsSectionWidth
    @State private var batchBarClearance = MeasuredClearance()
    @State private var scrollPerfBox = CmsScrollPerfBox()
    #endif
    @State private var measuredNarrowWidth: Bool? = nil
    @State private var isDraggingRow = false
    @State private var batchBarHeight: CGFloat = 0
    @State private var motion = CmsRichListMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canToggle: Bool {
        spec.interactions?.foldTap != nil || spec.grouping?.disclosure != nil
    }

    private var isNarrowWidth: Bool {
        #if os(iOS)
        if let cmsSectionWidth { return cmsSectionWidth < 400 }
        #endif
        return measuredNarrowWidth ?? (horizontalSizeClass == .compact)
    }

    private static let virtualizationThreshold = 20

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.blockId == rhs.blockId,
              lhs.runtime === rhs.runtime,
              lhs.queryVersion == rhs.queryVersion,
              lhs.stateQueryVersion == rhs.stateQueryVersion,
              lhs.themeVersion == rhs.themeVersion,
              lhs.isLoading == rhs.isLoading,
              lhs.errorMessage == rhs.errorMessage,
              lhs.emptyText == rhs.emptyText,
              lhs.effectiveSurface == rhs.effectiveSurface,
              lhs.flipped == rhs.flipped,
              lhs.gridMinWidth == rhs.gridMinWidth,
              lhs.paginationHasMore == rhs.paginationHasMore,
              lhs.paginationLoading == rhs.paginationLoading,
              lhs.reorderActive == rhs.reorderActive,
              lhs.usesVersionGate == rhs.usesVersionGate,
              lhs.scrollToRow == rhs.scrollToRow,
              lhs.isLocalSelecting == rhs.isLocalSelecting,
              lhs.localSelectionVersion == rhs.localSelectionVersion,
              lhs.localBulkRunning == rhs.localBulkRunning,
              lhs.localBulkProgress == rhs.localBulkProgress,
              lhs.spec == rhs.spec
        else { return false }
        if lhs.usesVersionGate { return true }
        return lhs.rows == rhs.rows
    }

    private var effectiveCompact: Bool {
        switch spec.density {
        case "compact": return !dynamicTypeSize.isAccessibilitySize
        case "comfortable": return false
        default: return isNarrowWidth && !dynamicTypeSize.isAccessibilitySize
        }
    }

    private var entries: [CmsRichListEntry] {
        let keyCol = spec.rowKey
        let sliceCol = spec.grouping?.sliceColumn
        let joinsCol = spec.grouping?.joinsNextColumn
        let slices = rows.map { CmsRichListRow.groupSlice($0, sliceCol) }
        var seenIds = Set<String>()
        seenIds.reserveCapacity(rows.count)
        return rows.indices.map { i in
            let row = rows[i]
            let rawId = CmsRichListRow.string(row, keyCol)
            let baseId = rawId.isEmpty ? "row-\(i)" : rawId
            let id = seenIds.insert(baseId).inserted ? baseId : "\(baseId)#\(i)"
            let slice = slices[i]
            let joinsNext = CmsRichListRow.bool(row, joinsCol)
            let nextSlice = i + 1 < slices.count ? slices[i + 1] : nil
            let isLast = i == rows.count - 1
            let showsGroupDivider = (slice == .top || slice == .middle) && !joinsNext
            let hidesOuterBottom = isLast || slice != nil || nextSlice == .top || joinsNext
            return CmsRichListEntry(
                id: id,
                row: row,
                slice: slice,
                showsGroupDivider: showsGroupDivider,
                hidesOuterBottomSeparator: hidesOuterBottom
            )
        }
    }

    var body: some View {
        let allEntries = entries
        let selectableIds: [String] = isLocalSelection
            ? allEntries.filter { isRowSelectable($0) }.map(\.id)
            : []
        let content = Group {
            if let errorMessage {
                CmsQueryErrorView(message: errorMessage, querySlug: spec.querySlug)
            } else if reorderActive, let reorder = spec.interactions?.reorder {
                reorderableList(entries: allEntries, reorder: reorder)
            } else if spec.scroll == "fill" || spec.scroll == "self" {
                selfScrollingList(entries: allEntries, fillViewport: spec.scroll == "fill")
            } else if isLoading && rows.isEmpty {
                loadingRows
            } else if rows.isEmpty {
                emptyRows
            } else {
                stackedRows(allEntries, selectableIds: selectableIds)
            }
        }
        .onAppear {
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        .onChange(of: localSelectionVersion) { _, _ in
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        .onChange(of: isLocalSelecting) { _, selecting in
            if selecting { swipeCoordinator.closeAll() }
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        .onChange(of: localBulkRunning) { _, _ in
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        .onChange(of: queryVersion) { _, _ in
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        .onChange(of: rows.count) { _, _ in
            if isLocalSelection { syncLocalBulkState(entries: allEntries) }
        }
        let animated = content
            .modifier(CmsRichListFoldMotion(motion: motion, count: rows.count, reduced: reduceMotion))
            .onChange(of: rows.count) { _, _ in
                #if os(iOS)
                if listScrollsWithPage && canToggle && spec.scroll != "self" && spec.grid == nil { return }
                #endif
                motion.reset()
            }
            .onDisappear { motion.reset() }
        #if os(iOS)
        let needsWidthProbe = spec.density == "adaptive" && !insideSectionScrollHost
        #else
        let needsWidthProbe = spec.density == "adaptive"
        #endif
        if needsWidthProbe {
            animated.onGeometryChange(for: Bool.self) { $0.size.width < 400 } action: { narrow in
                if measuredNarrowWidth != narrow { measuredNarrowWidth = narrow }
            }
        } else {
            animated
        }
    }

    /// The rows on their way. A site opened with a session holds their shape; elsewhere a spinner.
    @ViewBuilder
    private var loadingRows: some View {
        let spinner = Group {
            if runtime.client.launchSession != nil {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 12) {
                            Circle().frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Collection title").font(theme.font(.body))
                                Text("Item details").font(theme.font(.caption))
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
                .foregroundStyle(theme.textSecondary)
                .redacted(reason: .placeholder)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading")
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 20)
            }
        }
        if effectiveSurface == "card" {
            spinner.background(CmsRoundedSurface(color: theme.paper, cornerRadius: 16))
        } else {
            spinner
        }
    }

    @ViewBuilder
    private var emptyRows: some View {
        if let emptyText {
            let msg = Text(emptyText)
                .font(theme.isHostTheme ? .ripul(.subheadline) : theme.font(.subheadline))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            if effectiveSurface == "card" {
                msg.background(CmsRoundedSurface(color: theme.paper, cornerRadius: 16))
            } else if effectiveSurface == "cards" {
                // On a card like the rows', which may stand on a masthead.
                msg.background(CmsRoundedSurface(color: theme.paper, cornerRadius: cardCornerRadius))
            } else {
                msg
            }
        }
    }

    private func stackedRows(_ allEntries: [CmsRichListEntry], selectableIds: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if isLocalSelection && !selectableIds.isEmpty {
                CmsRichListSelectHeaderBar(
                    isSelecting: isLocalSelecting,
                    selectedCount: selectedRowCount,
                    selectableCount: selectableIds.count,
                    isRunning: localBulkRunning,
                    selectLabel: spec.interactions?.selection?.selectLabel ?? "Select",
                    doneLabel: spec.interactions?.selection?.doneLabel ?? "Done",
                    theme: theme,
                    onEnter: {
                        swipeCoordinator.closeAll()
                        localBulk.enter()
                    },
                    onToggleAll: {
                        localBulk.toggleAll(selectableIds: selectableIds)
                    },
                    onDone: {
                        localBulk.exit(runtime: runtime, blockId: blockId)
                    }
                )
            }
            if let grid = spec.grid, (grid.columns != nil || gridMinWidth != nil) {
                gridCollection(
                    entries: allEntries,
                    mode: grid.columns.map {
                        .fixed(CmsRichListSpec.Grid.effectiveColumns(requested: $0, dynamicTypeSize: dynamicTypeSize))
                    } ?? .adaptive(minimum: gridMinWidth ?? 150),
                    gap: grid.gap,
                    rowGap: grid.rowGap,
                    fillsRowHeight: grid.fillsRowHeight
                )
            } else {
                #if os(iOS)
                // A site's list that folds stays on one rendering path across the small-list
                // threshold, so a fold that crosses it still moves. So does one in an app's own panel: its rows come and go
                // while somebody types in one, and crossing over would make every row anew, that box with them. An app's own
                // list anywhere else crosses as before.
                if listsAreHeldByHost || listScrollsWithPage && ((canToggle && !theme.isHostTheme) || allEntries.count > Self.virtualizationThreshold) {
                    virtualizedStackedList(entries: allEntries)
                } else if let sectionCol = spec.grouping?.sectionColumn {
                    sectionedStackedList(entries: allEntries, sectionColumn: sectionCol)
                } else {
                    stackedList(entries: allEntries)
                }
                #else
                if let sectionCol = spec.grouping?.sectionColumn {
                    sectionedStackedList(entries: allEntries, sectionColumn: sectionCol)
                } else {
                    stackedList(entries: allEntries)
                }
                #endif
            }
        }
    }

    private func syncLocalBulkState(entries: [CmsRichListEntry]) {
        let validSelectable = Set(entries.filter { isRowSelectable($0) }.map(\.id))
        localBulk.prune(validSelectableIds: validSelectable, runtime: runtime, blockId: blockId)
        let selectedEntries: [(id: String, row: [String: CmsJSON])] = entries
            .filter { localBulk.selectedIds.contains($0.id) && validSelectable.contains($0.id) }
            .map { ($0.id, $0.row) }
        localBulk.syncFloatingBar(
            blockId: blockId,
            shouldPublish: isLocalSelection && spec.scroll == "page",
            selectedEntries: selectedEntries,
            batchActions: spec.interactions?.batchActions ?? [],
            stateRow: stateRow,
            querySlug: spec.querySlug,
            theme: theme,
            runtime: runtime,
            performSingle: perform
        )
    }

    private var cardCornerRadius: CGFloat { rowCard?.radius ?? 12 }

    /// A heading over a site's cards starts where their edge looks to, which is in from a round corner. An app's own list keeps its app's look.
    private var headingInset: CGFloat { theme.isHostTheme ? 0 : ((rowCard?.radius ?? 0) * 0.4).rounded() }

    /// A site's row's own box on this screen, when it has corners: how round they are, and whether it is paper.
    private var rowCard: (radius: CGFloat, isPaper: Bool)? {
        guard let written = spec.rowLayout?.objectValue else { return nil }
        let layout = CmsPrimitives.sized(written, for: viewportWidth)
        guard let radius = layout.string("radius").flatMap({ CmsPrimitives.radii[$0] }), radius > 0, radius < 999 else { return nil }
        return (radius, layout.string("background") == "paper")
    }

    #if os(iOS)
    private func virtualizedStackedList(entries: [CmsRichListEntry]) -> some View {
        let hasPagination = spec.pagination != nil && (paginationHasMore || paginationLoading)
        let verticalInset: CGFloat = spec.rowLayout != nil ? 10 : GlassRowGroupBackground.listRowInsets(for: nil).top
        let hasRowTap = spec.interactions?.tap != nil
        let isCards = effectiveSurface == "cards" && spec.grouping?.sectionColumn == nil

        return CmsRichListVirtualHost(
            motion: motion,
            entries: entries,
            sectionColumn: spec.grouping?.sectionColumn,
            effectiveSurface: effectiveSurface,
            hasPagination: hasPagination,
            paginationHasMore: paginationHasMore,
            paginationLoading: paginationLoading,
            spec: spec,
            queryVersion: queryVersion,
            stateQueryVersion: stateQueryVersion,
            theme: theme,
            themeVersion: themeVersion,
            isNarrowWidth: isNarrowWidth,
            isSelecting: isSelectingActive,
            selectionVersion: localSelectionVersion,
            flipped: flipped,
            runtime: runtime,
            scrollToRow: scrollToRow,
            makeHeader: { title, surface in
                AnyView(sectionHeaderView(title: title, surface: surface))
            },
            makeFooter: { text in
                AnyView(sectionFooterView(text: text))
            },
            makeRow: { entry in
                if isCards {
                    return AnyView(cardsRowCell(entry: entry, hasRowTap: hasRowTap))
                } else {
                    return AnyView(groupedRowCell(entry: entry, verticalInset: verticalInset, hasRowTap: hasRowTap))
                }
            },
            makePagination: { showTopDivider in
                AnyView(
                    VStack(spacing: 0) {
                        if showTopDivider {
                            Divider()
                                .padding(.leading, spec.separatorInset ?? 16)
                                .padding(.trailing, effectiveSurface == "card" ? 16 : 0)
                        }
                        if let pagination = spec.pagination {
                            paginationFooter(pagination)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                )
            }
        )
        // Recreate the bounded row pool and committed height together. On a
        // text-size change, mounted hosting views can otherwise measure with
        // their previous traits while the surrounding viewport already reflows.
        .id(dynamicTypeSize)
    }
    #endif

    private struct SectionGroup: Identifiable {
        let id: String
        let title: String
        var footer: String
        var entries: [CmsRichListEntry]
    }

    private func sectionHeaderView(title: String, surface: String) -> some View {
        Text(title)
            .font(theme.isHostTheme ? .ripul(.caption, weight: .semibold) : theme.font(.caption, weight: .semibold))
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 16)
            .padding(.top, surface == "plain" ? 12 : 0)
            .padding(.bottom, surface == "plain" ? 2 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionFooterView(text: String) -> some View {
        Text(text)
            .font(theme.isHostTheme ? .ripul(.footnote) : theme.font(.footnote))
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildSectionGroups(entries: [CmsRichListEntry], sectionColumn: String) -> [SectionGroup] {
        let titleCol = spec.grouping?.sectionTitleColumn
        let footerCol = spec.grouping?.sectionFooterColumn
        var groups: [SectionGroup] = []
        var indexByKey: [String: Int] = [:]
        for entry in entries {
            let key = CmsRichListRow.string(entry.row, sectionColumn)
            let footerVal = footerCol.map { CmsRichListRow.string(entry.row, $0) } ?? ""
            if let idx = indexByKey[key] {
                groups[idx].entries.append(entry)
                if groups[idx].footer.isEmpty && !footerVal.isEmpty {
                    groups[idx].footer = footerVal
                }
            } else {
                indexByKey[key] = groups.count
                let title = titleCol.map { CmsRichListRow.string(entry.row, $0) } ?? key
                let groupId = key.isEmpty ? "__section_\(groups.count)" : key
                groups.append(SectionGroup(id: groupId, title: title, footer: footerVal, entries: [entry]))
            }
        }
        return groups
    }

    @ViewBuilder
    private func sectionedStackedList(entries: [CmsRichListEntry], sectionColumn: String) -> some View {
        let groups = buildSectionGroups(entries: entries, sectionColumn: sectionColumn)
        let hideHeader = spec.grouping?.sectionHeaderHidden == true
        let spacing: CGFloat = effectiveSurface == "card" ? 18 : 0
        #if os(iOS)
        let useEagerVStack = drawsAsPagesOwn
        #else
        let useEagerVStack = false
        #endif
        Group {
            if useEagerVStack {
                // Inside CmsSectionScrollHost (<= virtualizationThreshold rows), avoid
                // LazyVStack so SwiftUI never registers a ForEachState.Evictor that runs
                // on every 120 Hz UIScrollView frame.
                VStack(alignment: .leading, spacing: spacing) {
                    sectionedStackedContent(groups: groups, hideHeader: hideHeader)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: spacing) {
                    sectionedStackedContent(groups: groups, hideHeader: hideHeader)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sectionedStackedContent(groups: [SectionGroup], hideHeader: Bool) -> some View {
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: effectiveSurface == "card" ? 6 : 0) {
                if !hideHeader && !group.title.isEmpty {
                    sectionHeaderView(title: group.title, surface: effectiveSurface)
                }
                rowGroupStack(entries: normalizedGroupEntries(group.entries), includePagination: false)
                if !group.footer.isEmpty {
                    sectionFooterView(text: group.footer)
                }
            }
        }
        if let pagination = spec.pagination, paginationHasMore || paginationLoading {
            paginationFooter(pagination)
        }
    }

    private func normalizedGroupEntries(_ list: [CmsRichListEntry]) -> [CmsRichListEntry] {
        list.enumerated().map { idx, e in
            let isLast = idx == list.count - 1
            return CmsRichListEntry(
                id: e.id,
                row: e.row,
                slice: e.slice,
                showsGroupDivider: e.showsGroupDivider,
                hidesOuterBottomSeparator: isLast ? true : e.hidesOuterBottomSeparator
            )
        }
    }

    @ViewBuilder
    private func gridCollection(entries: [CmsRichListEntry], mode: CmsColumnsLayout.Mode, gap: CGFloat, rowGap: CGFloat, fillsRowHeight: Bool) -> some View {
        let hasRowTap = spec.interactions?.tap != nil
        if let sectionCol = spec.grouping?.sectionColumn {
            let groups = buildSectionGroups(entries: entries, sectionColumn: sectionCol)
            let hideHeader = spec.grouping?.sectionHeaderHidden == true
            #if os(iOS)
            let useEagerVStack = drawsAsPagesOwn
            #else
            let useEagerVStack = false
            #endif
            Group {
                if useEagerVStack {
                    VStack(alignment: .leading, spacing: 20) {
                        gridSectionContent(groups: groups, hideHeader: hideHeader, mode: mode, gap: gap, rowGap: rowGap, fillsRowHeight: fillsRowHeight, hasRowTap: hasRowTap)
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        gridSectionContent(groups: groups, hideHeader: hideHeader, mode: mode, gap: gap, rowGap: rowGap, fillsRowHeight: fillsRowHeight, hasRowTap: hasRowTap)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                CmsColumnsLayout(mode: mode, spacing: gap, rowSpacing: rowGap, fillsRowHeight: fillsRowHeight) {
                    ForEach(entries) { entry in
                        cardsRowCell(entry: entry, hasRowTap: hasRowTap, fillsRowHeight: fillsRowHeight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let pagination = spec.pagination, paginationHasMore || paginationLoading {
                    paginationFooter(pagination)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func gridSectionContent(
        groups: [SectionGroup],
        hideHeader: Bool,
        mode: CmsColumnsLayout.Mode,
        gap: CGFloat,
        rowGap: CGFloat,
        fillsRowHeight: Bool,
        hasRowTap: Bool
    ) -> some View {
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: hideHeader ? 0 : 10) {
                if !hideHeader && !group.title.isEmpty {
                    Text(group.title)
                        .font(theme.isHostTheme ? .ripul(.headline) : theme.font(.headline, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                CmsColumnsLayout(mode: mode, spacing: gap, rowSpacing: rowGap, fillsRowHeight: fillsRowHeight) {
                    ForEach(group.entries) { entry in
                        cardsRowCell(entry: entry, hasRowTap: hasRowTap, fillsRowHeight: fillsRowHeight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !group.footer.isEmpty {
                    sectionFooterView(text: group.footer)
                }
            }
        }
        if let pagination = spec.pagination, paginationHasMore || paginationLoading {
            paginationFooter(pagination)
        }
    }

    @ViewBuilder
    private func cardsRowCell(entry: CmsRichListEntry, hasRowTap: Bool, fillsRowHeight: Bool = false) -> some View {
        if spec.flip == nil {
            cardsRowSide(entry: entry, hasRowTap: hasRowTap, fillsRowHeight: fillsRowHeight)
        } else {
            CmsFlippingCard(value: entry, flipped: flipped.contains(entry.id)) {
                cardsRowSide(entry: $0, hasRowTap: hasRowTap, fillsRowHeight: fillsRowHeight)
            }
        }
    }

    @ViewBuilder
    private func cardsRowSide(entry: CmsRichListEntry, hasRowTap: Bool, fillsRowHeight: Bool) -> some View {
        let kind = CmsRichListRow.string(entry.row, spec.grouping?.rowKindColumn)
        let isFold = kind == "fold"
        let isFooter = kind == "footer"
        let selecting = isSelectingActive
        let canSelect = isRowSelectable(entry)
        let isSelected = selecting && canSelect && selectedRowIds.contains(entry.id)
        let longPressEnabled = spec.interactions?.selection?.longPressToSelect ?? true
        let swipeSet: GlassSwipeSet? = (!isFold && !isFooter && effectiveSurface == "cards" && !selecting)
            ? swipeBuilder?(entry.row)
            : nil

        let baseRow = rowView(for: entry, verticalInset: 0)
            .frame(maxWidth: .infinity, maxHeight: fillsRowHeight ? .infinity : nil, alignment: .topLeading)
            .contentShape(Rectangle())
        let tappedRow = Group {
            if hasRowTap && !selecting && !isFold {
                baseRow.onTapGesture { handleRowTap(entry) }
            } else {
                baseRow
            }
        }
        #if canImport(UIKit)
        .background {
            // A site's own cards on paper stand off the page. An app's own list keeps its app's look.
            if !isFold, !theme.isHostTheme, effectiveSurface == "cards", let card = rowCard, card.isPaper {
                CmsCardElevation(radius: card.radius, look: cardShadow).allowsHitTesting(false)
            }
        }
        #endif
        let swipedRow = Group {
            if let swipeSet, !swipeSet.isEmpty {
                CmsSwipeRevealRow(
                    rowId: entry.id,
                    swipeSet: swipeSet,
                    isDisabled: selecting,
                    cornerRadius: cardCornerRadius,
                    font: theme.font(.caption, weight: .semibold),
                    coordinator: swipeCoordinator
                ) {
                    tappedRow.modifier(CmsRowAtWorkLook(atWork: atWork, key: CmsSwipeRowKey.of(entry.row)))
                }
            } else {
                tappedRow
            }
        }
        let wrappedRow = Group {
            if isLocalSelection && !isFold && !isFooter {
                CmsSelectableCardRowWrapper(
                    isSelecting: selecting,
                    canSelect: canSelect,
                    isSelected: isSelected,
                    longPressEnabled: longPressEnabled,
                    cornerRadius: cardCornerRadius,
                    theme: theme,
                    onToggle: { localBulk.toggle(entry.id) },
                    onLongPressSelect: {
                        swipeCoordinator.closeAll()
                        localBulk.enter(preselecting: entry.id, fromLongPress: true)
                    }
                ) {
                    swipedRow
                }
            } else {
                swipedRow
            }
        }
        wrappedRow
            .modifier(CmsRichListContextMenuModifier(
                items: selecting ? [] : menuItems(for: entry.row),
                row: entry.row,
                perform: perform
            ))
            .id(entry.id)
            .modifier(CmsOptionalScrollToRowAnchor(req: scrollToRow, rowId: entry.id))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("\(spec.testId ?? "CmsRichList").row.\(entry.id)")
    }

    @ViewBuilder
    private func groupedRowCell(entry: CmsRichListEntry, verticalInset: CGFloat, hasRowTap: Bool) -> some View {
        let isFold = CmsRichListRow.string(entry.row, spec.grouping?.rowKindColumn) == "fold"
        let horizontalInset: CGFloat = spec.rowPadding == "none" ? 0 : 16
        let rowVerticalInset: CGFloat = spec.rowPadding == "none" ? 0 : verticalInset
        let baseRow = rowView(for: entry, verticalInset: rowVerticalInset)
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, rowVerticalInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CmsOptionalGlassRowGroupBackground(slice: entry.slice))
            .modifier(CmsOptionalRowSeparatorOverlay(
                show: spec.showSeparators && !entry.hidesOuterBottomSeparator,
                leading: spec.separatorInset ?? 16,
                trailing: effectiveSurface == "card" ? 16 : 0
            ))
            .contentShape(Rectangle())
        Group {
            if hasRowTap || isFold {
                baseRow.onTapGesture { handleRowTap(entry) }
            } else {
                baseRow
            }
        }
        .modifier(CmsRichListContextMenuModifier(
            items: menuItems(for: entry.row),
            row: entry.row,
            perform: perform
        ))
        .id(entry.id)
        .modifier(CmsOptionalScrollToRowAnchor(req: scrollToRow, rowId: entry.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(spec.testId ?? "CmsRichList").row.\(entry.id)")
    }

    @ViewBuilder
    private func stackedList(entries: [CmsRichListEntry]) -> some View {
        if effectiveSurface == "cards" {
            let hasRowTap = spec.interactions?.tap != nil
            #if os(iOS)
            let useEagerVStack = drawsAsPagesOwn
            #else
            let useEagerVStack = false
            #endif
            Group {
                if useEagerVStack {
                    VStack(spacing: spec.rowGap) {
                        ForEach(entries) { entry in
                            cardsRowCell(entry: entry, hasRowTap: hasRowTap)
                                .padding(.top, entry.id == entries.first?.id ? 0 : -spec.headingLift(entry, theme: theme))
                        }
                    }
                } else {
                    LazyVStack(spacing: spec.rowGap) {
                        ForEach(entries) { entry in
                            cardsRowCell(entry: entry, hasRowTap: hasRowTap)
                                .padding(.top, entry.id == entries.first?.id ? 0 : -spec.headingLift(entry, theme: theme))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            rowGroupStack(entries: entries, includePagination: true)
        }
    }

    @ViewBuilder
    private func rowGroupStack(entries: [CmsRichListEntry], includePagination: Bool) -> some View {
        let verticalInset: CGFloat = spec.rowLayout != nil ? 10 : GlassRowGroupBackground.listRowInsets(for: nil).top
        let hasRowTap = spec.interactions?.tap != nil
        #if os(iOS)
        let useEagerVStack = drawsAsPagesOwn
        #else
        let useEagerVStack = false
        #endif
        let stack = Group {
            if useEagerVStack {
                // Non-lazy VStack inside CmsSectionScrollHost eliminates
                // ForEachState.Evictor work on every 120 Hz scroll frame; lists
                // above `virtualizationThreshold` already use CmsRichListVirtualHost.
                VStack(spacing: 0) {
                    rowGroupStackContent(entries: entries, verticalInset: verticalInset, hasRowTap: hasRowTap, includePagination: includePagination)
                }
            } else {
                LazyVStack(spacing: 0) {
                    rowGroupStackContent(entries: entries, verticalInset: verticalInset, hasRowTap: hasRowTap, includePagination: includePagination)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if effectiveSurface == "card" {
            stack.background(CmsRoundedSurface(color: theme.paper, cornerRadius: 16))
        } else {
            stack
        }
    }

    @ViewBuilder
    private func rowGroupStackContent(
        entries: [CmsRichListEntry],
        verticalInset: CGFloat,
        hasRowTap: Bool,
        includePagination: Bool
    ) -> some View {
        ForEach(entries) { entry in
            groupedRowCell(entry: entry, verticalInset: verticalInset, hasRowTap: hasRowTap)
        }
        if includePagination, let pagination = spec.pagination, paginationHasMore || paginationLoading {
            if !entries.isEmpty {
                Divider()
                    .padding(.leading, spec.separatorInset ?? 16)
                    .padding(.trailing, effectiveSurface == "card" ? 16 : 0)
            }
            paginationFooter(pagination)
        }
    }

    @ViewBuilder
    private func paginationFooter(_ pagination: CmsRichListSpec.Pagination) -> some View {
        if pagination.autoTrigger && paginationLoading {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 12)
        } else if paginationHasMore {
            let filled = stateRow.map { CmsRichListRow.fillTemplate(pagination.label, row: $0) }
            let buttonLabel = (filled?.isEmpty == false ? filled : nil) ?? pagination.label
            Button {
                perform(pagination.action, buttonLabel, false, stateRow ?? [:])
            } label: {
                HStack(spacing: 8) {
                    Text(buttonLabel)
                        .font(theme.isHostTheme ? .ripul(.body) : theme.font(.body))
                        .foregroundStyle(theme.primary)
                    if paginationLoading { ProgressView() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(paginationLoading)
        } else if paginationLoading {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func reorderableList(entries: [CmsRichListEntry], reorder: CmsRichListSpec.Reorder) -> some View {
        let list = List {
            if let sectionCol = spec.grouping?.sectionColumn {
                let groups = buildSectionGroups(entries: entries, sectionColumn: sectionCol)
                let hideHeader = spec.grouping?.sectionHeaderHidden == true
                ForEach(groups) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            rowView(for: entry, verticalInset: 4)
                                .listRowBackground(theme.isHostTheme ? theme.paper : nil)
                        }
                        .onMove { source, destination in
                            performReorder(in: group.entries, source: source, destination: destination, reorder: reorder)
                        }
                    } header: {
                        if !hideHeader && !group.title.isEmpty {
                            Text(group.title)
                        }
                    } footer: {
                        if !group.footer.isEmpty {
                            Text(group.footer)
                                .font(theme.isHostTheme ? .ripul(.footnote) : theme.font(.footnote))
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                }
            } else {
                Section {
                    ForEach(entries) { entry in
                        rowView(for: entry, verticalInset: 4)
                            .listRowBackground(theme.isHostTheme ? theme.paper : nil)
                    }
                    .onMove { source, destination in
                        performReorder(in: entries, source: source, destination: destination, reorder: reorder)
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .scrollContentBackground(theme.isHostTheme ? .hidden : .automatic)
        .environment(\.editMode, .constant(.active))
        #endif

        #if os(iOS)
        if #available(iOS 26.0, *) {
            list.scrollEdgeEffectHidden(true, for: .all)
        } else {
            list
        }
        #else
        list
        #endif
    }

    private func performReorder(
        in list: [CmsRichListEntry],
        source: IndexSet,
        destination: Int,
        reorder: CmsRichListSpec.Reorder
    ) {
        var keys = list.map(\.id)
        guard let firstIndex = source.first, keys.indices.contains(firstIndex) else { return }
        let fromKey = keys[firstIndex]
        keys.move(fromOffsets: source, toOffset: destination)
        let toIndex = keys.firstIndex(of: fromKey) ?? max(0, min(keys.count - 1, destination))
        var actionRow = list[firstIndex].row
        actionRow["fromKey"] = .string(fromKey)
        actionRow["fromIndex"] = .string(String(firstIndex))
        actionRow["toIndex"] = .string(String(toIndex))
        actionRow["orderedKeys"] = .string(keys.joined(separator: ","))
        perform(reorder.action, "Reorder", false, actionRow)
    }

    private var isLocalSelection: Bool {
        spec.interactions?.selection?.isLocal == true
    }

    private var isSelectingActive: Bool {
        if isLocalSelection { return isLocalSelecting }
        guard let sel = spec.interactions?.selection, let col = sel.enabledColumn else { return false }
        return stateRow.map { CmsRichListRow.bool($0, col) } ?? false
    }

    private var selectedRowIds: Set<String> {
        if isLocalSelection { return localBulk.selectedIds }
        guard let sel = spec.interactions?.selection, let col = sel.selectedColumn else { return [] }
        var ids = Set<String>()
        for entry in entries where CmsRichListRow.bool(entry.row, col) {
            ids.insert(entry.id)
        }
        return ids
    }

    private var selectedRowCount: Int {
        if isLocalSelection { return localBulk.selectedIds.count }
        if let col = spec.interactions?.selection?.selectedCountColumn, let stateRow {
            return CmsRichListRow.int(stateRow, col)
        }
        return selectedRowIds.count
    }

    private var hasBatchBar: Bool {
        isSelectingActive && selectedRowCount > 0 && !(spec.interactions?.batchActions.isEmpty ?? true)
    }

    private func rowActivity(for entry: CmsRichListEntry) -> GlassRowActivity {
        if let busyToneCol = spec.trailing?.busyToneColumn,
           let busyLabelCol = spec.trailing?.busyLabelColumn,
           !CmsRichListRow.string(entry.row, busyLabelCol).isEmpty {
            let tone = CmsRichListRow.string(entry.row, busyToneCol)
            if tone == "error" || tone == "danger" { return .deleting }
            return .archiving
        }
        if let spinnerCol = spec.trailing?.spinnerColumn, CmsRichListRow.bool(entry.row, spinnerCol) {
            return .opening
        }
        return .idle
    }

    private func isRowSelectable(_ entry: CmsRichListEntry) -> Bool {
        guard let sel = spec.interactions?.selection else { return false }
        return CmsRichListBatchExecutor.isRowSelectable(
            entry.row,
            rowKindColumn: spec.grouping?.rowKindColumn,
            selectableColumn: sel.selectableColumn,
            selectableWhen: sel.selectableWhen
        )
    }

    @ViewBuilder
    private func selfScrollingList(entries: [CmsRichListEntry], fillViewport: Bool) -> some View {
        let selecting = isSelectingActive
        let selectedIds = selectedRowIds
        let selectionSpec = spec.interactions?.selection
        let activeToken: String? = selectionSpec?.activeTokenColumn.flatMap { col in
            stateRow.flatMap { CmsRichListRow.string($0, col).nonEmpty }
        }
        let isActiveClosure: ((CmsRichListEntry) -> Bool)? = {
            guard let activeCol = selectionSpec?.activeColumn, activeToken != nil else { return nil }
            return { entry in CmsRichListRow.bool(entry.row, activeCol) }
        }()
        let emptyState: GlassListEmptyState? = {
            guard entries.isEmpty else { return nil }
            if isLoading { return .loading }
            if let emptyText, !emptyText.isEmpty { return .empty(emptyText) }
            return nil
        }()
        let revealToken: String? = spec.grouping?.revealTokenColumn.flatMap { col in
            stateRow.map { CmsRichListRow.string($0, col) }
        }
        let dragSpec = spec.interactions?.dragDrop
        let dragEnabled: Bool = {
            guard let dragSpec else { return false }
            if let col = dragSpec.enabledColumn {
                return stateRow.map { CmsRichListRow.bool($0, col) } ?? false
            }
            return true
        }()
        let idPrefix = spec.testId ?? "CmsRichList.\(blockId)"
        let rowKindCol = spec.grouping?.rowKindColumn
        let joinsCol = spec.grouping?.joinsNextColumn
        let dblSpec = spec.interactions?.doubleTap

        let baseList = GlassRichList(
            items: entries,
            emptyState: emptyState,
            identifierPrefix: idPrefix,
            layout: .list,
            activity: { rowActivity(for: $0) },
            isSelecting: selecting,
            selectedIds: selectedIds,
            isActive: isActiveClosure,
            activeToken: activeToken,
            onTap: { entry in
                let kind = CmsRichListRow.string(entry.row, rowKindCol)
                if kind == "fold" {
                    if let foldTap = spec.interactions?.foldTap {
                        motion.arm(entry.id)
                        perform(foldTap, "Toggle", false, entry.row)
                    }
                } else if let tapAction = spec.interactions?.tap {
                    perform(tapAction, "Open", false, entry.row)
                }
            },
            onToggleSelect: { entry in
                guard isRowSelectable(entry) else { return }
                if isLocalSelection {
                    localBulk.toggle(entry.id)
                } else if let toggleAction = selectionSpec?.toggleAction {
                    perform(toggleAction, "Select", false, entry.row)
                }
            },
            onRefresh: hostRefreshAction,
            row: { entry in
                glassListCellView(for: entry, isSelecting: selecting, isSelected: selectedIds.contains(entry.id))
            },
            swipe: { entry in
                let kind = CmsRichListRow.string(entry.row, rowKindCol)
                if kind != "fold" && kind != "footer", let swipeSet = swipeBuilder?(entry.row), !swipeSet.trailing.isEmpty {
                    ForEach(swipeSet.trailing) { btn in
                        Button(role: btn.destructive ? .destructive : nil) { btn.run() } label: {
                            if let icon = btn.systemImage { Label(btn.label, systemImage: icon) }
                            else { Text(btn.label) }
                        }
                        .tint(btn.tint)
                    }
                }
            },
            rowMenu: { entry in
                let items = menuItems(for: entry.row)
                if !items.isEmpty {
                    CmsRichListMenuContent(items: items, row: entry.row, perform: perform)
                }
            }
        )
        .groupedRows(
            { $0.slice },
            joinsNext: { CmsRichListRow.bool($0.row, joinsCol) }
        )
        .unhighlightedRows { entry in
            let kind = CmsRichListRow.string(entry.row, rowKindCol)
            return kind == "fold" || kind == "footer"
        }

        let withReveal: GlassRichList = {
            if let revealToken {
                return baseList.revealsRowChanges(when: revealToken)
            }
            return baseList
        }()

        let withDoubleTap: GlassRichList = {
            if let dblSpec {
                return withReveal.onDoubleTapRow(
                    canDoubleTap: { entry in
                        guard !selecting else { return false }
                        let kind = CmsRichListRow.string(entry.row, rowKindCol)
                        guard kind != "fold" && kind != "footer" else { return false }
                        if let whenCol = dblSpec.whenColumn {
                            return CmsRichListRow.bool(entry.row, whenCol)
                        }
                        return true
                    },
                    perform: { entry in
                        perform(dblSpec.action, "Toggle", false, entry.row)
                    }
                )
            }
            return withReveal
        }()

        let configuredList: GlassRichList = {
            if dragEnabled, let dragSpec {
                return withDoubleTap.draggableRows(
                    payload: { entry in
                        CmsRichListRow.string(entry.row, dragSpec.payloadColumn).nonEmpty
                    },
                    canDrop: { _, target in
                        if let col = dragSpec.canDropColumn {
                            return CmsRichListRow.bool(target.row, col)
                        }
                        let kind = CmsRichListRow.string(target.row, rowKindCol)
                        return kind != "footer"
                    },
                    onDrop: { carried, target in
                        var actionRow = target.row
                        actionRow["payload"] = .string(carried)
                        actionRow["targetId"] = .string(target.id)
                        perform(dragSpec.onDrop, "Move", false, actionRow)
                    },
                    isDragging: $isDraggingRow
                )
            }
            return withDoubleTap
        }()

        let framed = configuredList
            .onChange(of: isDraggingRow) { _, dragging in
                if let group = dragSpec?.dragGroup, !group.isEmpty {
                    runtime.dragChannel.setDragging(dragging, group: group)
                }
            }
            .onDisappear {
                if isDraggingRow {
                    isDraggingRow = false
                    if let group = dragSpec?.dragGroup, !group.isEmpty {
                        runtime.dragChannel.setDragging(false, group: group)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: fillViewport ? .infinity : nil)
            .frame(height: fillViewport ? nil : spec.height)
            .modifier(CmsFillListClearanceModifier(
                enabled: fillViewport,
                actionBarHeight: hasBatchBar ? batchBarHeight : 0,
                scrollPerfPath: scrollPerfPath,
                scrollPerfBox: {
                    #if os(iOS)
                    scrollPerfBox
                    #else
                    nil
                    #endif
                }()
            ))

        ZStack(alignment: .bottom) {
            if effectiveSurface == "card" {
                framed.background(CmsRoundedSurface(color: theme.paper, cornerRadius: 16))
            } else if effectiveSurface == "panel" {
                framed
                    .modifier(GlassPanelBackground(followsContainerTopCorners: false, followsContainerBottomCorners: fillViewport))
                    .environment(\.glassPanelMayDrawBehind, true)
            } else {
                framed
            }

            if hasBatchBar, let batchActions = spec.interactions?.batchActions {
                floatingBatchBar(actions: batchActions, idPrefix: idPrefix)
            }
        }
        #if os(iOS)
        .background {
            if fillViewport, !(spec.interactions?.batchActions.isEmpty ?? true) {
                SessionsScrollBoundsReader(gap: 0) { [batchBarClearance] in
                    batchBarClearance.set($0)
                }
            }
        }
        #endif
        .animation(.easeInOut(duration: 0.25), value: hasBatchBar)
    }

    @ViewBuilder
    private func floatingBatchBar(actions: [CmsRichListSpec.BatchAction], idPrefix: String) -> some View {
        let visible = actions.filter { act in
            guard let col = act.whenColumn else { return true }
            return stateRow.map { CmsRichListRow.bool($0, col) } ?? false
        }
        if !visible.isEmpty {
            ViewThatFits(in: .horizontal) {
                batchActionRow(visible, showCounts: true, compact: false, allowIconOnly: false, idPrefix: idPrefix)
                batchActionRow(visible, showCounts: true, compact: true, allowIconOnly: false, idPrefix: idPrefix)
                batchActionRow(visible, showCounts: false, compact: true, allowIconOnly: false, idPrefix: idPrefix)
                batchActionRow(visible, showCounts: false, compact: true, allowIconOnly: true, idPrefix: idPrefix)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
            #if os(iOS)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { batchBarHeight = $0 }
            .modifier(MeasuredBottomPadding(clearance: batchBarClearance))
            #endif
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func batchActionRow(
        _ actions: [CmsRichListSpec.BatchAction],
        showCounts: Bool,
        compact: Bool,
        allowIconOnly: Bool,
        idPrefix: String
    ) -> some View {
        let count = selectedRowCount
        let labelFont: Font = compact ? .ripul(.subheadline, weight: .medium) : .ripul(.body, weight: .medium)
        let iconFont: Font = compact ? .ripulIcon(.subheadline, weight: .medium) : .ripulIcon(.body, weight: .medium)
        let hPad: CGFloat = compact ? 12 : 16
        let vPad: CGFloat = compact ? 9 : 10
        let contextRow: [String: CmsJSON] = {
            var r = stateRow ?? [:]
            r["count"] = .string(String(count))
            return r
        }()
        HStack(spacing: compact ? 8 : 12) {
            ForEach(actions) { act in
                let disabled = act.disabledColumn.flatMap { col in stateRow.map { CmsRichListRow.bool($0, col) } } ?? false
                let rawLabel = (!showCounts ? (act.compactLabel ?? act.label) : act.label)
                let resolvedLabel = CmsRichListRow.fillTemplate(rawLabel, row: contextRow)
                let iconOnly = allowIconOnly && act.iconOnlyWhenTight
                let tint = CmsRichListRow.resolveColor(act.tone, theme: theme, fallback: theme.primary)
                Button {
                    guard !disabled else { return }
                    if !act.forEachRow.isEmpty {
                        let sel = entries
                            .filter { selectedRowIds.contains($0.id) && isRowSelectable($0) }
                            .map { ($0.id, $0.row) }
                        localBulk.triggerForEachRow(
                            action: act,
                            entries: sel,
                            stateRow: stateRow,
                            querySlug: spec.querySlug,
                            runtime: runtime,
                            blockId: blockId
                        )
                    } else if let singleAction = act.action {
                        perform(singleAction, resolvedLabel, act.tone == "danger" || act.tone == "error", contextRow)
                    }
                } label: {
                    HStack(spacing: compact ? 5 : 6) {
                        Image(systemName: act.icon)
                            .font(iconFont)
                            .ripulEvenLoneIcon(labelFont)
                        if !iconOnly {
                            Text(resolvedLabel)
                                .font(labelFont)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
                .opacity(disabled ? 0.45 : 1)
                .disabled(disabled)
                .modifier(CmsBatchCapsuleChrome())
                .uiKitIdentifier("\(idPrefix).batch.\(act.id)Button")
            }
        }
    }

    /// Cell renderer for `GlassRichList(layout: .list)`: omits `.glassRowGroupDivider`
    /// because `GlassRichList` already applies the group foot divider around every cell.
    @ViewBuilder
    private func glassListCellView(for entry: CmsRichListEntry, isSelecting: Bool, isSelected: Bool) -> some View {
        let kind = CmsRichListRow.string(entry.row, spec.grouping?.rowKindColumn)
        if kind == "fold" {
            CmsRichListFoldRow(
                row: entry.row,
                foldSpec: spec.fold,
                titleColumn: spec.title.textColumn,
                theme: theme,
                inset: headingInset
            ) {
                if let foldTap = spec.interactions?.foldTap {
                    motion.arm(entry.id)
                    perform(foldTap, "Toggle", false, entry.row)
                }
            }
        } else if kind == "footer" {
            CmsRichListFooterRow(
                row: entry.row,
                spec: spec,
                theme: theme,
                onAutoAppear: spec.interactions?.footerAppear.map { appearSpec in
                    {
                        let shouldRun = appearSpec.whenColumn.map { CmsRichListRow.bool(entry.row, $0) } ?? true
                        guard shouldRun else { return }
                        ChatSlideProbe.afterSlide("cmsRichList.footerAppear.\(blockId)") {
                            perform(appearSpec.action, "Load", false, entry.row)
                        }
                    }
                }
            )
        } else if let rowLayout = spec.rowLayout {
            CmsPrimitiveTree(tree: rowLayout, row: entry.row, blockId: "\(blockId).rowLayout") { action, actionRow in
                perform(action, "Action", false, actionRow ?? entry.row)
            }
            .environment(\.cmsPrimitiveDispatch, CmsPrimitiveDispatch(showsWorking: false) { action, values, label, _ in
                perform(action, label, false, values ?? entry.row)
            })
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            CmsRichListItemRow(
                row: entry.row,
                spec: spec,
                compact: effectiveCompact,
                isSelecting: isSelecting && isRowSelectable(entry),
                isSelected: isSelected,
                themeVersion: themeVersion,
                theme: theme,
                onDisclosureTap: {
                    if let action = spec.grouping?.disclosure?.action {
                        motion.arm(entry.id)
                        perform(action, "Toggle", false, entry.row)
                    }
                }
            )
            .equatable()
        }
    }

    @ViewBuilder
    private func rowView(for entry: CmsRichListEntry, verticalInset: CGFloat) -> some View {
        let kind = CmsRichListRow.string(entry.row, spec.grouping?.rowKindColumn)
        if kind == "fold" {
            CmsRichListFoldRow(
                row: entry.row,
                foldSpec: spec.fold,
                titleColumn: spec.title.textColumn,
                theme: theme,
                inset: headingInset
            ) {
                if let foldTap = spec.interactions?.foldTap {
                    motion.arm(entry.id)
                    perform(foldTap, "Toggle", false, entry.row)
                }
            }
        } else if kind == "footer" {
            CmsRichListFooterRow(
                row: entry.row,
                spec: spec,
                theme: theme,
                onAutoAppear: nil
            )
        } else if let rowLayout = spec.rowLayout {
            CmsPrimitiveTree(tree: rowLayout, row: entry.row, blockId: "\(blockId).rowLayout") { action, actionRow in
                perform(action, "Action", false, actionRow ?? entry.row)
            }
            .environment(\.cmsPrimitiveDispatch, CmsPrimitiveDispatch(showsWorking: false) { action, values, label, _ in
                perform(action, label, false, values ?? entry.row)
            })
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            CmsRichListItemRow(
                row: entry.row,
                spec: spec,
                compact: effectiveCompact,
                isSelecting: false,
                isSelected: false,
                themeVersion: themeVersion,
                theme: theme,
                onDisclosureTap: {
                    if let action = spec.grouping?.disclosure?.action {
                        motion.arm(entry.id)
                        perform(action, "Toggle", false, entry.row)
                    }
                }
            )
            .equatable()
            .glassRowGroupDivider(entry.showsGroupDivider, footInset: verticalInset)
        }
    }

    private func menuItems(for row: [String: CmsJSON]) -> [CmsRichListSpec.MenuItem] {
        let kind = CmsRichListRow.string(row, spec.grouping?.rowKindColumn)
        guard kind != "fold", kind != "footer",
              let all = spec.interactions?.contextMenu, !all.isEmpty
        else { return [] }
        return all.filter { $0.isVisible(for: row) }
    }

    private func handleRowTap(_ entry: CmsRichListEntry) {
        let isFold = CmsRichListRow.string(entry.row, spec.grouping?.rowKindColumn) == "fold"
        if isFold {
            if let foldTap = spec.interactions?.foldTap {
                motion.arm(entry.id)
                perform(foldTap, "Toggle", false, entry.row)
            }
            return
        }
        guard let tapAction = spec.interactions?.tap else { return }
        let dbl = spec.interactions?.doubleTap
        let canDoubleTap: Bool = {
            guard let dbl else { return false }
            guard let whenCol = dbl.whenColumn else { return true }
            return CmsRichListRow.bool(entry.row, whenCol)
        }()
        pendingTap.handleTap(
            rowKey: entry.id,
            canDoubleTap: canDoubleTap,
            onSingleTap: { perform(tapAction, "Open", false, entry.row) },
            onDoubleTap: {
                if let action = dbl?.action {
                    perform(action, "Toggle", false, entry.row)
                }
            }
        )
    }
}

// MARK: - Context Menu & Swipe Modifiers

private struct CmsRichListMenuContent: View {
    let items: [CmsRichListSpec.MenuItem]
    let row: [String: CmsJSON]
    let perform: (CmsCardAction, String, Bool, [String: CmsJSON]) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
            if item.dividerBefore && idx > 0 {
                Divider()
            }
            let title = CmsRichListRow.fillTemplate(item.label, row: row)
            let resolvedIcon = item.icon.map { CmsRichListRow.fillTemplate($0, row: row) }.flatMap { $0.isEmpty ? nil : $0 }
            if let sub = item.submenu {
                let options = row[sub.optionsColumn]?.arrayValue ?? []
                if !options.isEmpty {
                    RipulMenu {
                        MenuIcons {
                            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                                if let obj = opt.objectValue {
                                    let optVal = obj[sub.valueKey]?.displayString ?? ""
                                    let optLabel = obj[sub.labelKey]?.displayString ?? optVal
                                    let optIcon = obj[sub.iconKey]?.displayString ?? ""
                                    let optSelected = obj[sub.selectedKey].map { CmsRichListRow.bool(["v": $0], "v") } ?? false
                                    if !optLabel.isEmpty {
                                        Button {
                                            var merged = row
                                            merged["optionValue"] = .string(optVal)
                                            merged["optionLabel"] = .string(optLabel)
                                            perform(sub.action, optLabel, false, merged)
                                        } label: {
                                            if optSelected {
                                                Label(optLabel, systemImage: "checkmark")
                                            } else if !optIcon.isEmpty {
                                                Label(optLabel, systemImage: optIcon)
                                            } else {
                                                Text(optLabel)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        if let icon = resolvedIcon {
                            Label(title, systemImage: icon)
                        } else {
                            Text(title)
                        }
                    }
                }
            } else if !item.children.isEmpty {
                let visibleChildren = item.children.filter { $0.isVisible(for: row) }
                if !visibleChildren.isEmpty {
                    RipulMenu {
                        MenuIcons {
                            CmsRichListMenuContent(items: visibleChildren, row: row, perform: perform)
                        }
                    } label: {
                        if let icon = resolvedIcon {
                            Label(title, systemImage: icon)
                        } else {
                            Text(title)
                        }
                    }
                }
            } else if let action = item.action {
                Button(role: item.destructive ? .destructive : nil) {
                    perform(action, title, item.destructive, row)
                } label: {
                    if let icon = resolvedIcon {
                        Label(title, systemImage: icon)
                    } else {
                        Text(title)
                    }
                }
            }
        }
    }
}

private struct CmsRichListContextMenuModifier: ViewModifier {
    let items: [CmsRichListSpec.MenuItem]
    let row: [String: CmsJSON]
    let perform: (CmsCardAction, String, Bool, [String: CmsJSON]) -> Void

    func body(content: Content) -> some View {
        if items.isEmpty {
            content
        } else {
            content.contextMenu {
                MenuIcons {
                    CmsRichListMenuContent(items: items, row: row, perform: perform)
                }
            }
        }
    }
}

private struct CmsBatchCapsuleChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.clear.interactive(), in: .capsule)
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

private struct CmsFillListClearanceModifier: ViewModifier {
    let enabled: Bool
    let actionBarHeight: CGFloat
    let scrollPerfPath: String?
    #if os(iOS)
    let scrollPerfBox: CmsScrollPerfBox?
    #else
    let scrollPerfBox: Any?
    #endif

    func body(content: Content) -> some View {
        if enabled {
            let cleared = content.modifier(SessionsScrollClearance(actionBarHeight: actionBarHeight))
            #if os(iOS)
            if let scrollPerfPath, let scrollPerfBox {
                cleared
                    .background(CmsListCollectionViewProbe { scrollPerfBox.scrollView = $0 })
                    .modifier(CmsScrollPhasePerfModifier(path: scrollPerfPath, box: scrollPerfBox))
            } else {
                cleared
            }
            #else
            cleared
            #endif
        } else {
            content
        }
    }
}

#if os(iOS)
private struct CmsListCollectionViewProbe: UIViewRepresentable {
    let onFound: (UIScrollView) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        v.onFound = onFound
        return v
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onFound = onFound
        uiView.locate()
    }

    final class ProbeView: UIView {
        var onFound: ((UIScrollView) -> Void)?
        private weak var found: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { locate() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if found == nil { locate() }
        }

        func locate() {
            guard found == nil, let parent = superview else { return }
            if let sv = Self.findScrollView(in: parent) {
                found = sv
                onFound?(sv)
            }
        }

        private static func findScrollView(in root: UIView) -> UIScrollView? {
            if let sv = root as? UICollectionView { return sv }
            for sub in root.subviews {
                if let sv = findScrollView(in: sub) { return sv }
            }
            return nil
        }
    }
}
#endif

// MARK: - Footer Action Row

private struct CmsRichListFooterRow: View {
    let row: [String: CmsJSON]
    let spec: CmsRichListSpec
    let theme: CmsPortalTheme
    let onAutoAppear: (() -> Void)?

    var body: some View {
        let icon = CmsRichListRow.string(row, spec.leading?.iconColumn).nonEmpty
        let iconColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, spec.leading?.colorColumn).nonEmpty, theme: theme, fallback: theme.primary)
        let isLoading = CmsRichListRow.bool(row, spec.trailing?.spinnerColumn)
        let titleText = CmsRichListRow.string(row, spec.title.textColumn)
        let titleColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, spec.title.toneColumn).nonEmpty, theme: theme, fallback: theme.primary)
        let subtitleText = CmsRichListRow.string(row, spec.subtitle?.textColumn).nonEmpty
        let noteText = CmsRichListRow.string(row, spec.subtitle?.snippetColumn).nonEmpty
        let noteColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, spec.subtitle?.badgeToneColumn).nonEmpty, theme: theme, fallback: theme.warning)
        HStack(spacing: 12) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28)
            } else if let icon {
                Image(systemName: icon)
                    .font(.ripulIcon(size: 16))
                    .foregroundStyle(iconColor)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(theme.isHostTheme ? .ripul(.body) : .body)
                    .foregroundStyle(titleColor)
                if let subtitleText {
                    Text(subtitleText)
                        .font(theme.isHostTheme ? .ripul(.caption) : .caption)
                        .foregroundStyle(theme.textSecondary)
                }
                if let noteText {
                    Text(noteText)
                        .font(theme.isHostTheme ? .ripul(.caption) : .caption)
                        .foregroundStyle(noteColor)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onAppear { onAutoAppear?() }
    }
}

private struct CmsRichListSwipeModifier: ViewModifier {
    let swipeSet: GlassSwipeSet?

    func body(content: Content) -> some View {
        if let swipeSet, !swipeSet.isEmpty {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: swipeSet.fullSwipeLeading) {
                    ForEach(swipeSet.leading) { btn in
                        Button(role: btn.destructive ? .destructive : nil) { btn.run() } label: {
                            if let icon = btn.systemImage { Label(btn.label, systemImage: icon) }
                            else { Text(btn.label) }
                        }
                        .tint(btn.tint)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: swipeSet.fullSwipeTrailing) {
                    ForEach(swipeSet.trailing) { btn in
                        Button(role: btn.destructive ? .destructive : nil) { btn.run() } label: {
                            if let icon = btn.systemImage { Label(btn.label, systemImage: icon) }
                            else { Text(btn.label) }
                        }
                        .tint(btn.tint)
                    }
                }
        } else {
            content
        }
    }
}

/// The shadow under each card of a list: as the site's list style gives its cards one, so that every card of a site stands off the page
/// alike; a faint one where the style has none.
struct CmsListCardShadow {
    var color = Color.black.opacity(0.08) // theme-exempt: a shadow
    var radius: CGFloat = 3
    var offsetY: CGFloat = 2

    init(_ style: CmsResolvedListStyle) {
        guard style.hasShadow else { return }
        (color, radius, offsetY) = (style.shadowColor, style.shadowRadius, style.shadowOffsetY)
    }
}

/// A card with two sides (`row.flip`): the side it showed goes edge on and the other comes round from there. At once with Reduce Motion. `value`
/// is what the side to be shown says.
struct CmsFlippingCard<Value: Equatable, Side: View>: View {
    let value: Value
    let flipped: Bool
    @ViewBuilder let side: (Value) -> Side
    @State private var shown: (value: Value, flipped: Bool)?
    @State private var angle = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static var half: Double { 0.17 }

    var body: some View {
        // Until it is edge on, what it said.
        let was = shown.flatMap { $0.flipped == flipped ? nil : $0.value }
        side(was ?? value)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
            .onAppear { shown = (value, flipped) }
            .onChange(of: value) { if shown?.flipped == flipped { shown = (value, flipped) } }
            .onChange(of: flipped) { turn() }
    }

    private func turn() {
        guard !reduceMotion else { shown = (value, flipped); return }
        let away = flipped ? 90.0 : -90.0
        withAnimation(.easeIn(duration: Self.half)) { angle = away } completion: {
            shown = (value, flipped)
            angle = -away
            withAnimation(.easeOut(duration: Self.half)) { angle = 0 }
        }
    }
}

#if canImport(UIKit)
/// A path-only shadow behind a solid card. No row masking or subtree rasterization.
private struct CmsCardElevation: UIViewRepresentable {
    let radius: CGFloat
    let look: CmsListCardShadow

    func makeUIView(context: Context) -> Shadow {
        let view = Shadow()
        view.isUserInteractionEnabled = false
        view.layer.shadowOpacity = 1
        return view
    }

    func updateUIView(_ view: Shadow, context: Context) {
        view.layer.shadowColor = UIColor(look.color).cgColor
        view.layer.shadowOffset = CGSize(width: 0, height: look.offsetY)
        view.layer.shadowRadius = look.radius
        if view.radius != radius {
            view.radius = radius
            view.setNeedsLayout()
        }
    }

    final class Shadow: UIView {
        var radius: CGFloat = 0
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        }
    }
}
#endif

// MARK: - Fold Row

private struct CmsRichListFoldRow: View {
    let row: [String: CmsJSON]
    let foldSpec: CmsRichListSpec.Fold?
    let titleColumn: String
    let theme: CmsPortalTheme
    /// How far in from the rows' edges a section's heading stands, and its arrow.
    var inset: CGFloat = 0
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fullLabel = CmsRichListRow.string(row, foldSpec?.labelColumn).nonEmpty
            ?? CmsRichListRow.string(row, titleColumn)
        let icon = CmsRichListRow.string(row, foldSpec?.iconColumn).nonEmpty ?? "ellipsis"
        let secondary = CmsRichListRow.string(row, foldSpec?.detailColumn).nonEmpty
        let (labelText, detail) = foldSpec?.headerText(fullLabel, detail: secondary) ?? (fullLabel, nil)
        let section = foldSpec?.style == "section"
        let trailing = foldSpec?.chevronPlacement == "trailing"
        let a11y = CmsRichListRow.string(row, foldSpec?.accessibilityLabelColumn).nonEmpty
            ?? [labelText, detail].compactMap { $0 }.joined(separator: ", ")
        Button(action: action) {
            if section || trailing || detail != nil {
                HStack(spacing: 8) {
                    if !trailing { sized(glyph(icon), section: section) }
                    (Text(labelText).font(section ? theme.lettered(.listHeading, words(.semibold, section: true)) : words(.medium, section: false))
                        .foregroundColor(section ? theme.part(.listHeading) ?? theme.textPrimary : theme.textSecondary)
                     + Text(detail.map { "  " + $0 } ?? "").font(detailFont(section: section)).foregroundColor(theme.textSecondary))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if trailing {
                        Spacer(minLength: 0)
                        sized(glyph(icon), section: section)
                    }
                }
                .font(words(.regular, section: section))
                .modifier(FoldRowFrame(section: section, theme: theme, inset: inset))
            } else {
                Label { Text(labelText) } icon: { glyph(icon) }
                    .font(words(.medium, section: false))
                    .modifier(FoldRowFrame(section: false, theme: theme))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11y)
    }

    /// A section's arrow is a small one, whatever size its heading is, as iOS's own are.
    @ViewBuilder private func sized(_ arrow: some View, section: Bool) -> some View {
        if section, !theme.isHostTheme { arrow.font(.system(.caption, weight: .semibold)) } else { arrow }
    }

    private struct FoldRowFrame: ViewModifier {
        let section: Bool
        let theme: CmsPortalTheme
        var inset: CGFloat = 0

        func body(content: Content) -> some View {
            content
                .foregroundStyle(theme.textSecondary)
                .padding(.leading, section ? inset : 6)
                .padding(.trailing, section ? inset : 0)
                .padding(.bottom, section ? 0 : 2)
                // A section's heading stands on its own rows, with the room over it, and can be pressed in all of it.
                .frame(maxWidth: .infinity, minHeight: section ? CmsRichListSpec.headingHeight : nil, alignment: .bottomLeading)
                .contentShape(Rectangle())
        }
    }

    /// What stands after a heading, such as a week's dates: a little smaller than one the site letters itself.
    private func detailFont(section: Bool) -> Font {
        guard section, let size = theme.partLettering[.listHeading]?.size else { return words(.regular, section: section) }
        return theme.font(CmsLettering(size: max(11, size - 3), weight: "regular"))
    }

    /// A section's heading is the size of a row's title; a fold's is a caption.
    private func words(_ weight: Font.Weight, section: Bool) -> Font {
        if theme.isHostTheme { return .ripul(section ? .body : .caption, weight: weight) }
        return theme.font(section ? .body : .caption, weight: weight)
    }

    @ViewBuilder private func glyph(_ icon: String) -> some View {
        if icon == "chevron.right" || icon == "chevron.down" {
            Image(systemName: "chevron.right")
                .rotationEffect(.degrees(icon == "chevron.down" ? 90 : 0))
                .animation(reduceMotion ? nil : CmsRichListMotion.animation, value: icon)
        } else {
            Image(systemName: icon)
        }
    }
}

// MARK: - Item Row (matches UnifiedSessionRow geometry, typography, and zero-clip compositing)

private extension VerticalAlignment {
    enum RichListTitleLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    static let richListTitleLine = VerticalAlignment(RichListTitleLine.self)
}

private struct CmsRichListItemRow: View, Equatable {
    let row: [String: CmsJSON]
    let spec: CmsRichListSpec
    let compact: Bool
    var isSelecting: Bool = false
    var isSelected: Bool = false
    let themeVersion: Int
    let theme: CmsPortalTheme
    let onDisclosureTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @Environment(\.screenIsShown) private var screenIsShown

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row
            && lhs.compact == rhs.compact
            && lhs.isSelecting == rhs.isSelecting
            && lhs.isSelected == rhs.isSelected
            && lhs.themeVersion == rhs.themeVersion
            && lhs.spec == rhs.spec
    }

    private var iconSize: CGFloat { 16 }
    private var iconWidth: CGFloat { 28 }
    private var rowVerticalPadding: CGFloat { compact ? 0 : 2 }
    private var lineSpacing: CGFloat { compact ? 2 : 3 }
    private var titleMinHeight: CGFloat { compact ? 19 : 21 }
    private var subtitleMinHeight: CGFloat { 19 }

    private func titleFont(bold: Bool) -> Font {
        if theme.isHostTheme {
            return .ripul(compact ? .subheadline : .body, weight: bold ? .bold : .regular)
        }
        return theme.font(size: compact ? 15 : 17, weight: bold ? .bold : .regular)
    }

    private var detailFont: Font {
        theme.isHostTheme ? .ripul(.caption) : theme.font(size: 12, weight: .regular)
    }

    private var caption2Font: Font {
        theme.isHostTheme ? .ripul(.caption2) : theme.font(size: 11, weight: .regular)
    }

    private func caption2SemiboldFont(monospacedDigit: Bool = false) -> Font {
        let base: Font = theme.isHostTheme ? .ripul(.caption2, weight: .semibold) : theme.font(size: 11, weight: .semibold)
        return monospacedDigit ? base.monospacedDigit() : base
    }

    var body: some View {
        let leading = spec.leading
        let leadingIcon = CmsRichListRow.string(row, leading?.iconColumn).nonEmpty
        let leadingGlyph = CmsRichListRow.string(row, leading?.glyphColumn).nonEmpty
        let leadingColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, leading?.colorColumn).nonEmpty, theme: theme, fallback: theme.primary)
        let temporaryIcon = CmsRichListRow.string(row, leading?.temporaryIconColumn).nonEmpty
        let temporaryKey = CmsRichListRow.string(row, leading?.temporaryKeyColumn).nonEmpty
        let temporaryColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, leading?.temporaryColorColumn).nonEmpty, theme: theme, fallback: theme.textSecondary)
        let badgeIcon = CmsRichListRow.string(row, leading?.badgeIconColumn).nonEmpty
        let badgeTone = CmsRichListRow.string(row, leading?.badgeToneColumn).nonEmpty
        let badgeLabel = CmsRichListRow.string(row, leading?.badgeLabelColumn).nonEmpty

        let disclosure = spec.grouping?.disclosure
        let hasDisclosure = disclosure.map { CmsRichListRow.bool(row, $0.column) } ?? false
        let disclosureExpanded = disclosure.map { CmsRichListRow.bool(row, $0.expandedColumn) } ?? false
        let disclosureLabel = CmsRichListRow.string(row, disclosure?.accessibilityLabelColumn).nonEmpty ?? "Toggle nested items"

        let hasLeading = leading != nil && (leadingIcon != nil || leadingGlyph != nil || temporaryIcon != nil || hasDisclosure)

        let titleText = CmsRichListRow.string(row, spec.title.textColumn)
        let titleColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, spec.title.toneColumn).nonEmpty, theme: theme, fallback: theme.textPrimary)
        let isBold = CmsRichListRow.bool(row, spec.title.boldColumn)
        let countPill = CmsRichListRow.string(row, spec.title.countPillColumn).nonEmpty
        let countPillAccent = CmsRichListRow.string(row, spec.title.countPillToneColumn) == "accent"
        let countPillLabel = CmsRichListRow.string(row, spec.title.countPillLabelColumn).nonEmpty
        let trailingPill = CmsRichListRow.string(row, spec.title.trailingPillColumn).nonEmpty
        let trailingPillAccent = CmsRichListRow.string(row, spec.title.trailingPillToneColumn) == "accent"
        let trailingPillLabel = CmsRichListRow.string(row, spec.title.trailingPillLabelColumn).nonEmpty
        let subtitleBadge = CmsRichListRow.string(row, spec.subtitle?.badgeColumn).nonEmpty
        let subtitleBadgeColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, spec.subtitle?.badgeToneColumn).nonEmpty, theme: theme, fallback: theme.textSecondary)
        let subtitleSnippet = CmsRichListRow.string(row, spec.subtitle?.snippetColumn).nonEmpty

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.ripulIcon(size: 18))
                        .foregroundStyle(isSelected ? theme.primary : theme.textSecondary)
                }

                if hasLeading {
                    leadingView(
                        icon: leadingIcon,
                        glyph: leadingGlyph,
                        color: leadingColor,
                        hasTemporarySpec: leading?.temporaryIconColumn != nil,
                        temporaryIcon: temporaryIcon,
                        temporaryKey: temporaryKey,
                        temporaryColor: temporaryColor,
                        temporaryDurationMs: leading?.temporaryDurationMs ?? 8000,
                        badgeIcon: badgeIcon,
                        badgeTone: badgeTone,
                        badgeLabel: badgeLabel,
                        hasDisclosure: hasDisclosure,
                        disclosureExpanded: disclosureExpanded,
                        disclosureLabel: disclosureLabel
                    )
                }

                HStack(alignment: .richListTitleLine, spacing: 12) {
                    VStack(alignment: .leading, spacing: lineSpacing) {
                        // Title line
                        HStack(spacing: 6) {
                            Text(titleText)
                                .font(titleFont(bold: isBold))
                                .foregroundStyle(titleColor)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if let countPill {
                                let tint: Color = countPillAccent ? theme.primary : theme.textSecondary
                                Text(countPill)
                                    .font(caption2SemiboldFont(monospacedDigit: true))
                                    .foregroundStyle(tint)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background { capsulePillFill(tint.opacity(0.14)) }
                                    .fixedSize()
                                    .accessibilityLabel(countPillLabel ?? countPill)
                            }

                            if let trailingPill {
                                Spacer(minLength: 0)
                                let tint: Color = trailingPillAccent ? theme.primary : theme.textSecondary
                                Text(trailingPill)
                                    .font(caption2SemiboldFont())
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .foregroundStyle(tint)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background { capsulePillFill(tint.opacity(trailingPillAccent ? 0.18 : 0.12)) }
                                    .layoutPriority(1)
                                    .accessibilityLabel(trailingPillLabel ?? trailingPill)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: titleMinHeight, alignment: .leading)
                        .alignmentGuide(.richListTitleLine) { $0[VerticalAlignment.center] }

                        // Subtitle line
                        if let subtitleSpec = spec.subtitle {
                            subtitleView(subtitleSpec)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                    if let trailingSpec = spec.trailing {
                        trailingView(trailingSpec)
                    }
                }
            }
            .padding(.vertical, rowVerticalPadding)

            if subtitleBadge != nil || subtitleSnippet != nil {
                HStack(spacing: 6) {
                    if let subtitleBadge {
                        Text(subtitleBadge)
                            .font(caption2SemiboldFont())
                            .foregroundStyle(subtitleBadgeColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background { capsulePillFill(subtitleBadgeColor.opacity(0.14)) }
                            .fixedSize()
                    }
                    if let subtitleSnippet {
                        Text(subtitleSnippet)
                            .font(detailFont)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(2)
                    }
                }
                .padding(.leading, hasLeading ? (iconWidth + 12) : 0)
                .padding(.bottom, 4)
            }
        }
    }

    @ViewBuilder
    private func leadingView(
        icon: String?,
        glyph: String?,
        color: Color,
        hasTemporarySpec: Bool,
        temporaryIcon: String?,
        temporaryKey: String?,
        temporaryColor: Color,
        temporaryDurationMs: Int,
        badgeIcon: String?,
        badgeTone: String?,
        badgeLabel: String?,
        hasDisclosure: Bool,
        disclosureExpanded: Bool,
        disclosureLabel: String
    ) -> some View {
        let canAnimate = listCanBeSeen && (screenIsShown || !NativeChatPerformance.isEnabled(.pulsesFollowTab))
        let iconCore = ZStack(alignment: .bottomTrailing) {
            if hasTemporarySpec {
                CmsRichListTemporaryLeadingIcon(
                    temporaryIcon: temporaryIcon,
                    temporaryKey: temporaryKey,
                    temporaryColor: temporaryColor,
                    durationMs: temporaryDurationMs,
                    restingIcon: icon,
                    restingGlyph: glyph,
                    restingColor: color,
                    iconSize: iconSize,
                    iconWidth: iconWidth,
                    canAnimate: canAnimate
                )
            } else {
                ZStack {
                    if let icon {
                        Image(systemName: icon)
                            .font(.ripulIcon(size: iconSize))
                            .foregroundStyle(color)
                            .frame(width: iconWidth, height: iconSize)
                    } else if let glyph {
                        Text(glyph)
                            .font(.ripul(size: iconSize))
                            .foregroundStyle(color)
                            .frame(width: iconWidth, height: iconSize)
                    }
                }
                .frame(width: iconWidth, height: iconSize)
            }

            if let badgeIcon {
                if badgeTone == "accent" {
                    Image(systemName: badgeIcon)
                        .font(.ripulIcon(size: 12, weight: .medium))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.ripul(.onAccent), theme.primary)
                        .offset(x: 4, y: 4)
                        .accessibilityLabel(badgeLabel ?? "")
                } else {
                    let badgeSize: CGFloat = badgeIcon == "pin.fill" ? 10 : 11
                    let badgeColor = CmsRichListRow.resolveColor(badgeTone, theme: theme, fallback: theme.textPrimary)
                    Image(systemName: badgeIcon)
                        .font(.ripulIcon(size: badgeSize, weight: .medium))
                        .foregroundStyle(badgeColor)
                        .offset(x: 4, y: 4)
                        .accessibilityLabel(badgeLabel ?? "")
                }
            }
        }
        .frame(width: iconWidth, height: iconSize)

        if hasDisclosure {
            Button(action: onDisclosureTap) {
                iconCore
                    .overlay(alignment: .leading) {
                        Image(systemName: "chevron.right")
                            .font(.ripulIcon(size: 8, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                            .rotationEffect(.degrees(disclosureExpanded ? 90 : 0))
                            .offset(x: -8)
                            .animation(reduceMotion ? nil : CmsRichListMotion.animation, value: disclosureExpanded)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(disclosureLabel)
        } else {
            iconCore
        }
    }

    @ViewBuilder
    private func subtitleView(_ s: CmsRichListSpec.Subtitle) -> some View {
        let hasLozengeSpec = s.lozengeTextColumn != nil || s.lozengeDetailColumn != nil
        if hasLozengeSpec {
            let lozengeText = CmsRichListRow.string(row, s.lozengeTextColumn).nonEmpty
            let lozengeIcon = CmsRichListRow.string(row, s.lozengeIconColumn).nonEmpty
            let lozengeColorRaw = CmsRichListRow.string(row, s.lozengeColorColumn).nonEmpty
            let lozengeColor = CmsRichListRow.resolveColor(lozengeColorRaw, theme: theme, fallback: theme.textSecondary)
            let lozengeDetail = CmsRichListRow.string(row, s.lozengeDetailColumn).nonEmpty
            CmsRichListLozengeSubtitleView(
                incoming: .init(
                    text: lozengeText,
                    icon: lozengeIcon,
                    colorRaw: lozengeColorRaw,
                    detail: lozengeDetail
                ),
                lozengeColor: lozengeColor,
                debounceMs: s.lozengeDebounceMs,
                detailFont: detailFont,
                caption2Font: caption2Font,
                caption2SemiboldFont: caption2SemiboldFont(monospacedDigit: true),
                subtitleMinHeight: subtitleMinHeight,
                secondaryColor: theme.textSecondary
            ) {
                idleSubtitleContent(s)
            }
        } else {
            idleSubtitleContent(s)
        }
    }

    @ViewBuilder
    private func idleSubtitleContent(_ s: CmsRichListSpec.Subtitle) -> some View {
        let segments = CmsRichListRow.segments(row, s.segmentsColumn)
        let fallbackText = CmsRichListRow.string(row, s.textColumn).nonEmpty
        let tags = CmsRichListRow.tags(row, s.tagsColumn)
        if !segments.isEmpty || fallbackText != nil || !tags.isEmpty {
            HStack(spacing: 4) {
                if !segments.isEmpty {
                    ForEach(Array(segments.enumerated()), id: \.offset) { idx, seg in
                        let segColor = CmsRichListRow.resolveColor(seg.color, theme: theme, fallback: theme.textSecondary)
                        if seg.separatorBefore && idx > 0 {
                            Text("·")
                                .font(detailFont)
                                .foregroundStyle(theme.textSecondary)
                        }
                        if let icon = seg.icon {
                            Image(systemName: icon)
                                .font(.ripulIcon(.caption2))
                                .foregroundStyle(segColor)
                        }
                        if let text = seg.text {
                            Text(text)
                                .font(detailFont)
                                .foregroundStyle(segColor)
                                .lineLimit(1)
                                .layoutPriority(seg.priority)
                        }
                    }
                } else if let fallbackText {
                    Text(fallbackText)
                        .font(detailFont)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                    let tagColor = CmsRichListRow.resolveColor(tag.color, theme: theme, fallback: theme.primary)
                    Text(tag.text)
                        .font(caption2SemiboldFont())
                        .lineLimit(1)
                        .foregroundStyle(tagColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background { capsulePillFill(tagColor.opacity(0.14)) }
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(0.6)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, minHeight: subtitleMinHeight, alignment: .leading)
        }
    }

    @ViewBuilder
    private func trailingView(_ t: CmsRichListSpec.Trailing) -> some View {
        let text = CmsRichListRow.string(row, t.textColumn).nonEmpty
        let actionLabel = CmsRichListRow.string(row, t.actionLabelColumn).nonEmpty
        let actionColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, t.actionToneColumn).nonEmpty, theme: theme, fallback: theme.primary)
        let spinner = CmsRichListRow.bool(row, t.spinnerColumn)
        let busyLabel = CmsRichListRow.string(row, t.busyLabelColumn).nonEmpty
        let busyColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, t.busyToneColumn).nonEmpty, theme: theme, fallback: theme.warning)
        let pulseIcon = CmsRichListRow.string(row, t.pulseIconColumn).nonEmpty
        let pulseColor = CmsRichListRow.resolveColor(CmsRichListRow.string(row, t.pulseColorColumn).nonEmpty, theme: theme, fallback: theme.primary)
        let pulseLabel = CmsRichListRow.string(row, t.pulseLabelColumn).nonEmpty
        let badgeCount = CmsRichListRow.int(row, t.badgeCountColumn)
        let icons = CmsRichListRow.trailingIcons(row, t.iconsColumn)
        let beforeTextIcons = icons.filter { $0.placement == "beforeText" }
        let bottomIcons = icons.filter { $0.placement != "beforeText" }
        let hasBottom = pulseIcon != nil || badgeCount > 0 || !bottomIcons.isEmpty

        if text != nil || actionLabel != nil || spinner || busyLabel != nil || !beforeTextIcons.isEmpty || hasBottom {
            let animatesPulse = listCanBeSeen && (screenIsShown || !NativeChatPerformance.isEnabled(.pulsesFollowTab))
            let animatesTrailing = spec.leading?.temporaryIconColumn != nil || spec.subtitle?.lozengeTextColumn != nil
            VStack(alignment: .trailing, spacing: lineSpacing) {
                Group {
                    if let busyLabel {
                        HStack(spacing: 6) {
                            Text(busyLabel)
                                .font(detailFont)
                                .foregroundStyle(busyColor)
                            RenderServerSpinner(size: 15)
                        }
                    } else if let actionLabel, !spinner {
                        Text(actionLabel)
                            .font(theme.isHostTheme ? .ripul(.caption, weight: .semibold) : .caption.weight(.semibold))
                            .foregroundStyle(actionColor)
                            .lineLimit(1)
                    } else {
                        let topLine = HStack(spacing: 4) {
                            ForEach(Array(beforeTextIcons.enumerated()), id: \.offset) { _, ic in
                                let icColor = CmsRichListRow.resolveColor(ic.color, theme: theme, fallback: Color.ripul(.textTertiary))
                                if animatesTrailing {
                                    Image(systemName: ic.icon)
                                        .font(.ripulIcon(.caption2))
                                        .foregroundStyle(icColor)
                                        .modifier(SymbolReplaceWhileSessionListSeen())
                                        .transition(.opacity)
                                        .accessibilityLabel(ic.label ?? "")
                                        .uiKitIdentifier("CmsRichListRow.trailingBeforeTextIcon")
                                } else {
                                    Image(systemName: ic.icon)
                                        .font(.ripulIcon(.caption2))
                                        .foregroundStyle(icColor)
                                        .accessibilityLabel(ic.label ?? "")
                                        .uiKitIdentifier("CmsRichListRow.trailingBeforeTextIcon")
                                }
                            }
                            if text != nil || spinner {
                                ZStack {
                                    if let text {
                                        Text(text)
                                            .font(caption2Font.monospacedDigit())
                                            .foregroundStyle(Color.ripul(.textTertiary))
                                            .lineLimit(1)
                                            .opacity(spinner ? 0 : 1)
                                            .accessibilityHidden(spinner)
                                    }
                                    if spinner {
                                        RenderServerSpinner(size: 15)
                                    }
                                }
                            }
                        }
                        if animatesTrailing {
                            let beforeKey = beforeTextIcons.map(\.icon).joined(separator: ",")
                            topLine
                                .animationWhileSessionListSeen(.easeInOut(duration: 0.175), value: beforeKey)
                        } else {
                            topLine
                        }
                    }
                }
                .frame(minHeight: titleMinHeight)
                .alignmentGuide(.richListTitleLine) { $0[VerticalAlignment.center] }

                if hasBottom {
                    let trailingRow = HStack(spacing: 4) {
                        ForEach(Array(bottomIcons.enumerated()), id: \.offset) { _, ic in
                            let icColor = CmsRichListRow.resolveColor(ic.color, theme: theme, fallback: Color.ripul(.textTertiary))
                            if animatesTrailing {
                                Image(systemName: ic.icon)
                                    .font(.ripulIcon(.caption2))
                                    .foregroundStyle(icColor)
                                    .modifier(SymbolReplaceWhileSessionListSeen())
                                    .transition(.opacity)
                                    .accessibilityLabel(ic.label ?? "")
                            } else {
                                Image(systemName: ic.icon)
                                    .font(.ripulIcon(.caption2))
                                    .foregroundStyle(icColor)
                                    .accessibilityLabel(ic.label ?? "")
                            }
                        }
                        if let pulseIcon {
                            RenderServerPulsingSymbol(
                                systemName: pulseIcon,
                                color: pulseColor,
                                animates: animatesPulse,
                                hugsTrailingEdge: true
                            )
                            .transition(.opacity)
                            .accessibilityElement()
                            .accessibilityLabel(pulseLabel ?? "Active")
                        }
                        if badgeCount > 0 {
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .font(.ripul(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(.ripul(system: .white))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 2)
                                .frame(width: 18, height: 18)
                                .background { capsulePillFill(.ripul(system: .systemRed)) }
                        }
                    }
                    .frame(height: 16)
                    if animatesTrailing {
                        let trailingKey = "\(bottomIcons.map(\.icon).joined(separator: ","))|\(pulseIcon ?? "")|\(badgeCount)"
                        trailingRow
                            .animationWhileSessionListSeen(.easeInOut(duration: 0.175), value: trailingKey)
                    } else {
                        trailingRow
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private func capsulePillFill(_ color: Color) -> some View {
        #if canImport(UIKit)
        CapsulePillSurface(color: color)
        #else
        Capsule().fill(color)
        #endif
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Leaf leading-icon view supporting a temporary icon override (e.g. an active
/// tool glyph) that cross-fades in place of the resting icon/glyph and fades
/// back automatically after `durationMs` without re-evaluating the enclosing row.
private struct CmsRichListTemporaryLeadingIcon: View {
    let temporaryIcon: String?
    let temporaryKey: String?
    let temporaryColor: Color
    let durationMs: Int
    let restingIcon: String?
    let restingGlyph: String?
    let restingColor: Color
    let iconSize: CGFloat
    let iconWidth: CGFloat
    let canAnimate: Bool

    @State private var expiredKey: String?

    private static var transitionAnimation: Animation { .easeInOut(duration: 0.175) }

    private var effectiveKey: String? {
        guard let temporaryIcon else { return nil }
        return temporaryKey ?? temporaryIcon
    }

    private var activeTemporaryIcon: String? {
        guard let temporaryIcon, let key = effectiveKey, key != expiredKey else { return nil }
        return temporaryIcon
    }

    var body: some View {
        ZStack {
            if let tempIcon = activeTemporaryIcon {
                Image(systemName: tempIcon)
                    .font(.ripulIcon(size: iconSize))
                    .foregroundStyle(temporaryColor)
                    .frame(width: iconWidth, height: iconSize)
                    .modifier(SymbolReplaceWhileSessionListSeen())
                    .transition(.opacity)
                    .uiKitIdentifier("CmsRichListRow.leadingTemporaryIcon")
            } else if let restingIcon {
                Image(systemName: restingIcon)
                    .font(.ripulIcon(size: iconSize))
                    .foregroundStyle(restingColor)
                    .frame(width: iconWidth, height: iconSize)
                    .modifier(SymbolReplaceWhileSessionListSeen())
                    .transition(.opacity)
                    .uiKitIdentifier("CmsRichListRow.leadingIcon")
            } else if let restingGlyph {
                Text(restingGlyph)
                    .font(.ripul(size: iconSize))
                    .foregroundStyle(restingColor)
                    .frame(width: iconWidth, height: iconSize)
                    .transition(.opacity)
                    .uiKitIdentifier("CmsRichListRow.leadingIcon")
            }
        }
        .frame(width: iconWidth, height: iconSize)
        .animationWhileSessionListSeen(Self.transitionAnimation, value: activeTemporaryIcon)
        .task(id: effectiveKey) {
            guard let key = effectiveKey else {
                expiredKey = nil
                return
            }
            guard key != expiredKey, durationMs > 0 else { return }
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled else { return }
            await ChatSlideProbe.waitForScrollRest()
            guard !Task.isCancelled else { return }
            withAnimation(canAnimate ? Self.transitionAnimation : nil) {
                expiredKey = key
            }
        }
    }
}

/// Leaf subtitle lozenge view with seen-gated 0.175s opacity cross-fades and
/// optional minimum-dwell debouncing (`debounceMs`) for generic CMS rich lists.
private struct CmsRichListLozengeSubtitleView<IdleContent: View>: View {
    struct LozengeState: Equatable {
        var text: String?
        var icon: String?
        var colorRaw: String?
        var detail: String?

        var isActive: Bool { text != nil || detail != nil }
    }

    let incoming: LozengeState
    let lozengeColor: Color
    let debounceMs: Int
    let detailFont: Font
    let caption2Font: Font
    let caption2SemiboldFont: Font
    let subtitleMinHeight: CGFloat
    let secondaryColor: Color
    @ViewBuilder let idleContent: () -> IdleContent

    @State private var displayed: LozengeState
    @State private var lastCommitUptime: TimeInterval
    @State private var pendingTask: Task<Void, Never>?

    private static var transitionAnimation: Animation { .easeInOut(duration: 0.175) }

    init(
        incoming: LozengeState,
        lozengeColor: Color,
        debounceMs: Int,
        detailFont: Font,
        caption2Font: Font,
        caption2SemiboldFont: Font,
        subtitleMinHeight: CGFloat,
        secondaryColor: Color,
        @ViewBuilder idleContent: @escaping () -> IdleContent
    ) {
        self.incoming = incoming
        self.lozengeColor = lozengeColor
        self.debounceMs = debounceMs
        self.detailFont = detailFont
        self.caption2Font = caption2Font
        self.caption2SemiboldFont = caption2SemiboldFont
        self.subtitleMinHeight = subtitleMinHeight
        self.secondaryColor = secondaryColor
        self.idleContent = idleContent
        _displayed = State(initialValue: incoming)
        _lastCommitUptime = State(initialValue: incoming.isActive ? ProcessInfo.processInfo.systemUptime : 0)
    }

    var body: some View {
        let active = debounceMs > 0 ? displayed : incoming
        let animKey = "\(active.text ?? "")|\(active.icon ?? "")|\(active.detail ?? "")"
        let isMutedLozenge = active.colorRaw == nil || active.colorRaw == "mutedText"

        Group {
            if active.isActive {
                HStack(spacing: 6) {
                    if let lozengeText = active.text {
                        HStack(spacing: 3) {
                            if let lozengeIcon = active.icon {
                                Image(systemName: lozengeIcon)
                                    .font(.ripulIcon(.caption2))
                                    .modifier(SymbolReplaceWhileSessionListSeen())
                            }
                            Text(lozengeText)
                                .font(isMutedLozenge ? caption2Font.monospacedDigit() : caption2SemiboldFont)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                        }
                        .foregroundStyle(lozengeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background {
                            #if canImport(UIKit)
                            CapsulePillSurface(color: lozengeColor.opacity(isMutedLozenge ? 0.12 : 0.14))
                            #else
                            Capsule().fill(lozengeColor.opacity(isMutedLozenge ? 0.12 : 0.14))
                            #endif
                        }
                        .fixedSize()
                        .animationWhileSessionListSeen(Self.transitionAnimation, value: active.icon)
                        .animationWhileSessionListSeen(Self.transitionAnimation, value: active.text)
                    }
                    if let lozengeDetail = active.detail {
                        Text(lozengeDetail)
                            .font(detailFont)
                            .foregroundStyle(secondaryColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .contentTransition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: subtitleMinHeight, alignment: .leading)
                .transition(.opacity)
            } else {
                idleContent()
                    .transition(.opacity)
            }
        }
        .animationWhileSessionListSeen(Self.transitionAnimation, value: animKey)
        .onChange(of: incoming) { _, next in
            guard debounceMs > 0 else { return }
            if next == displayed {
                pendingTask?.cancel()
                pendingTask = nil
                return
            }
            if !displayed.isActive || !next.isActive {
                pendingTask?.cancel()
                pendingTask = nil
                displayed = next
                lastCommitUptime = next.isActive ? ProcessInfo.processInfo.systemUptime : 0
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let dwellSeconds = TimeInterval(debounceMs) / 1000.0
            let elapsed = now - lastCommitUptime
            if elapsed >= dwellSeconds {
                pendingTask?.cancel()
                pendingTask = nil
                displayed = next
                lastCommitUptime = now
                return
            }
            let remainingMs = max(1, Int(((dwellSeconds - elapsed) * 1000.0).rounded()))
            pendingTask?.cancel()
            pendingTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(remainingMs))
                guard !Task.isCancelled else { return }
                await ChatSlideProbe.waitForScrollRest()
                guard !Task.isCancelled else { return }
                displayed = next
                lastCommitUptime = ProcessInfo.processInfo.systemUptime
                pendingTask = nil
            }
        }
        .onDisappear {
            pendingTask?.cancel()
            pendingTask = nil
        }
    }
}

private struct CmsOptionalGlassRowGroupBackground: ViewModifier {
    let slice: GlassRowGroupSlice?
    func body(content: Content) -> some View {
        if let slice {
            content.background(GlassRowGroupBackground(slice: slice, rowTint: .clear))
        } else {
            content
        }
    }
}

private struct CmsOptionalRowSeparatorOverlay: ViewModifier {
    let show: Bool
    let leading: CGFloat
    let trailing: CGFloat
    func body(content: Content) -> some View {
        // The row is the same row once another comes under it, and it has a line it had not: a box in it keeps the keyboard.
        content.overlay(alignment: .bottom) {
            if show {
                Divider()
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
            }
        }
    }
}

private struct CmsOptionalScrollToRowAnchor: ViewModifier {
    let req: CmsRuntime.ScrollToRowRequest?
    let rowId: String
    func body(content: Content) -> some View {
        #if os(iOS)
        if let req {
            // The row is the same row as it is asked for and after: a box in it keeps the keyboard.
            content.background { if req.rowId == rowId { CmsScrollToRowAnchor(request: req) } }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct CmsListInPageScroll: EnvironmentKey {
    static let defaultValue = false
}

private struct CmsListsAreHeldByHost: EnvironmentKey {
    static let defaultValue = false
}

extension View {
    /// For a CMS page with no scroller of its own in one of an app's (`embeddedInScrollView`), whose lists are given quite
    /// other rows while it is there: a panel for whatever is picked.
    ///
    /// Its lists are drawn as they are on a page that scrolls itself. Otherwise they are SwiftUI's lazy stacks, one in
    /// another where rows are in groups, and those lose their place when every row is another (the panel stood half way
    /// down), and went round for ever when they were scrolled at once.
    package func cmsListsAreHeldByHost(_ held: Bool = true) -> some View { environment(\.cmsListsAreHeldByHost, held) }
}

extension EnvironmentValues {
    fileprivate var cmsListsAreHeldByHost: Bool {
        get { self[CmsListsAreHeldByHost.self] }
        set { self[CmsListsAreHeldByHost.self] = newValue }
    }
    var cmsListInPageScroll: Bool {
        get { self[CmsListInPageScroll.self] }
        set { self[CmsListInPageScroll.self] = newValue }
    }
}
