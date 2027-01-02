import XCTest
import ImageIO
import UniformTypeIdentifiers
import RipulCmsCore
@testable import RipulCmsUI
import RipulTestSupport

/// A file, a photo or a signature as a form's answer, on the cases the website is held to (cmsFileAnswer.test.ts,
/// cmsSignature.test.ts).
final class CmsFileAnswerTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        return try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed]))
    }

    private func table() throws -> [String: Any] { try RepositoryFixtures.sharedTable("cmsFileAnswer.cases.json", from: #filePath) }

    private func rows(_ key: String) throws -> [[String: Any]] { try XCTUnwrap(try table()[key] as? [[String: Any]]) }

    func testAnAnswerIsReadBack() throws {
        for c in try rows("read") {
            let name = c["name"] as! String, found = CmsFileAnswer(try json(c["raw"]))
            // Written out again it is the same fields, in the same shape.
            XCTAssertEqual(try found.map { try JSONDecoder().decode(CmsJSON.self, from: Data($0.saved.utf8)) }, try json(c["expect"]), name)
        }
        for c in try XCTUnwrap(table()["sizes"] as? [[Any]]) { XCTAssertEqual(CmsFileAnswer.words(forSize: c[0] as! Int), c[1] as? String) }
    }

    func testWhereAPictureIs() throws {
        for c in try rows("drawn") { XCTAssertEqual(CmsPictureAddress.address(try json(c["raw"])), c["expect"] as? String, c["name"] as! String) }
        for c in try rows("kept") {
            let found = CmsPictureAddress.stored(c["address"] as! String), want = c["expect"] as? [String: String]
            XCTAssertEqual(found?.store, want?["store"])
            XCTAssertEqual(found?.fileId, want?["fileId"])
        }
        // A photo with its bytes, as a form writes one: read without its megabyte being taken apart, and the same.
        let bytes = "data:image/jpeg;base64," + String(repeating: "AAAA", count: 4000)
        let saved = CmsFileAnswer(.object(["name": .string("Roof \"1\".jpg"), "mimeType": .string("image/jpeg"), "size": .number(12_000), "dataUrl": .string(bytes)]))?.saved
        XCTAssertEqual(CmsPictureAddress.address(.string(try XCTUnwrap(saved))), bytes)
        XCTAssertEqual(CmsPictureAddress.address(.string(try XCTUnwrap(saved).replacingOccurrences(of: "image/jpeg", with: "video/mp4"))), "")
        XCTAssertEqual(CmsCalendarDecorations.picture(at: "cms-file://photos/f_1")?.isStored, true)
        XCTAssertNil(CmsCalendarDecorations.picture(at: "Roof.jpg"))
    }

    func testWhichFilesAreTaken() throws {
        for c in try rows("refused") {
            let file = c["file"] as! [String: Any]
            XCTAssertEqual(CmsFileAnswer.refusal(name: file["name"] as! String, size: file["size"] as! Int, type: file["type"] as! String,
                                                 maxSizeMb: c["maxSizeMb"] as? Double, accept: c["accept"] as? String), c["expect"] as? String, c["name"] as! String)
        }
        XCTAssertEqual(CmsFileAnswer.kinds(accept: nil, picture: true), [.image])
        XCTAssertEqual(CmsFileAnswer.kinds(accept: nil, picture: false), [.item])
        XCTAssertEqual(CmsFileAnswer.kinds(accept: "image/*, .pdf,text/plain", picture: false), [.image, .pdf, .plainText])
        XCTAssertEqual(CmsFileAnswer.kinds(accept: ".pdf,*/*", picture: false), [.item], "one that means anything")
    }

    func testWhatAPictureIsSentAs() throws {
        for c in try rows("pictures") {
            let size = c["size"] as! [Int], want = c["expect"] as? [String: Any]
            let found = CmsFileAnswer.picture(type: c["type"] as! String, width: size[0], height: size[1], most: c["most"] as! Int)
            XCTAssertEqual(found, want.map { .init(type: $0["type"] as! String, width: $0["width"] as! Int, height: $0["height"] as! Int) }, c["name"] as! String)
        }
        for c in try XCTUnwrap(table()["names"] as? [[String]]) { XCTAssertEqual(CmsFileAnswer.pictureName(c[0], type: c[1]), c[2]) }
    }

    private func photo(_ type: UTType, width: Int, height: Int, about: [CFString: Any] = [:], seeThrough: Bool = false) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: (seeThrough ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        if !seeThrough { context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension!)
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), about as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAPhotoGoesAsItsPixelsAlone() async throws {
        let place: [CFString: Any] = [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W"]
        // Held upright: the sensor's picture is on its side.
        let url = try photo(.jpeg, width: 2000, height: 1000, about: [kCGImagePropertyGPSDictionary: place, kCGImagePropertyOrientation: 6,
                                                                       kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam"]])
        var input = CmsActionInputDef(name: "photo", type: "image")
        input.maxDimension = 500
        let answer = try await CmsFileAnswer.chosen(url, name: "IMG_1.jpeg", type: "image/jpeg", asPicture: true, input: input)
        let data = try XCTUnwrap(answer.data)
        XCTAssertEqual([answer.name, answer.mimeType], ["IMG_1.jpeg", "image/jpeg"])
        XCTAssertEqual(answer.size, data.count)
        XCTAssertEqual(CmsFileAnswer.bytes(inDataURL: try XCTUnwrap(answer.dataUrl)), data.count)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let about = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNil(about[kCGImagePropertyGPSDictionary], "never where it was taken")
        XCTAssertNil((about[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake])
        XCTAssertEqual([about[kCGImagePropertyPixelWidth] as? Int, about[kCGImagePropertyPixelHeight] as? Int], [250, 500], "the right way up")
    }

    func testSeeThroughPartsAreWhiteInAJPEG() async throws {
        let url = try photo(.png, width: 40, height: 40, seeThrough: true)
        var input = CmsActionInputDef(name: "logo", type: "image")
        let small = try await CmsFileAnswer.chosen(url, name: "logo.png", type: "image/png", asPicture: true, input: input)
        XCTAssertEqual(small.mimeType, "image/png")
        input.maxDimension = 20
        let answer = try await CmsFileAnswer.chosen(url, name: "logo.png", type: "image/png", asPicture: true, input: input)
        XCTAssertEqual([answer.name, answer.mimeType], ["logo.jpg", "image/jpeg"])
        let image = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(answer.data) as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
            .draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(pixel[0], 240)
    }

    func testAFileIsRefusedInWords() async throws {
        let url = try photo(.png, width: 10, height: 10)
        var input = CmsActionInputDef(name: "plan", type: "file")
        input.accept = ".pdf"
        do { _ = try await CmsFileAnswer.chosen(url, name: "plan.png", type: "image/png", asPicture: false, input: input); XCTFail("taken") } catch {
            XCTAssertEqual(error.localizedDescription, "\"plan.png\" does not match the accepted file types (.pdf).")
        }
    }

    /// A form's own way with one: as text, whole, and only when there is one.
    func testAFormKeepsAndSendsTheAnswerAsItIs() throws {
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"[{"name":"photo","type":"image","required":true,"accept":"image/*","maxSizeMb":5,"maxDimension":800,"capture":"environment"},{"name":"plan","type":"file"}]"#.utf8))
        XCTAssertEqual(inputs.map { CmsActionForm.control(for: $0) }, [.file, .file])
        XCTAssertEqual([inputs[0].accept, inputs[0].capture], ["image/*", "environment"])
        XCTAssertEqual([inputs[0].maxSizeMb, inputs[0].maxDimension], [5, 800])
        var draft = CmsActionForm.initialDraft(inputs)
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: draft).missing, ["photo"])
        let saved = #"{"name":"Roof / north.jpg","mimeType":"image/jpeg","size":3,"dataUrl":"data:image/jpeg;base64,AAAA"}"#
        XCTAssertEqual(CmsFileAnswer(.string(saved))?.saved, saved, "byte for byte what the website writes")
        draft["photo"] = .preserved(.string(saved))
        let check = CmsActionForm.validate(inputs, draft: draft)
        XCTAssertTrue(check.ready)
        XCTAssertEqual(check.values, ["photo": .string(saved), "plan": .null])
        XCTAssertEqual(CmsActionForm.typedParams(inputs, values: check.values)["photo"], .object(["type": .string("string"), "value": .string(saved)]))
        // From a record, as text or as an object.
        let object = try JSONDecoder().decode(CmsJSON.self, from: Data(saved.utf8))
        for raw in [CmsJSON.string(saved), object] { XCTAssertEqual(CmsActionForm.draft(inputs, values: ["photo": raw])["photo"], .preserved(.string(saved))) }
        XCTAssertEqual(CmsActionForm.draft(inputs, values: ["photo": .string("")])["photo"], .text(""))
    }

    /// With `attachments` the files are kept with the record by an action of their own: the field is there to add them, and the save says nothing of it.
    func testFilesKeptWithTheRecordAreNoAnswer() throws {
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"""
        [{ "name": "amount", "type": "float", "required": true },
         { "name": "receipts", "type": "file", "label": "Receipts", "required": true,
           "attachments": { "querySlug": "receipt_files", "params": { "id": "{id}" }, "add": "receipt_add", "remove": "receipt_remove" } },
         { "name": "notes", "type": "string", "multiline": true,
           "attachments": { "querySlug": "receipt_files", "params": { "id": "{id}" }, "add": "receipt_add", "remove": "receipt_remove" } },
         { "name": "one", "type": "file" }]
        """#.utf8))
        XCTAssertEqual(inputs.map(\.keepsFiles), [false, true, false, false])
        var draft = CmsActionForm.initialDraft(inputs)
        draft["amount"] = .text("12.50")
        draft["receipts"] = .preserved(.string("left from before"))
        let check = CmsActionForm.validate(inputs, draft: draft)
        XCTAssertTrue(check.ready)
        XCTAssertNil(check.values["receipts"])
        XCTAssertEqual(check.values["amount"], .number(12.5))
    }

    func testASignatureIsCutToItsInk() throws {
        let data = try Data(contentsOf: RepositoryFixtures.sharedTypes("cmsSignature.cases.json", from: #filePath))
        for c in try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]]) {
            func box(_ of: [String: Any]) -> CGRect { CGRect(x: of["x"] as! Double, y: of["y"] as! Double, width: of["width"] as! Double, height: of["height"] as! Double) }
            let found = CmsSignature.picture(ink: box(c["ink"] as! [String: Any])), want = c["expect"] as? [String: Any], name = c["name"] as! String
            XCTAssertEqual(found?.part, want.map(box), name)
            XCTAssertEqual(found?.pixels, want.map { CGSize(width: $0["pixelWidth"] as! Double, height: $0["pixelHeight"] as! Double) }, name)
        }
        XCTAssertFalse(CmsSignature.isSigned(CGRect(x: 5, y: 5, width: 6, height: 6)), "a tap")
        XCTAssertFalse(CmsSignature.isSigned(.null))
        XCTAssertTrue(CmsSignature.isSigned(CGRect(x: 5, y: 5, width: 60, height: 20)))
    }
}
