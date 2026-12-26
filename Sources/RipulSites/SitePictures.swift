#if os(iOS)
import ImageIO
import UIKit
import RipulAgentCore

/// Each site's home page as it last looked on this device, for the list of sites. Pictures only: a
/// site nobody has opened here has none, and losing them loses nothing.
actor SitePictures {
    static let shared = SitePictures()

    private let folder: URL

    init(folder: URL = URL.cachesDirectory.appending(path: "ripul-site-pictures", directoryHint: .isDirectory)) { self.folder = folder }

    private func file(_ id: String) -> URL { folder.appending(path: id.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } + ".jpg") }

    /// No larger than it is drawn, `width` points across: a list of many keeps them all.
    func picture(of id: String, width: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(file(id) as CFURL, nil), let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let across = size[kCGImagePropertyPixelWidth] as? CGFloat, let down = size[kCGImagePropertyPixelHeight] as? CGFloat, across > 0 else { return nil }
        let longest = min(1, width * 3 / across) * max(across, down)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// The same, as a page takes one with its rows.
    func words(of id: String, width: CGFloat) -> String? {
        let url = file(id), kept = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard let kept else { return nil }
        let name = "\(id) \(width)"
        if let made = made[name], made.kept == kept { return made.words }
        guard let words = picture(of: id, width: width)?.jpegData(compressionQuality: 0.8)?.base64EncodedString() else { return nil } // main-thread-ok: an actor's own work
        made[name] = (kept, "data:image/jpeg;base64," + words)
        return made[name]?.words
    }
    private var made: [String: (kept: Date, words: String)] = [:]

    func keep(_ picture: UIImage, of id: String) {
        // main-thread-ok: an actor's own work
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? picture.jpegData(compressionQuality: 0.75)?.write(to: file(id), options: .atomic) // main-thread-ok: an actor's own work
    }
}
#endif
