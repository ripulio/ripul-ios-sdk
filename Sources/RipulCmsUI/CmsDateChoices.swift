import SwiftUI

/// A date input with named alternatives from its row. Only the chosen date
/// is submitted. Labels, range and helper text belong to presentation.
struct CmsDateChoices {
    struct Option: Identifiable {
        let date: Date
        let label: String
        var id: Date { date }
    }

    let options: [Option]
    let range: ClosedRange<Date>
    let otherLabel: String
    let message: String?
    let summary: String?
    let notice: String?

    init?(_ json: CmsJSON?) {
        guard let data = json?.objectValue,
              let start = Self.day(data.string("min")), let end = Self.day(data.string("max")),
              start <= end, let label = data.string("otherLabel"), !label.isEmpty,
              case .array(let rows)? = data["options"] else { return nil }
        let bounds = start...end
        var seen = Set<Date>()
        let choices = rows.compactMap { entry -> Option? in
            guard let record = entry.objectValue, let date = Self.day(record.string("date")),
                  bounds.contains(date), let title = record.string("label"), !title.isEmpty,
                  seen.insert(date).inserted else { return nil }
            return Option(date: date, label: title)
        }
        guard !choices.isEmpty else { return nil }
        options = choices
        range = bounds
        otherLabel = label
        message = data.string("message")
        summary = data.string("summary")
        notice = data.string("notice")
    }

    fileprivate static func day(_ text: String?) -> Date? {
        guard let text, let date = CmsDatePredicate.date(fromIso: text),
              CmsDatePredicate.iso(date) == text else { return nil }
        return date
    }
}

/// A row may offer a review before editing its single saved date. The
/// restore target must be one of the choices already offered by the form.
struct CmsDateReview {
    struct Point {
        let date: Date
        let label: String
        let detail: String?

        init?(_ raw: CmsJSON?) {
            guard let point = raw?.objectValue, let date = CmsDateChoices.day(point.string("date")),
                  let label = point.string("label"), !label.isEmpty else { return nil }
            self.date = date
            self.label = label
            detail = point.string("detail")
        }
    }

    let field: String
    let title: String
    let subtitle: String?
    let icon: String?
    let color: String?
    let heading: String?
    let current: Point
    let original: Point
    let editLabel: String
    let restoreLabel: String
    let doneLabel: String
    var timeline: [Point] { current.date < original.date ? [current, original] : [original, current] }

    init?(inputs: [CmsActionInputDef], values: [String: CmsJSON]) {
        let visible = inputs.filter { $0.hidden != true }
        guard visible.count == 1, let input = visible.first,
              CmsActionForm.control(for: input) == .date, let key = input.dateChoicesFrom,
              let review = values[key]?.objectValue?.object("review"), let choices = CmsDateChoices(values[key]),
              let current = Point(review["current"]), let original = Point(review["original"]),
              current.date == CmsDateChoices.day(values.string(input.name)), choices.range.contains(current.date),
              current.date != original.date, choices.options.contains(where: { $0.date == original.date }),
              let title = review.string("title"), !title.isEmpty,
              let edit = review.string("editLabel"), !edit.isEmpty,
              let restore = review.string("restoreLabel"), !restore.isEmpty else { return nil }
        field = input.name
        self.title = title
        subtitle = review.string("subtitle")
        icon = review.string("icon")
        color = review.string("color")
        heading = review.string("heading")
        self.current = current
        self.original = original
        editLabel = edit
        restoreLabel = restore
        doneLabel = review.string("doneLabel") ?? "Done"
    }
}

struct CmsDateReviewView: View {
    let review: CmsDateReview
    let theme: CmsPortalTheme
    let failure: String?
    let onEdit: () -> Void
    let onRestore: () -> Void
    let onDone: () -> Void
    @State private var height: CGFloat = 384

