import CoreImage
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// The `qrCode` node and `open: { share }`, as the web has them (cmsPrimitives.test.ts, CardView.tsx).
final class CmsShareAndQRCodeTests: XCTestCase {
    private func json(_ any: Any) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: .fragmentsAllowed))
    }

    // MARK: The code

    func testTheNodeIsResolvedAsOnTheWeb() throws {
        func node(_ tree: [String: Any], row: [String: CmsJSON]? = ["code": .string("ABC123")]) throws -> CmsPrimitive? {
            CmsPrimitives.resolve(try json(tree), row: row).root
        }
        let full = try XCTUnwrap(node(["kind": "qrCode", "value": "https://example.invalid/join/{code}", "size": 180, "level": "H", "quietZone": 3]))
        XCTAssertEqual(full.qrCode, .init(value: "https://example.invalid/join/ABC123", level: "H", quietZone: 3))
        XCTAssertEqual(full.width, .points(180))
        XCTAssertEqual(full.color, .role(.text))
        XCTAssertEqual(full.bgColor, .role(.paper))
        let plain = try XCTUnwrap(node(["kind": "qrCode", "column": "code", "size": 9000, "level": "Z", "quietZone": 99]))
        XCTAssertEqual(plain.qrCode, .init(value: "ABC123", level: "M", quietZone: 8))
        XCTAssertEqual(plain.size, 512)
        // With nothing to hold there is no code, rather than one that says nothing.
        XCTAssertNil(try node(["kind": "qrCode", "column": "missing"]))
        XCTAssertNil(try node(["kind": "qrCode", "value": "{missing}"]))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.qrCode"))
    }

    /// The code drawn is read back, as a camera would: a picture that only looks like one passes every other check.
    func testTheCodeDrawnCanBeRead() async throws {
        let link = "https://example.invalid/46ht?deep_link_value=Profile&deep_link_sub2=0a1b2c3d4e&c=Refer%20a%20friend&af_channel=ios_profile_share"
        for level in ["L", "M", "Q", "H"] {
            let code = CmsPrimitive.QRCode(value: link, level: level, quietZone: 2)
            let made = await CmsQRCode.picture(code)
            let picture = try XCTUnwrap(made)
            XCTAssertEqual(picture.width, picture.height)
            XCTAssertNotNil(CmsQRCode.kept(code))
            // Dark on light, each module eight pixels.
            let side = picture.width * 8
            let page = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            page.setFillColor(gray: 1, alpha: 1)
            page.fill(CGRect(x: 0, y: 0, width: side, height: side))
            page.interpolationQuality = .none
            page.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            let reader = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
            let read = reader.features(in: CIImage(cgImage: try XCTUnwrap(page.makeImage()))).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            XCTAssertEqual(read, [link], level)
        }
    }

    func testTheClearModulesRoundIt() async throws {
        let modules = try XCTUnwrap(CmsQRCode.modules("acme", level: "M"))
        XCTAssertEqual(modules.count, 21)
        XCTAssertTrue(modules.allSatisfy { $0.count == 21 })
        for quietZone in [0, 4] {
            let picture = await CmsQRCode.picture(.init(value: "acme", level: "M", quietZone: quietZone))
            XCTAssertEqual(picture?.width, 21 + quietZone * 2)
        }
    }

    // MARK: Sharing

    func testAShareIsFilledFromTheRow() throws {
        let row = ["link": "https://example.invalid/join/1", "name": "Sam"]
        func filled(_ share: [String: Any]) throws -> CmsShare? {
            guard case .openShare(let share)? = CmsCardAction(try json(["open": ["share": share]])) else { return nil }
            return share.filled { template in row.reduce(template) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) } }
        }
        let both = try filled(["title": "Join {name}", "text": "Come and join us.", "url": "{link}"])
        XCTAssertEqual(both, CmsShare(title: "Join Sam", text: "Come and join us.", url: "https://example.invalid/join/1"))
        XCTAssertEqual(both?.message, "Come and join us.\nhttps://example.invalid/join/1")
        XCTAssertEqual(try filled(["url": "{link}"])?.message, "https://example.invalid/join/1")
        // Only a web address is a link, and a share of nothing opens nothing.
        XCTAssertEqual(try filled(["text": "Hello", "url": "javascript:alert(1)"]), CmsShare(text: "Hello"))
        XCTAssertNil(try filled(["text": " ", "url": "ftp://example.invalid"]))
        XCTAssertNil(CmsCardAction(try json(["open": ["share": [String: Any]()]])))
    }
}
