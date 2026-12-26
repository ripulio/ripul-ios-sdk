import XCTest
@testable import RipulAgent
@testable import RipulCmsCore

/// A phone may count its years by another calendar; a site's pages don't.
final class CmsCalendarTests: XCTestCase {
    private let boxingDay = Date(timeIntervalSince1970: 1_798_286_400) // 26 December 2026, noon in London

    func testAPhoneOnAnotherCalendarKeepsItsOwnWeekAndZone() {
        for identifier in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .persian] {
            var own = Calendar(identifier: identifier)
            own.timeZone = TimeZone(identifier: "Asia/Bangkok")!
            own.firstWeekday = 7
            own.locale = Locale(identifier: "en_TH")
            XCTAssertNotEqual(own.component(.year, from: boxingDay), 2026)
            let page = CmsCalendar.gregorian(own)
            XCTAssertEqual(page.dateComponents([.year, .month, .day], from: boxingDay),
                           DateComponents(year: 2026, month: 12, day: 26), "\(identifier)")
            XCTAssertEqual(page.firstWeekday, 7)
            XCTAssertEqual(page.timeZone, own.timeZone)
            XCTAssertEqual(page.locale, own.locale)
        }
    }

    func testAGregorianPhoneKeepsItsCalendarAsItIs() {
        var own = Calendar(identifier: .gregorian)
        own.firstWeekday = 2
        own.minimumDaysInFirstWeek = 4
        XCTAssertEqual(CmsCalendar.gregorian(own), own)
    }

    func testADayIsWrittenForAServerInAnyCalendar() {
        XCTAssertEqual(CmsDatePredicate.date(fromIso: "2026-12-26").map(CmsDatePredicate.iso), "2026-12-26")
        XCTAssertEqual(CmsCalendar.style.calendar.identifier, .gregorian)
        XCTAssertEqual(CmsCalendar.style(date: .abbreviated, time: .omitted).calendar.identifier, .gregorian)
    }
}
