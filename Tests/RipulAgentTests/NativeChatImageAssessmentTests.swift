import CoreGraphics
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine

final class NativeChatImageAssessmentTests: XCTestCase {

    // MARK: - Inline Layout Metrics

    func testResolvedModeAutoAdaptsByCountAspectAndWidth() {
        let portrait = CGSize(width: 1320, height: 2868)
        let landscape = CGSize(width: 2560, height: 1440)
        let square = CGSize(width: 1000, height: 1000)

        // Single image always uses list (proportional full-width fit, no switcher)
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [portrait], containerWidth: 360),
            .list
        )

        // Two portrait phone screenshots on phone width -> 2-up side-by-side grid
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [portrait, portrait], containerWidth: 360),
            .grid
        )

        // Two square cards on phone width -> 2-up side-by-side grid
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [square, square], containerWidth: 360),
            .grid
        )

        // Two wide desktop screenshots on narrow phone -> peeking horizontal carousel
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [landscape, landscape], containerWidth: 360),
            .carousel
        )

        // Two wide desktop screenshots on wide screen (iPad / unfolded / Mac) -> 2-up grid
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [landscape, landscape], containerWidth: 560),
            .grid
        )

        // 3+ images on narrow phone -> carousel; on wide screen -> grid
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [portrait, portrait, portrait], containerWidth: 360),
            .carousel
        )
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .auto, sizes: [portrait, portrait, portrait], containerWidth: 560),
            .grid
        )

        // Explicit user overrides always win for 2+ images
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .list, sizes: [portrait, portrait], containerWidth: 360),
            .list
        )
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .carousel, sizes: [portrait, portrait], containerWidth: 600),
            .carousel
        )
        XCTAssertEqual(
            NativeChatImageLayoutMetrics.resolvedMode(preference: .grid, sizes: [landscape, landscape], containerWidth: 360),
            .grid
        )
    }

    func testGridRowSizesPreserveAspectRatioAndStayWithinWidth() {
        let portrait = CGSize(width: 900, height: 1800) // 0.5
        let sizes = NativeChatImageLayoutMetrics.gridRowSizes(
            naturalSizes: [portrait, portrait],
            containerWidth: 360,
            spacing: 8
        )
        XCTAssertEqual(sizes.count, 2)
        XCTAssertEqual(sizes[0].height, sizes[1].height, accuracy: 1)
        XCTAssertLessThanOrEqual(sizes[0].width + sizes[1].width + 8, 361)
        XCTAssertEqual(sizes[0].width / sizes[0].height, 0.5, accuracy: 0.03)
        XCTAssertLessThanOrEqual(sizes[0].height, NativeChatImageLayoutMetrics.gridMaxRowHeight)
    }

    func testCarouselCardSizeLeavesTrailingPeek() {
        let landscape = CGSize(width: 1920, height: 1080)
        let card = NativeChatImageLayoutMetrics.carouselCardSize(
            natural: landscape,
            containerWidth: 360,
            count: 2
        )
        // Must leave visible room on the trailing edge so the next card peeks in.
        XCTAssertLessThan(card.width, 360 - 30)
        XCTAssertGreaterThan(card.width, 260)
    }

    // MARK: - Pixel Diff, Eyedropper & Markup Engine

    private func makeSolidCGImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, rightHalf: (UInt8, UInt8, UInt8)? = nil) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let color = (rightHalf != nil && x >= width / 2) ? rightHalf! : (r, g, b)
                bytes[offset] = color.0
                bytes[offset + 1] = color.1
                bytes[offset + 2] = color.2
                bytes[offset + 3] = 255
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    func testPixelDiffDetectsIdenticalAndHalfChangedImages() {
        let solidA = makeSolidCGImage(width: 100, height: 100, r: 40, g: 80, b: 120)
        let solidB = makeSolidCGImage(width: 100, height: 100, r: 40, g: 80, b: 120)
        let identical = NativeChatImageToolsEngine.computePixelDiff(imageA: solidA, imageB: solidB, gain: 3.0)
        XCTAssertNotNil(identical)
        XCTAssertEqual(identical!.changedPercent, 0.0, accuracy: 0.001)

        let halfChanged = makeSolidCGImage(width: 100, height: 100, r: 40, g: 80, b: 120, rightHalf: (240, 20, 40))
        let diff = NativeChatImageToolsEngine.computePixelDiff(imageA: solidA, imageB: halfChanged, gain: 3.0)
        XCTAssertNotNil(diff)
        XCTAssertEqual(diff!.changedPercent, 50.0, accuracy: 0.5)
        XCTAssertEqual(diff!.cgImage.width, 100)
        XCTAssertEqual(diff!.cgImage.height, 100)
    }

    func testSamplePixelReturnsExactHexAndCoordinates() {
        let split = makeSolidCGImage(width: 100, height: 80, r: 16, g: 128, b: 240, rightHalf: (255, 64, 32))
        let leftSample = NativeChatImageToolsEngine.samplePixel(in: split, normalizedPoint: CGPoint(x: 0.2, y: 0.5))
        XCTAssertNotNil(leftSample)
        XCTAssertEqual(leftSample?.hex, "#1080F0")
        XCTAssertEqual(leftSample?.pixelX, 20)
        XCTAssertEqual(leftSample?.pixelY, 40)

        let rightSample = NativeChatImageToolsEngine.samplePixel(in: split, normalizedPoint: CGPoint(x: 0.8, y: 0.25))
        XCTAssertNotNil(rightSample)
        XCTAssertEqual(rightSample?.hex, "#FF4020")
    }

    func testRenderMarkedUpImageDrawsAnnotationsAndPreservesSize() {
        let baseCG = makeSolidCGImage(width: 400, height: 300, r: 30, g: 40, b: 50)
        let basePlatform = NativeChatImageToolsEngine.platformImage(from: baseCG)
        let elements: [NativeChatMarkupElement] = [
            NativeChatMarkupElement(tool: .pen, ink: .red, points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.4, y: 0.2)]),
            NativeChatMarkupElement(tool: .arrow, ink: .amber, points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.6, y: 0.5)]),
            NativeChatMarkupElement(tool: .box, ink: .cyan, points: [CGPoint(x: 0.5, y: 0.1), CGPoint(x: 0.9, y: 0.4)]),
            NativeChatMarkupElement(tool: .pin, ink: .green, points: [CGPoint(x: 0.75, y: 0.75)], pinNumber: 1),
        ]

        let rendered = NativeChatImageToolsEngine.renderMarkedUpImage(base: basePlatform, elements: elements)
        XCTAssertNotNil(rendered)
        let renderedCG = rendered.flatMap(NativeChatImageToolsEngine.uprightCGImage)
        XCTAssertEqual(renderedCG?.width, 400)
        XCTAssertEqual(renderedCG?.height, 300)

        // Verify annotations visibly painted pixels onto the output bitmap.
        if let renderedCG {
            let diff = NativeChatImageToolsEngine.computePixelDiff(imageA: baseCG, imageB: renderedCG, gain: 3.0)
            XCTAssertNotNil(diff)
            XCTAssertGreaterThan(diff?.changedPercent ?? 0, 1.0)
        }
    }

    func testReticleDragPlacesOnFirstTouchThenMovesRelativelyWithoutSnapping() {
        var drag = NativeChatReticleDragState()
        let rect = CGRect(x: 20, y: 100, width: 200, height: 400)

        // Initial touch brings the reticle directly under the finger.
        let p0 = drag.handleDragChanged(location: CGPoint(x: 120, y: 200), in: rect)
        XCTAssertTrue(drag.hasPlaced)
        XCTAssertEqual(p0.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(p0.y, 0.25, accuracy: 0.001)

        // Continuing to drag tracks 1:1 with the finger.
        let p1 = drag.handleDragChanged(location: CGPoint(x: 140, y: 240), in: rect)
        XCTAssertEqual(p1.x, 0.6, accuracy: 0.001)
        XCTAssertEqual(p1.y, 0.35, accuracy: 0.001)

        // Lift finger, move elsewhere on screen (bottom-left), and touch down again:
        // reticle must STAY at (0.6, 0.35), never snapping back under the finger.
        drag.handleDragEnded()
        let p2 = drag.handleDragChanged(location: CGPoint(x: 40, y: 460), in: rect)
        XCTAssertEqual(p2.x, 0.6, accuracy: 0.001)
        XCTAssertEqual(p2.y, 0.35, accuracy: 0.001)

        // Dragging +20pt right and -40pt up from the offset finger moves the reticle by (+0.1, -0.1).
        let p3 = drag.handleDragChanged(location: CGPoint(x: 60, y: 420), in: rect)
        XCTAssertEqual(p3.x, 0.7, accuracy: 0.001)
        XCTAssertEqual(p3.y, 0.25, accuracy: 0.001)

        // Reset restores initial-touch placement.
        drag.reset()
        XCTAssertFalse(drag.hasPlaced)
        let p4 = drag.handleDragChanged(location: CGPoint(x: 70, y: 300), in: rect)
        XCTAssertEqual(p4.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(p4.y, 0.5, accuracy: 0.001)
    }

    // MARK: - Composer Pending Image Markup

    func testComposerImageMarkupReplacesInPlaceWithFreshIdAndPreservedName() throws {
        let baseCG = makeSolidCGImage(width: 400, height: 300, r: 30, g: 40, b: 50)
        let baseImage = NativeChatImageToolsEngine.platformImage(from: baseCG)
        let original = try XCTUnwrap(PhotoAttachmentHelper.makeAttachment(from: baseImage, name: "screengrab.png"))
        let siblingBefore = try XCTUnwrap(PhotoAttachmentHelper.makeAttachment(from: baseImage, name: "first.jpg"))
        let siblingAfter = NativeImageAttachment(
            id: "file_after",
            mediaType: "application/pdf",
            data: Data("pdf".utf8).base64EncodedString(),
            thumbnail: FileAttachmentHelper.thumbnail(for: "application/pdf", name: "spec.pdf"),
            name: "spec.pdf"
        )

        // Empty markup skips lossy re-encoding.
        XCTAssertNil(NativeComposerImageMarkup.renderedAttachment(for: original, elements: []))

        // Non-image documents cannot be marked up.
        let elements: [NativeChatMarkupElement] = [
            NativeChatMarkupElement(tool: .arrow, ink: .red, points: [CGPoint(x: 0.15, y: 0.5), CGPoint(x: 0.85, y: 0.5)]),
            NativeChatMarkupElement(tool: .pin, ink: .amber, points: [CGPoint(x: 0.5, y: 0.25)], pinNumber: 1),
        ]
        XCTAssertNil(NativeComposerImageMarkup.renderedAttachment(for: siblingAfter, elements: elements))

        // Saving annotations renders a new attachment with a fresh id and preserved filename.
        let markedUp = try XCTUnwrap(NativeComposerImageMarkup.renderedAttachment(for: original, elements: elements))
        XCTAssertNotEqual(markedUp.id, original.id)
        XCTAssertEqual(markedUp.name, "screengrab.png")
        XCTAssertEqual(markedUp.mediaType, "image/jpeg")

        // Verify the encoded JPEG payload contains visible annotation pixels.
        let encodedData = try XCTUnwrap(Data(base64Encoded: markedUp.data))
        let decodedImage = try XCTUnwrap(NativeChatImagePreloader.PlatformImage(data: encodedData))
        let decodedCG = try XCTUnwrap(NativeChatImageToolsEngine.uprightCGImage(from: decodedImage))
        XCTAssertEqual(decodedCG.width, 400)
        XCTAssertEqual(decodedCG.height, 300)
        let diff = try XCTUnwrap(NativeChatImageToolsEngine.computePixelDiff(imageA: baseCG, imageB: decodedCG, gain: 3.0))
        XCTAssertGreaterThan(diff.changedPercent, 1.0)

        // In-place replacement preserves exact array order.
        let list = [siblingBefore, original, siblingAfter]
        let replaced = NativeComposerImageMarkup.replacing(id: original.id, in: list, with: markedUp)
        XCTAssertEqual(replaced.map(\.id), [siblingBefore.id, markedUp.id, siblingAfter.id])

        // Missing target leaves the array unchanged.
        let untouched = NativeComposerImageMarkup.replacing(id: "missing_id", in: list, with: markedUp)
        XCTAssertEqual(untouched.map(\.id), list.map(\.id))
    }

    func testComposerFullResolutionImagePrefersBase64PayloadOverDownscaledThumbnail() throws {
        let fullCG = makeSolidCGImage(width: 320, height: 240, r: 80, g: 120, b: 160)
        let smallCG = makeSolidCGImage(width: 56, height: 56, r: 80, g: 120, b: 160)
        let fullAttachment = try XCTUnwrap(PhotoAttachmentHelper.makeAttachment(from: NativeChatImageToolsEngine.platformImage(from: fullCG)))
        let smallThumbnail = NativeChatImageToolsEngine.platformImage(from: smallCG)
        let withSmallThumb = NativeImageAttachment(
            id: fullAttachment.id,
            mediaType: fullAttachment.mediaType,
            data: fullAttachment.data,
            thumbnail: smallThumbnail,
            name: "full.jpg"
        )

        let resolved = NativeComposerImageMarkup.fullResolutionImage(for: withSmallThumb)
        let resolvedCG = try XCTUnwrap(NativeChatImageToolsEngine.uprightCGImage(from: resolved))
        XCTAssertEqual(resolvedCG.width, 320)
        XCTAssertEqual(resolvedCG.height, 240)
    }
}
