import SwiftUI

/// What is on screen may be old as somebody comes back to the app, once midnight has passed with it open, or after a flight
/// to another zone. The page's queries are then read again where their rows are older than the site lets them be
/// (`cache.staleTimeMs`), as they are when a page is opened. Nothing is asked on a clock.
struct CmsReturn: Equatable {
    private(set) var left = false
    /// The day the page is drawn for.
    private(set) var today: Date
    /// The zone it is drawn in.
    private var zone: TimeZone

    init(today: Date = Date(), zone: TimeZone = .current) { (self.today, self.zone) = (today, zone) }

    enum Look: Equatable { case back, newDay }

    /// The app went away or came to the front. Only one that had left has come back: a notification pulled down hasn't.
    mutating func moved(to phase: ScenePhase, now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> Look? {
        if phase == .background { left = true }
        guard phase == .active, left else { return nil }
        left = false
        return midnight(now: now, calendar: calendar) ?? .back
    }

    /// The day may have changed, or the zone, which moves every time and some days. With the app away it waits until somebody
    /// is back.
    mutating func midnight(now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> Look? {
        guard !left, zone != calendar.timeZone || !calendar.isDate(today, inSameDayAs: now) else { return nil }
        (today, zone) = (now, calendar.timeZone)
        return .newDay
    }
}

/// On `CmsAppView`, and on a page by itself. `page`: the one on screen.
struct CmsReturnSync: ViewModifier {
    let runtime: CmsRuntime
    let page: () -> CmsPage?
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = CmsReturn()

    func body(content: Content) -> some View {
        content
            .environment(\.cmsToday, state.today)
            .onChange(of: scenePhase) { _, phase in look(state.moved(to: phase)) }
            // perf-ok: the phone itself says it is a new day, once a day; nothing here counts the time
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                look(state.midnight())
            }
            // perf-ok: the phone itself says it is in another zone, as after a flight
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in
                look(state.midnight())
            }
    }

    private func look(_ look: CmsReturn.Look?) {
        guard let look else { return }
        runtime.cameBack(to: page(), newDay: look == .newDay)
    }
}
