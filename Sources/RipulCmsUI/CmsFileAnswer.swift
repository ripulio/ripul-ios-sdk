import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The answer a `file` or `image` input holds, and what of it both platforms agree on: the web's `cmsFileAnswer.ts`, held to
/// `cmsFileAnswer.cases.json`. A form's draft keeps the answer as the text that is saved, which may be a megabyte: it is put
/// together and read off the main thread, and only handed on there.
struct CmsFileAnswer: Equatable, Sendable {
    var name: String
    var mimeType: String
    var size: Int
    /// The file itself.
    var dataUrl: String?
    /// Or where it is.
    var url: String?
    /// Or which of the site's own files it is: the file store and the file's id in it.
    var store: String?
    var fileId: String?

    init(name: String, mimeType: String, size: Int, dataUrl: String? = nil) {
        (self.name, self.mimeType, self.size, self.dataUrl) = (name, mimeType, size, dataUrl)
    }

    /// What a column or a draft holds; nil when that is no file. An address alone, or a picture's data alone, is one too.
    init?(_ raw: CmsJSON?) {
        switch raw {
        case .object(let fields)?:
            func text(_ key: String) -> String? { fields.string(key).flatMap { $0.isEmpty ? nil : $0 } }
            let kept = text("store") != nil && text("fileId") != nil
            guard text("name") != nil || text("dataUrl") != nil || text("url") != nil || kept else { return nil }
            var size = 0
            if case .number(let n)? = fields["size"], let whole = Int(exactly: n.rounded()) { size = whole }
            self.init(name: text("name") ?? "Attachment", mimeType: text("mimeType") ?? "", size: size, dataUrl: text("dataUrl"))
            url = text("url")
            if kept { (store, fileId) = (text("store"), text("fileId")) }
        case .string(let given)?:
            let text = given.trimmingCharacters(in: .whitespacesAndNewlines), start = text.prefix(11).lowercased()
            if text.hasPrefix("{") {
                guard let fields = try? JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)), case .object = fields else { return nil } // main-thread-ok: whoever shows an answer reads it in a task of its own
                self.init(fields)
            } else if start.hasPrefix("http://") || start.hasPrefix("https://") {
                let path = text.prefix { $0 != "?" && $0 != "#" }
                let last = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
                let picture = ["png", "jpg", "jpeg", "webp", "gif", "avif"].contains((last as NSString).pathExtension.lowercased())
                self.init(name: last.isEmpty ? "Attachment" : last, mimeType: picture ? "image/*" : "", size: 0)
                url = text
            } else if start.hasPrefix("data:image/") {
                self.init(name: "Image", mimeType: "image/*", size: Self.bytes(inDataURL: text), dataUrl: text)
            } else { return nil }
        default: return nil
        }
    }

    var isPicture: Bool { mimeType.hasPrefix("image/") }

    /// The text that is saved, its fields in the order the website writes them.
    var saved: String {
        func quoted(_ text: String) -> String {
            let encoder = JSONEncoder() // main-thread-ok: a name at a time, never the file
            encoder.outputFormatting = .withoutEscapingSlashes
            return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"" // main-thread-ok: a name
        }
        var fields = ["\"name\":\(quoted(name))", "\"mimeType\":\(quoted(mimeType))", "\"size\":\(size)"]
        // Base64 has nothing in it to write another way.
        if let dataUrl { fields.append("\"dataUrl\":\"\(dataUrl)\"") }
        if let url { fields.append("\"url\":\(quoted(url))") }
        if let store, let fileId { fields.append("\"store\":\(quoted(store)),\"fileId\":\(quoted(fileId))") }
        return "{" + fields.joined(separator: ",") + "}"
    }

    /// The file's bytes, when the answer has them itself.
    var data: Data? {
        guard let dataUrl, let comma = dataUrl.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(dataUrl[dataUrl.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    static func bytes(inDataURL text: String) -> Int {
        let body = text.firstIndex(of: ",").map { text[text.index(after: $0)...] } ?? text[...]
        return max(0, body.utf8.count * 3 / 4 - (body.hasSuffix("==") ? 2 : body.hasSuffix("=") ? 1 : 0))
    }

    static func words(forSize bytes: Int) -> String {
        guard bytes >= 0 else { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let posix = Locale(identifier: "en_US_POSIX")
        return bytes < 1024 * 1024 ? String(format: "%.1f KB", locale: posix, Double(bytes) / 1024)
            : String(format: "%.1f MB", locale: posix, Double(bytes) / 1_048_576)
    }

    /// Why a file isn't taken, or nil: too big, or none of the kinds `accept` names (`image/*`, `application/pdf`, `.docx`).
    static func refusal(name: String, size: Int, type: String, maxSizeMb: Double?, accept: String?) -> String? {
        let most = maxSizeMb ?? 20
        if Double(size) > max(0.1, most) * 1_048_576 {
            return "\"\(name)\" is \(words(forSize: size)), which exceeds the \(CmsActionForm.numberString(most)) MB limit."
        }
        let rules = rules(accept), mime = type.lowercased(), ending = "." + (name as NSString).pathExtension.lowercased()
        let taken = rules.isEmpty || rules.contains { rule in
            rule == "*/*" || (rule.hasSuffix("/*") ? mime.hasPrefix(rule.dropLast()) : rule.hasPrefix(".") ? ending == rule : mime == rule)
        }
        return taken ? nil : "\"\(name)\" does not match the accepted file types (\(accept ?? ""))."
    }

    private static func rules(_ accept: String?) -> [String] {
        (accept ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    /// What the system's file picker shows for `accept`. Anything it names that iOS has no kind for leaves every file to choose from.
    static func kinds(accept: String?, picture: Bool) -> [UTType] {
        let kinds = rules(accept).map { rule -> UTType? in
            switch rule {
            case "image/*": return .image
            case "video/*": return .movie
            case "audio/*": return .audio
            case "text/*": return .text
            default:
                if rule.hasPrefix(".") { return UTType(filenameExtension: String(rule.dropFirst())) }
                // One iOS has no name for comes back made up, and no file is of it.
                return UTType(mimeType: rule).flatMap { $0.isDynamic ? nil : $0 }
            }
        }
        if kinds.isEmpty { return [picture ? .image : .item] }
        return kinds.contains(nil) ? [.item] : kinds.compactMap { $0 }
    }

    struct Picture: Equatable { var type: String; var width, height: Int }

    /// What a chosen picture is sent as: drawn again, so that it is its pixels and nothing the camera wrote beside them, and no
    /// bigger than `most` either way (0 for as it is). A small PNG stays one; a GIF and an SVG go as they are (nil).
    static func picture(type: String, width: Int, height: Int, most: Int) -> Picture? {
        guard type != "image/svg+xml", type != "image/gif", width > 0, height > 0 else { return nil }
        let scale = most > 0 ? min(1, Double(most) / Double(width), Double(most) / Double(height)) : 1
        return Picture(type: type == "image/png" && scale == 1 ? "image/png" : "image/jpeg",
                       width: max(1, Int((Double(width) * scale).rounded())), height: max(1, Int((Double(height) * scale).rounded())))
    }

    /// A picture's name once it is a JPEG or a PNG: `IMG_1.HEIC` sent as a JPEG is `IMG_1.jpg`.
    static func pictureName(_ name: String, type: String) -> String {
        let endings = type == "image/png" ? ["png"] : ["jpg", "jpeg"]
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
        if let dot, endings.contains(name[name.index(after: dot)...].lowercased()) { return name }
        let stem = dot.map { String(name[..<$0]) } ?? name
        return (stem.isEmpty ? "Photo" : stem) + "." + endings[0]
    }

    enum Problem: LocalizedError {
        case unreadable, refused(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: return "That picture couldn’t be opened. Choose another."
            case .refused(let words): return words
            }
        }
    }

    /// The answer a chosen file makes. Reads, draws and writes it, so never on the main thread.
    static func chosen(_ file: URL, name: String, type: String, asPicture: Bool, input: CmsActionInputDef) async throws -> CmsFileAnswer {
        if let no = refusal(name: name, size: 0, type: type, maxSizeMb: input.maxSizeMb, accept: input.accept ?? (asPicture ? "image/*" : nil)) {
            throw Problem.refused(no)
        }
        var answer = CmsFileAnswer(name: name, mimeType: type.isEmpty ? "application/octet-stream" : type, size: 0)
        var bytes: Data?
        if asPicture || type.hasPrefix("image/"), type != "image/svg+xml" {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let size = pixels(of: source) else { throw Problem.unreadable }
            if let wanted = picture(type: type, width: size.width, height: size.height, most: Int(input.maxDimension ?? 1600)) {
                guard let drawn = drawnAgain(source, as: wanted) else { throw Problem.unreadable }
                bytes = drawn
                answer.mimeType = wanted.type
                answer.name = pictureName(name, type: wanted.type)
            }
        }
        let data = try bytes ?? Data(contentsOf: file) // main-thread-ok: an async function of no actor
        if let no = refusal(name: answer.name, size: data.count, type: type, maxSizeMb: input.maxSizeMb, accept: nil) { throw Problem.refused(no) }
        answer.size = data.count
        answer.dataUrl = "data:\(answer.mimeType);base64," + data.base64EncodedString()
        return answer
    }

    /// Its size the right way up: a phone writes a photo as its sensor saw it, and beside it which way it was held.
    private static func pixels(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (about[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? (height, width) : (width, height)
    }

    private static func drawnAgain(_ source: CGImageSource, as wanted: Picture) -> Data? {
        let size: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(wanted.width, wanted.height)]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, size as CFDictionary) else { return nil }
        if wanted.type == "image/jpeg", ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
            // See-through parts would come out black.
            guard let paper = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            paper.setFillColor(gray: 1, alpha: 1)
            paper.fill(whole)
            paper.draw(image, in: whole)
            guard let flat = paper.makeImage() else { return nil }
            image = flat
        }
        let data = NSMutableData(), kind = wanted.type == "image/png" ? UTType.png : .jpeg
        guard let target = CGImageDestinationCreateWithData(data, kind.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}
