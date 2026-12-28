import SwiftUI

/// Where a form came from, for one that is left to finish later: which one it is (`CmsKeptForms.Opening`), or the one it is.
struct CmsKeptFormSource {
    /// What the page gives beside the form, which isn't asked for in it.
    var supplied: [String: CmsJSON] = [:]
    /// Names the form was given and doesn't show. Nil: worked out from its layout, as a row's form.
    var unseen: [String]?
    /// Opened from a list of unfinished ones: this one.
    var copy: CmsKeptForm?

    /// A mutation's parameters as its form was given them.
    static func given(_ params: [String: CmsJSON]) -> Self {
        let plain = params.mapValues { $0.objectValue?["value"] ?? $0 }
        return .init(supplied: plain, unseen: Array(plain.keys))
    }

    /// The bound names a row's form doesn't lay out; with no layout, its `id` alone. The website's `rowFormFixed`.
    static func unseen(_ form: CmsFormDef?, given names: some Sequence<String>) -> [String] {
        let laidOut = form.map { $0.sections.isEmpty && $0.steps.isEmpty ? [] : Set($0.namesUsed) } ?? []
        let plain = form.map { $0.sections.isEmpty && $0.steps.isEmpty } ?? true
        return names.filter { plain ? $0 == "id" : !laidOut.contains($0) }.sorted()
    }
}

/// One form that can be finished later, while it is open: it is kept on this phone as it is typed, and brought back when it is
/// opened again. The website's `useKeptForm`.
@MainActor
final class CmsKeptFormHold: ObservableObject {
    typealias Drafts = [String: CmsActionForm.Draft]

    /// What the form has in it, and how to put something else there.
    struct Form {
        let mutation: CmsMutationDef
        let inputs: [CmsActionInputDef]
        let days: Int
        let opening: CmsKeptForms.Opening
        let key: String
        let draft: () -> Drafts
        /// How it opened.
        let baseline: () -> Drafts
        let title: () -> String
        let step: () -> Int
        let put: (Drafts, Int) -> Void
    }

    /// Whether this form can be finished later here: nil until it is known who is asking.
    @Published private(set) var isOn = false
    /// What was brought back, and when it was started.
    @Published private(set) var brought: CmsKeptForm?
    /// A copy touched later, on another device, that came while this one was being typed in.
    @Published private(set) var newer: CmsKeptForm?
    /// The answers last put in the form: anything else in it was entered since.
    @Published private(set) var base: Drafts?

    private(set) var signedIn = false
    private var shelf: CmsKeptFormShelf?
    private var owner: CmsKeptFormShelf.Owner?
    private var form: Form?
    private var held: CmsKeptForm?
    /// The answers as they were last kept; nil while none are.
    private var stored: Drafts?
    private var reading = true
    private var waiting: Task<Void, Never>?
    private var over = false
    /// Writes to this phone, one after another.
    private var writing: Task<Void, Never>?

    func touched(_ draft: Drafts, baseline: Drafts) -> Bool { isOn && draft != (base ?? baseline) }
    private var touched: Bool { form.map { $0.draft() != (base ?? $0.baseline()) } ?? false }
    /// Something is entered that isn't kept yet, or was taken back since it was.
    private var differs: Bool { form.map { $0.draft() != (stored ?? $0.baseline()) } ?? false }

    /// A default that came late is in the form as it was opened, not something entered.
    func settled(_ name: String, from old: CmsActionForm.Draft?, to new: CmsActionForm.Draft) {
        if base != nil, base?[name] == old { base?[name] = new }
        if stored != nil, stored?[name] == old { stored?[name] = new }
    }

    // MARK: Opening

