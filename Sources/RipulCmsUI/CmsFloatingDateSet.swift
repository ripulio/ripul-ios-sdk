#if os(iOS)
import SwiftUI
import UIKit

/// Edit the whole set in one calendar. Done and interactive dismissal both
/// apply a single change to the parent rather than updating it after each tap.
struct CmsFloatingDateSet: View {
    let input: CmsActionInputDef
    let allowed: Set<String>?
    let excluded: Set<String>
    let tint: Color
    let theme: CmsPortalTheme
    @Binding var selection: String
    @State private var open = false
    @State private var pending = Set<String>()
    @State private var blocked = false
    @Environment(\.dynamicTypeSize) private var textSize
    // The native arrow targets extend slightly beyond the date grid.
    private let sideInset: CGFloat = 16
    private var pickerWidth: CGFloat { CmsCalendarGrid.width + sideInset * 2 }

    private var chosen: [String] { CmsDateSets.value(itemField: nil, .string(selection)) }

    var body: some View {
        let caption = CmsDateSets.caption(chosen)
        let empty = input.placeholder ?? "Tap to choose"
        VStack(spacing: 0) {
        Button {
            pending = Set(chosen)
            blocked = false
            open = true
        } label: {
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(input.displayLabel).font(theme.lettered(.formLabel, theme.font(.subheadline))).cmsFormLabel(theme).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Text(caption ?? empty)
                        .font(theme.lettered(.formValue, theme.font(.body, weight: .medium)))
                        .foregroundStyle(caption == nil ? theme.formHint(.secondary) : theme.formValue(tint))
                        .multilineTextAlignment(.trailing)
                        .minimumScaleFactor(0.75)
                    Image(systemName: "calendar")
                }
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(allowed?.isEmpty == true)
        .accessibilityLabel(input.displayLabel)
        .accessibilityValue(caption ?? empty)
        .cmsInspectorID("Cms.recordForm.dateSet.open")
        // Allow a popover only with clearance for the full six-week picker.
        // The fallback sheet can fit the actual grid and footer more tightly.
        .cmsAnchoredPopover(isPresented: $open, tint: tint,
                            popoverSize: CGSize(width: pickerWidth, height: CmsDayCalendar.popoverHeight), onClose: {
            let result = pending.sorted()
            if result != chosen { selection = result.joined(separator: ",") }
        }) {
            VStack(spacing: 0) {
                // If the available height shrinks while open, keep Done in
                // place and let the calendar scroll to its last week.
                ViewThatFits(in: .vertical) {
                    calendarBody
                    ScrollView { calendarBody }
                        .scrollBounceBehavior(.basedOnSize)
                }
                if !excluded.isEmpty { warning }
                Divider()
                Button { open = false } label: {
                    Text("Done").font(theme.font(.body, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.part(.formValue) ?? tint)
                .cmsInspectorID("Cms.recordForm.dateSet.done")
                .padding(.bottom, 4)
            }
            .frame(maxWidth: pickerWidth)
            .frame(maxWidth: .infinity)
        }
        CmsFormLine(theme: theme)
        }
    }

    private var calendarBody: some View {
        CmsDayCalendar(days: $pending, blocked: $blocked, allowed: allowed, excluded: excluded, tint: tint,
                       fitToWidth: true)
            .padding(.horizontal, sideInset)
            .padding(.vertical, 6)
            .fixedSize(horizontal: false, vertical: true)
    }

    // Keep the reason for a rejected tap beside Done, even when the last
    // week needs scrolling. Leave the calendar stationary when it appears.
    private var warning: some View {
        let visible = blocked || !pending.isDisjoint(with: excluded)
        return Text(input.excludedDaysMessage ?? "This day is unavailable. Choose another date.")
            .font(theme.font(.footnote))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, sideInset)
            .padding(.bottom, 4)
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
    }
}

/// The same native calendar handles bounded sets, scattered dates and
/// unselectable dates. Always round-trip local calendar days, never instants.
struct CmsDayCalendar: UIViewRepresentable {
    @Binding var days: Set<String>
    @Binding var blocked: Bool
    let allowed: Set<String>?
    let excluded: Set<String>
    let tint: Color
    var marked: Set<String> = []
    var markerColor: Color = .purple
    var allowsDayDrag = false
    var visibleMonth: ((Date) -> Void)?
    var fitToWidth = false

