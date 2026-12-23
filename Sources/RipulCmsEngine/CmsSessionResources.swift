import Foundation
import RipulCmsCore
import Combine

/// One instance per authenticated session. Directory reloads retire choices,
/// while a sign-out also revokes pending downloads and every presentation.
public final class CmsSessionResources: @unchecked Sendable {
    private let lock = NSLock()
    private let files = Files()
    private var cleanup: Task<Void, Never>?
    /// Something was put on disk. A client made and dropped with a view leaves nothing to clear.
    private var hasFiles = false
    private var transfers: [UUID: Task<Data, Error>] = [:]
    private let transport: CmsDocumentTransport?
    package let changes = PassthroughSubject<Void, Never>()

    // The first presentation waits for the sweep. Constructing a client never does.
    private static let initialCleanup = Task.detached(priority: .utility) {
        #if os(iOS)
        sweepOrphans(in: FileManager.default.temporaryDirectory)
        #endif
    }

    package static func sweepOrphans(in root: URL) {
        precondition(!Thread.isMainThread)
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let entries = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        let prefix = "cms-share-"
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            let suffix = String(entry.lastPathComponent.dropFirst(prefix.count))
            guard UUID(uuidString: suffix)?.uuidString == suffix,
                  let values = try? entry.resourceValues(forKeys: keys),
                  values.isSymbolicLink == false, values.isDirectory == true else { continue }
            try? manager.removeItem(at: entry)
        }
    }

    public init(documents: CmsDocumentTransport? = nil) {
        _ = Self.initialCleanup
        transport = documents
    }

    public var isClosed: Bool { lock.withLock { cleanup != nil } }
    public func invalidateChoices() { changes.send(()) }

    /// Revoke synchronously. Never hold the lock during filesystem operations.
    public func close() {
        let tasks: [Task<Data, Error>]? = lock.withLock {
            guard cleanup == nil else { return nil }
            cleanup = Task { [files] in await files.purge() }
            defer { transfers.removeAll() }
            return Array(transfers.values)
        }
        if let tasks {
            tasks.forEach { $0.cancel() }
            invalidateChoices()
        }
    }

    /// Callers that complete sign-out or replace a session can join the
    /// single cleanup task even if dismissal has already initiated it.
    public func closeAndWait() async {
        close()
        let task = lock.withLock { cleanup }
        await task?.value
    }

    deinit {
        if cleanup == nil, hasFiles { Task { [files] in await files.purge() } }
    }

    package final class Presentation: Identifiable, @unchecked Sendable {
        package let url: URL
        package let id = UUID()
        private let lock = NSLock()
        private let dispose: @Sendable () async -> Void
        private var cleanup: Task<Void, Never>?

        package init(_ url: URL, dispose: @escaping @Sendable () async -> Void) {
            self.url = url
            self.dispose = dispose
        }

        @discardableResult
        package func finish() -> Task<Void, Never> {
            lock.withLock {
                if let cleanup { return cleanup }
                let task = Task { [dispose] in await dispose() }
                cleanup = task
                return task
            }
        }

        deinit { finish() }
    }

    /// One serial owner for writes, dismissals and teardown. A late download
    /// cannot recreate a directory after purge, regardless of task ordering.
    private actor Files {
        private var root: URL?
        private var retired = false

        package func stage(_ data: Data, name: String) throws -> URL {
            precondition(!Thread.isMainThread)
            guard !retired, !Task.isCancelled, !data.isEmpty, !name.isEmpty,
                  name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
                  !name.utf8.contains(0) else { throw CmsDocumentTransport.Failure.unavailable }
            let directory = root ?? FileManager.default.temporaryDirectory // main-thread-ok: this actor's own work, which refuses the main thread
                .appendingPathComponent("cms-share-" + UUID().uuidString, isDirectory: true)
            root = directory
            let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let url = folder.appendingPathComponent(name, isDirectory: false)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) // main-thread-ok: this actor's own work, which refuses the main thread
                #if os(iOS)
                try data.write(to: url, options: [.atomic, .completeFileProtection]) // main-thread-ok: this actor's own work, which refuses the main thread
                #else
                try data.write(to: url, options: .atomic) // main-thread-ok: this actor's own work, which refuses the main thread
                #endif
                return url
            } catch {
                remove(url)
                throw CmsDocumentTransport.Failure.unavailable
            }
        }

        package func remove(_ url: URL) {
            precondition(!Thread.isMainThread)
            let folder = url.deletingLastPathComponent()
            guard let root, folder.deletingLastPathComponent().path == root.path else { return }
            try? FileManager.default.removeItem(at: folder) // main-thread-ok: this actor's own work, which refuses the main thread
            if (try? FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty) == true { // main-thread-ok: this actor's own work, which refuses the main thread
                try? FileManager.default.removeItem(at: root) // main-thread-ok: this actor's own work, which refuses the main thread
                self.root = nil
            }
        }

        package func purge() {
            precondition(!Thread.isMainThread)
            retired = true
            if let root { try? FileManager.default.removeItem(at: root) } // main-thread-ok: this actor's own work, which refuses the main thread
            root = nil
        }
    }

    package func prepare(_ data: Data, name: String) async throws -> Presentation {
        await Self.initialCleanup.value
        guard !isClosed else { throw CmsDocumentTransport.Failure.unavailable }
        lock.withLock { hasFiles = true }
        let url = try await files.stage(data, name: name)
        guard !isClosed, !Task.isCancelled else {
            await files.remove(url)
            throw CmsDocumentTransport.Failure.unavailable
        }
        return Presentation(url) { [self] in await files.remove(url) }
    }

    package func fetch(_ document: CmsDocumentTransport.Request) async throws -> Presentation {
        let id = UUID()
        let task: Task<Data, Error> = try lock.withLock {
            guard let transport, cleanup == nil else { throw CmsDocumentTransport.Failure.unavailable }
            let task = Task { try await transport.fetch(document) }
            transfers[id] = task
            return task
        }
        defer { lock.withLock { transfers[id] = nil } }
        let data = try await withTaskCancellationHandler(operation: {
            try await task.value
        }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        return try await prepare(data, name: "document." + document.format.rawValue)
    }
}
