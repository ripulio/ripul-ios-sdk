import EventKit
import Foundation
import RipulCmsCore

/// Apple's calendar, for a CMS site with a form that picks events from it (`phoneCalendar` on a list input):
///
///     config.calendar = CmsDeviceCalendar()
///
/// The app says why in its Info.plist (`NSCalendarsFullAccessUsageDescription`); iOS ends one that asks without. What is
/// read stays in the form, and only the events somebody picks go on to the site. It also keeps the copies a site makes of
/// somebody's own things (`portalConfig.calendarCopies`), which they turn on.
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

    // MARK: Copies

    public var copies: Bool { true }

    public func places() async -> [CmsCalendarPlace] {
        guard allowed == true else { return [] }
        return await withCheckedContinuation { answer in
            turn.async {
                let first = self.store.defaultCalendarForNewEvents?.calendarIdentifier
                let found = self.store.calendars(for: .event).filter(\.allowsContentModifications).map {
                    CmsCalendarPlace(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "", isDefault: $0.calendarIdentifier == first)
                }
                answer.resume(returning: found.sorted { ($0.account, $0.title) < ($1.account, $1.title) })
            }
        }
    }

    public func make(_ changes: [CmsCalendarChange], in place: String?) async -> [String: CmsCalendarOutcome] {
        guard allowed == true, !changes.isEmpty else { return [:] }
        return await withCheckedContinuation { answer in
            turn.async {
                var out = [String: CmsCalendarOutcome]()
                // Two of the site's own that say the same are two copies.
                var taken = Set(changes.compactMap(\.event))
                for change in changes {
                    let came = self.make(change, in: place, taken: taken)
                    out[change.key] = came
                    if case .there(let event) = came { taken.insert(event) }
                }
                answer.resume(returning: out)
            }
        }
    }

    private func make(_ change: CmsCalendarChange, in place: String?, taken: Set<String>) -> CmsCalendarOutcome {
        // A calendar kept on a server may give an event another name, and then it is known by what it says.
        var there = change.event.flatMap { store.event(withIdentifier: $0) }
        if there == nil, change.event != nil, let said = change.said { there = alike(said, but: taken) }
        do {
            guard let says = change.says else {
                if let there { try store.remove(there, span: .thisEvent) }
                return .gone
            }
            // One that is there already and says the same is the copy: another phone made it, or the app before this one.
            if there == nil, change.event == nil || change.again { there = alike(says, but: taken) }
            if there == nil, change.event != nil, !change.again { return .gone }
            let event = there ?? EKEvent(eventStore: store)
            if there == nil {
                guard let to = place.flatMap({ store.calendar(withIdentifier: $0) }).flatMap({ $0.allowsContentModifications ? $0 : nil }) ?? store.defaultCalendarForNewEvents else { return .refused }
                event.calendar = to
            }
            (event.title, event.startDate, event.endDate) = (says.title, says.start, says.end)
            if !says.notes.isEmpty || change.said?.notes.isEmpty == false { event.notes = says.notes.isEmpty ? nil : says.notes }
            if !says.place.isEmpty || change.said?.place.isEmpty == false { event.location = says.place.isEmpty ? nil : says.place }
            if there == nil || event.hasChanges { try store.save(event, span: .thisEvent) }
            return event.eventIdentifier.map(CmsCalendarOutcome.there) ?? .refused
        } catch {
            store.reset()
            return .refused
        }
    }

    private func alike(_ copy: CmsCalendarCopy, but taken: Set<String>) -> EKEvent? {
        store.events(matching: store.predicateForEvents(withStart: copy.start, end: copy.end, calendars: nil)).first {
            $0.title == copy.title && $0.startDate == copy.start && $0.endDate == copy.end && !$0.isAllDay &&
                $0.calendar?.allowsContentModifications == true && !taken.contains($0.eventIdentifier ?? "")
        }
    }
}