    /// The record is in the form. This phone's copy comes back at once, then the server's when it was touched later.
    func begin(_ form: Form, shelf: CmsKeptFormShelf, copy: CmsKeptForm?, over: Bool) async {
        guard self.form == nil, let owner = await shelf.owner(), !Task.isCancelled else { return }
        (self.form, self.shelf, self.owner, signedIn, self.over) = (form, shelf, owner, owner.signedIn, over)
        isOn = true
        if over { shelf.opened() }
        defer { reading = false; if touched { changed() } }
        if let copy { bring(copy); return }
        let mine = CmsKeptForms.newest(await shelf.here(form.key, owner), .unknown, now: Date())
        if let mine {
            if !touched { bring(mine) }
            else if mine.values == entered(form) { held = mine; brought = mine } // the same form, opened the other way
            else { newer = mine }
        }
        reading = false
        let there = await shelf.there(form.key, owner)
        guard there != .unknown, self.form != nil else { return }
        guard let counts = CmsKeptForms.newest(await shelf.here(form.key, owner), there, now: Date()) else {
            // Finished, or discarded, on another device.
            if mine != nil, !touched { form.put(form.baseline(), 0); blank(); await shelf.forget(form.key, owner) }
            return
        }
        guard counts.changedAt != held?.changedAt, counts.changedAt != mine?.changedAt, case .form(let theirs) = there,
              counts.changedAt == theirs.changedAt else { return }
        if touched { newer = counts; return }
        bring(counts)
        await shelf.keep(counts, owner)
    }

    private func bring(_ copy: CmsKeptForm) {
        guard let form else { return }
        let draft = form.baseline().merging(CmsKeptForms.draft(form.inputs, values: copy.values)) { $1 }
        (held, brought, newer, base, stored) = (copy, copy, nil, draft, draft)
        form.put(draft, copy.step ?? 0)
    }

    private func blank() {
        waiting?.cancel()
        waiting = nil
        (held, brought, newer, base, stored) = (nil, nil, nil, nil, nil)
    }

    // MARK: While it is open

    /// Something was entered: it is kept after a short pause.
    func changed() {
        guard isOn, !reading, touched || differs else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.flush()
        }
    }

    /// What is waiting is kept now: the app is going out of sight, or the form is.
    func flush() {
        guard let pending = waiting, let form, let shelf, let owner else { return }
        pending.cancel()
        waiting = nil
        guard touched || differs else { return }
        if form.draft() == form.baseline() {
            // Back to how it opened: there is nothing to keep.
            guard held != nil else { return }
            blank()
            write { await shelf.drop(form.key, owner) }
            return
        }
        let copy = copy(of: form)
        (held, stored) = (copy, form.draft())
        write { await shelf.keep(copy, owner) }
    }

    private func write(_ work: @escaping () async -> Void) {
        let before = writing
        writing = Task { await before?.value; await work() }
    }

    private func leaveOut(_ form: Form) -> [String] { form.mutation.action?.form?.presets?.privateFills ?? [] }

    private func entered(_ form: Form) -> CmsKeptForms.Row {
        CmsKeptForms.keepable(form.inputs, CmsKeptForms.values(form.inputs, draft: form.draft(), than: form.opening.record == nil ? nil : form.baseline()),
                              leave: leaveOut(form))
    }

    /// The form as it stands, to keep.
    private func copy(of form: Form) -> CmsKeptForm {
        let now = CmsKeptForms.text(Date())
        let opened = CmsKeptForms.opened(form.mutation.action?.inputs ?? form.inputs, form.opening.opened, leave: leaveOut(form))
        let values = entered(form)
        var copy = CmsKeptForm(key: form.key, mutation: form.mutation.slug, title: form.title(), startedAt: held?.startedAt ?? now, changedAt: now,
                               until: CmsKeptForms.until(now, days: form.days), opened: opened.opened, values: values)
        func some(_ names: [String]) -> [String]? { names.isEmpty ? nil : names }
        copy.unseen = some(form.opening.unseen)
        copy.step = form.step() > 0 ? form.step() : nil
        copy.missing = some((held?.missing ?? []).filter { CmsKeptForms.pictures(values[$0]) == 0 })
        copy.missingOpened = some(Set(held?.missingOpened ?? []).union(opened.lost).sorted())
        copy.sentAt = held?.sentAt
        return copy
    }

    // MARK: Leaving it, and ending it

    /// What the question asked on leaving says.
    var promise: String {
        let days = form?.days ?? CmsKeptForms.days
        let long = days == 1 ? "for a day" : "for \(days) days"
        guard signedIn else { return "What you’ve entered stays on this device \(long)." }
        let stay = form.map { CmsKeptForms.pictures(entered($0)) > CmsKeptForms.pictureBytes } ?? false
        return "What you’ve entered is kept \(long), and opens on your other devices too."
            + (stay ? " Its pictures are too large to go with it: they stay on this one." : "")
    }

    func later() {
        guard let form, let shelf, let owner else { return }
        waiting?.cancel()
        waiting = nil
        let copy = copy(of: form)
        (held, base, stored) = (copy, form.draft(), form.draft())
        write { [weak self] in
            let left = await shelf.leave(copy, owner)
            guard let self, var still = self.held, still.key == left.key, let sentAt = left.sentAt else { return }
            if still.changedAt == copy.changedAt { still.changedAt = left.changedAt }
            still.sentAt = sentAt
            self.held = still
        }
    }

    /// Saved, deleted or discarded: it is over. `startAgain` leaves the form open, as it was first opened.
    func end(startAgain: Bool = false) {
        guard let form, let shelf, let owner else { return }
        blank()
        if startAgain { form.put(form.baseline(), 0) }
        write { await shelf.drop(form.key, owner) }
    }

    func takeNewer() {
        guard let newer, let shelf, let owner else { return }
        waiting?.cancel()
        waiting = nil
        bring(newer)
        write { await shelf.keep(newer, owner) }
    }

    func gone() {
        flush()
        if over { shelf?.closed(); over = false }
    }

    /// Inputs whose pictures stayed on another device, and that have none now.
    func missing(_ draft: Drafts) -> [String] {
        (brought?.missing ?? []).filter { name in
            switch draft[name] {
            case nil, .text("")?, .date(nil)?: return true
            case .list(let items, _)?: return items.isEmpty
            default: return false
            }
        }
    }
}

