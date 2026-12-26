import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// Computed values that use one another are on the stack all at once, and a background thread has half a megabyte of it. On
/// 24 December 2026 a form with seven of them, one inside another at 43 KB each, ended an app as somebody opened it.
final class CmsFormStackTests: XCTestCase {
    private static func here() -> UInt {
        var mark = 0
        return withUnsafePointer(to: &mark) { UInt(bitPattern: $0) }
    }

    func testAValueInsideAnotherTakesLittleRoom() throws {
        let deep = 10
        func decoded<T: Decodable>(_ text: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(text.utf8)) }
        let job: CmsActionInputDef = try decoded(#"{"name":"job","type":"string","optionsQuery":{"querySlug":"jobs","valueColumn":"id","labelColumn":"name"}}"#)
        let computed: [CmsComputedDef] = try (0..<deep).map { i in
            let expr = i == 0 ? "coalesce(job.rate, 0)" : "if(v\(i - 1) >= 0, round(v\(i - 1) * 1 + 1, 2), 0)"
            return try decoded("{\"name\":\"v\(i)\",\"expr\":\"\(expr)\"}")
        }
        var deepest = UInt.max
        let values = CmsFormValues(inputs: [job], computed: computed, draft: ["job": .text("7")], chosenRow: { _ in
            deepest = min(deepest, Self.here())
            return ["rate": .number(2)]
        })
        let top = Self.here()
        XCTAssertEqual(values.value("v\(deep - 1)").number, Double(2 + deep - 1))
        let each = Int(top - deepest) / deep
        XCTAssertLessThan(each, 16_384, """
            one inside another took \(each) bytes of stack each time, in this build. An input is \(MemoryLayout<CmsActionInputDef>.size) \
            bytes: hold a large setting that few inputs have as `CmsHeld`, as `CmsTimeRanges` does
            """)
    }
}
