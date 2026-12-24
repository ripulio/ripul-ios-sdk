import XCTest
@testable import RipulAgent

/// What an address gives the inputs around it: a chosen place's parts, and nothing at all when it was typed by hand.
final class CmsAddressFieldTests: XCTestCase {
    func testAChosenPlaceFillsTheInputsItIsAskedTo() throws {
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"{"name":"where","type":"string","address":{"fills":{"lat":"latitude","lng":"longitude","code":"postcode"}}}"#.utf8))
        let shop = CmsAddress(words: "Corner Shop, 12 High Street, London", parts: ["latitude": "51.500000", "longitude": "-0.120000", "city": "London"])
        XCTAssertEqual(CmsAddress.values(input.address?.fills, of: shop), ["lat": "51.500000", "lng": "-0.120000", "code": ""], "a part it hasn't is blank")
        XCTAssertEqual(CmsAddress.values(input.address?.fills, of: nil), ["lat": "", "lng": "", "code": ""], "typed by hand: nobody has said where it is")
        XCTAssertEqual(CmsAddress.values(nil, of: shop), [:])
    }

    /// The parts go to the server as numbers, and as nothing when there are none.
    func testItsPositionIsSentAsNumbers() throws {
        let inputs = [CmsActionInputDef(name: "where", type: "string"), CmsActionInputDef(name: "lat", type: "float")]
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: ["where": .text("Corner Shop"), "lat": .text("51.500000")]).values["lat"], .number(51.5))
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: ["where": .text("Corner Shop"), "lat": .text("")]).values["lat"], .null)
    }
}
