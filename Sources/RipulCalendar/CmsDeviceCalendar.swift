import EventKit
import Foundation
import RipulCmsCore

/// Apple's calendar, for a CMS site with a form that picks events from it (`phoneCalendar` on a list input):
///
///     config.calendar = CmsDeviceCalendar()
///
/// The app says why in its Info.plist (`NSCalendarsFullAccessUsageDescription`); iOS ends one that asks without. What is
/// read stays in the form, and only the events somebody picks go on to the site.
public final class CmsDeviceCalendar: CmsCalendarSource, @unchecked Sendable {
    /// EventKit's store is for one thread at a time.
    private let turn = DispatchQueue(label: "io.ripul.calendar", qos: .userInitiated)
    private let store = EKEventStore()

    public init() {}

    public var allowed: Bool? {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return true
        case .notDetermined: return nil
        // Adding events only isn't reading them.
        default: return false
        }
    }

    public func ask() async -> Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else { return false }
        guard (try? await store.requestFullAccessToEvents()) == true else { return false }
        // What it held before it was let in is nothing.
        await withCheckedContinuation { done in turn.async { self.store.reset(); done.resume() } }
        return true
    }

    public func events(from: Date, to: Date) async -> [CmsCalendarEvent] {
        await withCheckedContinuation { answer in
            turn.async {
                let found = self.store.events(matching: self.store.predicateForEvents(withStart: from, end: to, calendars: nil))
                answer.resume(returning: found.compactMap { event in
                    guard !event.isAllDay, let start = event.startDate, let end = event.endDate, end > start, start >= from else { return nil }
                    let place = event.location.flatMap { $0.isEmpty ? nil : $0 }
                    // Every time a repeating event happens has the event's own identifier.
                    return CmsCalendarEvent(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier)|\(Int(start.timeIntervalSince1970))",
                                            title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "No title", start: start, end: end,
                                            place: place, calendar: event.calendar?.title ?? "")
                })
            }
        }
    }
}
