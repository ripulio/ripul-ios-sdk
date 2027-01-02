import XCTest
@testable import RipulCmsCore
@testable import RipulCmsUI

/// A time as the phone writes it: of twenty-four hours, or of twelve where somebody has its clock so.
final class CmsClockTests: XCTestCase {
    func testAPatternHasTwelveHoursOnAPhoneThatDoes() {
        let twelve = ["HH:mm": "h:mm a", "EEE d MMM, HH:mm": "EEE d MMM, h:mm a", "H:mm": "h:mm a", "HH:mm:ss": "h:mm:ss a", "d MMM yyyy": "d MMM yyyy",
                      "HH:mm - 'HH:mm'": "h:mm a - 'HH:mm'", "\"at\" HH:mm": "\"at\" h:mm a"]
        for (pattern, want) in twelve {
            XCTAssertEqual(CmsClock.pattern(pattern, twelve: true), want)
            XCTAssertEqual(CmsClock.pattern(pattern, twelve: false), pattern)
        }
    }

    func testAnHourAndAMinute() {
        let said = [(0, 5, "12:05 am"), (9, 0, "9:00 am"), (12, 0, "12:00 pm"), (13, 45, "1:45 pm"), (23, 59, "11:59 pm")]
        for (hour, minute, want) in said { XCTAssertEqual(CmsClock.time(hour: hour, minute: minute, twelve: true), want) }
        XCTAssertEqual(CmsClock.time(hour: 9, minute: 5, twelve: false), "09:05")
        let quarterToTwo = CmsCalendar.current.date(bySettingHour: 13, minute: 45, second: 0, of: Date())!
        XCTAssertEqual([true, false].map { CmsClock.time(quarterToTwo, twelve: $0) }, ["1:45 pm", "13:45"])
    }

    /// What a list's query has written out, in a slot that says `clock`.
    func testTimesInWordsAreRewritten() {
        let said = [
            "13:45 – 13:50": "1:45 – 1:50pm",
            "8:00 – 12:00": "8:00am – 12:00pm",
            "08:00 - 11:30": "8:00 - 11:30am",
            "20:43 – 0:35 +1": "8:43pm – 12:35am +1",
            "9:00 – 10:00 +1": "9:00am – 10:00am +1",
            "22 Dec · 08:00 – 12:00": "22 Dec · 8:00am – 12:00pm",
            "Starts 09:00": "Starts 9:00am",
            "Wed 6 Jan, 14:00 – 15:00, then 18:30": "Wed 6 Jan, 2:00 – 3:00pm, then 6:30pm",
        ]
        for (text, want) in said {
            XCTAssertEqual(CmsClock.words(text, twelve: true), want)
            XCTAssertEqual(CmsClock.words(text, twelve: false), text)
        }
        // A length of time, a moment written out for a machine, and a time that says am or pm already are not times of day to rewrite.
        for text in ["7h 30m", "1:02:03", "2026-12-22T08:00:00", "8:15pm – 6am", "25:10", "No break"] { XCTAssertEqual(CmsClock.words(text, twelve: true), text) }
    }

    func testTheClockFormatLeavesWhatIsNotATime() {
        XCTAssertEqual(CmsFormatValue.apply("5 days ago", pattern: "clock"), "5 days ago")
        XCTAssertEqual(CmsFormatValue.apply("2026-12-22T08:05:00", pattern: "clock"), CmsClock.words("08:05"))
        XCTAssertEqual(CmsFormText.show(number: nil, text: "22 Dec · 08:00 – 12:00", format: "clock"), CmsClock.words("22 Dec · 08:00 – 12:00"))
        XCTAssertEqual(CmsFormText.show(number: nil, text: "5 mins", format: nil), "5 mins")
    }
}
