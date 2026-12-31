import CoreText
import CryptoKit
import Foundation
import SwiftUI
import RipulCmsCore

/// The fonts sites name that this device didn't come with. Each is fetched once, kept, and there for this app alone.
///
/// A page is drawn in the next font of its list meanwhile, and again when the one it is waiting for has come (`didChange`). That is
/// once each time the app runs, and soon where it is kept here.
///
/// Asked from any thread, the main one mostly, as a page is drawn. So a question opens no file: that is done away from it (`bring`).
public final class CmsFontLibrary: @unchecked Sendable {
    /// In a unit test nothing is fetched, and nothing kept from another run is found.
    public static let shared = CmsFontLibrary(folder: NSClassFromString("XCTestCase") == nil ? URL.cachesDirectory.appendingPathComponent("RipulCmsFonts", isDirectory: true) : nil)
    /// A font has come that wasn't here: the one `arrival(_:)` says. Posted on the main thread.
    public static let didChange = Notification.Name("io.ripul.cms.fontsDidChange")
    /// Which font came (`Font.id`).
    static func arrival(_ note: Notification) -> String? { note.userInfo?["font"] as? String }

    /// Larger than this is no font for a page.
    private static let most = 6_000_000
    /// After a fetch that failed, as in a tunnel.
    private static let again: TimeInterval = 20

    private let folder: URL?
    private let fetch: @Sendable (URL) async throws -> Data
    private let lock = NSLock()
    /// The name of each file's font by its weight, by what the font is known by here (`Font.id`).
    private var faces: [String: [Int: String]] = [:]
    /// Being fetched, or not to be tried again before this.
    private var waits: [String: Date] = [:]
    /// Those a fetch has ended for, whatever came of it.
    private var settled: Set<String> = []
    /// Families this device has only by what was brought here. One may be here in a single weight, to show its name by, and is not to
    /// be taken for the whole of it.
    private var brought: Set<String> = []

    /// - Parameter folder: where files are kept. Nil: nothing is fetched.
    init(folder: URL?, fetch: @escaping @Sendable (URL) async throws -> Data = CmsFontLibrary.download) {
        self.folder = folder
        self.fetch = fetch
    }

    /// A font by its name in the theme, with the addresses of its files by weight.
    struct Font: Sendable {
        let name: String
        let files: [Int: URL]
        /// What it is known by here. A site's own go by their files too: two sites may have a font each by one name.
        let id: String

        init?(_ name: String, files: [String: String]?, isSites: Bool) {
            let files = Dictionary((files ?? [:]).compactMap { weight, url in Int(weight).flatMap { weight in URL(string: url).map { (weight, $0) } } }, uniquingKeysWith: { first, _ in first })
            guard !files.isEmpty else { return nil }
            self.name = name
            self.files = files
            id = name + (isSites ? "#" + CmsFontLibrary.hash(files.values.map(\.absoluteString).sorted().joined(separator: " ")).prefix(8) : "")
        }
    }

    // MARK: - Asking for one

