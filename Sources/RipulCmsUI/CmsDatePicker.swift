import SwiftUI

/// How a date or timestamp input's picker opens (`picker` on the input, else
/// `form.picker`, else a sheet; docs/plans/cms-record-form.md, item 9).
enum CmsDatePickerStyle: String {
    /// Today's: the record form's tile opens a sheet; a field row is the system's own picker.
    case sheet
    /// A popover anchored to the field or tile, kept a popover on iPhone.
    case floating
    /// The picker opens in place under the field; tapping again closes it.
    case inline

    /// The input's own, else the form's, else `sheet`. An unknown value counts as unset.
    static func resolve(_ input: CmsActionInputDef, form: CmsFormDef?) -> CmsDatePickerStyle {
        input.picker.flatMap(Self.init(rawValue:)) ?? form?.picker.flatMap(Self.init(rawValue:)) ?? .sheet
    }
}

/// The floating picker's content: a timestamp's date as the system's compact
/// pill, its time as wheels, then Done; a date's graphical calendar.
struct CmsFloatingDatePicker: View {
    let label: String
    @Binding var selection: Date
    let lower: Date?
    let dateOnly: Bool
    /// A time of day (`type: "time"`): the time wheels alone.
    var timeOnly: Bool = false
    /// Whose letters Date and Done are in, and whose answers' colour Done is (`form.value`). None, the system's in the popover's tint.
    var theme: CmsPortalTheme? = nil
    /// Takes the answer back, for one that may be left out.
    var clear: (() -> Void)? = nil
    let done: () -> Void

    /// Its width, for a popover to look for a side with room for the whole of it, Done included, and open as a sheet
    /// when neither has. Until 24 December 2026 one that was too short cut Done off.
    static let popoverSize = CGSize(width: 320, height: 0)

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
            if timeOnly {
                #if os(iOS)
                picker("Time", [.hourAndMinute]).datePickerStyle(.cmsWheel).labelsHidden()
                #else
                picker("Time", [.hourAndMinute]).labelsHidden()
                #endif
            } else if dateOnly {
                // As tall in every month: the room was looked for once, and Done stays where it is.
                picker("Date", [.date]).datePickerStyle(.graphical).labelsHidden()
                    .frame(minHeight: CmsCalendarGrid.minimumHeight(at: Self.popoverSize.width - 32), alignment: .top)
            } else {
                LabeledContent {
                    picker("Date", [.date]).datePickerStyle(.compact).labelsHidden()
                } label: {
                    Text("Date").font(theme?.font(size: 15, weight: .regular) ?? .body)
                }
                #if os(iOS)
                picker("Time", [.hourAndMinute]).datePickerStyle(.cmsWheel).labelsHidden()
                #else
                picker("Time", [.hourAndMinute]).labelsHidden()
                #endif
            }
            }
            .padding(16)
            // Done as a popover's is: plain words in the accent, centred under a hairline.
            Divider()
            HStack(spacing: 0) {
                if let clear {
                    Button(action: clear) {
                        Text("Clear").font(theme?.font(size: 17, weight: .regular) ?? .body)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme?.part(.formCancel).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
                    .cmsInspectorID("Cms.datePicker.clear")
                }
                Button(action: done) {
                    Text("Done").font(theme?.font(size: 17, weight: .semibold) ?? .body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme?.part(.formValue).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
                .cmsInspectorID("Cms.datePicker.done")
            }
        }
        .frame(width: Self.popoverSize.width)
        .fixedSize(horizontal: false, vertical: true)
        // The field describes the picker group. Its name must not replace
        // the Done button's own accessibility label.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .cmsInspectorID("Cms.datePicker.floating")
    }

    @ViewBuilder
    private func picker(_ title: String, _ components: DatePickerComponents) -> some View {
        if let lower {
            DatePicker(title, selection: $selection, in: lower..., displayedComponents: components)
        } else {
            DatePicker(title, selection: $selection, displayedComponents: components)
        }
    }
}

/// Match the width used for measurement with the rendered grid. A sheet
/// can be wider than its anchor, and wider UIKit day cells also grow taller.
enum CmsCalendarGrid {
    static let width: CGFloat = 320
    static let panelWidth = width + 28

