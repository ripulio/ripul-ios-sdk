import Foundation
import CryptoKit
import Combine

/// Durable UI state is private to a window. Account data stays in the shared store.
/// This deliberately isn't observable: typing must not invalidate the web-view host.
public final class RipulWorkspaceStorage {
    struct Acknowledgement { let chatID: String; let text: String; let imageIDs: [String] }
    // Only the composer subscribes. An acknowledgement can outlive a temporarily
    // unmounted composer (for example while a file viewer covers the chat).
    let acknowledgements = PassthroughSubject<Acknowledgement, Never>()
    public struct Selection: Codable, Equatable {
        public var sessionID: String?
        public var machineID: String?
        public var tab: String?
        public var showingSessions: Bool?
        public init() {}
    }

    public struct Draft: Codable, Equatable {
        public var text: String
        public var participants: [String]
        public var imageIDs: [String]
        public init(text: String = "", participants: [String] = [], imageIDs: [String] = []) {
            self.text = text; self.participants = participants; self.imageIDs = imageIDs
        }
    }

    private static let queueLock = NSLock()
    private static var queuesByPath: [String: DispatchQueue] = [:]
    private static func queue(for path: String) -> (queue: DispatchQueue, existed: Bool) {
        queueLock.lock()
        defer { queueLock.unlock() }
        if let existing = queuesByPath[path] { return (existing, true) }
        let created = DispatchQueue(label: "io.ripul.workspaceStorage", qos: .utility)
        queuesByPath[path] = created
        return (created, false)
    }

    private let directory: URL
    /// All file I/O for this window directory, in order. Writes are async: they ran
    /// on the main thread inside SwiftUI onChange actions — the list/chat flip's
    /// selection save was 87-92% of that flip's 62-90ms stall, and every keystroke
    /// re-read and rewrote the draft. Existing draft manifests are preloaded on `io`
    /// at init so switching chats reads memory instead of blocking main on `io.sync`.
    private let io: DispatchQueue
    /// The last draft saved or read per chat, so a keystroke compares in
    /// memory instead of reading the previous draft back from disk.
    private var drafts: [String: Draft] = [:]
    private let preloadLock = NSLock()
    private var preloadedByKey: [String: Draft] = [:]
    private var preloadFinished = false
    private var preloadCallbacks: [@Sendable () -> Void] = []
    public private(set) var selection: Selection
    public let hasSavedSelection: Bool

    public init(id: UUID, root: URL? = nil) {
        // main-thread-ok: NSSearchPathForDirectoriesInDomains lookup only; does not touch disk.
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RipulWorkspaces", isDirectory: true)
        let windowDirectory = base.appendingPathComponent(id.uuidString, isDirectory: true)
        directory = windowDirectory
        let (windowQueue, existed) = Self.queue(for: windowDirectory.path)
        io = windowQueue
        let selectionURL = windowDirectory.appendingPathComponent("selection.json")
        let saved: Selection? = existed ? windowQueue.sync { Self.read(selectionURL) } : Self.read(selectionURL)
        selection = saved ?? Selection()
        hasSavedSelection = saved != nil
        windowQueue.async { [weak self] in
            var loaded: [String: Draft] = [:]
            if let entries = try? FileManager.default.contentsOfDirectory(
                at: windowDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                for entry in entries where entry.lastPathComponent.utf8.count == 64 {
                    if let draft: Draft = Self.read(entry.appendingPathComponent("draft.json")) {
                        loaded[entry.lastPathComponent] = draft
                    }
                }
            }
            guard let self else { return }
            self.preloadLock.lock()
            self.preloadedByKey = loaded
            self.preloadFinished = true
            let callbacks = self.preloadCallbacks
            self.preloadCallbacks.removeAll()
            self.preloadLock.unlock()
            for callback in callbacks { callback() }
        }
    }

    func notifyWhenPreloaded(_ callback: @escaping @Sendable () -> Void) {
        preloadLock.lock()
        if preloadFinished {
            preloadLock.unlock()
            callback()
            return
        }
        preloadCallbacks.append(callback)
        preloadLock.unlock()
    }

    public func updateSelection(_ update: (inout Selection) -> Void) {
        let previous = selection
        update(&selection)
        guard previous != selection else { return }
        let value = selection, url = directory.appendingPathComponent("selection.json")
        io.async { [directory] in Self.write(value, to: url, directory: directory) }
    }

    /// Returns the chat's draft without blocking if init's background scan has
    /// completed (or the chat was already read/saved in this window), or `nil`
    /// during the brief launch window before the scan finishes.
    public func cachedDraftIfReady(for chatID: String) -> Draft? {
        if let cached = drafts[chatID] { return cached }
        let hashedKey = Self.key(chatID)
        preloadLock.lock()
        guard preloadFinished else {
            preloadLock.unlock()
            return nil
        }
        let saved = preloadedByKey[hashedKey] ?? Draft()
        preloadLock.unlock()
        drafts[chatID] = saved
        return saved
    }

    public func draft(for chatID: String) -> Draft {
        if let ready = cachedDraftIfReady(for: chatID) { return ready }
        let hashedKey = Self.key(chatID)
        // Only reachable in the brief window before init's async scan completes.
        io.sync {}
        preloadLock.lock()
        let saved = preloadedByKey[hashedKey] ?? Draft()
        preloadLock.unlock()
        drafts[chatID] = saved
        return saved
    }

