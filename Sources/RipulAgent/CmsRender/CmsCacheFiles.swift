import Foundation
import CryptoKit

/// File operations run synchronously inside the store actor. In particular a
/// queued save cannot resume after an intervening account change or purge.
enum CmsCacheKey {
    static func digest(_ components: [String]) -> String {
        var hash = SHA256()
        for value in components {
            var count = UInt64(value.utf8.count).bigEndian
            withUnsafeBytes(of: &count) { hash.update(bufferPointer: $0) }
            hash.update(data: Data(value.utf8))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct CmsCacheFiles {
    let folder: String
    let quota: Int
    let limit: Int
    let maxCount: Int
    var root: URL? = nil
    private var directory: URL? {
        precondition(!Thread.isMainThread)
        return (root ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)? // main-thread-ok: the line above refuses the main thread
            .appendingPathComponent(folder, isDirectory: true)
    }

    func read(_ key: String, maxAge: TimeInterval) -> Data? {
        guard let directory else { return nil }
        let url = directory.appendingPathComponent(key)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= limit,
              let date = info.contentModificationDate, (-maxAge...60).contains(date.timeIntervalSinceNow),
              let bytes = try? Data(contentsOf: url), bytes.count == size else { return nil } // main-thread-ok: `directory` refuses the main thread
        return bytes
    }

    func write(_ data: Data, key: String) throws {
        guard data.count <= min(limit, quota), maxCount > 0, let directory else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(key)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var remaining = [(URL, Date, Int)]()
        var used = data.count
        for file in files where file.lastPathComponent != key {
            let info = try file.resourceValues(forKeys: keys)
            guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            let count = info.fileSize ?? 0
            used += count
            remaining.append((file, info.contentModificationDate ?? .distantPast, count))
        }
        var count = remaining.count + 1
        for old in remaining.sorted(by: { $0.1 < $1.1 }) where used > quota || count > maxCount {
            try fm.removeItem(at: old.0)
            used -= old.2
            count -= 1
        }
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection]) // main-thread-ok: `directory` refuses the main thread
        #else
        try data.write(to: url, options: .atomic) // main-thread-ok: `directory` refuses the main thread
        #endif
    }

    func remove(_ key: String) {
        if let directory { try? FileManager.default.removeItem(at: directory.appendingPathComponent(key)) } // main-thread-ok: `directory` refuses the main thread
    }

    func removePrefix(_ prefix: String) {
        guard !prefix.isEmpty, let directory else { return }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? fm.removeItem(at: file)
        }
    }

    func purge(keeping prefix: String? = nil) throws {
        guard let directory else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        guard let prefix else {
            try fm.removeItem(at: directory)
            return
        }
        for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where !file.lastPathComponent.hasPrefix(prefix) {
            try fm.removeItem(at: file)
        }
    }
}

/// One pending write per key. Readers observe the latest accepted value even
/// during the debounce. Keep pending data bounded independently of file count.
final class CmsCacheWrites {
    private let files: CmsCacheFiles
    private var pending: [String: Data] = [:]
    private var bytes = 0
    private var flushTask: Task<Void, Never>?
    init(_ files: CmsCacheFiles) { self.files = files }

    func read(_ key: String, maxAge: TimeInterval) -> Data? {
        pending[key] ?? files.read(key, maxAge: maxAge)
    }

    func schedule(_ data: Data, key: String, flush: @escaping @Sendable () async -> Void) {
        guard data.count <= min(files.quota, files.limit) else { return }
        bytes -= pending.removeValue(forKey: key)?.count ?? 0
        if bytes + data.count > files.quota || pending.count >= files.maxCount { drain() }
        pending[key] = data
        bytes += data.count
        guard flushTask == nil else { return }
        flushTask = Task {
            do { try await Task.sleep(nanoseconds: 65_000_000) } catch { return }
            await flush()
        }
    }

    func drain() {
        flushTask?.cancel()
        flushTask = nil
        for (key, data) in pending { try? files.write(data, key: key) }
        pending.removeAll()
        bytes = 0
    }

    func remove(_ key: String) {
        bytes -= pending.removeValue(forKey: key)?.count ?? 0
        files.remove(key)
    }

    func removePrefix(_ prefix: String) {
        guard !prefix.isEmpty else { return }
        for key in Array(pending.keys) where key.hasPrefix(prefix) {
            bytes -= pending.removeValue(forKey: key)?.count ?? 0
        }
        files.removePrefix(prefix)
    }

    func purge(keeping prefix: String? = nil) throws {
        flushTask?.cancel()
        flushTask = nil
        pending.removeAll()
        bytes = 0
        try files.purge(keeping: prefix)
    }
}