/// Over a form that was brought back: when it was started, and Start again.
struct CmsKeptFormLine: View {
    @ObservedObject var hold: CmsKeptFormHold
    let theme: CmsPortalTheme
    let missing: [String]
    let onStartAgain: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if let text {
            let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
            VStack(alignment: .leading, spacing: 2) {
                row {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(theme.primary).accessibilityHidden(true)
                        Text(text).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                            .cmsInspectorID("Cms.recordForm.kept.text")
                    }
                    .font(theme.font(.subheadline))
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    Button { hold.newer == nil ? onStartAgain() : hold.takeNewer() } label: {
                        Text(hold.newer == nil ? "Start again" : "Use that one")
                            .font(theme.font(.subheadline, weight: .semibold)).foregroundStyle(theme.primary)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cmsInspectorID(hold.newer == nil ? "Cms.recordForm.kept.startAgain" : "Cms.recordForm.kept.takeNewer")
                }
                if !missing.isEmpty {
                    Text("What was added to \(ListFormatter.localizedString(byJoining: missing.map { "“\($0)”" })) is too large to come with it. It is on the device you added it on.")
                        .font(theme.font(.footnote)).foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                }
            }
            .padding(.horizontal, 12)
            .background(theme.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            // Over a page's coloured masthead its words would be lost in it.
            .background(theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .cmsInspectorID("Cms.recordForm.kept")
        }
    }

    private var text: String? {
        if let newer = hold.newer { return "There’s a later copy of this, from \(Self.moment(newer.changedAt))" }
        return hold.brought.map { "Started \(Self.moment($0.startedAt))" }
    }

    /// "today at 10:15", "yesterday at 10:15", "on 3 December at 10:15".
    static func moment(_ iso: String, now: Date = Date(), calendar: Calendar = CmsCalendar.current, locale: Locale = .current) -> String {
        guard let at = CmsKeptForms.time(iso) else { return "earlier" }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = at.formatted(style.hour().minute())
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today at \(time)" }
        if days == 1 { return "yesterday at \(time)" }
        style = style.day().month(.wide)
        if !calendar.isDate(at, equalTo: now, toGranularity: .year) { style = style.year() }
        return "on \(at.formatted(style)) at \(time)"
    }
}
