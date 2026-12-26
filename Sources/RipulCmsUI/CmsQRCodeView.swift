import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The `qrCode` node: a code a camera reads, in the site's colours. One pixel of the picture is one module, drawn
/// without smoothing at whatever size the node has. Made away from the main thread and kept, so a row that comes
/// back has its code at once; until then its ground stands in its place.
struct CmsQRCodeView: View {
    let code: CmsPrimitive.QRCode
    let ink: Color
    let paper: Color
    let label: String?
    @State private var picture: CGImage?

    init(code: CmsPrimitive.QRCode, ink: Color, paper: Color, label: String?) {
        self.code = code
        self.ink = ink
        self.paper = paper
        self.label = label
        _picture = State(initialValue: CmsQRCode.kept(code))
    }

    @Environment(\.self) private var environment

    /// The site's two colours, the darker one for the code: many cameras can't read a light code on a dark ground,
    /// which is what a dark theme's text and paper would make.
    private var colours: (ink: Color, paper: Color) {
        func light(_ colour: Color) -> Float {
            let c = colour.resolve(in: environment)
            return 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
        }
        return light(ink) <= light(paper) ? (ink, paper) : (paper, ink)
    }

    var body: some View {
        let (ink, paper) = colours
        ZStack {
            paper
            if let picture {
                Image(decorative: picture, scale: 1)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .foregroundStyle(ink)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label ?? "QR code")
        .accessibilityAddTraits(.isImage)
        .task(id: code) { picture = await CmsQRCode.picture(code) }
    }
}

enum CmsQRCode {
    private final class Kept { let picture: CGImage; init(_ picture: CGImage) { self.picture = picture } }
    private static let made: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.countLimit = 40
        return cache
    }()
    private static let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    private static func key(_ code: CmsPrimitive.QRCode) -> NSString { "\(code.level)\(code.quietZone) \(code.value)" as NSString }

    static func kept(_ code: CmsPrimitive.QRCode) -> CGImage? { made.object(forKey: key(code))?.picture }

    /// The code as a mask: its dark modules, and `quietZone` clear ones all round. Nil when it holds more than a code can.
    static func picture(_ code: CmsPrimitive.QRCode) async -> CGImage? {
        if let kept = kept(code) { return kept }
        return await Task.detached(priority: .userInitiated) {
            guard let modules = modules(code.value, level: code.level), let picture = mask(modules, quietZone: code.quietZone) else { return nil }
            made.setObject(Kept(picture), forKey: key(code))
            return picture
        }.value
    }

    /// Row by row, true where a module is dark, with nothing round them.
    static func modules(_ value: String, level: String) -> [[Bool]]? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(value.utf8)
        generator.correctionLevel = level
        guard let image = generator.outputImage, !image.extent.isEmpty, !image.extent.isInfinite else { return nil }
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        context.render(image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let dark = (0..<height).map { y in (0..<width).map { x in pixels[(y * width + x) * 4] < 128 } }
        // The generator leaves a margin of its own, which isn't the node's to keep.
        guard let top = dark.firstIndex(where: { $0.contains(true) }), let bottom = dark.lastIndex(where: { $0.contains(true) }),
              let left = dark[top].firstIndex(of: true), let right = dark[top].lastIndex(of: true), right - left == bottom - top else { return nil }
        return dark[top...bottom].map { Array($0[left...right]) }
    }

    private static func mask(_ modules: [[Bool]], quietZone: Int) -> CGImage? {
        let side = modules.count + quietZone * 2
        guard let drawing = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        drawing.setFillColor(gray: 0, alpha: 1)
        for (y, row) in modules.enumerated() {
            for (x, dark) in row.enumerated() where dark {
                // The drawing's origin is at the bottom.
                drawing.fill(CGRect(x: x + quietZone, y: side - 1 - (y + quietZone), width: 1, height: 1))
            }
        }
        return drawing.makeImage()
    }
}
