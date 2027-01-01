import SwiftUI

/// What a tap on a Calendar Strip's day does (`onDayTap`) and the day's
/// details it can open (`dayDetails`): the native twin of
/// `cmsCalendarDayDetails.ts`, tested against its cases. The calendar shows
/// them in the system popover anchored to the day (`CmsCalendarDayDetailsView`).
/// docs/plans/cms-calendar-day-popover.md.
enum CmsCalendarDayDetails {
    /// Keep the row and column offset even when the pager has no window
    /// during presentation or the grid is an unpaged custom date range.
    static func panelAnchor(cell: CGRect, pager: CGRect?, gridOrigin: CGPoint) -> CGRect {
        let origin = pager?.origin ?? gridOrigin
        return cell.offsetBy(dx: origin.x, dy: origin.y)
    }

    static func panelFrame(cell: CGRect, available: CGSize) -> CGRect {
        let width = max(0, min(available.width - 32, 360))
        let height = min(available.height, 152)
        let below = cell.maxY + 8
        let y = below + height + 8 <= available.height ? below : cell.minY - 8 - height
        return CGRect(x: (available.width - width) / 2, y: max(0, min(max(8, y), available.height - height)),
                      width: width, height: height)
    }

    /// `select` the day (as before) · `details` open its details · `both`.
    enum TapAction: String { case select, details, both }
    /// A day with no rows: nothing opens, or just the add button.
    enum Empty: String { case none, add }

    /// What tapping one of the day's rows does.
    enum RowTap: Equatable {
        /// Its record's form (`openRowForm`'s shape, variants included).
        case form(CmsRowFormSpec)
        /// A page, with the row (and these `{column}` params) as its query's selection.
        case page(String, params: [String: String])
    }

    /// A compact, horizontally scrolling alternative for day details. Each
    /// tile always represents one source row, even when markers share a key.
    struct Tiles {
        let image: [CmsCalendarDecorations.ImageEntry]
        let imageBackground: String?
        let iconColumn: String
        /// These are a column's name, or `=` and words with the row's values among them (`CmsRowWords`).
        let titleColumn: String
        let subtitleColumn: String?
        let accessibilityLabelColumn: String?

        init?(_ object: [String: CmsJSON]?) {
            guard let object, let title = object.words("title") else { return nil }
            image = CmsCalendarDecorations.imageChain(object["image"])
            imageBackground = object.string("imageBackground")
            iconColumn = object.string("iconColumn") ?? ""
            guard !iconColumn.isEmpty || !image.isEmpty else { return nil }
            titleColumn = title
            subtitleColumn = object.words("subtitle")
            accessibilityLabelColumn = object.words("accessibilityLabel")
        }

