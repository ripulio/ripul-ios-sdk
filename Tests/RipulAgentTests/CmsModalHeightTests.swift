import SwiftUI
import XCTest
@testable import RipulCmsUI

/// A modal's sheet on a phone stood at half the screen whatever was in it, so four short lines had as much empty paper under them.
final class CmsModalHeightTests: XCTestCase {
    func testASheetIsAsTallAsWhatIsInIt() {
        XCTAssertEqual(CmsModalHeight.detents(content: 251.2, screen: 874), [.height(252)])
    }

    func testOneWithMoreThanHalfTheScreenInItIsPulledUp() {
        XCTAssertEqual(CmsModalHeight.detents(content: 437, screen: 874), [.medium, .large])
        XCTAssertEqual(CmsModalHeight.detents(content: 2_000, screen: 874), [.medium, .large])
    }

    func testBeforeItIsMeasuredItStandsAsItDid() {
        XCTAssertEqual(CmsModalHeight.detents(content: 0, screen: 874), [.medium, .large])
    }
}
