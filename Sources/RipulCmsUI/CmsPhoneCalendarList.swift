#if os(iOS)
import SwiftUI

/// A list input with `phoneCalendar`: the events of the person's own calendar between the form's two days, day by day, to
/// pick from. Asked for once the list shows, as that is what the form is for.
struct CmsPhoneCalendarList: View {
    let input: CmsActionInputDef
    let spec: CmsPhoneCalendarSpec
    @ObservedObject var runtime: CmsRuntime
    /// The form's values, with the two days in them.
    let values: [String: CmsJSON]
    @Binding var items: CmsListItems
    @State private var allowed: Bool?
    @State private var events: [CmsCalendarEvent]?
    @State private var sent = Set<String>()
    @State private var search = ""
    @StoredDefault("io.ripul.calendar.hidesKnown") private var hidesKnown = false
    @FocusState private var searching: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var theme: CmsPortalTheme { runtime.theme }
    private var source: (any CmsCalendarSource)? { runtime.client.calendar }
    private var range: (from: Date, to: Date)? {
        CmsPhoneCalendar.range(values[spec.from]?.displayString, values[spec.to]?.displayString)
    }
    private var knownParams: [String: CmsJSON]? {
        guard let known = spec.known, case .ready(let params) = CmsFormSteps.optionsParams(known.params ?? [:], values: values) else { return nil }
        return params
    }
    /// The events that can't be picked and why. Nil while the site is still being asked, so nothing is offered as new that isn't.
    private var closed: [String: CmsPhoneCalendar.Closed]? {
        guard let known = spec.known, let params = knownParams else { return CmsPhoneCalendar.closed(events ?? [], spec: spec) }
        switch runtime.optionList(known.querySlug, params: params) {
        case .ok(let result): return CmsPhoneCalendar.closed(events ?? [], rows: result.rows, sent: sent, spec: spec)
        // It can't be said, and the person knows their own diary.
        case .error: return CmsPhoneCalendar.closed(events ?? [], spec: spec)
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if source == nil {
                note("Open this form in an app that can read your calendar.")
            } else if allowed == false {
                note("Allow this app to read your calendar in Settings to pick from it.")
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    .font(theme.words(.subheadline, weight: .semibold)).foregroundStyle(theme.accent)
                    .cmsInspectorID("Cms.phoneCalendar.settings")
            } else if range == nil {
                note("Choose the first and the last day.")
            } else if let events, let closed {
                list(events, closed: closed)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .buttonStyle(.plain)
        .task(id: Request(from: range?.from, to: range?.to, active: scenePhase == .active)) { await read() }
        .task(id: knownParams.map { CmsRuntime.optionListKey(spec.known?.querySlug ?? "", params: $0) + String(runtime.optionListGeneration) }) {
            if let query = spec.known?.querySlug, let params = knownParams { runtime.ensureOptionList(query, params: params) }
        }
    }

    private struct Request: Equatable { let from, to: Date?; let active: Bool }

    private func read() async {
        guard let source, scenePhase == .active else { return }
        if source.allowed == nil { allowed = await source.ask() } else { allowed = source.allowed }
        guard allowed == true, let range else { return }
        let found = await source.events(from: range.from, to: range.to), before = await CmsSentEvents.shared.ids(runtime.cmsId)
        guard !Task.isCancelled else { return }
        (events, sent) = (found, before)
        // A day moved out of the range takes its events out of the picked ones.
        let there = Set(found.map(\.id)), kept = items.filter { there.contains($0.string("id") ?? "") }
        if kept.count != items.count { items = kept }
    }

    @ViewBuilder private func list(_ events: [CmsCalendarEvent], closed: [String: CmsPhoneCalendar.Closed]) -> some View {
        let hide = closed.values.contains(where: \.known) ? spec.known?.hide : nil
        let shown = hide != nil && hidesKnown ? events.filter { closed[$0.id]?.known != true } : events
        let days = CmsPhoneCalendar.days(shown, matching: search), picked = Set(items.compactMap { $0.string("id") })
        let open = days.flatMap(\.events).filter { closed[$0.id] == nil }
        if events.isEmpty {
            note("There are no events with a start and an end on these days.")
        } else {
            CmsFormSearchField(theme: theme, text: $search, focus: $searching, id: "Cms.phoneCalendar.search").font(theme.words(.body))
            if let hide {
                Toggle(hide, isOn: $hidesKnown).toggleStyle(.switch).tint(theme.accent)
                    .font(theme.words(.subheadline)).foregroundStyle(theme.textPrimary).frame(minHeight: 44)
                    .cmsInspectorID("Cms.phoneCalendar.hide")
            }
            HStack {
                Text(CmsPhoneCalendar.count(days.reduce(0) { $0 + $1.events.count }, added: closed.values.filter(\.known).count, hidden: hide != nil && hidesKnown))
                    .font(theme.words(.footnote)).foregroundStyle(theme.textSecondary)
                Spacer(minLength: 8)
                if !open.isEmpty {
                    let all = open.allSatisfy { picked.contains($0.id) }
                    Button(all ? "Deselect all" : "Select all") { pick(all ? [] : open, among: open) }
                        .font(theme.words(.footnote, weight: .semibold)).foregroundStyle(theme.accent)
                        .frame(minHeight: 32).contentShape(Rectangle())
                        .cmsInspectorID("Cms.phoneCalendar.all")
                }
            }
            if days.isEmpty { note(shown.isEmpty ? "Everything here has been added already." : "No events match your search.") }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(days) { day in
                    Text(name(day.start)).font(theme.words(.footnote, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        .padding(.top, 8).accessibilityAddTraits(.isHeader)
                    ForEach(day.events) { event in row(event, closed: closed[event.id], picked: picked.contains(event.id)) }
                }
            }
        }
    }

    /// One the site has already says "Added" at its end, and what it is there. It and one that can't be picked have no box.
    private func row(_ event: CmsCalendarEvent, closed: CmsPhoneCalendar.Closed?, picked: Bool) -> some View {
        Button { pick(picked ? [] : [event], among: [event]) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                    .font(theme.words(.title3)).foregroundStyle(theme.accent)
                    .opacity(closed == nil ? 1 : 0)
                    .accessibilityHidden(true) // the row says it is picked, added, or why it can't be
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Text(detail(event)).font(theme.words(.footnote)).foregroundStyle(theme.textSecondary)
                    if let why = closed?.why, !why.isEmpty { Text(why).font(theme.words(.footnote, weight: .semibold)).foregroundStyle(theme.textSecondary) }
                }
                .opacity(closed == nil ? 1 : 0.6)
                Spacer(minLength: 0)
                if closed?.known == true {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text("Added")
                    }
                    .font(theme.words(.footnote, weight: .semibold)).foregroundStyle(theme.accent).fixedSize()
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle())
        }
        .disabled(closed != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .cmsInspectorID("Cms.phoneCalendar.event")
    }

    /// `these` of the ones it is about are picked and the rest of them aren't. Others stay as they are, in the order of the days.
    private func pick(_ these: [CmsCalendarEvent], among: [CmsCalendarEvent]) {
        let about = Set(among.map(\.id)), chosen = Set(items.compactMap { $0.string("id") }).subtracting(about).union(these.map(\.id))
        items = CmsPhoneCalendar.days(events ?? []).flatMap(\.events).filter { chosen.contains($0.id) }.map { CmsPhoneCalendar.item($0) }
    }

    private func name(_ day: Date) -> String {
        let calendar = CmsCalendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(CmsCalendar.style.weekday(.wide).day().month(.abbreviated).year())
    }
    /// "07:30 – 08:15 · 14 Barton Arcade", the hours as the phone's own calendar has them ("07:30", where `.formatted` says "7:30").
    private func detail(_ event: CmsCalendarEvent) -> String {
        let clock = DateFormatter()
        clock.calendar = CmsCalendar.current
        (clock.dateStyle, clock.timeStyle) = (.none, .short)
        return [clock.string(from: event.start) + " – " + clock.string(from: event.end), event.place].compactMap { $0 }.joined(separator: " · ")
    }
    private func note(_ text: String) -> some View {
        Text(text).font(theme.words(.subheadline)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The search over a form's own list: its choices, or the calendar's events.
/// Glass where the site has its fields' capsules on glass, else its quiet colour.
private struct CmsSearchSurface: ViewModifier {
    let theme: CmsPortalTheme
    func body(content: Content) -> some View {
        if theme.controls.capsule == .glass { content.cmsCapsule(theme) } else { content.background(theme.surfaceMuted, in: Capsule()) }
    }
}

struct CmsFormSearchField: View {
    let theme: CmsPortalTheme
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    let id: String

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Search", text: $text, prompt: theme.formPrompt("Search")).focused(focus).autocorrectionDisabled().submitLabel(.search).cmsInspectorID(id)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Clear search")
            }
        }
        .padding(12)
        .modifier(CmsSearchSurface(theme: theme))
        .background(CmsTopWhileTyping(typing: focus.wrappedValue, text: text))
    }
}

/// Brings what it is behind to the top of the view that scrolls it as somebody starts typing in it: what a search finds is
/// under it, where the keyboard would be. Before the keyboard, as iOS has a scroll of its own for a field the keyboard covers,
/// which would end this one part way. Again once it is up, and after each letter: a list that shrinks to what was found is
/// scrolled back by a guess at its new height.
private struct CmsTopWhileTyping: UIViewRepresentable {
    let typing: Bool
    let text: String

    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {
        view.overHeader = context.environment.cmsScrollsOver
        let started = typing && !view.typing, typed = typing && text != view.text
        if typing != view.typing { view.listen(typing) }
        (view.typing, view.text) = (typing, text)
        if started || typed { DispatchQueue.main.asyncAfter(deadline: .now() + (started ? 0 : 0.15)) { view.rise() } }
    }

    final class Marker: UIView {
        var typing = false
        var text = ""
        var overHeader: CGFloat = 0

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        /// To the keyboard, while somebody types in it and at no other time.
        func listen(_ on: Bool) {
            NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardDidShowNotification, object: nil)
            // perf-ok: the keyboard's own event, heard only while somebody types in this field
            if on { NotificationCenter.default.addObserver(self, selector: #selector(rise), name: UIResponder.keyboardDidShowNotification, object: nil) }
        }

        @objc func rise() {
            guard typing, let scroll = sequence(first: self as UIView, next: \.superview).lazy.compactMap({ $0 as? UIScrollView }).first else { return }
            let inset = scroll.adjustedContentInset, end = scroll.contentSize.height + inset.bottom - scroll.bounds.height
            let top = max(-inset.top, min(convert(bounds, to: scroll).minY - inset.top + overHeader - 12, end))
            if abs(scroll.contentOffset.y - top) > 1 { scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: true) }
        }
    }
}
#endif