    var body: some View {
        // scroll-ok: a few dates, in a sheet as tall as they are
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                VStack(alignment: .leading, spacing: 12) {
                    if let heading = review.heading {
                        Text(heading).font(theme.font(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(review.timeline, id: \.date) { point in
                            entry(point, last: point.date == review.timeline.last?.date)
                        }
                    }
                }
                if let failure {
                    Text(failure).foregroundStyle(theme.error).fixedSize(horizontal: false, vertical: true)
                }
                Button(action: onEdit) {
                    Text(review.editLabel)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(theme.primary)
                        .overlay(Capsule().strokeBorder(theme.primary, lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .cmsInspectorID("Cms.dateReview.edit")
                HStack(spacing: 16) {
                    Button(action: onRestore) {
                        Text(review.restoreLabel).foregroundStyle(theme.warning)
                            .frame(minHeight: 44).fixedSize(horizontal: false, vertical: true)
                    }
                    .cmsInspectorID("Cms.dateReview.restore")
                    Button(action: onDone) {
                        Text(review.doneLabel)
                            .frame(minWidth: 116, minHeight: 56)
                            .padding(.horizontal, 8)
                            .foregroundStyle(theme.primaryContrast)
                            .background(theme.primary, in: Capsule())
                    }
                    .cmsInspectorID("Cms.dateReview.done")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 8)
            }
            .buttonStyle(.plain)
            .font(theme.font(size: 16, weight: .semibold))
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.paper.ignoresSafeArea())
        .ripulSheet(detents: [.height(height)])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            if let icon = review.icon, !icon.isEmpty {
                CmsMarkerView(candidates: [], color: theme.resolve(review.color) ?? theme.primary,
                              size: 32, request: 0, cache: nil, fallback: .icon(icon), rounded: true)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(review.title).font(theme.font(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = review.subtitle {
                    Text(subtitle).font(theme.font(size: 14, weight: .regular)).foregroundStyle(theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Button(action: onDone) {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(theme.textSecondary.opacity(0.12), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
    }

    private func entry(_ point: CmsDateReview.Point, last: Bool) -> some View {
        let current = point.date == review.current.date
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Circle().fill(current ? theme.primary : theme.textSecondary)
                    .frame(width: 12, height: 12).padding(.top, 4)
                if !last { Rectangle().fill(theme.divider).frame(width: 2) }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(point.label).foregroundStyle(current ? theme.textPrimary : theme.textSecondary)
                if let detail = point.detail {
                    Text(detail).font(theme.font(size: 14, weight: .regular)).foregroundStyle(theme.textSecondary)
                }
            }
            .padding(.bottom, last ? 0 : 18)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct CmsDateChoicesView: View {
    let choices: CmsDateChoices
    let theme: CmsPortalTheme
    let title: String
    let selected: Date?
    let select: (Date) -> Void
    @State private var other: Date?
    @State private var calendarOpen = false
    @State private var expanded = false

    init(choices: CmsDateChoices, theme: CmsPortalTheme, title: String, selected: Date?,
         select: @escaping (Date) -> Void) {
        self.choices = choices
        self.theme = theme
        self.title = title
        self.selected = selected
        self.select = select
        if let selected, choices.range.contains(selected) {
            _other = State(initialValue: selected)
            _calendarOpen = State(initialValue: !choices.options.contains(where: { $0.date == selected }))
        } else {
            _other = State(initialValue: choices.options.first?.date)
        }
    }

    private var customDate: Date {
        if let other, choices.range.contains(other) { return other }
        if let selected, choices.range.contains(selected) { return selected }
        return choices.options.first?.date ?? choices.range.lowerBound
    }

    var body: some View {
        if let message = choices.message {
            card {
                if calendarOpen, let summary = choices.summary {
                    Button { expanded.toggle() } label: {
                        HStack(alignment: .top) {
                            Text(expanded ? message : summary)
                            Spacer()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .foregroundStyle(theme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(message)
                }
            }
        }
        card {
            Text(title).accessibilityAddTraits(.isHeader)
            ForEach(choices.options) { option in
                row(option.label, checked: !calendarOpen && selected == option.date) {
                    calendarOpen = false
                    expanded = false
                    select(option.date)
                }
            }
            row(choices.otherLabel, checked: calendarOpen) {
                calendarOpen = true
                other = customDate
                select(customDate)
            }
            if calendarOpen {
                DatePicker(title, selection: Binding(get: { customDate }, set: { day in
                    other = day
                    select(day)
                }), in: choices.range, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(theme.accent)
                .cmsInspectorID("Cms.dateChoices.calendar")
            }
        }
        if let notice = choices.notice {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle").accessibilityHidden(true)
                Text(notice).fixedSize(horizontal: false, vertical: true)
            }
            .font(theme.font(size: 14, weight: .regular))
            .foregroundStyle(theme.textSecondary)
            .padding(.vertical, 4)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .font(theme.font(size: 15, weight: .regular))
            .foregroundStyle(theme.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.paper)
                    .shadow(color: .black.opacity(0.08), radius: 9, y: 3)
            }
    }

    private func row(_ label: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: checked ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? theme.formSelected(theme.accent) : theme.textSecondary)
                    .accessibilityHidden(true)
                Text(label).foregroundStyle(theme.accent)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .cmsInspectorID("Cms.dateChoices.option")
    }
}
