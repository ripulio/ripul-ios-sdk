import SwiftUI

struct CmsDurationTileAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// The same duration tile can present a recorded value with no picker.
struct CmsDurationTileFace: View {
    let input: CmsActionInputDef
    let text: String
    let detail: String?
    let theme: CmsPortalTheme
    let tint: Color
    let minimumHeight: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: input.icon ?? "timer").font(.system(size: 16, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                .accessibilityHidden(true)
            VStack(spacing: 1) {
                Text(text).font(theme.lettered(.formAction, theme.font(.subheadline, weight: .semibold)))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                if let detail {
                    Text(detail).font(theme.font(.caption)).lineLimit(1).minimumScaleFactor(0.8).opacity(0.75)
                }
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: minimumHeight)
        .contentShape(theme.tileShape)
    }
}

struct CmsDurationListTile: View {
    let input: CmsActionInputDef
    let spec: CmsDurationList
    let rows: [CmsDurationList.Row]
    let theme: CmsPortalTheme
    let tint: Color
    @Binding var active: String?
    var minimumHeight: CGFloat = 72
    /// Shown and not changed: what it holds, with no offer to add to it.
    var shut = false

    var body: some View {
        let flags = Set(rows.compactMap { $0.bool(spec.flag) })
        let text = rows.isEmpty ? (shut ? "None" : input.addLabel ?? "Add") : CmsFormText.duration(Double(spec.minutes(rows)))
        let detail = rows.isEmpty ? (shut ? input.displayLabel : nil) : flags.count > 1 ? "\(spec.onLabel)/\(spec.offLabel)" :
            (flags.contains(true) ? spec.onLabel : spec.offLabel)
        let face = CmsDurationTileFace(input: input, text: text, detail: detail, theme: theme, tint: tint, minimumHeight: minimumHeight)
        if shut {
            face.accessibilityElement(children: .ignore)
                .accessibilityLabel(input.displayLabel)
                .accessibilityValue(text)
        } else {
            Button { active = input.name } label: { face }
                .accessibilityLabel(input.displayLabel)
                .accessibilityValue(text)
                .anchorPreference(key: CmsDurationTileAnchor.self, value: .bounds) { active == input.name ? $0 : nil }
        }
    }
}

/// Keep edits local to the panel and commit the complete list once, on
/// Done or outside tap. A half-entered interval must be completed or cleared.
struct CmsDurationListPanel: View {
    typealias Row = CmsDurationList.Row
    let input: CmsActionInputDef
    let spec: CmsDurationList
    let window: Range<Date>?
    let anchor: CGRect
    let theme: CmsPortalTheme
    /// The spec's question, while it applies, and the most minutes a yes may cover.
    let question: CmsDurationList.Question?
    let limit: Double?
    /// The window is a pattern of hours with no day of its own (`timeOnly`): its times are asked as times, a night's too.
    let timeOnly: Bool
    let commit: ([Row], [Row]) -> Void

    @State private var rows: [Row]
    @State private var removed: [Row]
    @State private var enabled = false
    @State private var custom = false
    @State private var customMinutes = 30
    @State private var typedMinutes: String?
    @FocusState private var typing: Bool
    @State private var timed = false
    @State private var editing: Int?
    @State private var start: Date?
    @State private var end: Date?
    @State private var choosingEnd: Bool?
    @State private var proposed = Date()
    @State private var error: String?
    /// The item being asked about. Its question shows, or that its yes was more than there was room for.
    @State private var asked: Int?
    @State private var asking = false
    @State private var overLimit = false
    @State private var contentHeight: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(input: CmsActionInputDef, spec: CmsDurationList, draft: [String: CmsActionForm.Draft],
         anchor: CGRect, theme: CmsPortalTheme, question: CmsDurationList.Question? = nil, limit: Double? = nil, timeOnly: Bool = false,
         commit: @escaping ([Row], [Row]) -> Void) {
        self.input = input
        self.spec = spec
        self.anchor = anchor
        self.theme = theme
        self.question = question
        self.limit = limit
        self.timeOnly = timeOnly
        self.commit = commit
        if case .date(let from?)? = draft[spec.windowStart], case .date(let to?)? = draft[spec.windowEnd], from < to {
            window = from..<to
        } else {
            window = nil
        }
        if case .list(let current, let deleted)? = draft[input.name] {
            _rows = State(initialValue: current)
            _removed = State(initialValue: deleted)
        } else {
            _rows = State(initialValue: [])
            _removed = State(initialValue: [])
        }
    }

    private var unfinished: Bool {
        if let editing, rows.indices.contains(editing), let old = spec.range(rows[editing]) {
            return start != old.lowerBound || end != old.upperBound
        }
        return start != nil || end != nil
    }