        /// A short visual caption can rely on an icon to distinguish rows.
        /// Only rows with a supplied spoken label override the usual description.
        func accessibilityLabel(for row: [String: CmsJSON], label: String, title: String, detail: String) -> String {
            let own = CmsRowWords.says(accessibilityLabelColumn, row).trimmingCharacters(in: .whitespacesAndNewlines)
            if !own.isEmpty { return own }
            return [label == title ? "" : label, title, detail].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    struct Config {
        var title: String
        var tiles: Tiles?
        var popover: CmsPopoverOptions
        var row: CmsListRowLayout
        /// The columns' looks by key, as a cards block's `columns`.
        var columns: [String: [String: CmsJSON]]
        var max: Int
        var listStyle: String?
        var rowTap: RowTap?
        func canOpen(_ row: [String: CmsJSON]) -> Bool {
            if row["_offline_queue_id"]?.stringValue != nil, case .form? = rowTap {
                return true
            }
            if case .form(let spec)? = rowTap {
                return spec.applies(to: row) || spec.unavailableMessage(for: row) != nil
            }
            return rowTap != nil
        }
        var add: (label: String, form: CmsRowFormSpec)?
        var empty: Empty
        var querySlug: String?
        var dateColumn: String?
        /// A column holding each row's colour, behind its initial when its leading picture is missing.
        var colorColumn: String?

        static let defaultTitle = "{day|EEE d MMM}"
        static let defaultMax = 6

        /// Lenient, as the web's `resolveDayDetails`: no row layout with a title is no details.
        init?(_ json: CmsJSON?) {
            guard let o = json?.objectValue, let row = CmsListRowLayout(o["row"]) else { return nil }
            self.row = row
            popover = CmsPopoverOptions(o["popover"])
            tiles = Tiles(o.object("tiles"))
            if let written = o.string("title"), !written.trimmingCharacters(in: .whitespaces).isEmpty {
                title = written
            } else {
                title = Self.defaultTitle
            }
            var columns: [String: [String: CmsJSON]] = [:]
            for entry in o["columns"]?.arrayValue ?? [] {
                if let c = entry.objectValue, let key = c.string("key"), !key.isEmpty { columns[key] = c }
            }
            self.columns = columns
            if let m = o["max"]?.doubleValue, m.isFinite, m >= 1 { max = Int(m) } else { max = Self.defaultMax }
            listStyle = Self.text(o["listStyle"])
            if let tap = o.object("rowTap") {
                if let form = CmsRowFormSpec(tap["form"]) {
                    rowTap = .form(form)
                } else if let page = Self.text(tap["page"]) {
                    rowTap = .page(page, params: (tap.object("params") ?? [:]).compactMapValues(\.stringValue))
                } else {
                    rowTap = nil
                }
            } else {
                rowTap = nil
            }
            if let a = o.object("add"), let form = CmsRowFormSpec(a["form"]) {
                add = (Self.text(a["label"]) ?? "Add", form)
            } else {
                add = nil
            }
            empty = o.string("empty") == "add" ? .add : .none
            querySlug = Self.text(o["querySlug"])
            dateColumn = Self.text(o["dateColumn"])
            colorColumn = Self.text(o["colorColumn"])
        }

        private static func text(_ v: CmsJSON?) -> String? {
            guard let s = v?.stringValue?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
            return s
        }
    }

    /// The block's `onDayTap`; unset, `details` when it has details to open, else `select`.
    static func tapAction(_ props: [String: CmsJSON]) -> TapAction {
        if let written = props["onDayTap"]?.stringValue.flatMap(TapAction.init(rawValue:)) { return written }
        return Config(props["dayDetails"]) == nil ? .select : .details
    }

    /// Whether a tap on a day with `rows` rows selects it and opens its details
    /// (an empty day opens only with `empty: add` and an add button).
    static func outcome(_ tap: TapAction, details: Config?, rows: Int) -> (select: Bool, open: Bool) {
        let select = tap == .select || tap == .both
        let wants = tap == .details || tap == .both
        guard wants, let details else { return (select, false) }
        return (select, rows > 0 || (details.empty == .add && details.add != nil))
    }

    /// The title: each `{day|pattern}` the day in that pattern (`{day}` in
    /// "EEE d MMM"), `{count}` the number of rows.
    static func title(_ template: String, count: Int, formatDay: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\{(day|count)(?:\\|([^{}]*))?\\}") else { return template }
        let ns = template as NSString
        var out = ""
        var at = 0
        for match in regex.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: match.range.location - at))
            let name = ns.substring(with: match.range(at: 1))
            if name == "count" {
                out += String(count)
            } else {
                let pattern = match.range(at: 2).location == NSNotFound ? "" : ns.substring(with: match.range(at: 2))
                out += formatDay(pattern.trimmingCharacters(in: .whitespaces).isEmpty ? "EEE d MMM" : pattern)
            }
            at = match.range.location + match.range.length
        }
        return out + ns.substring(from: at)
    }

    /// What follows the rows shown: "and n more", or nothing.
    static func moreText(total: Int, max: Int) -> String? {
        let more = total - Swift.min(total, max)
        return more > 0 ? "and \(more) more" : nil
    }

    /// The initial for a row whose leading picture is missing, as a marker's
    /// `initial` fallback draws it (the web's `dayRowInitial`): the first letter
    /// of the picture column's text, or of the row's title when that column
    /// holds an address; on the row's own colour (`colorColumn`'s value), else
    /// the palette's colour for that text. Nil with no text to take a letter from.
    static func initial(pictureText: String, title: String, ownColor: CmsJSON?) -> (letter: String, color: String)? {
        let picture = pictureText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAddress = picture.range(of: #"^(?:https?:|data:|/)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let label = !picture.isEmpty && !isAddress ? picture : title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return nil }
        let own = ownColor?.stringValue?.trimmingCharacters(in: .whitespaces)
        let color = CmsCalendarDecorations.isColor(own) ? own! : CmsCalendarDecorations.paletteColor(label)
        return (CmsCalendarDecorations.markerInitial(label), color)
    }
}

