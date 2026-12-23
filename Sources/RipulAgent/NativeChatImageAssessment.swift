import CoreGraphics
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Viewer Assessment Modes & Models

public enum NativeChatImageViewerMode: String, CaseIterable, Equatable, Sendable {
    case view
    case compare
    case markup

    var label: String {
        switch self {
        case .view: return "View"
        case .compare: return "Compare"
        case .markup: return "Markup"
        }
    }

    var systemImage: String {
        switch self {
        case .view: return "photo"
        case .compare: return "arrow.left.arrow.right"
        case .markup: return "pencil.tip.crop.circle"
        }
    }
}

public enum NativeChatCompareStyle: String, CaseIterable, Equatable, Sendable {
    case wipe
    case flicker
    case diff
    case sideBySide

    var label: String {
        switch self {
        case .wipe: return "Wipe"
        case .flicker: return "Flicker"
        case .diff: return "Diff"
        case .sideBySide: return "Sync"
        }
    }

    var systemImage: String {
        switch self {
        case .wipe: return "rectangle.lefthalf.inset.filled.arrow.left"
        case .flicker: return "square.2.layers.3d.top.filled"
        case .diff: return "sparkles.rectangle.stack"
        case .sideBySide: return "rectangle.split.2x1"
        }
    }
}

public enum NativeChatQAOverlayMode: String, CaseIterable, Equatable, Sendable {
    case none
    case grid
    case guides
    case eyedropper

    var label: String {
        switch self {
        case .none: return "Off"
        case .grid: return "Grid"
        case .guides: return "Guides"
        case .eyedropper: return "Colour"
        }
    }

    var systemImage: String {
        switch self {
        case .none: return "viewfinder"
        case .grid: return "grid"
        case .guides: return "ruler"
        case .eyedropper: return "eyedropper"
        }
    }
}

public enum NativeChatMarkupTool: String, CaseIterable, Equatable, Sendable {
    case pen
    case arrow
    case box
    case pin

    var label: String {
        switch self {
        case .pen: return "Pen"
        case .arrow: return "Arrow"
        case .box: return "Box"
        case .pin: return "Pin"
        }
    }

    var systemImage: String {
        switch self {
        case .pen: return "scribble.variable"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .pin: return "1.circle.fill"
        }
    }
}

public enum NativeChatMarkupInk: String, CaseIterable, Equatable, Sendable {
    case red
    case amber
    case cyan
    case green
    case white

    var label: String {
        switch self {
        case .red: return "Red"
        case .amber: return "Yellow"
        case .cyan: return "Cyan"
        case .green: return "Green"
        case .white: return "White"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .red: return Color.ripul(system: .systemRed)
        case .amber: return Color.ripul(system: .systemYellow)
        case .cyan: return Color.ripul(system: .systemCyan)
        case .green: return Color.ripul(system: .systemGreen)
        case .white: return Color.ripul(system: .white)
        }
    }

    var rgba: (CGFloat, CGFloat, CGFloat, CGFloat) {
        switch self {
        case .red: return (1.0, 0.23, 0.19, 1.0)
        case .amber: return (1.0, 0.80, 0.0, 1.0)
        case .cyan: return (0.20, 0.78, 0.98, 1.0)
        case .green: return (0.20, 0.78, 0.35, 1.0)
        case .white: return (1.0, 1.0, 1.0, 1.0)
        }
    }
}

public struct NativeChatMarkupElement: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let tool: NativeChatMarkupTool
    public let ink: NativeChatMarkupInk
    /// Normalized 0...1 points in the image coordinate space.
    public var points: [CGPoint]
    /// Callout badge number for `.pin` elements.
    public var pinNumber: Int?

    public init(
        id: UUID = UUID(),
        tool: NativeChatMarkupTool,
        ink: NativeChatMarkupInk,
        points: [CGPoint],
        pinNumber: Int? = nil
    ) {
        self.id = id
        self.tool = tool
        self.ink = ink
        self.points = points
        self.pinNumber = pinNumber
    }
}

public struct NativeChatSampledColor: Equatable, Sendable {
    public let pixelX: Int
    public let pixelY: Int
    public let imageWidth: Int
    public let imageHeight: Int
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public var hex: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public var rgbLabel: String {
        "RGB(\(r), \(g), \(b))"
    }

    public var normalizedXPercent: Int {
        guard imageWidth > 0 else { return 0 }
        return Int(round(Double(pixelX) / Double(max(1, imageWidth - 1)) * 100.0))
    }

    public var normalizedYPercent: Int {
        guard imageHeight > 0 else { return 0 }
        return Int(round(Double(pixelY) / Double(max(1, imageHeight - 1)) * 100.0))
    }

    var swiftUIColor: Color {
        // theme-exempt: sampled pixel colour from user/assistant image
        Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
    }
}

// MARK: - Core Graphics Assessment Engine (Off-Main Safe & Unit-Testable)