    /// Whether a font is here to draw with, in all its weights or in as many as could be had. If not it is sent for.
    func has(_ font: Font) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if faces[font.id]?.count == font.files.count { return true }
        guard folder != nil else { return false }
        send(for: font)
        // With some of its weights only, words that are to be heavy would be drawn light until the rest came.
        return faces[font.id] != nil && settled.contains(font.id)
    }

    /// This device has a family by nothing but what was brought here.
    func hasBrought(_ family: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return brought.contains(family.lowercased())
    }

    /// The name to draw a font by at a weight: its file's with the nearest. Nil for one of the device's own.
    func face(_ id: String, _ weight: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        // Of two as near, the heavier for a heavy one and the lighter for a light one, as CSS has it.
        return faces[id]?.min { a, b in (abs(a.key - weight), weight >= 500 ? -a.key : a.key) < (abs(b.key - weight), weight >= 500 ? -b.key : b.key) }?.value
    }

    /// With the lock held.
    private func send(for font: Font) {
        guard waits[font.id].map({ $0 < Date() }) ?? true else { return }
        waits[font.id] = .distantFuture
        Task.detached(priority: .userInitiated) { [weak self] in await self?.bring(font) }
    }

    /// Its files from those kept here, or from where they are published.
    private func bring(_ font: Font) async {
        let come = await withTaskGroup(of: (Int, URL)?.self) { [self] group in
            for (weight, url) in font.files {
                group.addTask { [self] in
                    guard let file = file(for: url) else { return nil }
                    if FileManager.default.fileExists(atPath: file.path) { return (weight, file) }
                    guard let data = try? await fetch(url), data.count <= Self.most, Self.isFont(data) else { return nil }
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    return (try? data.write(to: file, options: .atomic)).map { (weight, file) }
                }
            }
            return await group.reduce(into: [Int: URL]()) { all, one in if let one { all[one.0] = one.1 } }
        }
        // Without the lock: a page that asks meanwhile isn't to wait for files to be read.
        let isNew = took(register(come), of: font)
        if isNew { await MainActor.run { NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: ["font": font.id]) } }
    }

    private func took(_ names: [Int: String], of font: Font) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let had = settled.contains(font.id) ? faces[font.id] : nil
        settled.insert(font.id)
        if !names.isEmpty { faces[font.id] = (faces[font.id] ?? [:]).merging(names) { $1 } }
        waits[font.id] = names.count == font.files.count ? .distantFuture : Date().addingTimeInterval(Self.again)
        return faces[font.id] != had
    }

    // MARK: - Files

    private func file(for url: URL) -> URL? { folder?.appendingPathComponent(Self.hash(url.absoluteString) + ".font") }

    private static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    /// TrueType, OpenType, or a collection of either.
    private static func isFont(_ data: Data) -> Bool {
        [[0x00, 0x01, 0x00, 0x00], Array("OTTO".utf8), Array("true".utf8), Array("ttcf".utf8)].contains(Array(data.prefix(4)))
    }

    /// Put files among this app's fonts. The name of each by weight.
    private func register(_ files: [Int: URL]) -> [Int: String] {
        var out: [Int: String] = [:]
        for (weight, file) in files {
            guard let found = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor], let first = found.first,
                  let name = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String else {
                try? FileManager.default.removeItem(at: file) // main-thread-ok: in `bring`, which is off it
                continue
            }
            if let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String { note(family) }
            // It says no to one that is there already, which is as good.
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            out[weight] = name
        }
        return out
    }

    /// Before the first file of a family is among the app's fonts, so that at no moment is it taken for the device's own.
    private func note(_ family: String) {
        guard CmsSiteText.deviceFamily(family) == nil else { return }
        lock.lock()
        defer { lock.unlock() }
        brought.insert(family.lowercased())
    }

    private static let download: @Sendable (URL) async throws -> Data = { url in
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        let (data, answer) = try await URLSession.shared.data(for: request)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

private struct CmsThemePlatformKey: EnvironmentKey { static let defaultValue = CmsThemePlatform.ios }

package extension EnvironmentValues {
    /// Whose version of its theme a site is drawn in. Another's only in an editor, on a phone that shows it.
    package var cmsThemePlatform: CmsThemePlatform {
        get { self[CmsThemePlatformKey.self] }
        set { self[CmsThemePlatformKey.self] = newValue }
    }
}

/// Words in a font by its name alone, to choose it by: in its own letters as soon as they are here.
package struct CmsFontSample: View {
    private let words: String
    private let name: String?
    private let size: CGFloat
    private let style: SwiftUI.Font.TextStyle
    private let file: CmsFontLibrary.Font?
    @State private var turn = 0

    /// - Parameter font: nil for the system's.
    /// - Parameter files: the site's own, where the font is one of its own.
    package init(_ words: String, font: String?, files: [String: String]? = nil, size: CGFloat, relativeTo style: SwiftUI.Font.TextStyle = .body) {
        (self.words, name, self.size, self.style) = (words, font, size, style)
        // One file is enough to see it by.
        file = font.flatMap { name in
            let all = files ?? CmsFreeFonts.files(of: name) ?? [:]
            return CmsFontLibrary.Font(name, files: (all.first { $0.key == "400" } ?? all.min { $0.key < $1.key }).map { [$0.key: $0.value] }, isSites: true)
        }
    }

    private var family: String? {
        guard let name else { return nil }
        if let file, CmsFontLibrary.shared.has(file) { return CmsFontLibrary.shared.face(file.id, 400) }
        return CmsSiteText.deviceFamily(name)
    }

    package var body: some View {
        Text(verbatim: words)
            .font(family.map { .custom($0, size: size, relativeTo: style) } ?? .system(size: size))
            .id(turn)
            // perf-ok: a font has come, once for each, and only its own words are drawn again
            .onReceive(NotificationCenter.default.publisher(for: CmsFontLibrary.didChange)) { note in if let file, CmsFontLibrary.arrival(note) == file.id { turn += 1 } }
    }
}

/// A font a list of them is drawn in here.
struct CmsFontFace: Equatable, Sendable {
    /// The family as the device has it, or what the library knows it by.
    let family: String
    /// How large it is drawn against the font it stands in for.
    var scale: CGFloat = 1

    /// The name of the one of its fonts that is nearest a weight.
    func name(_ weight: Font.Weight) -> String { CmsPortalTheme.faceName(family: family, weight: weight) }

    /// The family's own book weight, between its light and its regular, where it has one (Avenir's).
    var book: String? { CmsPortalTheme.bookFaceName(family: family) }

    /// At exactly this size, for one that already follows the person's text size.
    func font(exactly size: CGFloat, weight: Font.Weight) -> Font { .custom(name(weight), fixedSize: size * scale) }

    /// By the family's name with the weight asked of it, so one with weights in between has the very one. A font that was
    /// fetched has a file for each.
    func font(_ weight: Font.Weight, _ make: (String) -> Font) -> Font {
        CmsFontLibrary.shared.face(family, CmsTypography.css(weight)).map(make) ?? make(family).weight(weight)
    }
}

/// Which font each of a theme's is drawn in: the first to try that the device has, or that can be fetched. Where another platform is
/// shown, the first that one would have.
///
/// It keeps what it found. A theme is made again when a font comes, and so is this.
final class CmsFontPicker: @unchecked Sendable {
    let fonts: CmsThemeFonts
    let platform: CmsThemePlatform
    private let library: CmsFontLibrary
    private let lock = NSLock()
    private var found: [String: CmsFontFace?] = [:]
    /// Those it was asked for that are on their way (`CmsFontLibrary.Font.id`).
    private var coming: Set<String> = []

    /// One it was asked for is on its way.
    var isWaiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !coming.isEmpty
    }

    /// What it was asked for is another font now that this one has come.
    func waits(for font: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return coming.contains(font)
    }

    init(_ fonts: CmsThemeFonts, on platform: CmsThemePlatform, library: CmsFontLibrary = .shared) {
        (self.fonts, self.platform, self.library) = (fonts, platform, library)
    }

    /// What every word is in, and what headings are where that is said. Nil: the system's own.
    var body: CmsFontFace? { face("\u{0}body") { fonts.bodyChoices(on: platform) } }
    var heading: CmsFontFace? { face("\u{0}heading") { fonts.headingChoices(on: platform) } }

    /// One of the theme's fonts by its name. Nil where it has none by that, and the words are in the site's own.
    func face(named name: String) -> CmsFontFace? {
        if name == CmsThemeFonts.heading { return heading ?? body }
        return name == CmsThemeFonts.brand ? body : face("\u{0}" + name) { fonts.choices(named: name, on: platform) ?? [] }
    }

    /// A list as the theme or a block writes it.
    func face(_ stack: String?) -> CmsFontFace? { face(stack ?? "") { fonts.choices(stack, on: platform) } }

    private func face(_ key: String, _ choices: () -> [CmsThemeFonts.Choice]) -> CmsFontFace? {
        lock.lock()
        defer { lock.unlock() }
        if let had = found[key] { return had }
        let face = pick(choices())
        found[key] = .some(face)
        return face
    }

    private func pick(_ choices: [CmsThemeFonts.Choice]) -> CmsFontFace? {
        var isSentFor = false
        for choice in choices {
            let name = choice.family, scale = CGFloat(choice.size)
            if CmsThemeFonts.isGeneric(name) { break }
            if platform != .ios, !fonts.canHave(name, on: platform) { continue }
            let device = library.hasBrought(name) ? nil : CmsSiteText.deviceFamily(name), isSites = fonts.hasOwnFiles(of: name)
            // The site's own files are the font it means, whatever the device has by that name.
            if isSites || device == nil, !isSentFor, let font = CmsFontLibrary.Font(name, files: fonts.files(of: name), isSites: isSites) {
                if library.has(font) { return CmsFontFace(family: font.id, scale: scale) }
                // Those after it are only for until it comes.
                isSentFor = true
                coming.insert(font.id)
            }
            if let device { return CmsFontFace(family: device, scale: scale) }
        }
        // What Android draws by itself is Roboto, and the iPhone hasn't got it.
        guard platform == .android, !isSentFor, let roboto = CmsFontLibrary.Font("Roboto", files: CmsFreeFonts.files(of: "Roboto"), isSites: false) else { return nil }
        if library.has(roboto) { return CmsFontFace(family: roboto.id) }
        coming.insert(roboto.id)
        return nil
    }
}

package extension CmsPortalThemeConfig {
    /// Once its fonts are here to be drawn on a platform. After a few seconds all the same: some never come.
    func fontsAreHere(on platform: CmsThemePlatform) async {
        let fonts = themeFonts, lists = (typography?.styles ?? [:]).values.compactMap(\.fontFamily)
        for _ in 0..<40 {
            let picker = CmsFontPicker(fonts, on: platform)
            _ = (picker.body, picker.heading, fonts.named.map { picker.face(named: $0.name) }, lists.map { picker.face($0) })
            if !picker.isWaiting { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
