import ImageIO
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A file goes to the backend as a form's part; everything else about a request stays as it was.
final class CmsUploadsTests: XCTestCase {
    private func file(_ bytes: [UInt8], _ name: String, _ type: String) throws -> CmsUploads.File {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return .init(url: url, name: name, type: type)
    }

    func testABodyThatNamesAFileIsSentAsAFormWithItsBytes() throws {
        let bytes: [UInt8] = [0xFF, 0xD8, 0x00, 0x0D, 0x0A, 0x2D, 0x2D]
        let name = CmsUploads.keep(try file(bytes, "Rota \"May\".jpeg", "image/jpeg"))
        defer { CmsUploads.forget(name) }
        let form = try XCTUnwrap(CmsUploads.form(["record": .object([
            "files": .object(["0": .object(["image": .string(name)])]), "keep": .bool(true), "tags": .array([.string("a"), .number(2)])])]))
        let boundary = try XCTUnwrap(form.contentType.components(separatedBy: "boundary=").last)
        var expected = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"record[files][0][image]\"; filename=\"Rota %22May%22.jpeg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        expected.append(Data(bytes))
        for (key, value) in [("record[keep]", "true"), ("record[tags][]", "a"), ("record[tags][]", "2")] {
            expected.append(Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)".utf8))
        }
        expected.append(Data("\r\n--\(boundary)--\r\n".utf8))
        XCTAssertEqual(form.data, expected)
    }

    func testAnOrdinaryBodyIsLeftAloneAndAForgottenFileIsNotSentAsItsName() throws {
        XCTAssertNil(try CmsUploads.form(["record": .object(["notes": .string("Open early"), "file": .null])]))
        let name = CmsUploads.keep(try file([1], "a.pdf", "application/pdf"))
        CmsUploads.forget(name)
        XCTAssertThrowsError(try CmsUploads.form(["image": .string(name)]))
    }

    /// Nobody chose to send where they were with a picture of a rota.
    func testAPictureGoesAsItsPixelsAloneUpright() throws {
        func facts(_ source: CGImageSource?) -> [CFString: Any] {
            source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        }
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".heic")
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        let drawn = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(photo as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(target, drawn, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:22 09:00:00"],
        ] as [CFString: Any] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        XCTAssertNotNil(facts(CGImageSourceCreateWithURL(photo as CFURL, nil))[kCGImagePropertyGPSDictionary])

        let data = try XCTUnwrap(CmsUploads.picture(photo))
        let sent = facts(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        XCTAssertNil(sent[kCGImagePropertyGPSDictionary])
        XCTAssertNil((sent[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual([sent[kCGImagePropertyPixelWidth] as? Int, sent[kCGImagePropertyPixelHeight] as? Int], [20, 40])
        XCTAssertNil(CmsUploads.picture(try file(Array("%PDF-1.4\n%%EOF".utf8), "Payslip.pdf", "application/pdf").url))
    }

    /// What sharing or saving it from the phone's viewer calls it.
    func testAFileKeepsItsNameOnThePhoneWhenThatIsAName() {
        for (given, kept) in [("P60 2026.pdf", "P60 2026.pdf"), ("Mum’s rota – week 51.jpeg", "Mum’s rota – week 51.jpeg"), ("../../Library/x.pdf", "-..-Library-x.pdf"),
                              (".hidden", "hidden"), ("", "File"), ("/", "-"), ("a:b\nc.pdf", "a-b-c.pdf")] {
            XCTAssertEqual(CmsUploads.filename(given), kept, given)
        }
        let long = CmsUploads.filename(String(repeating: "a", count: 300) + ".pdf")
        XCTAssertEqual([long.count, long.hasSuffix(".pdf") ? 1 : 0], [104, 1])
    }

    func testAnInputSaysWhereItsRecordsFilesAre() throws {
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data("""
        { "name": "notes", "type": "string", "multiline": true, "look": "compact",
          "attachments": { "querySlug": "files", "params": { "id": "{id}" }, "add": "keep_file", "remove": "drop_file" } }
        """.utf8))
        let spec = try XCTUnwrap(input.attachments)
        XCTAssertEqual([spec.querySlug, spec.add, spec.remove], ["files", "keep_file", "drop_file"])
        // A record that has not been saved can't name itself, so its files wait.
        guard case .waiting = CmsFormSteps.optionsParams(spec.params, values: ["title": .string("New")]) else { return XCTFail("It has no id yet") }
        guard case .ready(let params) = CmsFormSteps.optionsParams(spec.params, values: ["id": .number(7)]) else { return XCTFail("It has one") }
        XCTAssertEqual(params["id"].map { CmsCards.text($0) }, "7")
    }
}
