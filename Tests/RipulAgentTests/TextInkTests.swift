#if os(iOS)
import CoreText
import UIKit
import XCTest
@testable import RipulAgentCore

/// `TextInk.measure` keeps each role's font: the same ink as measuring in a freshly made font,
/// and a call costs a dictionary look-up, not a font. Run by `Tests/DrawnTextHarness/run.sh`.
final class TextInkTests: XCTestCase {
    @MainActor
    func testTheCachedFontMeasuresAsAFreshOne() {
        let base = UIFont.ripul(.caption2) as CTFont
        let descriptor = CTFontDescriptorCreateCopyWithFeature(
            CTFontCopyFontDescriptor(base),
            NSNumber(value: kNumberSpacingType) as CFNumber,
            NSNumber(value: kMonospacedNumbersSelector) as CFNumber)
        let fresh = CTFontCreateCopyWithAttributes(base, 0, nil, descriptor)
        for label in ["1s", "12s", "59s", "3m", "11h", "2d"] {
            XCTAssertEqual(TextInk.measure(label, role: .caption2, monospacedDigits: true),
                           TextInk.measure(label, in: fresh), label)
        }
    }

    @MainActor
    func testPrintTheCostOfAMeasure() {
        _ = TextInk.measure("1s", role: .caption2, monospacedDigits: true)
        let started = CACurrentMediaTime()
        for index in 0..<5_000 { _ = TextInk.measure("\(index % 60)s", role: .caption2, monospacedDigits: true) }
        let ms = (CACurrentMediaTime() - started) * 1000
        print(String(format: "[TEXTINK] 5,000 measures of ticking labels: %.2f ms (%.2f µs each)", ms, ms / 5))
    }
}
#endif