/// A day's details in the popover: the title, the day's rows as list rows in
/// the list style (a row's tap opens what `rowTap` says), "and n more", and
/// the add button. Its size is its content's, as a popover's is.
struct CmsCalendarDayDetailsView: View {
    @Environment(\.cmsBadgeImages) private var badgeImages
    @Environment(\.cmsBadgeInk) private var badgeInk
    let title: String
    let rows: [[String: CmsJSON]]
    let config: CmsCalendarDayDetails.Config
    let style: CmsResolvedListStyle
    let tint: Color
    /// A day's own symbol beside its markers (`markers.accessoryIconColumn`) and the colour it has there. Its row's tile is that colour, soft, with the
    /// symbol in it, so that what isn't one of the calendar's coins doesn't look like one here either.
    var accessory: (column: String, color: Color)?
    var onRow: (([String: CmsJSON]) -> Void)?
    var onAdd: (() -> Void)?
    /// The content's own height: the popover's ideal height, so a short day
    /// fits exactly and a long one is held to the room there is and scrolls.
    @State private var contentHeight: CGFloat = 0
    @EnvironmentObject private var runtime: CmsRuntime

    var body: some View {
        if let tiles = config.tiles {
            tilesContent(tiles)
        } else {
            ScrollView {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // As wide as a phone allows a popover (370 points), narrower where it must.
            .frame(minWidth: 300, idealWidth: 370, maxWidth: 370, idealHeight: contentHeight > 0 ? contentHeight : nil)
        }
    }

    private func tilesContent(_ tiles: CmsCalendarDayDetails.Tiles) -> some View {
        let accent = runtime.theme.accent
        return VStack(spacing: 10) {
            Text(title)
                .font(runtime.theme.font(exactly: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            // scroll-ok: a day's own small panel, centring its few tiles
            GeometryReader { space in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(rows.indices, id: \.self) { index in
                            let row = rows[index]
                            if let onRow, config.canOpen(row) {
                                Button { onRow(row) } label: { tile(row, tiles) }
                                    .cmsInspectorID("Cms.simpleCalendar.dayDetails.row")
                            } else {
                                tile(row, tiles).cmsInspectorID("Cms.simpleCalendar.dayDetails.row")
                            }
                        }
                        if let onAdd, let add = config.add {
                            Button(action: onAdd) {
                                VStack(spacing: 6) {
                                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    Image(systemName: "plus")
                                        .font(.system(size: 22, weight: .semibold))
                                        .frame(width: 54, height: 54)
                                        .background(shape.fill(accent.opacity(0.12)))
                                        .overlay(shape.strokeBorder(accent.opacity(0.5),
                                                                    style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                                    Text(add.label).font(runtime.theme.font(exactly: 12, weight: .semibold)).lineLimit(1)
                                }
                                .foregroundStyle(accent)
                                .frame(width: 76).contentShape(Rectangle())
                            }
                            .accessibilityLabel(add.label)
                            .cmsInspectorID("Cms.simpleCalendar.dayDetails.add")
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 4)
                    .frame(minWidth: space.size.width)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .frame(height: 96)
        }
        .padding(.horizontal, 16)
    }

    private func tile(_ row: [String: CmsJSON], _ tiles: CmsCalendarDayDetails.Tiles) -> some View {
        let label = CmsListRowLayout.fill(config.row.title.text, row: row, column: presentation) ?? ""
        let title = CmsRowWords.said(tiles.titleColumn, row) ?? label
        let detail = CmsRowWords.says(tiles.subtitleColumn, row)
        let color = config.colorColumn.flatMap { row.string($0) }.flatMap { runtime.color($0) ?? CmsCss.color($0) } ?? tint
        let name = row.string(tiles.iconColumn)
        let own = accessory.flatMap { it in (row.string(it.column)?.isEmpty ?? true) ? nil : it.color }
        let local = own == nil ? name.flatMap { badgeImages[$0] } : nil
        // A ground for its picture (`imageBackground`) is a frame round it, and round the symbol that stands in for one.
        let ground = own == nil ? tiles.imageBackground.flatMap { runtime.color($0) } : nil
        let side: CGFloat = ground == nil ? 54 : 42, corner: CGFloat = ground == nil ? 10 : 4
        return VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ground ?? own?.opacity(0.14) ?? (local == nil ? color : Color.white))
                .frame(width: 54, height: 54)
                .overlay {
                    if ground != nil, local == nil { RoundedRectangle(cornerRadius: corner, style: .continuous).fill(color).frame(width: side, height: side) }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.white.opacity(0.55), lineWidth: 1)
                }
                .overlay {
                    if let local {
                        local.resizable().scaledToFit().padding(6)
                    } else if let name, !name.isEmpty {
                        Image(systemName: CmsNavIcon.symbol(for: name) ?? name)
                            .resizable().scaledToFit().fontWeight(.semibold).frame(width: side * 25 / 54, height: side * 25 / 54)
                    } else {
                        Text(CmsCalendarDecorations.markerInitial(label)).font(runtime.theme.font(.title3, weight: .bold))
                    }
                }
                .foregroundStyle(own ?? badgeInk ?? CmsDayLook.autoText(on: color))
                .overlay {
                    if own == nil { CmsBadgePicture(row: row, chain: tiles.image, background: tiles.imageBackground, size: side, radius: corner) }
                }
            // Smaller only where they are too wide: a row a point short of their height drew every one of them smaller (1 January 2027).
            Text(title).font(runtime.theme.font(exactly: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty {
                Text(detail).font(runtime.theme.font(exactly: 11, weight: .regular)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 76)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tiles.accessibilityLabel(for: row, label: label, title: title, detail: detail))
    }

    private var content: some View {
        let shown = Array(rows.prefix(config.max))
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(runtime.theme.words(.subheadline, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityAddTraits(.isHeader)
            if !shown.isEmpty {
                CmsStyledRows(style: style, items: shown) { row in
                    // A row that opens nothing is drawn as it is, not as a dimmed, disabled button.
                    if let onRow, config.canOpen(row) {
                        Button {
                            onRow(row)
                        } label: {
                            rowContent(row, navigates: true)
                        }
                        .buttonStyle(.plain)
                        .cmsInspectorID("Cms.simpleCalendar.dayDetails.row")
                    } else {
                        rowContent(row, navigates: false)
                            .cmsInspectorID("Cms.simpleCalendar.dayDetails.row")
                    }
                }
            }
            if let more = CmsCalendarDayDetails.moreText(total: rows.count, max: config.max) {
                Text(more)
                    .font(runtime.theme.words(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if let onAdd, let add = config.add {
                Button {
                    onAdd()
                } label: {
                    Label(add.label, systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .tint(tint)
                .cmsInspectorID("Cms.simpleCalendar.dayDetails.add")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowContent(_ row: [String: CmsJSON], navigates: Bool) -> some View {
        CmsLayoutRowContent(style: style, layout: config.row, row: row,
                            column: presentation, navigates: navigates, leadingInitial: initial) { EmptyView() }
    }

    /// A row without its leading picture keeps the place with its initial, so every row lines up.
    private func initial(_ row: [String: CmsJSON]) -> (letter: String, color: Color)? {
        guard case .image(let name)? = config.row.leading else { return nil }
        let title = CmsListRowLayout.fill(config.row.title.text, row: row, column: presentation) ?? ""
        guard let initial = CmsCalendarDayDetails.initial(pictureText: presentation(name).text(row), title: title,
                                                          ownColor: config.colorColumn.flatMap { row[$0] }) else { return nil }
        guard let color = runtime.color(initial.color) ?? CmsCss.color(initial.color) else { return nil }
        return (initial.letter, color)
    }

    /// A slot's column: its look from `columns` (by key, else valueFrom), with
    /// the slot's own format when it has one (`{total|£#,##0}`), as the web's.
    private func presentation(_ slot: String) -> CmsColumnPresentation {
        let (key, format) = CmsCards.splitSlot(slot)
        var json = config.columns[key] ?? config.columns.values.first { $0.string("valueFrom") == key } ?? [:]
        if let format { json["format"] = .string(format) }
        return CmsColumnPresentation(key: key, json: json)
    }
}
