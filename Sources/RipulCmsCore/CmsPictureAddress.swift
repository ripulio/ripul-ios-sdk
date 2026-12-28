import Foundation

/// Where the picture is in whatever a column holds, wherever one is drawn: the web's `pictureAddress` and `storedPicture`
/// (`cmsFileAnswer.ts`), held to `cmsFileAnswer.cases.json`. A form's photo is its bytes, its address, or
/// `cms-file://<store>/<file>` for one in the site's own file store, which is asked for as the person looking.
package enum CmsPictureAddress {
    private static let scheme = "cms-file://"
    private static let endings = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".avif", ".heic"]

    /// Whether a column holds an answer from a form rather than text.
    package static func isAnswer(_ value: CmsJSON?) -> Bool {
        switch value {
        case .object?: return true
        case .string(let text)?: return text.first == "{" || text.prefix(40).drop(while: \.isWhitespace).first == "{"
        default: return false
        }
    }

    /// Any other text is as it was; a file that isn't a picture is "".
    package static func address(_ value: CmsJSON?) -> String {
        guard case .string(let given)? = value else {
            if case .object(let fields)? = value { return address(fields) }
            return ""
        }
        guard isAnswer(value) else { return given.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let quick = longAnswer(given) { return quick }
        guard let read = try? JSONDecoder().decode(CmsJSON.self, from: Data(given.utf8)), case .object(let fields) = read else { return "" } // main-thread-ok: a stored picture's hundred bytes; one with its own megabyte is read by longAnswer
        return address(fields)
    }

    /// The store and the file a `cms-file://` address names; nil for any other address.
    package static func stored(_ address: String) -> (store: String, fileId: String)? {
        guard address.hasPrefix(scheme) else { return nil }
        let parts = address.dropFirst(scheme.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              let store = String(parts[0]).removingPercentEncoding, let fileId = String(parts[1]).removingPercentEncoding else { return nil }
        return (store, fileId)
    }

    private static func address(_ fields: [String: CmsJSON]) -> String {
        func text(_ key: String) -> String { if case .string(let s)? = fields[key] { return s }; return "" }
        let kind = text("mimeType"), data = text("dataUrl"), name = text("name").lowercased()
        guard kind.isEmpty ? data.hasPrefix("data:image/") || endings.contains(where: name.hasSuffix) : kind.lowercased().hasPrefix("image/") else { return "" }
        let store = text("store"), file = text("fileId")
        if !store.isEmpty, !file.isEmpty { return "\(scheme)\(encoded(store))/\(encoded(file))" }
        return data.isEmpty ? text("url") : data
    }

    /// `encodeURIComponent`, so both platforms write one address.
    private static func encoded(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")) ?? part
    }

    /// A photo written with its bytes last, as the forms write one: its data without reading a megabyte of JSON as a row is drawn.
    private static func longAnswer(_ text: String) -> String? {
        guard text.utf8.count > 4096, text.hasSuffix("\"}") else { return nil }
        let head = text.prefix(1024)
        guard head.contains("\"mimeType\":\"image/"), let start = head.range(of: "\"dataUrl\":\"data:image/") else { return nil }
        let from = text.index(start.lowerBound, offsetBy: "\"dataUrl\":\"".count)
        return String(text[from..<text.index(text.endIndex, offsetBy: -2)])
    }
}