    private var problem: String? {
        guard let window else { return nil }
        return spec.problem(in: rows, from: window.lowerBound, to: window.upperBound)
    }

    private func canDismiss() -> Bool {
        if typedMinutes != nil {
            typing = false
            typedMinutes = nil
            return false
        }
        guard !unfinished, problem == nil else { return false }
        // Whatever closes the panel, an open question is asked first.
        asked = question.flatMap { spec.unanswered(rows, $0) }
        asking = asked != nil
        return !asking
    }

    /// Keeps one answer, then asks the next question or closes. A second alert waits for the first to go.
    private func answer(_ yes: Bool, _ question: CmsDurationList.Question, finish: @escaping () -> Void) {
        guard let index = asked, rows.indices.contains(index) else { return }
        rows[index][question.field] = .bool(yes)
        let over = yes && !spec.fits(rows, question, limit: limit)
        if over { rows[index][question.field] = .bool(false) }
        guard over || spec.unanswered(rows, question) != nil else { return finish() }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if over, question.limitMessage != nil { overLimit = true } else { finish() }
        }
    }

    var body: some View {
        // scroll-ok: covers the window while the list is open; nothing scrolls it
        GeometryReader { view in
            let frame = Self.panelFrame(anchor: anchor, available: view.size, contentHeight: contentHeight ?? 272)
            CmsPopoverPanel(source: anchor, frame: frame, radius: 26, options: spec.popover ?? .init(),
                            defaultStyle: .material, defaultAnimation: .none, measured: contentHeight != nil,
                            canDismiss: canDismiss, dismiss: { commit(rows, removed) }) { finish in
                ScrollView {
                    panel(finish: finish)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            guard height > 0 else { return }
                            // Measure before growing from the button. Only animate later edits.
                            if contentHeight == nil || reduceMotion { contentHeight = height }
                            else { withAnimation(.snappy) { contentHeight = height } }
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .accessibilityAddTraits(.isModal)
        .tint(tint)
        .buttonStyle(.plain)
        .cmsInspectorID("Cms.durationList")
    }

    static func panelFrame(anchor: CGRect, available: CGSize, contentHeight: CGFloat) -> CGRect {
        let width = min(360, max(1, available.width - 24))
        let height = min(contentHeight, max(1, available.height - 20))
        let top = min(max(10, anchor.maxY + 6), max(10, available.height - 10 - height))
        return CGRect(x: (available.width - width) / 2, y: top, width: width, height: height)
    }

    private var tint: Color { theme.formValue(theme.accent) }

    private func panel(finish: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack {
                // What the panel is for, and no field's name.
                Text(input.displayLabel).font(theme.font(.headline, weight: .semibold))
                Spacer()
                CmsSystemSegments(theme: theme, label: input.displayLabel,
                                  options: [.init(value: "off", label: spec.offLabel, row: [:]),
                                            .init(value: "on", label: spec.onLabel, row: [:])],
                                  selection: Binding(get: { enabled ? "on" : "off" }, set: { enabled = $0 == "on" }))
                    .frame(maxWidth: 155)
            }
            .frame(minHeight: 46)
            line
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                itemRow(index, row).frame(minHeight: 48)
                line
            }
            HStack {
                ForEach(spec.presets, id: \.self) { minutes in
                    Button { add(minutes) } label: {
                        Text(CmsFormText.duration(Double(minutes))).font(theme.font(.subheadline, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .foregroundStyle(tint)
                            .background(tint.opacity(0.14), in: Capsule())
                    }
                }
            }
            .padding(.top, 6)
            disclosure("Custom", icon: "slider.horizontal.3", open: $custom).padding(.top, 10)
            if custom {
                customControls.onDisappear {
                    typing = false
                    typedMinutes = nil
                }
            }
            if let window {
                disclosure("Set time", icon: "clock", open: $timed).padding(.top, 10)
                if timed { timeControls(window) }
            }
            if let reason = error ?? problem {
                Text(reason).font(theme.lettered(.formError, theme.font(.footnote))).foregroundStyle(theme.formError(Color.ripul(.danger)))
                    .padding(.vertical, 6)
            }
            line
            HStack {
                Text("Total \(CmsFormText.duration(Double(spec.minutes(rows))))").font(theme.font(.subheadline)).foregroundStyle(.secondary)
                Spacer()
                Button(action: finish) {
                    Text("Done").font(theme.font(.subheadline, weight: .bold)).foregroundStyle(.white)
                        .frame(minWidth: 82, minHeight: 34)
                        .background(tint, in: Capsule())
                }
                .disabled(unfinished || problem != nil)
                .opacity(unfinished || problem != nil ? 0.45 : 1)
            }
            .frame(minHeight: 48)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .ripulAlert(question?.text ?? "", isPresented: $asking) {
            if let question {
                Button(question.onLabel) { answer(true, question, finish: finish) }
                Button(question.offLabel, role: .cancel) { answer(false, question, finish: finish) }
            }
        }
        .ripulAlert(question?.limitMessage ?? "", isPresented: $overLimit) {
            Button("OK", role: .cancel) {
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    finish()
                }
            }
        }
    }

    /// Between its parts, a little wider than what they hold.
    private var line: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.horizontal, -2)
    }

    private func disclosure(_ label: String, icon: String, open: Binding<Bool>) -> some View {
        Button { open.wrappedValue.toggle() } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(tint)
                Text(label).font(theme.font(.headline, weight: .semibold))
                Spacer()
                Image(systemName: open.wrappedValue ? "chevron.up" : "chevron.down")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
    }

    private func itemRow(_ index: Int, _ row: Row) -> some View {
        let on = row.bool(spec.flag) == true
        return HStack(spacing: 8) {
            Image(systemName: input.icon ?? "timer").foregroundStyle(tint)
            Text(CmsFormText.duration(Double(spec.minutes(row)))).font(theme.font(.headline, weight: .semibold))
            if let range = spec.range(row) {
                Button {
                    editing = index
                    start = range.lowerBound
                    end = range.upperBound
                    choosingEnd = nil
                    timed = true
                    error = nil
                } label: {
                    Text(CmsClock.words("\(CmsClock.time(range.lowerBound, twelve: false)) – \(CmsClock.time(range.upperBound, twelve: false))"))
                        .font(theme.font(.subheadline)).minimumScaleFactor(0.75)
                }
                .disabled(unfinished && editing != index)
            }
            Button {
                rows[index][spec.flag] = .bool(!on)
                error = nil
            } label: {
                Text(on ? spec.onLabel : spec.offLabel)
                    .font(theme.font(.caption, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(on ? tint.opacity(0.16) : Color.primary.opacity(0.09), in: Capsule())
            }
            if let question, spec.asks(row) {
                let yes = row.bool(question.field) == true
                Text(yes ? question.onLabel : question.offLabel)
                    .font(theme.font(.caption, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(-1)
                    .foregroundStyle(yes ? tint : Color.primary)
                    .background(yes ? tint.opacity(0.16) : Color.primary.opacity(0.09), in: Capsule())
                    .cmsInspectorID("Cms.durationList.answer")
            }
            Spacer(minLength: 0)
            Button {
                removed = CmsDurationList.removal(rows.remove(at: index), previous: removed)
                if let editing {
                    if editing == index { clearTime() }
                    else if editing > index { self.editing = editing - 1 }
                }
                error = nil
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 32, height: 36)
            }
            .accessibilityLabel("Remove \(CmsFormText.duration(Double(spec.minutes(row))))")
        }
    }

    private var customControls: some View {
        VStack(spacing: 6) {
            Picker("Minutes", selection: $customMinutes) {
                ForEach(CmsDurationList.customMinutes, id: \.self) { m in
                    Text(CmsFormText.duration(Double(m))).tag(m)
                }
            }
            .labelsHidden()
            #if os(iOS)
            .pickerStyle(.wheel).frame(height: 120).clipped()
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                if typedMinutes == nil, abs(tap.location.y - 60) < 20 { typedMinutes = "" }
            })
            .accessibilityAction(named: Text("Type minutes")) { typedMinutes = "" }
            .overlay {
                if typedMinutes != nil { minuteField }
            }
            #endif
            Button {
                typing = false
                typedMinutes = nil
                if add(customMinutes) { custom = false }
            } label: {
                Text("Add \(CmsFormText.duration(Double(customMinutes)))")
                    .font(theme.font(.subheadline, weight: .medium)).foregroundStyle(tint)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(tint.opacity(0.14), in: Capsule())
            }
        }
    }

    #if os(iOS)
    private var minuteField: some View {
        HStack(spacing: 6) {
            TextField(String(customMinutes), text: Binding(get: { typedMinutes ?? "" }, set: { value in
                guard let digits = CmsDurationList.acceptedMinuteText(value) else { return }
                typedMinutes = digits
                if let number = Int(digits) { customMinutes = number }
            }))
            .keyboardType(.numberPad)
            .textFieldStyle(.plain)
            .font(theme.font(.title3).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 58)
            .focused($typing)
            .onAppear { typing = true }
            .onChange(of: typing) { _, active in if !active { typedMinutes = nil } }
            .onSubmit { typedMinutes = nil }
            .accessibilityLabel("Minutes")
            .cmsInspectorID("Cms.durationList.minutes")
            Text("minutes").font(theme.font(.body)).foregroundStyle(tint)
        }
        .padding(.horizontal, 14).frame(height: 42)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
    #endif

    /// The two times, a tile each, and under them the wheels for the one being set, in the panel itself: a bubble of their own over it is one too many.
    private func timeControls(_ window: Range<Date>) -> some View {
        // A break within one day needs no day.
        let justTime = timeOnly || CmsCalendar.current.isDate(window.lowerBound, inSameDayAs: window.upperBound)
        return VStack(spacing: 8) {
            HStack(spacing: 14) {
                timeTile(false, window: window, justTime: justTime)
                timeTile(true, window: window, justTime: justTime)
            }
            if let isEnd = choosingEnd {
                wheels(isEnd ? spec.endLabel : spec.startLabel, justTime: justTime)
                Button { take(isEnd: isEnd, window: window) } label: {
                    Text("Done").font(theme.font(.subheadline, weight: .medium)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(tint, in: Capsule())
                }
                .accessibilityLabel("Done, \(isEnd ? spec.endLabel : spec.startLabel)")
                .cmsInspectorID("Cms.durationList.time.done")
            } else if start != nil || end != nil {
                Button("Clear") { clearTime() }.font(theme.font(.subheadline, weight: .semibold)).foregroundStyle(tint)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            }
        }
        .padding(.bottom, 10)
        .onDisappear { choosingEnd = nil }
    }

    private func timeTile(_ isEnd: Bool, window: Range<Date>, justTime: Bool) -> some View {
        let date = isEnd ? end : start, isChosen = choosingEnd == isEnd
        return Button {
            let last = rows.indices.filter { $0 != editing }.compactMap { spec.range(rows[$0])?.upperBound }.max()
            let first = max(last ?? window.lowerBound, window.lowerBound)
            proposed = date ?? (isEnd ? min((start ?? first).addingTimeInterval(1800), window.upperBound) : first)
            error = nil
            choosingEnd = isEnd
        } label: {
            VStack(spacing: 4) {
                Text(isEnd ? spec.endLabel : spec.startLabel).font(theme.font(.caption, weight: .semibold))
                Text(date.map { CmsClock.time($0) } ?? "Add").font(theme.font(.headline, weight: .semibold))
                if !justTime, let date { Text(date.formatted(CmsCalendar.style.day().month())).font(theme.font(.caption)) }
            }
            .padding(.vertical, 8)
            // As tall before it has a day as after.
            .frame(maxWidth: .infinity, minHeight: justTime ? 58 : 76, alignment: .top)
            .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(tint))
            .background(isChosen ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.04)), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func wheels(_ label: String, justTime: Bool) -> some View {
        DatePicker(label, selection: $proposed, displayedComponents: justTime ? [.hourAndMinute] : [.date, .hourAndMinute])
            .labelsHidden()
            #if os(iOS)
            .datePickerStyle(.cmsWheel).frame(height: 130).clipped()
            #endif
            .frame(maxWidth: .infinity)
            .cmsInspectorID("Cms.durationList.time")
    }

    /// The end finishes it, and it joins the others.
    private func take(isEnd: Bool, window: Range<Date>) {
        var minute = CmsCalendar.current.dateInterval(of: .minute, for: proposed)?.start ?? proposed
        if timeOnly { minute = CmsTimeOnly.moment(minute, current: nil, after: isEnd ? start ?? window.lowerBound : window.lowerBound.addingTimeInterval(-60)) }
        choosingEnd = nil
        guard isEnd else {
            start = minute
            if end != nil { error = "Confirm the end time to apply the change." }
            return
        }
        end = minute
        guard let start, minute > start else {
            error = "Choose a start and a later end."
            return
        }
        if add(Int(minute.timeIntervalSince(start) / 60), time: start..<minute) { clearTime() }
    }

    private func clearTime() {
        start = nil
        end = nil
        choosingEnd = nil
        editing = nil
        error = nil
    }

    @discardableResult
    private func add(_ minutes: Int, time: Range<Date>? = nil) -> Bool {
        var updated = rows
        if let time, let editing, rows.indices.contains(editing) {
            let old = rows[editing]
            updated[editing] = spec.item(fields: input.fields ?? [], minutes: minutes,
                                         enabled: old.bool(spec.flag) == true, time: time, existing: old)
        } else {
            var item = spec.item(fields: input.fields ?? [], minutes: minutes, enabled: enabled, time: time)
            // Its answer is the person's to give, not the field's default.
            if let question, spec.asks(item) { item[question.field] = nil }
            updated.append(item)
        }
        if let window, let reason = spec.problem(in: updated, from: window.lowerBound, to: window.upperBound) {
            error = reason
            return false
        }
        rows = updated
        error = nil
        return true
    }
}
