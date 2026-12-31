import SwiftUI

/// Optional, expanded counterpart of the compact inline legend. A row can
/// refer to a dayFill value so that the key follows the calendar's palette.
struct CmsCalendarReportKey {
    struct Item: Identifiable {
        let id: String
        let title: String
        let detail: String?
        let color: String?
        let symbols: [String]
        let oneLine: Bool
    }
    struct Group: Identifiable {
        let id: String
        let title: String
        let items: [Item]
    }
    let title: String
    let groups: [Group]
    /// The button's picture (`icon`, an address), drawn in the header's colour.
    let picture: String?

    init?(_ raw: CmsJSON?, fill: CmsCalendarDecorations.DayFill?) {
        typealias Row = [String: CmsJSON]
        func text(_ row: Row, _ name: String) -> String? {
            guard let value = row.string(name)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        guard let config = raw?.objectValue, let name = text(config, "title"),
              case .array(let sections)? = config["groups"] else { return nil }
        title = name
        picture = text(config, "icon").flatMap { $0.hasPrefix("https://") ? $0 : nil }
        var groupIDs = Set<String>()
        groups = sections.compactMap { section -> Group? in
            guard let group = section.objectValue, let id = text(group, "id"), let heading = text(group, "title"),
                  case .array(let rows)? = group["items"] else { return nil }
            var ids = Set<String>()
            let items = rows.compactMap { entry -> Item? in
                guard let row = entry.objectValue, let key = text(row, "id"),
                      let label = text(row, "title"), ids.insert(key).inserted else { return nil }
                let linked = text(row, "fill").flatMap { value in fill?.values.first { $0.value == value }?.color }
                let symbols = (row["symbols"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
                return Item(id: key, title: label, detail: text(row, "detail"), color: linked ?? text(row, "color"),
                            symbols: symbols.isEmpty ? ["circle.fill"] : Array(symbols.prefix(3)),
                            oneLine: row.bool("oneLine") == true)
            }
            guard !items.isEmpty, groupIDs.insert(id).inserted else { return nil }
            return Group(id: id, title: heading, items: items)
        }
        guard !groups.isEmpty else { return nil }
    }
}

struct CmsCalendarReportKeyView: View {
    let key: CmsCalendarReportKey
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(key.title).font(runtime.theme.font(.title2, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(runtime.theme.font(.headline, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(runtime.theme.accent)
                        .cmsInspectorID("Cms.simpleCalendar.key.done")
                }
                ForEach(key.groups) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title).font(runtime.theme.font(.footnote, weight: .semibold)).textCase(.uppercase)
                            .foregroundStyle(runtime.theme.textSecondary)
                            .padding(.leading, 4)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 10) {
                            ForEach(section.items) { item in
                                card(item).cmsInspectorID("Cms.simpleCalendar.key.\(section.id).\(item.id)")
                            }
                        }
                    }
                }
            }
            .padding(20)
            .padding(.top, 4)
        }
        .foregroundStyle(runtime.theme.textPrimary)
        .background(runtime.theme.background.ignoresSafeArea())
        .cmsInspectorID("Cms.simpleCalendar.key.sheet")
        .ripulSheet(.page, detents: [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func card(_ item: CmsCalendarReportKey.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HStack(spacing: 2) {
                ForEach(item.symbols.indices, id: \.self) { index in
                    if item.symbols[index].hasPrefix("https://") {
                        // A picture of the site's own, in its own colours.
                        CmsColumnPicture(candidates: [.url(item.symbols[index])], size: 24, cornerRadius: 0, fit: true)
                    } else {
                        Image(systemName: item.symbols[index])
                            .font(.system(size: item.symbols.count == 1 ? 16 : 6, weight: .semibold))
                            // The dot is the calendar's own colour, so it is lined where it would be lost, and never changed.
                            .overlay { if item.symbols[index] == "circle.fill", runtime.theme.isLostOnACard(item.color) { Circle().stroke(runtime.theme.textSecondary, lineWidth: 1) } }
                    }
                }
            }
            .foregroundStyle(runtime.color(item.color) ?? runtime.theme.textPrimary)
            .frame(width: 26, alignment: .leading)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(runtime.theme.font(.subheadline, weight: .semibold))
                if let detail = item.detail {
                    Text(detail).font(runtime.theme.font(.footnote)).foregroundStyle(runtime.theme.textSecondary)
                        .lineLimit(item.oneLine && !dynamicType.isAccessibilitySize ? 1 : nil)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 10).fill(runtime.theme.paper).shadow(color: .black.opacity(0.055), radius: 10, y: 2) }
        .accessibilityElement(children: .combine)
    }

    @Environment(\.dynamicTypeSize) private var dynamicType
}