    /// Reads the chat's draft and decodes any attached draft images on `io` off
    /// the main thread, then delivers them on `@MainActor`.
    public func loadDraft(
        for chatID: String,
        completion: @escaping @MainActor (Draft, [NativeImageAttachment]) -> Void
    ) {
        let hashedKey = Self.key(chatID)
        let knownDraft = cachedDraftIfReady(for: chatID)
        let dir = directory
        io.async { [weak self] in
            let resolvedDraft: Draft
            if let knownDraft {
                resolvedDraft = knownDraft
            } else if let self {
                self.preloadLock.lock()
                resolvedDraft = self.preloadedByKey[hashedKey] ?? Draft()
                self.preloadLock.unlock()
            } else {
                resolvedDraft = Self.read(dir.appendingPathComponent(hashedKey, isDirectory: true).appendingPathComponent("draft.json")) ?? Draft()
            }
            let chatDir = dir.appendingPathComponent(hashedKey, isDirectory: true)
            let attachments = Self.decodeImages(ids: resolvedDraft.imageIDs, chatDirectory: chatDir, prepareForDisplay: true)
            DispatchQueue.main.async { [weak self] in
                if let self, self.drafts[chatID] == nil {
                    self.drafts[chatID] = resolvedDraft
                }
                completion(resolvedDraft, attachments)
            }
        }
    }

    public func saveDraft(_ draft: Draft, for chatID: String) {
        let previous = self.draft(for: chatID)
        guard draft != previous else { return }
        drafts[chatID] = draft
        let hashedKey = Self.key(chatID)
        preloadLock.lock()
        preloadedByKey[hashedKey] = draft
        preloadLock.unlock()
        let url = directory.appendingPathComponent(hashedKey, isDirectory: true).appendingPathComponent("draft.json")
        let retired = previous.imageIDs.filter { !draft.imageIDs.contains($0) }.map { imageURL($0, chatID: chatID) }
        io.async { [directory] in
            // Publish the small manifest before retiring unused image files.
            guard Self.write(draft, to: url, directory: directory) else { return }
            for file in retired { try? FileManager.default.removeItem(at: file) }
        }
    }

    public func saveImage(_ image: NativeImageAttachment, for chatID: String) {
        let url = imageURL(image.id, chatID: chatID)
        io.async { [directory] in
            // Attachments are immutable by ID; never encode megabytes on each keystroke.
            guard !FileManager.default.fileExists(atPath: url.path) else { return }
            Self.write(image.toDictionary(), to: url, directory: directory)
        }
    }

    /// An acknowledgement may arrive after navigating to another chat. Retire
    /// only what was submitted, retaining anything typed or attached meanwhile.
    public func acknowledgeDraft(text: String, imageIDs: [String], for chatID: String) {
        var saved = draft(for: chatID)
        if saved.text == text { saved.text = ""; saved.participants = [] }
        saved.imageIDs.removeAll { imageIDs.contains($0) }
        saveDraft(saved, for: chatID)
        acknowledgements.send(.init(chatID: chatID, text: text, imageIDs: imageIDs))
    }

    public func images(for chatID: String, ids: [String]) -> [NativeImageAttachment] {
        guard !ids.isEmpty else { return [] }
        let chatDir = chatDirectory(chatID)
        return io.sync {
            Self.decodeImages(ids: ids, chatDirectory: chatDir, prepareForDisplay: false)
        }
    }

    nonisolated private static func decodeImages(
        ids: [String],
        chatDirectory: URL,
        prepareForDisplay: Bool
    ) -> [NativeImageAttachment] {
        guard !ids.isEmpty else { return [] }
        return ids.compactMap { id in
            let url = chatDirectory.appendingPathComponent("image-" + Self.key(id) + ".json")
            guard let stored: [String: String] = Self.read(url),
                  let encoded = stored["data"], let mediaType = stored["mediaType"] else { return nil }
            let name = stored["name"]
            // A file other than a photo has no picture: its chip shows a symbol.
            guard mediaType.hasPrefix("image/") else {
                return NativeImageAttachment(id: id, mediaType: mediaType, data: encoded,
                                             thumbnail: FileAttachmentHelper.thumbnail(for: mediaType, name: name), name: name)
            }
            guard let data = Data(base64Encoded: encoded), let decoded = PlatformImage(data: data) else { return nil }
            #if os(iOS)
            let thumbnail = prepareForDisplay ? (decoded.preparingForDisplay() ?? decoded) : decoded
            #else
            let thumbnail = decoded
            #endif
            return NativeImageAttachment(id: id, mediaType: mediaType, data: encoded, thumbnail: thumbnail, name: name)
        }
    }

    private func chatDirectory(_ chatID: String) -> URL {
        directory.appendingPathComponent(Self.key(chatID), isDirectory: true)
    }
    private func imageURL(_ id: String, chatID: String) -> URL {
        chatDirectory(chatID).appendingPathComponent("image-" + Self.key(id) + ".json")
    }
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    private static func key(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        var bytes = [UInt8]()
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
    private static func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    @discardableResult private static func write<T: Encodable>(_ value: T, to url: URL, directory: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var directory = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let data = try JSONEncoder().encode(value)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            #else
            try data.write(to: url, options: .atomic)
            #endif
            return true
        } catch {
            NSLog("[RipulWorkspace] Could not save local window state: %@", error.localizedDescription)
            return false
        }
    }
}