enum NativeChatImageToolsEngine {
    /// Aspect-fit rect of an image inside a container.
    static func fittedImageRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: (containerSize.width - w) * 0.5,
            y: (containerSize.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    /// Extract an upright CGImage for consistent pixel sampling, diffing, and annotation export.
    static func uprightCGImage(from image: NativeChatImagePreloader.PlatformImage) -> CGImage? {
        #if os(iOS)
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let pixelW = max(1, Int(round(image.size.width * image.scale)))
        let pixelH = max(1, Int(round(image.size.height * image.scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelW, height: pixelH), format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        }
        return rendered.cgImage
        #elseif os(macOS)
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
    }

    static func platformImage(from cgImage: CGImage) -> NativeChatImagePreloader.PlatformImage {
        #if os(iOS)
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        #elseif os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }

    static func pixelSize(of image: NativeChatImagePreloader.PlatformImage) -> CGSize {
        #if os(iOS)
        if let cg = image.cgImage {
            let orientedSwap = image.imageOrientation == .left || image.imageOrientation == .leftMirrored
                || image.imageOrientation == .right || image.imageOrientation == .rightMirrored
            return orientedSwap
                ? CGSize(width: cg.height, height: cg.width)
                : CGSize(width: cg.width, height: cg.height)
        }
        return CGSize(width: round(image.size.width * image.scale), height: round(image.size.height * image.scale))
        #elseif os(macOS)
        if let cg = uprightCGImage(from: image) {
            return CGSize(width: cg.width, height: cg.height)
        }
        return image.size
        #endif
    }

    /// Compute a context-preserving visual diff image and percentage of changed pixels.
    /// Safe to run off the main thread.
    nonisolated static func computePixelDiff(
        imageA: CGImage,
        imageB: CGImage,
        gain: Float = 3.0,
        threshold: UInt8 = 6,
        maxDimension: Int = 1024
    ) -> (cgImage: CGImage, changedPercent: Double)? {
        let baseW = max(1, imageA.width)
        let baseH = max(1, imageA.height)
        let longest = max(baseW, baseH)
        let scale = longest > maxDimension ? Double(maxDimension) / Double(longest) : 1.0
        let w = max(1, Int(round(Double(baseW) * scale)))
        let h = max(1, Int(round(Double(baseH) * scale)))

        let bytesPerRow = w * 4
        let totalBytes = bytesPerRow * h
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        var bufA = [UInt8](repeating: 0, count: totalBytes)
        var bufB = [UInt8](repeating: 0, count: totalBytes)
        var out = [UInt8](repeating: 0, count: totalBytes)

        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        guard let ctxA = CGContext(data: &bufA, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo),
              let ctxB = CGContext(data: &bufB, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctxA.interpolationQuality = .medium
        ctxB.interpolationQuality = .medium
        ctxA.draw(imageA, in: rect)
        ctxB.draw(imageB, in: rect)

        let pixelCount = w * h
        var changedCount = 0
        let clampedGain = max(1.0, min(10.0, gain))
        let thr = Int(threshold)

        for i in 0..<pixelCount {
            let offset = i * 4
            let rA = Int(bufA[offset])
            let gA = Int(bufA[offset + 1])
            let bA = Int(bufA[offset + 2])

            let rB = Int(bufB[offset])
            let gB = Int(bufB[offset + 1])
            let bB = Int(bufB[offset + 2])

            let dr = abs(rA - rB)
            let dg = abs(gA - gB)
            let db = abs(bA - bB)
            let maxD = max(dr, max(dg, db))

            if maxD > thr {
                changedCount += 1
                // Boost visibility: subtle shifts glow warm amber, strong shifts glow vivid magenta.
                let intensity = min(1.0, (Float(maxD) / 255.0) * clampedGain)
                let rOut = UInt8(min(255, Int(255.0 * (0.65 + 0.35 * intensity))))
                let gOut = UInt8(min(255, Int(255.0 * max(0.12, 0.72 * (1.0 - intensity)))))
                let bOut = UInt8(min(255, Int(255.0 * (0.20 + 0.65 * intensity))))
                out[offset] = rOut
                out[offset + 1] = gOut
                out[offset + 2] = bOut
                out[offset + 3] = 255
            } else {
                // Dimmed grayscale context of Image A so the reader sees which UI element changed.
                let luma = (rA * 77 + gA * 150 + bA * 29) >> 8
                let dim = UInt8((luma * 28) / 100)
                out[offset] = dim
                out[offset + 1] = dim
                out[offset + 2] = dim
                out[offset + 3] = 255
            }
        }

        let data = Data(out)
        guard let provider = CGDataProvider(data: data as CFData),
              let resultCG = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        let pct = (Double(changedCount) / Double(max(1, pixelCount))) * 100.0
        return (resultCG, pct)
    }

    /// Sample exact RGB + Hex at a normalized point (0...1, 0...1) in an upright CGImage.
    nonisolated static func samplePixel(in cgImage: CGImage, normalizedPoint: CGPoint) -> NativeChatSampledColor? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let nx = min(max(normalizedPoint.x, 0), 1)
        let ny = min(max(normalizedPoint.y, 0), 1)
        let px = min(w - 1, max(0, Int(floor(nx * CGFloat(w)))))
        let py = min(h - 1, max(0, Int(floor(ny * CGFloat(h)))))

        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        // Core Graphics origin is bottom-left; flip y from top-left pixel coordinate.
        let flippedY = (h - 1) - py
        ctx.draw(cgImage, in: CGRect(x: -CGFloat(px), y: -CGFloat(flippedY), width: CGFloat(w), height: CGFloat(h)))

        // Un-premultiply if alpha < 255.
        let alpha = pixel[3]
        let r: UInt8
        let g: UInt8
        let b: UInt8
        if alpha > 0 && alpha < 255 {
            r = UInt8(min(255, Int(pixel[0]) * 255 / Int(alpha)))
            g = UInt8(min(255, Int(pixel[1]) * 255 / Int(alpha)))
            b = UInt8(min(255, Int(pixel[2]) * 255 / Int(alpha)))
        } else {
            r = pixel[0]
            g = pixel[1]
            b = pixel[2]
        }

        return NativeChatSampledColor(
            pixelX: px,
            pixelY: py,
            imageWidth: w,
            imageHeight: h,
            r: r,
            g: g,
            b: b
        )
    }

    /// Crop a small square region around `(pixelX, pixelY)` for the magnified colour loupe.
    nonisolated static func cropLoupePatch(in cgImage: CGImage, pixelX: Int, pixelY: Int, radius: Int = 7) -> CGImage? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let side = radius * 2 + 1
        let x0 = max(0, min(w - side, pixelX - radius))
        let y0 = max(0, min(h - side, pixelY - radius))
        let cropW = min(side, w - x0)
        let cropH = min(side, h - y0)
        guard cropW > 0, cropH > 0 else { return nil }
        return cgImage.cropping(to: CGRect(x: x0, y: y0, width: cropW, height: cropH))
    }

    /// Flatten vector annotations onto the base image at full resolution for attaching to chat.
    static func renderMarkedUpImage(
        base: NativeChatImagePreloader.PlatformImage,
        elements: [NativeChatMarkupElement]
    ) -> NativeChatImagePreloader.PlatformImage? {
        guard let cgBase = uprightCGImage(from: base) else { return base }
        let w = CGFloat(cgBase.width)
        let h = CGFloat(cgBase.height)
        guard w > 0, h > 0 else { return base }
        let minSide = min(w, h)
        let strokeW = max(3.0, minSide * 0.0085)

        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            UIImage(cgImage: cgBase, scale: 1, orientation: .up).draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            drawElements(elements, in: cg, size: CGSize(width: w, height: h), strokeWidth: strokeW, flipped: false)
        }
        #elseif os(macOS)
        let image = NSImage(size: NSSize(width: w, height: h))
        image.lockFocus()
        defer { image.unlockFocus() }
        guard let cg = NSGraphicsContext.current?.cgContext else { return base }
        NSImage(cgImage: cgBase, size: NSSize(width: w, height: h)).draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        cg.saveGState()
        cg.translateBy(x: 0, y: h)
        cg.scaleBy(x: 1, y: -1)
        drawElements(elements, in: cg, size: CGSize(width: w, height: h), strokeWidth: strokeW, flipped: true)
        cg.restoreGState()
        return image
        #endif
    }

    private static func drawElements(
        _ elements: [NativeChatMarkupElement],
        in cg: CGContext,
        size: CGSize,
        strokeWidth: CGFloat,
        flipped: Bool
    ) {
        let mapPoint: (CGPoint) -> CGPoint = { pt in
            CGPoint(x: pt.x * size.width, y: pt.y * size.height)
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        for element in elements {
            let rgba = element.ink.rgba
            let inkColor = CGColor(colorSpace: colorSpace, components: [rgba.0, rgba.1, rgba.2, rgba.3])
                ?? CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)
            let outlineColor = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.55])
                ?? CGColor(red: 0, green: 0, blue: 0, alpha: 0.55)

            cg.saveGState()
            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            switch element.tool {
            case .pen:
                guard element.points.count >= 2 else { break }
                let pts = element.points.map(mapPoint)
                let drawPath = {
                    cg.beginPath()
                    cg.move(to: pts[0])
                    for p in pts.dropFirst() { cg.addLine(to: p) }
                    cg.strokePath()
                }
                cg.setStrokeColor(outlineColor)
                cg.setLineWidth(strokeWidth + 2.5)
                drawPath()
                cg.setStrokeColor(inkColor)
                cg.setLineWidth(strokeWidth)
                drawPath()

            case .arrow:
                guard let first = element.points.first, let last = element.points.last else { break }
                let p0 = mapPoint(first)
                let p1 = mapPoint(last)
                let dx = p1.x - p0.x
                let dy = p1.y - p0.y
                let length = hypot(dx, dy)
                guard length > 4 else { break }
                let angle = atan2(dy, dx)
                let headLen = max(strokeWidth * 3.8, min(length * 0.38, strokeWidth * 6.5))
                let headSpread: CGFloat = .pi / 6.2
                let wing1 = CGPoint(x: p1.x - headLen * cos(angle - headSpread), y: p1.y - headLen * sin(angle - headSpread))
                let wing2 = CGPoint(x: p1.x - headLen * cos(angle + headSpread), y: p1.y - headLen * sin(angle + headSpread))
                let shaftEnd = CGPoint(x: p1.x - (headLen * 0.72) * cos(angle), y: p1.y - (headLen * 0.72) * sin(angle))

                // Subtle shadow outline for legibility on light & dark UI screenshots.
                cg.setStrokeColor(outlineColor)
                cg.setLineWidth(strokeWidth + 2.5)
                cg.beginPath()
                cg.move(to: p0)
                cg.addLine(to: shaftEnd)
                cg.strokePath()

                cg.setStrokeColor(inkColor)
                cg.setLineWidth(strokeWidth)
                cg.beginPath()
                cg.move(to: p0)
                cg.addLine(to: shaftEnd)
                cg.strokePath()

                cg.setFillColor(inkColor)
                cg.setStrokeColor(outlineColor)
                cg.setLineWidth(1.5)
                cg.beginPath()
                cg.move(to: p1)
                cg.addLine(to: wing1)
                cg.addLine(to: wing2)
                cg.closePath()
                cg.drawPath(using: .fillStroke)

            case .box:
                guard let first = element.points.first, let last = element.points.last else { break }
                let p0 = mapPoint(first)
                let p1 = mapPoint(last)
                let rect = CGRect(
                    x: min(p0.x, p1.x),
                    y: min(p0.y, p1.y),
                    width: abs(p1.x - p0.x),
                    height: abs(p1.y - p0.y)
                )
                guard rect.width > 4, rect.height > 4 else { break }
                let radius = min(strokeWidth * 1.6, min(rect.width, rect.height) * 0.25)
                let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                cg.setStrokeColor(outlineColor)
                cg.setLineWidth(strokeWidth + 2.5)
                cg.addPath(path)
                cg.strokePath()
                cg.setStrokeColor(inkColor)
                cg.setLineWidth(strokeWidth)
                cg.addPath(path)
                cg.strokePath()

            case .pin:
                guard let first = element.points.first else { break }
                let center = mapPoint(first)
                let radius = max(16.0, min(size.width, size.height) * 0.032)
                let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                let whiteColor = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])
                    ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1)

                cg.setFillColor(inkColor)
                cg.fillEllipse(in: circleRect)
                cg.setStrokeColor(whiteColor)
                cg.setLineWidth(max(2.0, strokeWidth * 0.6))
                cg.strokeEllipse(in: circleRect)

                let label = "\(element.pinNumber ?? 1)"
                let fontSize = radius * 1.15
                let textIsDark = element.ink == .white || element.ink == .amber
                #if os(iOS)
                let textColor = textIsDark ? UIColor.ripul(system: .black) : UIColor.ripul(system: .white)
                let font = UIFont.ripul(size: fontSize, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
                let textSize = (label as NSString).size(withAttributes: attrs)
                let textRect = CGRect(
                    x: center.x - textSize.width * 0.5,
                    y: center.y - textSize.height * 0.5,
                    width: textSize.width,
                    height: textSize.height
                )
                (label as NSString).draw(in: textRect, withAttributes: attrs)
                #elseif os(macOS)
                let textColor = textIsDark ? NSColor.black : NSColor.white
                let font = NSFont.boldSystemFont(ofSize: fontSize)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
                let textSize = (label as NSString).size(withAttributes: attrs)
                cg.saveGState()
                if flipped {
                    cg.translateBy(x: center.x, y: center.y)
                    cg.scaleBy(x: 1, y: -1)
                    let textRect = CGRect(
                        x: -textSize.width * 0.5,
                        y: -textSize.height * 0.5,
                        width: textSize.width,
                        height: textSize.height
                    )
                    (label as NSString).draw(in: textRect, withAttributes: attrs)
                }
                cg.restoreGState()
                #endif
            }

            cg.restoreGState()
        }
    }

    static func aspectRatioLabel(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "—" }
        let ratio = Double(width) / Double(height)
        if abs(ratio - 1.0) < 0.03 { return "1:1" }
        if ratio > 1.0 {
            return String(format: "%.2f:1", ratio)
        } else {
            return String(format: "1:%.2f", 1.0 / ratio)
        }
    }
}

