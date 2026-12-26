import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// What an address gives the inputs around it: a chosen place's parts, and nothing at all when it was typed by hand.
final class CmsAddressFieldTests: XCTestCase {
    func testAChosenPlaceFillsTheInputsItIsAskedTo() throws {
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"{"name":"where","type":"string","address":{"fills":{"lat":"latitude","lng":"longitude","code":"postcode"}}}"#.utf8))
        let shop = CmsAddress(words: "Corner Shop, 12 High Street, London", parts: ["latitude": "51.500000", "longitude": "-0.120000", "city": "London"])
        XCTAssertEqual(CmsAddress.values(input.address?.fills, of: shop), ["lat": "51.500000", "lng": "-0.120000", "code": ""], "a part it hasn't is blank")
        XCTAssertEqual(CmsAddress.values(input.address?.fills, of: nil), ["lat": "", "lng": "", "code": ""], "typed by hand: nobody has said where it is")
        XCTAssertEqual(CmsAddress.values(nil, of: shop), [:])
    }

    /// An invoice's address, a field for each part: what somebody typed there is theirs.
    func testFieldsThePersonCanSeeAreLeftToThem() throws {
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"""
            [{"name":"line1","type":"string","address":{"fills":{"line1":"line1","city":"city","postcode":"postcode","lat":"latitude"}}},
             {"name":"city","type":"string"},{"name":"postcode","type":"string"},{"name":"lat","type":"float","hidden":true}]
            """#.utf8))
        let shop = CmsAddress(words: "Corner Shop, 12 High Street, London", parts: ["line1": "12 High Street", "city": "London", "latitude": "51.500000"])
        XCTAssertEqual(CmsAddress.changes(of: inputs[0], among: inputs, to: shop), ["line1": "12 High Street", "city": "London", "lat": "51.500000"],
                       "the street alone, and no blank for the postcode it hasn't")
        XCTAssertEqual(CmsAddress.changes(of: inputs[0], among: inputs, to: nil), ["lat": ""], "typed by hand: only where it was no longer holds")
        XCTAssertEqual(CmsAddress.changes(of: inputs[0], among: inputs, to: CmsAddress(words: "Lewisham"))["line1"], "Lewisham")
    }

    /// The parts go to the server as numbers, and as nothing when there are none.
    func testItsPositionIsSentAsNumbers() throws {
        let inputs = [CmsActionInputDef(name: "where", type: "string"), CmsActionInputDef(name: "lat", type: "float")]
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: ["where": .text("Corner Shop"), "lat": .text("51.500000")]).values["lat"], .number(51.5))
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: ["where": .text("Corner Shop"), "lat": .text("")]).values["lat"], .null)
    }
}
