import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Files on their way from a form to a site's backend. A mutation carries each by a short name in a private input, so
/// no function, log or cache of the site sees more than that. The host's transport turns the name back into the file
/// as it sends the request.
public enum CmsUploads {
    struct File { let url: URL; let name, type: String }
    enum Problem: Error { case missing }

    private static let lock = NSLock()
    private static var files = [String: File]()

    /// The name `file` goes by until it is forgotten.
    static func keep(_ file: File) -> String {
        let name = "cms-file:" + UUID().uuidString.lowercased()
        lock.withLock { files[name] = file }
        return name
    }

    static func forget(_ name: String) { lock.withLock { files[name] = nil } }

    /// A name a file can have on the phone: no path in it, not hidden, and not too long, its extension kept.
    static func filename(_ name: String) -> String {
        let plain = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        let ext = (plain as NSString).pathExtension, stem = (plain as NSString).deletingPathExtension
        let short = String(stem.prefix(100))
        return short.isEmpty ? "File" + (ext.isEmpty ? "" : "." + ext) : ext.isEmpty ? short : short + "." + ext
    }

    /// A picture as its pixels alone, upright and as a JPEG: nobody chose to send where or when it was taken, and every
    /// device can open it. Nil for any other file.
    static func picture(_ file: URL) -> Data? {
        let size: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 4096]
        let data = NSMutableData()
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let type = CGImageSourceGetType(source),
              UTType(type as String)?.conforms(to: .image) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, size as CFDictionary),
              let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }

    /// `body` as a form with its files in it, nested fields as `record[files][0][image]`. Nil when it names no file.
    /// Reads the files, so call it off the main thread.
    public static func form(_ body: [String: CmsJSON]) throws -> (contentType: String, data: Data)? {
        var parts = [(key: String, value: String)]()
        func flatten(_ value: CmsJSON, _ key: String) {
            switch value {
            case .object(let fields): for (name, child) in fields.sorted(by: { $0.key < $1.key }) { flatten(child, key + "[\(name)]") }
            case .array(let items): for item in items { flatten(item, key + "[]") }
            case .null: parts.append((key, ""))
            default: parts.append((key, CmsCards.text(value)))
            }
        }
        for (name, value) in body.sorted(by: { $0.key < $1.key }) { flatten(value, name) }
        guard parts.contains(where: { $0.value.hasPrefix("cms-file:") }) else { return nil }
        let boundary = "ripul-" + UUID().uuidString
        var data = Data()
        for part in parts {
            func quoted(_ text: String) -> String {
                text.replacingOccurrences(of: "\"", with: "%22").components(separatedBy: .newlines).joined(separator: " ")
            }
            data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(quoted(part.key))\"".utf8))
            if part.value.hasPrefix("cms-file:") {
                guard let file = lock.withLock({ files[part.value] }) else { throw Problem.missing }
                data.append(Data("; filename=\"\(quoted(file.name))\"\r\nContent-Type: \(file.type)\r\n\r\n".utf8))
                data.append(try Data(contentsOf: file.url)) // main-thread-ok: the host's transport calls it, off the main actor
            } else {
                data.append(Data("\r\n\r\n\(part.value)".utf8))
            }
            data.append(Data("\r\n".utf8))
        }
        data.append(Data("--\(boundary)--\r\n".utf8))
        return ("multipart/form-data; boundary=\(boundary)", data)
    }
}

/// `attachments` on a compact, multiline text input: a paperclip beside it, and the photos and files kept with the record
/// under it. Those chosen before the record is saved follow it once it is.
public struct CmsInputAttachments: Codable, Equatable {
    /// Lists the record's files: `id`, `name` with its extension, the `url` it opens from and a small `thumb`.
    public var querySlug: String
    /// What names the record to the query and to both mutations, templates over the record, the form's values and, for a
    /// new one, what saving it answered. A record that can't fill them yet isn't saved.
    public var params: [String: String]
    /// Keeps one more file, its `file` input, with the record.
    public var add: String
    /// Takes one away, by its `id` as `file_id`.
    public var remove: String
    public var title: String?
    /// A question before one is taken away. Without one it goes at once.
    public var removeMessage: String?
}