    nonisolated static let popoverHeight: CGFloat = 480

    /// Measure at the same width both for SwiftUI's ideal size and at display
    /// time. UIKit scales the day rows as well as the heading for larger type.
    nonisolated static func gridSize(proposedWidth: CGFloat?, measure: (CGFloat) -> CGFloat) -> CGSize {
        let width = min(CmsCalendarGrid.width, max(0, proposedWidth ?? CmsCalendarGrid.width))
        guard width > 0 else { return .zero }
        return CGSize(width: width, height: max(CmsCalendarGrid.minimumHeight(at: width), ceil(measure(width))))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICalendarView, context: Context) -> CGSize? {
        guard fitToWidth else { return nil }
        return Self.gridSize(proposedWidth: proposal.width) { width in
            uiView.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
            ).height
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        if fitToWidth { view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let calendar = context.coordinator.calendar
        view.calendar = calendar
        view.fontDesign = .rounded
        view.tintColor = UIColor(tint)
        view.delegate = context.coordinator
        let selection = UICalendarSelectionMultiDate(delegate: context.coordinator)
        view.selectionBehavior = selection
        if let first = allowed?.min(), let last = allowed?.max(),
           let start = CmsDateSets.date(first, calendar: calendar),
           let end = CmsDateSets.date(last, calendar: calendar),
           let next = calendar.date(byAdding: .day, value: 1, to: end) {
            view.availableDateRange = DateInterval(start: start, end: next.addingTimeInterval(-1))
        }
        if let initial = days.min() ?? allowed?.min(),
           let date = CmsDateSets.components(initial, calendar: calendar) {
            view.setVisibleDateComponents(date, animated: false)
        }
        selection.selectedDates = days.compactMap { CmsDateSets.components($0, calendar: calendar) }
        view.accessibilityIdentifier = "Cms.recordForm.dateSet.picker"
        if allowsDayDrag { context.coordinator.enableDayDrag(in: view) }
        if let visibleMonth, let date = calendar.date(from: view.visibleDateComponents) {
            DispatchQueue.main.async { visibleMonth(date) }
        }
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        let changed = excluded.symmetricDifference(context.coordinator.parent.excluded)
        context.coordinator.parent = self
        if !changed.isEmpty {
            let calendar = view.calendar
            view.reloadDecorations(forDateComponents: changed.compactMap { CmsDateSets.components($0, calendar: calendar) },
                                   animated: false)
        }
        // Only reserve dot space in each week when a day can have a marker.
        let needsMarkers = !excluded.isEmpty || !marked.isEmpty
        if fitToWidth, view.wantsDateDecorations != needsMarkers {
            view.wantsDateDecorations = needsMarkers
        }
    }

    final class Coordinator: NSObject, UICalendarSelectionMultiDateDelegate, UICalendarViewDelegate, UIGestureRecognizerDelegate {
        var parent: CmsDayCalendar
        let calendar: Calendar = {
            var result = Calendar(identifier: .gregorian)
            result.locale = .current
            result.firstWeekday = CmsCalendar.current.firstWeekday
            return result
        }()

        init(_ parent: CmsDayCalendar) { self.parent = parent }

        private var targets: [(area: CGRect, day: String)] = []
        private var previous = CGPoint.zero
        private var adding = false

        /// Only drags starting on a day compete with month paging. Keep
        /// native taps, month navigation, and VoiceOver on UICalendarView.
        func enableDayDrag(in view: UICalendarView) {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragDays(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            view.addGestureRecognizer(pan)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = gestureRecognizer.view as? UICalendarView,
                  let year = view.visibleDateComponents.year, let month = view.visibleDateComponents.month,
                  !UIAccessibility.isVoiceOverRunning else { return false }
            // UIKit doesn't expose a point-to-day API. Use only visible
            // numeric labels from this month and fall back to taps if absent.
            targets.removeAll(keepingCapacity: true)
            let width = view.bounds.width / 7
            func collect(_ child: UIView) {
                guard !child.isHidden, child.alpha > 0.01 else { return }
                if let label = child as? UILabel, let text = label.text, let number = Int(text),
                   (1...31).contains(number) {
                    let center = label.convert(CGPoint(x: label.bounds.midX, y: label.bounds.midY), to: view)
                    guard view.bounds.contains(center) else { return }
                    let area = CGRect(x: center.x - width / 2, y: center.y - 22, width: width, height: 44)
                    targets.append((area, String(format: "%04d-%02d-%02d", year, month, number)))
                } else { child.subviews.forEach(collect) }
            }
            collect(view)
            previous = touch.location(in: view)
            guard let first = targets.first(where: { $0.area.contains(previous) }) else { return false }
            adding = !parent.days.contains(first.day)
            return true
        }

        @objc private func dragDays(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view as? UICalendarView,
                  let selection = view.selectionBehavior as? UICalendarSelectionMultiDate,
                  pan.state == .began || pan.state == .changed || pan.state == .ended else { return }
            let point = pan.location(in: view)
            let dx = point.x - previous.x, dy = point.y - previous.y
            let steps = max(1, Int(ceil(hypot(dx, dy) / 12)))
            var next = parent.days
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let at = CGPoint(x: previous.x + dx * t, y: previous.y + dy * t)
                guard let key = targets.first(where: { $0.area.contains(at) })?.day else { continue }
                if !adding { next.remove(key) }
                else if !parent.excluded.contains(key), parent.allowed?.contains(key) != false {
                    next.insert(key)
                }
            }
            previous = point
            guard next != parent.days else { return }
            parent.blocked = false
            parent.days = next
            selection.setSelectedDates(next.compactMap { CmsDateSets.components($0, calendar: calendar) }, animated: false)
        }

        func multiDateSelection(_ selection: UICalendarSelectionMultiDate, canSelectDate date: DateComponents) -> Bool {
            guard let day = CmsDateSets.day(date, calendar: calendar) else { return false }
            return parent.allowed?.contains(day) ?? true
        }

        func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didSelectDate date: DateComponents) {
            guard let day = CmsDateSets.day(date, calendar: calendar) else { return }
            // UIKit gives no tap callback for disabled days. Undo an excluded
            // pick immediately so the user can see why it was refused.
            parent.blocked = parent.excluded.contains(day)
            if parent.blocked {
                selection.setSelectedDates(selection.selectedDates.filter {
                    CmsDateSets.day($0, calendar: calendar) != day
                }, animated: true)
            } else {
                parent.days.insert(day)
            }
        }

        func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didDeselectDate date: DateComponents) {
            parent.blocked = false
            if let day = CmsDateSets.day(date, calendar: calendar) { parent.days.remove(day) }
        }

        func calendarView(_ calendarView: UICalendarView, didChangeVisibleDateComponentsFrom previousDateComponents: DateComponents) {
            if let date = calendar.date(from: calendarView.visibleDateComponents) { parent.visibleMonth?(date) }
        }

        func calendarView(_ calendarView: UICalendarView,
                          decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let day = CmsDateSets.day(dateComponents, calendar: calendar) else { return nil }
            if parent.excluded.contains(day) { return .default(color: .tertiaryLabel, size: .small) }
            if parent.marked.contains(day) { return .default(color: UIColor(parent.markerColor), size: .small) }
            return nil
        }
    }
}
#endif