// MARK: - Compare Mode Container (Wipe · Flicker · Diff · Sync Side-by-Side)

/// Shared 3-zone Compare mode: mode switching (`Wipe | Flicker | Diff | Sync`) lives in the
/// sheet's top navigation bar, the canvas fills the middle unobstructed, and one consistent
/// Liquid Glass rail at the bottom carries A/B image selection plus each mode's control.
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatImageCompareView: View {
    let attachments: [NativeChatImageAttachment]
    let imagesByKey: [String: NativeChatImagePreloader.PlatformImage]
    @Binding var indexA: Int
    @Binding var indexB: Int
    @Binding var style: NativeChatCompareStyle

    private func image(at index: Int) -> NativeChatImagePreloader.PlatformImage? {
        guard attachments.indices.contains(index) else { return nil }
        let key = NativeChatImagePreloader.shared.cacheKey(for: attachments[index])
        return imagesByKey[key] ?? NativeChatImagePreloader.shared.cachedImage(for: attachments[index])
    }

    private func shortName(at index: Int, prefix: String) -> String {
        guard attachments.indices.contains(index) else { return prefix }
        if let name = attachments[index].name, !name.isEmpty {
            return "\(prefix) · \(name)"
        }
        return "\(prefix) · #\(index + 1)"
    }

    private func swapPair() {
        withAnimation(.easeInOut(duration: 0.16)) {
            let previous = indexA
            indexA = indexB
            indexB = previous
        }
    }

    var body: some View {
        Group {
            if let imgA = image(at: indexA), let imgB = image(at: indexB) {
                switch style {
                case .wipe:
                    NativeChatWipeCompareCanvas(
                        imageA: imgA,
                        imageB: imgB,
                        labelA: shortName(at: indexA, prefix: "A"),
                        labelB: shortName(at: indexB, prefix: "B"),
                        pairBar: AnyView(pairSelectionControl)
                    )
                case .flicker:
                    NativeChatFlickerCompareCanvas(
                        imageA: imgA,
                        imageB: imgB,
                        labelA: shortName(at: indexA, prefix: "A"),
                        labelB: shortName(at: indexB, prefix: "B"),
                        pairBar: AnyView(pairSelectionControl)
                    )
                case .diff:
                    NativeChatPixelDiffCompareCanvas(
                        imageA: imgA,
                        imageB: imgB,
                        cacheId: "\(attachments[indexA].id)|\(attachments[indexB].id)",
                        labelA: shortName(at: indexA, prefix: "A"),
                        labelB: shortName(at: indexB, prefix: "B"),
                        hasExtraImages: attachments.count > 2,
                        pairBar: AnyView(pairSelectionControl),
                        onSwapPair: swapPair
                    )
                case .sideBySide:
                    NativeChatSyncSideBySideCanvas(
                        imageA: imgA,
                        imageB: imgB,
                        labelA: shortName(at: indexA, prefix: "A"),
                        labelB: shortName(at: indexB, prefix: "B"),
                        pairBar: AnyView(pairSelectionControl)
                    )
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    RipulHUDReadout("Loading images to compare…", surface: .plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var pairSelectionControl: some View {
        if attachments.count > 2 {
            RipulGlassCluster(spacing: 6) {
                pairPicker(label: "A", selection: $indexA)
                RipulGlassCircleButton(
                    systemImage: "arrow.left.arrow.right",
                    label: "Swap A and B",
                    size: .compact,
                    action: swapPair
                )
                .accessibilityIdentifier("NativeChat.imageViewer.compare.swap")
                pairPicker(label: "B", selection: $indexB)
            }
        } else {
            RipulGlassActionButton(
                "A ⇄ B",
                size: .compact,
                action: swapPair
            )
            .accessibilityLabel("Swap A and B")
            .accessibilityIdentifier("NativeChat.imageViewer.compare.swap")
        }
    }

    private func pairPicker(label: String, selection: Binding<Int>) -> some View {
        Menu {
            ForEach(Array(attachments.enumerated()), id: \.element.id) { idx, att in
                Button {
                    selection.wrappedValue = idx
                } label: {
                    let title = att.name ?? "Image #\(idx + 1)"
                    if selection.wrappedValue == idx {
                        Label("#\(idx + 1) \(title)", systemImage: "checkmark")
                    } else {
                        Text("#\(idx + 1) \(title)")
                    }
                }
            }
        } label: {
            RipulGlassActionLabel(
                title: "\(label) #\(selection.wrappedValue + 1)",
                trailingSystemImage: "chevron.up.chevron.down",
                size: .compact
            )
            .ripulGlassCapsule(interactive: true)
        }
    }
}

// MARK: 1. Wipe Curtain Compare

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatWipeCompareCanvas: View {
    let imageA: NativeChatImagePreloader.PlatformImage
    let imageB: NativeChatImagePreloader.PlatformImage
    let labelA: String
    let labelB: String
    let pairBar: AnyView

    @State private var splitRatio: CGFloat = 0.5
    @State private var canvasSize: CGSize = CGSize(width: 320, height: 480)
    @State private var zoomScale: CGFloat = 1.0
    @State private var committedZoom: CGFloat = 1.0

    private var fittedRect: CGRect {
        NativeChatImageToolsEngine.fittedImageRect(imageSize: imageA.size, in: canvasSize)
    }

    var body: some View {
        let rect = fittedRect
        let dividerX = rect.minX + rect.width * splitRatio

        VStack(spacing: 0) {
            ZStack {
                // Base layer: Image B (revealed on the right of the curtain)
                platformImageView(imageB)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)

                // Top layer: Image A clipped to the left side of the curtain
                platformImageView(imageA)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .mask(alignment: .leading) {
                        Rectangle()
                            .frame(width: max(0, dividerX))
                    }

                // Vertical divider hairline + glass grabber handle
                Rectangle()
                    .fill(Color.ripul(system: .white))
                    .frame(width: 2, height: rect.height)
                    .shadow(color: Color.ripul(system: .black).opacity(0.55), radius: 2)
                    .position(x: dividerX, y: rect.midY)
                    .allowsHitTesting(false)

                Image(systemName: "arrow.left.and.right")
                    .font(.ripulIcon(size: 13, weight: .bold))
                    .foregroundStyle(Color.ripul(system: .white))
                    .frame(width: 36, height: 36)
                    .ripulGlassCircle(interactive: false)
                    .position(x: dividerX, y: rect.midY)
                    .allowsHitTesting(false)

                // Subtle A / B tags anchored directly inside the image's top corners
                if rect.width > 90, rect.height > 40 {
                    RipulHUDReadout("A", surface: .overMedia)
                        .position(x: rect.minX + 22, y: rect.minY + 18)
                        .allowsHitTesting(false)
                    RipulHUDReadout("B", surface: .overMedia)
                        .position(x: rect.maxX - 22, y: rect.minY + 18)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(zoomScale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard rect.width > 1 else { return }
                        let localX = (value.location.x - rect.minX) / rect.width
                        splitRatio = min(max(localX, 0.02), 0.98)
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { scale in
                        zoomScale = min(4.0, max(1.0, committedZoom * scale))
                    }
                    .onEnded { _ in
                        committedZoom = zoomScale
                    }
            )
            .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                if newSize.width > 10, newSize.height > 10 { canvasSize = newSize }
            }

            // Unified bottom glass rail
            HStack(spacing: 10) {
                pairBar
                Spacer(minLength: 8)
                RipulHUDReadout("Split \(Int(round(splitRatio * 100)))%", surface: .plain)
                if zoomScale > 1.01 {
                    RipulGlassActionButton("Reset", size: .compact) {
                        withAnimation(.easeOut(duration: 0.18)) {
                            zoomScale = 1.0
                            committedZoom = 1.0
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.compare.wipeCanvas")
    }
}

// MARK: 2. Hold-to-Flicker Compare (A ↔ B in place)

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatFlickerCompareCanvas: View {
    let imageA: NativeChatImagePreloader.PlatformImage
    let imageB: NativeChatImagePreloader.PlatformImage
    let labelA: String
    let labelB: String
    let pairBar: AnyView

    @State private var latchedB = false
    @State private var holdingB = false

    private var showingB: Bool { holdingB ? !latchedB : latchedB }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                platformImageView(showingB ? imageB : imageA)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                if !holdingB { holdingB = true }
                            }
                            .onEnded { _ in
                                holdingB = false
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                RipulHUDReadout(showingB ? labelB : labelA, surface: .overMedia)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }

            // Unified bottom glass rail
            HStack(spacing: 10) {
                pairBar
                Spacer(minLength: 6)
                RipulHUDReadout(showingB ? "Showing B" : "Hold to peek", surface: .plain)
                RipulGlassToggleButton(
                    latchedB ? "Locked B" : "Lock B",
                    systemImage: latchedB ? "lock.fill" : "lock.open",
                    isOn: latchedB,
                    size: .compact
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        latchedB.toggle()
                    }
                }
                .accessibilityIdentifier("NativeChat.imageViewer.compare.flickerToggle")
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.compare.flickerCanvas")
    }
}

// MARK: 3. GPU / CoreGraphics Pixel Diff Compare

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatPixelDiffCompareCanvas: View {
    private enum DiffLayer: String, CaseIterable, Hashable {
        case diff
        case a
        case b

        var label: String {
            switch self {
            case .diff: return "Diff"
            case .a: return "A"
            case .b: return "B"
            }
        }
    }

    let imageA: NativeChatImagePreloader.PlatformImage
    let imageB: NativeChatImagePreloader.PlatformImage
    let cacheId: String
    let labelA: String
    let labelB: String
    let hasExtraImages: Bool
    let pairBar: AnyView
    let onSwapPair: () -> Void

    @State private var gain: Double = 3.0
    @State private var diffImage: NativeChatImagePreloader.PlatformImage? = nil
    @State private var changedPercent: Double? = nil
    @State private var computing = false
    @State private var activeLayer: DiffLayer = .diff

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch activeLayer {
                case .a:
                    platformImageView(imageA)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .b:
                    platformImageView(imageB)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .diff:
                    if let diffImage {
                        #if os(iOS)
                        NativeChatZoomableImage(image: diffImage, label: "Pixel difference")
                        #elseif os(macOS)
                        Image(nsImage: diffImage)
                            .resizable()
                            .scaledToFit()
                            .padding()
                        #endif
                    } else {
                        VStack(spacing: 8) {
                            ProgressView()
                            RipulHUDReadout("Computing pixel diff…", surface: .plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                Group {
                    switch activeLayer {
                    case .a:
                        RipulHUDReadout(labelA, surface: .overMedia)
                    case .b:
                        RipulHUDReadout(labelB, surface: .overMedia)
                    case .diff:
                        if let pct = changedPercent {
                            RipulHUDReadout(
                                pct < 0.01 ? "Identical · 0.00% diff" : String(format: "%.2f%% pixels changed", pct),
                                surface: .overMedia
                            )
                            .accessibilityIdentifier("NativeChat.imageViewer.compare.diffPercent")
                        }
                    }
                }
                .padding(.top, 8)
                .allowsHitTesting(false)
            }

            // Unified bottom glass rail
            VStack(spacing: 8) {
                if hasExtraImages {
                    HStack {
                        Spacer()
                        pairBar
                        Spacer()
                    }
                }

                RipulGlassCluster(spacing: 8) {
                    if !hasExtraImages {
                        RipulGlassCircleButton(
                            systemImage: "arrow.left.arrow.right",
                            label: "Swap A and B",
                            size: .compact,
                            action: onSwapPair
                        )
                        .accessibilityIdentifier("NativeChat.imageViewer.compare.swap")
                    }

                    HStack(spacing: 8) {
                        Text("\(Int(gain))×")
                            .font(.ripul(.caption, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.ripul(.textSecondary))
                            .frame(width: 24, alignment: .leading)
                        Slider(value: $gain, in: 1...8, step: 1)
                            .tint(Color.ripul(.text))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: RipulGlassControlSize.compact.height)
                    .ripulGlassCapsule(interactive: false)

                    RipulGlassSegmentedControl(
                        selection: $activeLayer,
                        segments: DiffLayer.allCases.map { layer in
                            .init(
                                option: layer,
                                title: layer.label,
                                systemImage: nil,
                                accessibilityLabel: layer == .diff ? "Pixel diff" : "Preview image \(layer.label)",
                                accessibilityIdentifier: "NativeChat.imageViewer.compare.diffLayer.\(layer.rawValue)"
                            )
                        },
                        size: .compact,
                        denseLabels: true
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .task(id: "\(cacheId)|\(Int(gain))") {
            guard let cgA = NativeChatImageToolsEngine.uprightCGImage(from: imageA),
                  let cgB = NativeChatImageToolsEngine.uprightCGImage(from: imageB) else { return }
            computing = true
            let currentGain = Float(gain)
            let result = await Task.detached(priority: .userInitiated) {
                NativeChatImageToolsEngine.computePixelDiff(imageA: cgA, imageB: cgB, gain: currentGain)
            }.value
            guard !Task.isCancelled else { return }
            computing = false
            if let result {
                diffImage = NativeChatImageToolsEngine.platformImage(from: result.cgImage)
                changedPercent = result.changedPercent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.compare.diffCanvas")
    }
}

// MARK: 4. Synchronized Zoom Side-by-Side Compare

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatSyncSideBySideCanvas: View {
    let imageA: NativeChatImagePreloader.PlatformImage
    let imageB: NativeChatImagePreloader.PlatformImage
    let labelA: String
    let labelB: String
    let pairBar: AnyView

    @State private var containerSize: CGSize = CGSize(width: 390, height: 600)
    @State private var forceVertical: Bool? = nil
    @State private var syncToken = SyncViewportToken()

    private var useVerticalStack: Bool {
        if let forceVertical { return forceVertical }
        let aspect = NativeChatImageLayoutMetrics.aspectRatio(for: imageA.size)
        return aspect > 1.25 && containerSize.width < 520
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                #if os(iOS)
                NativeChatSyncPairContainer(
                    imageA: imageA,
                    imageB: imageB,
                    labelA: labelA,
                    labelB: labelB,
                    vertical: useVerticalStack,
                    resetTrigger: syncToken.resetCount
                )
                #elseif os(macOS)
                if useVerticalStack {
                    VStack(spacing: 4) {
                        sideCardMac(imageA, label: labelA)
                        sideCardMac(imageB, label: labelB)
                    }
                    .padding(8)
                } else {
                    HStack(spacing: 4) {
                        sideCardMac(imageA, label: labelA)
                        sideCardMac(imageB, label: labelB)
                    }
                    .padding(8)
                }
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                if newSize.width > 10, newSize.height > 10 { containerSize = newSize }
            }

            // Unified bottom glass rail
            HStack(spacing: 10) {
                pairBar
                Spacer(minLength: 8)
                RipulGlassCluster(spacing: 8) {
                    RipulGlassCircleButton(
                        systemImage: useVerticalStack ? "rectangle.split.2x1" : "rectangle.split.1x2",
                        label: "Flip split direction",
                        size: .compact
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            forceVertical = !useVerticalStack
                        }
                    }
                    .accessibilityIdentifier("NativeChat.imageViewer.compare.syncFlip")

                    RipulGlassActionButton("Reset", size: .compact) {
                        syncToken.resetCount &+= 1
                    }
                    .accessibilityIdentifier("NativeChat.imageViewer.compare.syncReset")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.compare.syncCanvas")
    }

    #if os(macOS)
    private func sideCardMac(_ img: NSImage, label: String) -> some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            RipulHUDReadout(label, surface: .overMedia).padding(6)
        }
        .background(Color.ripul(.surface))
    }
    #endif

    private struct SyncViewportToken {
        var resetCount: Int = 0
    }
}

#if os(iOS)
@available(iOS 16.0, *)
private struct NativeChatSyncPairContainer: UIViewRepresentable {
    let imageA: UIImage
    let imageB: UIImage
    let labelA: String
    let labelB: String
    let vertical: Bool
    let resetTrigger: Int

    func makeUIView(context: Context) -> SyncPairHostView {
        SyncPairHostView()
    }

    func updateUIView(_ view: SyncPairHostView, context: Context) {
        view.update(
            imageA: imageA,
            imageB: imageB,
            labelA: labelA,
            labelB: labelB,
            vertical: vertical,
            resetTrigger: resetTrigger
        )
    }

    final class SyncPairHostView: UIView {
        private let zoomA = NativeChatZoomingImageView()
        private let zoomB = NativeChatZoomingImageView()
        private let badgeA = UILabel()
        private let badgeB = UILabel()
        private let divider = UIView()
        private var vertical = false
        private var lastResetTrigger = 0
        private var isSyncing = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            zoomA.accessibilityIdentifier = "NativeChat.imageViewer.syncA"
            zoomB.accessibilityIdentifier = "NativeChat.imageViewer.syncB"
            addSubview(zoomA)
            addSubview(zoomB)

            divider.backgroundColor = UIColor.ripul(.separator)
            addSubview(divider)

            for badge in [badgeA, badgeB] {
                badge.font = UIFont.ripul(.caption2, weight: .medium)
                badge.textColor = UIColor.ripul(system: .white).withAlphaComponent(0.9)
                badge.backgroundColor = UIColor.ripul(system: .black).withAlphaComponent(0.48)
                badge.layer.cornerRadius = 9
                badge.layer.masksToBounds = true
                badge.textAlignment = .center
                addSubview(badge)
            }

            zoomA.onViewportChanged = { [weak self] relativeZoom, normalizedCenter in
                guard let self, !self.isSyncing else { return }
                self.isSyncing = true
                self.zoomB.applySyncedViewport(relativeZoom: relativeZoom, normalizedCenter: normalizedCenter)
                self.isSyncing = false
            }
            zoomB.onViewportChanged = { [weak self] relativeZoom, normalizedCenter in
                guard let self, !self.isSyncing else { return }
                self.isSyncing = true
                self.zoomA.applySyncedViewport(relativeZoom: relativeZoom, normalizedCenter: normalizedCenter)
                self.isSyncing = false
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func update(imageA: UIImage, imageB: UIImage, labelA: String, labelB: String, vertical: Bool, resetTrigger: Int) {
            zoomA.show(imageA, label: labelA)
            zoomB.show(imageB, label: labelB)
            badgeA.text = "  \(labelA)  "
            badgeB.text = "  \(labelB)  "
            if self.vertical != vertical {
                self.vertical = vertical
                setNeedsLayout()
            }
            if resetTrigger != lastResetTrigger {
                lastResetTrigger = resetTrigger
                isSyncing = true
                zoomA.resetZoom()
                zoomB.resetZoom()
                isSyncing = false
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let b = bounds
            guard b.width > 0, b.height > 0 else { return }
            let sep: CGFloat = 2
            if vertical {
                let halfH = floor((b.height - sep) * 0.5)
                zoomA.frame = CGRect(x: 0, y: 0, width: b.width, height: halfH)
                divider.frame = CGRect(x: 0, y: halfH, width: b.width, height: sep)
                zoomB.frame = CGRect(x: 0, y: halfH + sep, width: b.width, height: b.height - halfH - sep)
            } else {
                let halfW = floor((b.width - sep) * 0.5)
                zoomA.frame = CGRect(x: 0, y: 0, width: halfW, height: b.height)
                divider.frame = CGRect(x: halfW, y: 0, width: sep, height: b.height)
                zoomB.frame = CGRect(x: halfW + sep, y: 0, width: b.width - halfW - sep, height: b.height)
            }

            let sizeA = badgeA.sizeThatFits(CGSize(width: zoomA.frame.width - 16, height: 22))
            badgeA.frame = CGRect(x: zoomA.frame.minX + 8, y: zoomA.frame.minY + 8, width: min(sizeA.width + 8, zoomA.frame.width - 16), height: 20)
            let sizeB = badgeB.sizeThatFits(CGSize(width: zoomB.frame.width - 16, height: 22))
            badgeB.frame = CGRect(x: zoomB.frame.minX + 8, y: zoomB.frame.minY + 8, width: min(sizeB.width + 8, zoomB.frame.width - 16), height: 20)
        }
    }
}
#endif

// MARK: - Markup (Annotate → Attach to Reply)

/// Shared 3-zone Markup editor: Cancel, Undo/Clear, and the single prominent Attach action live
/// in the sheet's top Liquid Glass bar; the canvas occupies the middle; one compact Liquid Glass
/// rail at the bottom carries the unified tool picker and ink colour selector.
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatImageMarkupView: View {
    let image: NativeChatImagePreloader.PlatformImage
    @Binding var elements: [NativeChatMarkupElement]

    @State private var selectedTool: NativeChatMarkupTool = .arrow
    @State private var selectedInk: NativeChatMarkupInk = .red
    @State private var activeElement: NativeChatMarkupElement? = nil
    @State private var canvasSize: CGSize = CGSize(width: 340, height: 480)
    @State private var showInkPalette = false

    private var nextPinNumber: Int {
        let used = elements.compactMap(\.pinNumber)
        return (used.max() ?? 0) + 1
    }

    private var fittedRect: CGRect {
        NativeChatImageToolsEngine.fittedImageRect(imageSize: image.size, in: canvasSize)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                let rect = fittedRect
                platformImageView(image)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)

                Canvas { context, _ in
                    let all = activeElement.map { elements + [$0] } ?? elements
                    drawCanvasElements(all, in: &context, rect: rect)
                }
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if showInkPalette {
                            withAnimation(.easeOut(duration: 0.14)) { showInkPalette = false }
                        }
                        let rect = fittedRect
                        guard rect.width > 1, rect.height > 1 else { return }
                        let norm = CGPoint(
                            x: min(max((value.location.x - rect.minX) / rect.width, 0), 1),
                            y: min(max((value.location.y - rect.minY) / rect.height, 0), 1)
                        )
                        if activeElement == nil {
                            if selectedTool == .pin {
                                activeElement = NativeChatMarkupElement(
                                    tool: .pin,
                                    ink: selectedInk,
                                    points: [norm],
                                    pinNumber: nextPinNumber
                                )
                            } else {
                                activeElement = NativeChatMarkupElement(
                                    tool: selectedTool,
                                    ink: selectedInk,
                                    points: [norm, norm]
                                )
                            }
                        } else {
                            switch selectedTool {
                            case .pen:
                                if let last = activeElement?.points.last {
                                    let dist = hypot(norm.x - last.x, norm.y - last.y)
                                    if dist > 0.004 {
                                        activeElement?.points.append(norm)
                                    }
                                }
                            case .arrow, .box:
                                if let start = activeElement?.points.first {
                                    activeElement?.points = [start, norm]
                                }
                            case .pin:
                                activeElement?.points = [norm]
                            }
                        }
                    }
                    .onEnded { _ in
                        if let finished = activeElement {
                            elements.append(finished)
                            activeElement = nil
                        }
                    }
            )
            .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                if newSize.width > 10, newSize.height > 10 { canvasSize = newSize }
            }

            markupBottomGlassRail
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.markup")
    }

    private var markupBottomGlassRail: some View {
        let showInlineInks = canvasSize.width >= 520

        return VStack(spacing: 8) {
            if !showInlineInks && showInkPalette {
                inkSwatchesCapsule
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }

            RipulGlassCluster(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    toolSegmentedControl(showLabels: true, dense: false)
                    toolSegmentedControl(showLabels: true, dense: true)
                    toolSegmentedControl(showLabels: false, dense: false)
                }

                if showInlineInks {
                    inkSwatchesCapsule
                } else {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            showInkPalette.toggle()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(selectedInk.swiftUIColor)
                                .frame(width: 22, height: 22)
                            Circle()
                                .strokeBorder(Color.ripul(system: .white).opacity(0.85), lineWidth: 2)
                                .frame(width: 26, height: 26)
                        }
                        .frame(width: RipulGlassControlSize.regular.height, height: RipulGlassControlSize.regular.height)
                        .contentShape(Circle())
                        .ripulGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ink colour: \(selectedInk.label)")
                    .accessibilityIdentifier("NativeChat.imageViewer.markup.inkPicker")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func toolSegmentedControl(showLabels: Bool, dense: Bool) -> some View {
        RipulGlassSegmentedControl(
            selection: $selectedTool,
            segments: NativeChatMarkupTool.allCases.map { tool in
                .init(
                    option: tool,
                    title: showLabels ? tool.label : nil,
                    systemImage: tool.systemImage,
                    accessibilityLabel: tool.label,
                    accessibilityIdentifier: "NativeChat.imageViewer.markup.tool.\(tool.rawValue)"
                )
            },
            size: .regular,
            denseLabels: dense
        )
    }

    private var inkSwatchesCapsule: some View {
        HStack(spacing: 8) {
            ForEach(NativeChatMarkupInk.allCases, id: \.self) { ink in
                let active = selectedInk == ink
                Button {
                    selectedInk = ink
                    if canvasSize.width < 520 {
                        withAnimation(.easeOut(duration: 0.14)) { showInkPalette = false }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(ink.swiftUIColor)
                            .frame(width: 22, height: 22)
                        if active {
                            Circle()
                                .strokeBorder(Color.ripul(.text), lineWidth: 2)
                                .frame(width: 28, height: 28)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ink.label) ink")
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("NativeChat.imageViewer.markup.ink.\(ink.rawValue)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: RipulGlassControlSize.regular.height)
        .ripulGlassCapsule(interactive: false)
    }

    private func drawCanvasElements(_ list: [NativeChatMarkupElement], in context: inout GraphicsContext, rect: CGRect) {
        let strokeW = max(2.5, min(rect.width, rect.height) * 0.011)
        let toCanvas: (CGPoint) -> CGPoint = { pt in
            CGPoint(x: rect.minX + pt.x * rect.width, y: rect.minY + pt.y * rect.height)
        }
        let shadowStyle = GraphicsContext.Shading.color(Color.ripul(system: .black).opacity(0.5))

        for element in list {
            let inkShading = GraphicsContext.Shading.color(element.ink.swiftUIColor)
            let roundStyle = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            let shadowStroke = StrokeStyle(lineWidth: strokeW + 2, lineCap: .round, lineJoin: .round)

            switch element.tool {
            case .pen:
                guard element.points.count >= 2 else { continue }
                var path = Path()
                path.move(to: toCanvas(element.points[0]))
                for p in element.points.dropFirst() {
                    path.addLine(to: toCanvas(p))
                }
                context.stroke(path, with: shadowStyle, style: shadowStroke)
                context.stroke(path, with: inkShading, style: roundStyle)

            case .arrow:
                guard let first = element.points.first, let last = element.points.last else { continue }
                let p0 = toCanvas(first)
                let p1 = toCanvas(last)
                let dx = p1.x - p0.x
                let dy = p1.y - p0.y
                let length = hypot(dx, dy)
                guard length > 4 else { continue }
                let angle = atan2(dy, dx)
                let headLen = max(strokeW * 3.8, min(length * 0.38, strokeW * 6.5))
                let spread: CGFloat = .pi / 6.2
                let w1 = CGPoint(x: p1.x - headLen * cos(angle - spread), y: p1.y - headLen * sin(angle - spread))
                let w2 = CGPoint(x: p1.x - headLen * cos(angle + spread), y: p1.y - headLen * sin(angle + spread))
                let shaftEnd = CGPoint(x: p1.x - headLen * 0.72 * cos(angle), y: p1.y - headLen * 0.72 * sin(angle))

                var shaft = Path()
                shaft.move(to: p0)
                shaft.addLine(to: shaftEnd)
                context.stroke(shaft, with: shadowStyle, style: shadowStroke)
                context.stroke(shaft, with: inkShading, style: roundStyle)

                var head = Path()
                head.move(to: p1)
                head.addLine(to: w1)
                head.addLine(to: w2)
                head.closeSubpath()
                context.fill(head, with: inkShading)
                context.stroke(head, with: shadowStyle, lineWidth: 1)

            case .box:
                guard let first = element.points.first, let last = element.points.last else { continue }
                let p0 = toCanvas(first)
                let p1 = toCanvas(last)
                let box = CGRect(
                    x: min(p0.x, p1.x),
                    y: min(p0.y, p1.y),
                    width: abs(p1.x - p0.x),
                    height: abs(p1.y - p0.y)
                )
                guard box.width > 4, box.height > 4 else { continue }
                let path = Path(roundedRect: box, cornerRadius: min(6, min(box.width, box.height) * 0.25))
                context.stroke(path, with: shadowStyle, style: shadowStroke)
                context.stroke(path, with: inkShading, style: roundStyle)

            case .pin:
                guard let first = element.points.first else { continue }
                let center = toCanvas(first)
                let radius: CGFloat = 13
                let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                context.fill(circle, with: inkShading)
                context.stroke(circle, with: .color(Color.ripul(system: .white)), lineWidth: 2)
                let textColor = (element.ink == .white || element.ink == .amber)
                    ? Color.ripul(system: .black)
                    : Color.ripul(system: .white)
                let numeral = Text("\(element.pinNumber ?? 1)")
                    .font(.ripul(.caption, weight: .bold))
                    .foregroundStyle(textColor)
                context.draw(context.resolve(numeral), at: center, anchor: .center)
            }
        }
    }
}

// MARK: - QA Overlays (Alignment Grid · Draggable Hairline Guides · Eyedropper Loupe)

/// Tracks an interactive QA reticle (hairline guides or colour eyedropper).
/// - The first touch brings the reticle under the finger so you land near the target immediately.
/// - Every subsequent touch-and-drag moves the reticle 1:1 relatively from where you left it,
///   never snapping back under your finger so your finger stays clear of what you're inspecting.
struct NativeChatReticleDragState: Equatable, Sendable {
    var position: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var hasPlaced: Bool = false
    var activeTouchLocation: CGPoint? = nil
    private var previousTouchLocation: CGPoint? = nil

    @discardableResult
    mutating func handleDragChanged(location: CGPoint, in imageRect: CGRect) -> CGPoint {
        guard imageRect.width > 1, imageRect.height > 1 else { return position }
        if let prev = previousTouchLocation {
            let dx = (location.x - prev.x) / imageRect.width
            let dy = (location.y - prev.y) / imageRect.height
            position = CGPoint(
                x: min(max(position.x + dx, 0), 1),
                y: min(max(position.y + dy, 0), 1)
            )
        } else if !hasPlaced {
            let nx = min(max((location.x - imageRect.minX) / imageRect.width, 0), 1)
            let ny = min(max((location.y - imageRect.minY) / imageRect.height, 0), 1)
            position = CGPoint(x: nx, y: ny)
            hasPlaced = true
        }
        previousTouchLocation = location
        activeTouchLocation = location
        return position
    }

    mutating func handleDragEnded() {
        previousTouchLocation = nil
        activeTouchLocation = nil
    }

    mutating func reset(to point: CGPoint = CGPoint(x: 0.5, y: 0.5)) {
        position = point
        hasPlaced = false
        previousTouchLocation = nil
        activeTouchLocation = nil
    }

    /// Position with gentle magnetic snap to the 50% centerlines (used by hairline guides).
    func snappedPosition(threshold: CGFloat = 0.012) -> CGPoint {
        CGPoint(
            x: abs(position.x - 0.5) < threshold ? 0.5 : position.x,
            y: abs(position.y - 0.5) < threshold ? 0.5 : position.y
        )
    }
}

/// Shared interactive state between the QA canvas overlay and its bottom Liquid Glass rail
/// so `NativeChatZoomableImage` never changes structural identity when toggling QA tools.
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatQAOverlayState {
    var guideDrag = NativeChatReticleDragState()
    var eyedropperDrag = NativeChatReticleDragState()
    var sampled: NativeChatSampledColor? = nil
    var loupeImage: NativeChatImagePreloader.PlatformImage? = nil
    var copiedHex = false
    var cachedCG: CGImage? = nil
    var cachedImageId: ObjectIdentifier? = nil

    mutating func prepare(for mode: NativeChatQAOverlayMode, image: NativeChatImagePreloader.PlatformImage) {
        guideDrag.reset()
        eyedropperDrag.reset()
        copiedHex = false
        let imgId = ObjectIdentifier(image)
        if cachedImageId != imgId {
            cachedCG = nil
            cachedImageId = imgId
            sampled = nil
            loupeImage = nil
        }
        if mode == .eyedropper {
            if cachedCG == nil {
                cachedCG = NativeChatImageToolsEngine.uprightCGImage(from: image)
            }
            updateSample(at: eyedropperDrag.position)
        }
    }

    mutating func updateSample(at norm: CGPoint) {
        guard let cg = cachedCG else { return }
        guard let color = NativeChatImageToolsEngine.samplePixel(in: cg, normalizedPoint: norm) else { return }
        sampled = color
        copiedHex = false
        if let patch = NativeChatImageToolsEngine.cropLoupePatch(in: cg, pixelX: color.pixelX, pixelY: color.pixelY) {
            loupeImage = NativeChatImageToolsEngine.platformImage(from: patch)
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatQAOverlayCanvas: View {
    let mode: NativeChatQAOverlayMode
    let image: NativeChatImagePreloader.PlatformImage
    @Binding var state: NativeChatQAOverlayState

    @State private var canvasSize: CGSize = CGSize(width: 340, height: 500)

    private var fittedRect: CGRect {
        NativeChatImageToolsEngine.fittedImageRect(imageSize: image.size, in: canvasSize)
    }

    var body: some View {
        Group {
            switch mode {
            case .none:
                EmptyView()
            case .grid:
                gridOverlay
                    .allowsHitTesting(false)
            case .guides:
                guidesOverlay
            case .eyedropper:
                eyedropperOverlay
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
            if newSize.width > 10, newSize.height > 10 { canvasSize = newSize }
        }
        .onChange(of: mode, initial: true) { _, next in
            state.prepare(for: next, image: image)
        }
    }

    // MARK: Grid

    private var gridOverlay: some View {
        Canvas { context, _ in
            let r = fittedRect
            guard r.width > 10, r.height > 10 else { return }
            let minorColor = Color.ripul(system: .systemCyan).opacity(0.32)
            let majorColor = Color.ripul(system: .systemCyan).opacity(0.70)

            var minor = Path()
            for step in 1..<10 where step != 5 {
                let frac = CGFloat(step) / 10.0
                let x = r.minX + r.width * frac
                let y = r.minY + r.height * frac
                minor.move(to: CGPoint(x: x, y: r.minY))
                minor.addLine(to: CGPoint(x: x, y: r.maxY))
                minor.move(to: CGPoint(x: r.minX, y: y))
                minor.addLine(to: CGPoint(x: r.maxX, y: y))
            }
            context.stroke(minor, with: .color(minorColor), lineWidth: 0.75)

            var center = Path()
            center.move(to: CGPoint(x: r.midX, y: r.minY))
            center.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            center.move(to: CGPoint(x: r.minX, y: r.midY))
            center.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            context.stroke(center, with: .color(majorColor), lineWidth: 1.25)

            let border = Path(r)
            context.stroke(border, with: .color(majorColor), lineWidth: 1)
        }
        .accessibilityIdentifier("NativeChat.imageViewer.qa.grid")
    }

    // MARK: Draggable Crosshair Alignment Guides

    private var guidesOverlay: some View {
        let r = fittedRect
        let display = state.guideDrag.snappedPosition()
        let xPos = r.minX + r.width * display.x
        let yPos = r.minY + r.height * display.y

        return ZStack {
            // Vertical & horizontal hairlines
            Rectangle()
                .fill(Color.ripul(system: .systemCyan))
                .frame(width: 1.25, height: r.height)
                .shadow(color: Color.ripul(system: .black).opacity(0.6), radius: 1)
                .position(x: xPos, y: r.midY)
                .allowsHitTesting(false)

            Rectangle()
                .fill(Color.ripul(system: .systemCyan))
                .frame(width: r.width, height: 1.25)
                .shadow(color: Color.ripul(system: .black).opacity(0.6), radius: 1)
                .position(x: r.midX, y: yPos)
                .allowsHitTesting(false)

            // Crosshair ring
            Circle()
                .strokeBorder(Color.ripul(system: .systemCyan), lineWidth: 2)
                .frame(width: 24, height: 24)
                .position(x: xPos, y: yPos)
                .allowsHitTesting(false)

            // Subtle offset tether & trackpad puck while steering remotely
            if let touch = state.guideDrag.activeTouchLocation {
                offsetLeashOverlay(from: touch, to: CGPoint(x: xPos, y: yPos), tint: Color.ripul(system: .systemCyan))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    _ = state.guideDrag.handleDragChanged(location: value.location, in: r)
                }
                .onEnded { _ in
                    state.guideDrag.handleDragEnded()
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.qa.guides")
    }

    // MARK: Eyedropper Colour Loupe

    private var eyedropperOverlay: some View {
        let r = fittedRect
        let ptX = r.minX + r.width * state.eyedropperDrag.position.x
        let ptY = r.minY + r.height * state.eyedropperDrag.position.y
        // Keep the magnified loupe offset away from both the reticle and an active finger.
        let defaultLoupeY: CGFloat = ptY > 110 ? ptY - 76 : ptY + 76
        let loupeX = min(max(ptX, 52), max(52, canvasSize.width - 52))
        let loupeY: CGFloat = {
            if let touch = state.eyedropperDrag.activeTouchLocation,
               hypot(touch.x - loupeX, touch.y - defaultLoupeY) < 68 {
                let altY = defaultLoupeY < ptY ? ptY + 76 : ptY - 76
                if altY > 52 && altY < canvasSize.height - 52 {
                    return altY
                }
            }
            return defaultLoupeY
        }()

        return ZStack {
            // Target reticle
            Circle()
                .strokeBorder(Color.ripul(system: .white), lineWidth: 2)
                .frame(width: 18, height: 18)
                .shadow(color: Color.ripul(system: .black).opacity(0.8), radius: 2)
                .position(x: ptX, y: ptY)
                .allowsHitTesting(false)

            // Magnified pixel loupe
            ZStack {
                if let loupeImage = state.loupeImage {
                    #if os(iOS)
                    Image(uiImage: loupeImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 82, height: 82)
                        // scroll-ok: isolated circular eyedropper loupe
                        .clipShape(Circle())
                    #elseif os(macOS)
                    Image(nsImage: loupeImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 82, height: 82)
                        // scroll-ok: isolated circular eyedropper loupe
                        .clipShape(Circle())
                    #endif
                }
                Rectangle()
                    .strokeBorder(Color.ripul(system: .white), lineWidth: 1.5)
                    .frame(width: 7, height: 7)
                Circle()
                    .strokeBorder(state.sampled?.swiftUIColor ?? Color.ripul(system: .white), lineWidth: 5)
                    .frame(width: 86, height: 86)
                Circle()
                    .strokeBorder(Color.ripul(system: .black).opacity(0.55), lineWidth: 1)
                    .frame(width: 88, height: 88)
            }
            .shadow(color: Color.ripul(system: .black).opacity(0.4), radius: 6, y: 2)
            .position(x: loupeX, y: loupeY)
            .allowsHitTesting(false)

            // Subtle offset tether & trackpad puck while steering remotely
            if let touch = state.eyedropperDrag.activeTouchLocation {
                offsetLeashOverlay(from: touch, to: CGPoint(x: ptX, y: ptY), tint: Color.ripul(system: .white))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let next = state.eyedropperDrag.handleDragChanged(location: value.location, in: r)
                    state.updateSample(at: next)
                }
                .onEnded { _ in
                    state.eyedropperDrag.handleDragEnded()
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.qa.eyedropper")
    }

    @ViewBuilder
    private func offsetLeashOverlay(from touch: CGPoint, to reticle: CGPoint, tint: Color) -> some View {
        let distance = hypot(touch.x - reticle.x, touch.y - reticle.y)
        if distance > 24 {
            ZStack {
                Path { path in
                    path.move(to: touch)
                    path.addLine(to: reticle)
                }
                .stroke(tint.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(tint.opacity(0.55), lineWidth: 1.25))
                    .position(touch)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Reserved bottom Liquid Glass rail for QA mode (occupies the exact same bottom zone
/// as View, Compare, and Markup — keeping the image canvas unobstructed).
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatQABottomRail: View {
    let mode: NativeChatQAOverlayMode
    let image: NativeChatImagePreloader.PlatformImage
    @Binding var state: NativeChatQAOverlayState

    private var pixelDims: CGSize {
        NativeChatImageToolsEngine.pixelSize(of: image)
    }

    var body: some View {
        HStack(spacing: 10) {
            switch mode {
            case .none:
                EmptyView()
            case .grid:
                Spacer(minLength: 0)
                RipulHUDReadout("10×10 grid · centerlines", surface: .plain)
                Spacer(minLength: 0)
            case .guides:
                let display = state.guideDrag.snappedPosition()
                let pxX = Int(round(display.x * max(1, pixelDims.width)))
                let pxY = Int(round(display.y * max(1, pixelDims.height)))
                RipulHUDReadout(
                    "X \(pxX) px (\(Int(round(display.x * 100)))%) · Y \(pxY) px (\(Int(round(display.y * 100)))%)",
                    surface: .plain
                )
                .accessibilityIdentifier("NativeChat.imageViewer.qa.guidesReadout")
                Spacer(minLength: 8)
                RipulGlassActionButton("Center", systemImage: "scope", size: .compact) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        state.guideDrag.reset()
                    }
                }
                .accessibilityIdentifier("NativeChat.imageViewer.qa.guidesReset")
            case .eyedropper:
                Spacer(minLength: 0)
                if let sampled = state.sampled {
                    Button {
                        copyHex(sampled.hex)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(sampled.swiftUIColor)
                                .frame(width: 18, height: 18)
                                .overlay(Circle().strokeBorder(Color.ripul(system: .white).opacity(0.8), lineWidth: 1))
                            Text(sampled.hex)
                                .font(.ripul(.subheadline, weight: .semibold))
                                .monospaced()
                                .foregroundStyle(Color.ripul(.text))
                            Text("(\(sampled.pixelX), \(sampled.pixelY))")
                                .font(.ripul(.caption))
                                .monospacedDigit()
                                .foregroundStyle(Color.ripul(.textSecondary))
                            Image(systemName: state.copiedHex ? "checkmark" : "doc.on.doc")
                                .font(.ripulIcon(size: 13, weight: .semibold))
                                .foregroundStyle(state.copiedHex ? Color.accentColor : Color.ripul(.textSecondary))
                        }
                        .padding(.horizontal, 16)
                        .frame(height: RipulGlassControlSize.regular.height)
                        .contentShape(Capsule())
                        .ripulGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy colour \(sampled.hex)")
                    .accessibilityIdentifier("NativeChat.imageViewer.qa.copyHex")
                } else {
                    RipulHUDReadout("Drag to sample pixel colour", surface: .plain)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: RipulGlassControlSize.regular.height)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func copyHex(_ hex: String) {
        #if os(iOS)
        UIPasteboard.general.string = hex
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        #endif
        state.copiedHex = true
    }
}

// MARK: - Image Info & Quick Actions Sheet

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatImageInfoPopover: View {
    let attachment: NativeChatImageAttachment
    let index: Int
    let totalCount: Int
    let loadedImage: NativeChatImagePreloader.PlatformImage?
    let onReferenceInReply: (() -> Void)?
    let onAttachOriginalToReply: (() -> Void)?
    let onCopyImage: (() -> Void)?

    @State private var copiedFeedback = false

    private var pixelDims: (Int, Int)? {
        if let loadedImage {
            let sz = NativeChatImageToolsEngine.pixelSize(of: loadedImage)
            if sz.width > 0, sz.height > 0 { return (Int(round(sz.width)), Int(round(sz.height))) }
        }
        if let w = attachment.width, let h = attachment.height, w > 0, h > 0 {
            return (w, h)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(attachment.name ?? "Image #\(index + 1)")
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(2)
                Spacer()
                if totalCount > 1 {
                    Text("#\(index + 1) of \(totalCount)")
                        .font(.ripul(.caption2, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                if let (w, h) = pixelDims {
                    infoRow("Dimensions", "\(w) × \(h) px")
                    infoRow("Aspect ratio", NativeChatImageToolsEngine.aspectRatioLabel(width: w, height: h))
                }
                infoRow("Format", attachment.mediaType)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.ripul(.text).opacity(0.05))
            )

            VStack(spacing: 6) {
                if let onReferenceInReply {
                    actionRow(
                        title: totalCount > 1 ? "Reply about image #\(index + 1)" : "Reply about this image",
                        systemImage: "arrowshape.turn.up.left",
                        id: "NativeChat.imageViewer.info.reference",
                        action: onReferenceInReply
                    )
                }
                if let onAttachOriginalToReply {
                    actionRow(
                        title: "Attach image to reply",
                        systemImage: "paperclip",
                        id: "NativeChat.imageViewer.info.attach",
                        action: onAttachOriginalToReply
                    )
                }
                if let onCopyImage {
                    actionRow(
                        title: copiedFeedback ? "Copied to clipboard" : "Copy image",
                        systemImage: copiedFeedback ? "checkmark" : "doc.on.doc",
                        id: "NativeChat.imageViewer.info.copy"
                    ) {
                        onCopyImage()
                        copiedFeedback = true
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 260, maxWidth: 320)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.imageViewer.infoPopover")
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key)
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
            Spacer()
            Text(value)
                .font(.ripul(.caption, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.ripul(.text))
        }
    }

    private func actionRow(title: String, systemImage: String, emphasized: Bool = false, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.ripulIcon(size: 14, weight: .medium))
                    .foregroundStyle(emphasized ? Color.accentColor : Color.ripul(.text))
                    .frame(width: 20)
                Text(title)
                    .font(.ripul(.subheadline, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(Color.ripul(.text).opacity(0.07))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Shared Private Helpers

@available(iOS 16.0, macOS 14.0, *)
private func platformImageView(_ image: NativeChatImagePreloader.PlatformImage) -> some View {
    #if os(iOS)
    Image(uiImage: image)
        .resizable()
        .scaledToFit()
    #elseif os(macOS)
    Image(nsImage: image)
        .resizable()
        .scaledToFit()
    #endif
}