    static func minimumHeight(at width: CGFloat) -> CGFloat {
        // Allow for the header and weekdays even when this month has only
        // five rows. Switching months shouldn't put week six below the footer.
        88 + 6 * max(44, ceil(width / 7))
    }
}

/// A day being edited. The draft is separate from the saved value so
/// cancelling an empty field never inserts today's date. Bounds are inclusive.
struct CmsDayEdit {
    let range: ClosedRange<Date>
    var day: Date

    init?(startingAt date: Date, lower: Date?, upper: Date?) {
        let calendar = Calendar(identifier: .gregorian)
        let first = lower.map(calendar.startOfDay(for:)) ?? .distantPast
        let last = upper.map(calendar.startOfDay(for:)) ?? .distantFuture
        guard first <= last else { return nil }
        range = first...last
        day = min(last, max(first, calendar.startOfDay(for: date)))
    }

    var confirmed: Date? {
        let value = Calendar(identifier: .gregorian).startOfDay(for: day)
        return range.contains(value) ? value : nil
    }
}

/// The same row can edit a live timestamp or ask for confirmation of a
/// date. Both use the CMS field's picker preference and native calendar.
public struct CmsDatePickerRow: View {
    let label: String
    @Binding var selection: Date
    let lower: Date?
    let dateOnly: Bool
    let style: CmsDatePickerStyle
    var tint: Color? = nil
    var timeOnly: Bool = false
    /// Its picker is about to show.
    private var opens: (() -> Void)?

    private var confirms = false
    private var wheels = false
    private var upper: Date?
    private var placeholder: String?
    /// `look: "underline"`: its name over the day and a line under it, as the form's other answers over a line.
    private var underlined: CmsPortalTheme?
    /// Whose letters and colours its picker's buttons have.
    private var theme: CmsPortalTheme?
    @State private var presented: CmsDatePickerStyle?
    @State private var edit: CmsDayEdit?

    init(label: String, selection: Binding<Date>, lower: Date?, dateOnly: Bool,
         style: CmsDatePickerStyle, tint: Color? = nil, timeOnly: Bool = false, opens: (() -> Void)? = nil) {
        self.label = label
        self._selection = selection
        self.lower = lower
        self.dateOnly = dateOnly
        self.style = style
        self.tint = tint
        self.timeOnly = timeOnly
        self.opens = opens
    }

    /// Use the input's presentation first, then its form default. Tapping
    /// outside, swiping down or cancelling leaves the bound value untouched.
    public init(input: CmsActionInputDef, form: CmsFormDef?, selection: Binding<Date?>,
                suggestion: Date = Date(), lower: Date? = nil, upper: Date? = nil, tint: Color? = nil) {
        self.init(label: input.displayLabel,
                  selection: Binding(get: { selection.wrappedValue ?? suggestion },
                                     set: { selection.wrappedValue = $0 }),
                  lower: lower, dateOnly: true, style: .resolve(input, form: form), tint: tint)
        self.confirms = true
        self.wheels = input.isYearsAway
        self.upper = upper
        self.placeholder = selection.wrappedValue == nil ? input.placeholder ?? "Select date" : nil
    }

    @Environment(\.cmsFormInk) private var ink
    @Environment(\.font) private var font

    /// Its picker's buttons in the site's letters, Done in the colour of its answers and Cancel in a form's.
    func lettered(_ theme: CmsPortalTheme) -> Self {
        var copy = self
        copy.theme = theme
        return copy
    }

    func underlined(_ theme: CmsPortalTheme?) -> Self {
        var row = self
        row.underlined = theme
        return row
    }

    private func showing(_ target: CmsDatePickerStyle) -> Binding<Bool> {
        Binding(get: { presented == target }, set: { if !$0 && presented == target { close() } })
    }

    private func close() {
        presented = nil
        edit = nil
    }

    private func toggle() {
        if presented != nil { close(); return }
        if confirms {
            guard let pending = CmsDayEdit(startingAt: selection, lower: lower, upper: upper) else { return }
            edit = pending
        }
        opens?()
        presented = style
    }

