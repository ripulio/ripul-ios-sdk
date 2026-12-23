#if os(iOS)
import UIKit
import RipulAgent

/// Each site's home page as it last looked on this device, for the list of sites. Pictures only: a
/// site nobody has opened here has none, and losing them loses nothing.
actor SitePictures {
    static let shared = SitePictures()

    private let folder: URL

    init(folder: URL = URL.cachesDirectory.appending(path: "ripul-site-pictures", directoryHint: .isDirectory)) { self.folder = folder }

    private func file(_ id: String) -> URL { folder.appending(path: id.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } + ".jpg") }

    func picture(of id: String) -> UIImage? { UIImage(contentsOfFile: file(id).path)?.preparingForDisplay() }

    func keep(_ picture: UIImage, of id: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? picture.jpegData(compressionQuality: 0.75)?.write(to: file(id), options: .atomic) // main-thread-ok: an actor's own work
    }
}
#endif