    public var body: some View {
        Button { withAnimation(.snappy) { toggle() } } label: {
            if let underlined, dateOnly {
                CmsUnderlinedValue(theme: underlined, label: label, value: placeholder ?? selection.formatted(CmsCalendar.style.day().month(.abbreviated).year()),
                                   tint: placeholder == nil ? underlined.formValue(underlined.accent) : underlined.formHint(underlined.textSecondary))
            } else {
            LabeledContent {
                HStack(spacing: 4) {
                    if let placeholder {
                        Text(placeholder).font(ink.valueFont ?? font).foregroundStyle(ink.hint ?? .secondary)
                    } else {
                        Text(selection, format: timeOnly
                             ? .dateTime.hour().minute()
                             : dateOnly
                             ? .dateTime.day().month(.abbreviated).year()
                             : .dateTime.day().month(.abbreviated).hour().minute())
                            .font(ink.valueFont ?? font)
                            .monospacedDigit()
                            .foregroundStyle(presented != nil ? tint ?? Color.accentColor : ink.value ?? Color.ripul(.text))
                    }
                    if style == .floating {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                            .accessibilityHidden(true)
                    }
                }
            } label: { CmsFieldName(label) }
            .frame(minHeight: confirms ? 44 : nil)
            .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .cmsAnchoredPopover(isPresented: showing(.floating), tint: tint,
                            popoverSize: confirms ? CGSize(width: CmsCalendarGrid.panelWidth, height: 0) : CmsFloatingDatePicker.popoverSize) {
            if confirms {
                editor
            } else {
                CmsFloatingDatePicker(label: label, selection: $selection, lower: lower, dateOnly: dateOnly,
                                      timeOnly: timeOnly, theme: theme, done: close)
            }
        }
        .cmsSheet(isPresented: showing(.sheet), size: .fitted) {
            // Wheels are as tall whatever the month and the text size: a whole page around them would be empty.
            editor.padding(.horizontal, 12).tint(tint)
                .ripulSheet(.fitted, detents: wheels ? [.height(320)] : nil)
        }
        .onChange(of: lower) { _, _ in if confirms { close() } }
        .onChange(of: upper) { _, _ in if confirms { close() } }
        .cmsInspectorID("Cms.datePicker.row")
        if presented == .inline {
            if confirms { editor }
            else { CmsInlineDatePicker(label: label, selection: $selection, lower: lower, dateOnly: dateOnly, timeOnly: timeOnly) }
        }
    }

    @ViewBuilder private var editor: some View {
        if let pending = edit {
            // UIKit may still read the binding while a popover is dismissing.
            let day = Binding(get: { edit?.day ?? pending.day }, set: { edit?.day = $0 })
            VStack(spacing: 0) {
                let calendar = CmsInlineDatePicker(label: label, selection: day,
                                                   lower: pending.range.lowerBound, dateOnly: true,
                                                   upper: pending.range.upperBound, wheels: wheels)
                    .confirmationGrid
                ViewThatFits(in: .vertical) {
                    calendar
                    ScrollView { calendar }
                }
                Divider()
                HStack {
                    Button(role: .cancel, action: close) {
                        Text("Cancel").font(theme?.font(size: 17, weight: .regular) ?? .body).frame(minWidth: 44, minHeight: 44)
                    }
                    .foregroundStyle(theme?.part(.formCancel).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
                    Spacer()
                    Button {
                        if let day = edit?.confirmed { selection = day }
                        close()
                    } label: {
                        Text("Done").font(theme?.font(size: 17, weight: .semibold) ?? .body.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                    }
                    .foregroundStyle(theme?.part(.formValue).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
                    .cmsInspectorID("Cms.datePicker.done")
                }
                .buttonStyle(.borderless)
                .controlSize(.large)
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
            }
            .frame(maxWidth: CmsCalendarGrid.panelWidth)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The inline picker: the graphical calendar, with the time under it for a timestamp.
struct CmsInlineDatePicker: View {
    let label: String
    @Binding var selection: Date
    let lower: Date?
    let dateOnly: Bool
    /// A time of day: the time wheels alone.
    var timeOnly: Bool = false
    var upper: Date? = nil
    /// Day, month and year on wheels, for a day years away.
    var wheels = false

    /// Give the native date picker the same bounds above Cancel and Done
    /// whether the editor opens inline, in a popover or in a wider sheet.
    var confirmationGrid: some View {
        frame(maxWidth: CmsCalendarGrid.width,
              minHeight: wheels ? nil : CmsCalendarGrid.minimumHeight(at: CmsCalendarGrid.width))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
    }

    var body: some View {
        let components: DatePickerComponents = timeOnly ? [.hourAndMinute] : dateOnly ? [.date] : [.date, .hourAndMinute]
        Group {
            if let lower, let upper, lower <= upper {
                DatePicker(label, selection: $selection, in: lower...upper, displayedComponents: components)
            } else if let lower {
                DatePicker(label, selection: $selection, in: lower..., displayedComponents: components)
            } else {
                DatePicker(label, selection: $selection, displayedComponents: components)
            }
        }
        .modifier(CmsInlinePickerStyle(wheels: timeOnly || wheels))
        .labelsHidden()
        .cmsInspectorID("Cms.datePicker.inline")
    }
}

/// The inline picker's style: the graphical calendar, or wheels for a time and for a day years away.
private struct CmsInlinePickerStyle: ViewModifier {
    let wheels: Bool
    func body(content: Content) -> some View {
        #if os(iOS)
        if wheels { content.datePickerStyle(.cmsWheel) } else { content.datePickerStyle(.graphical) }
        #else
        content.datePickerStyle(.graphical)
        #endif
    }
}

extension View {
    /// A popover anchored to this view's bounds. When given a preferred size
    /// check that both it and the actual content fit before choosing a side.
    /// SwiftUI's `.popover` inside a sheet on iPhone fell back to a side
    /// placement over the tile, so iOS presents it through UIKit.
    func cmsAnchoredPopover<Content: View>(isPresented: Binding<Bool>, tint: Color?,
                                           popoverSize: CGSize? = nil,
                                           onClose: (() -> Void)? = nil,
                                           @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        modifier(CmsAnchoredPopover(isPresented: isPresented, tint: tint, popoverSize: popoverSize, onClose: onClose, content: content))
        #else
        popover(isPresented: isPresented) { content().tint(tint) }
            .onChange(of: isPresented.wrappedValue) { _, shown in if !shown { onClose?() } }
        #endif
    }
}

#if os(iOS)
import UIKit

/// Work in the source window's usable bounds. On a folding phone a system
/// strip can occupy a side of that window, even in portrait.
enum CmsPickerPlacement: Equatable {
    case below, above, sheet

    static func width(preferred: CGFloat, safe: CGRect) -> CGFloat {
        min(preferred, max(1, safe.width - 24))
    }

    static func choose(anchor: CGRect, safe: CGRect, contentHeight: CGFloat, preferredHeight: CGFloat) -> Self {
        guard contentHeight.isFinite, contentHeight > 0, safe.intersects(anchor) else { return .sheet }
        let needed = max(contentHeight, preferredHeight) + 16 // arrow and clearance from the safe edge
        if safe.maxY - anchor.maxY >= needed { return .below }
        if anchor.minY - safe.minY >= needed { return .above }
        return .sheet
    }
}

/// iOS's pop-over, and on a phone in Sites one drawn there.
private struct CmsAnchoredPopover<Inside: View>: ViewModifier {
    @Binding var isPresented: Bool
    let tint: Color?
    let popoverSize: CGSize?
    let onClose: (() -> Void)?
    let content: () -> Inside
    #if !targetEnvironment(macCatalyst)
    @Environment(\.ripulPhoneLayer) private var layer
    #endif

    func body(content view: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        view.background(CmsPopoverAnchor(isPresented: $isPresented, tint: tint, popoverSize: popoverSize, onClose: onClose, content: content))
        #else
        view.background(CmsPopoverAnchor(isPresented: layer == nil ? $isPresented : .constant(false), tint: tint, popoverSize: popoverSize, onClose: onClose, content: content))
            .background { if let layer { CmsPopoverOnPhone(isPresented: $isPresented, layer: layer, orSheet: popoverSize != nil, onClose: onClose) { content().tint(tint) } } }
        #endif
    }
}

/// Presents `content` in a `UIPopoverPresentationController` whose source is
/// this view. Only controls that request fitting can fall back to a sheet.
struct CmsPopoverAnchor<Content: View>: UIViewRepresentable {
    @Binding var isPresented: Bool
    let tint: Color?
    let popoverSize: CGSize?
    let onClose: (() -> Void)?
    let content: () -> Content

    final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate, UISheetPresentationControllerDelegate {
        var host: UIHostingController<AnyView>?
        var onDismiss: () -> Void = {}

        func adaptivePresentationStyle(for controller: UIPresentationController,
                                       traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

        /// Tapping outside closes it and keeps what was picked.
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            host = nil
            onDismiss()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        let binding = $isPresented
        let close = onClose
        coordinator.onDismiss = { binding.wrappedValue = false; close?() }
        let root = AnyView(content().tint(tint).environment(\.calendar, CmsCalendar.current))
        if isPresented {
            if let host = coordinator.host {
                host.rootView = root
            } else {
                DispatchQueue.main.async { present(root, from: view, coordinator: coordinator) }
            }
        } else if let host = coordinator.host {
            coordinator.host = nil
            if host.presentingViewController != nil, !host.isBeingDismissed {
                host.dismiss(animated: true) {
                    DispatchQueue.main.async { close?() }
                }
            } else if let close {
                DispatchQueue.main.async { close() }
            }
        }
    }

    private func present(_ root: AnyView, from view: UIView, coordinator: Coordinator) {
        guard coordinator.host == nil, isPresented, let window = view.window,
              var presenter = Self.viewController(of: view) else { return }
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        var arrows: UIPopoverArrowDirection = [.up, .down]
        if let popoverSize {
            let available = window.bounds.inset(by: window.safeAreaInsets)
            let anchor = view.convert(view.bounds, to: window)
            let width = CmsPickerPlacement.width(preferred: popoverSize.width, safe: available)
            let measured = host.sizeThatFits(in: CGSize(width: width, height: available.height))
            let height = min(ceil(measured.height), available.height)
            host.preferredContentSize = CGSize(width: width, height: height)
            switch CmsPickerPlacement.choose(anchor: anchor, safe: available, contentHeight: height,
                                             preferredHeight: popoverSize.height) {
            case .below: arrows = .up
            case .above: arrows = .down
            case .sheet: arrows = []
            }
        } else {
            host.sizingOptions = .preferredContentSize
        }
        if arrows.isEmpty {
            // A form sheet honours the preferred width on a wide display.
            // The calendar already includes its header and the footer button
            // has its own padding. Leave just enough room for the top corners.
            host.modalPresentationStyle = .formSheet
            host.additionalSafeAreaInsets.top = 8
            if #unavailable(iOS 26.0) { host.view.backgroundColor = .systemBackground }
            if let sheet = host.sheetPresentationController {
                let height = host.preferredContentSize.height + host.additionalSafeAreaInsets.top
                sheet.delegate = coordinator
                sheet.prefersEdgeAttachedInCompactHeight = true
                sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
                sheet.detents = [.custom { min(height, $0.maximumDetentValue) }]
            }
        } else {
            host.modalPresentationStyle = .popover
            if let popover = host.popoverPresentationController {
                popover.sourceView = view
                popover.sourceRect = view.bounds
                popover.permittedArrowDirections = arrows
                popover.delegate = coordinator
            }
        }
        coordinator.host = host
        presenter.present(host, animated: true)
    }

    private static func viewController(of view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller }
            responder = next
        }
        return nil
    }
}
#endif

#if os(iOS)
extension DatePickerStyle where Self == WheelDatePickerStyle {
    /// iOS's wheels. A Mac app with the Mac's own look has to be told it may draw them, before the
    /// first one is made: without that, opening a time field stopped the app.
    @MainActor static var cmsWheel: WheelDatePickerStyle {
        #if targetEnvironment(macCatalyst)
        _ = CmsMacWheels.work
        #endif
        return .wheel
    }
}
#endif
