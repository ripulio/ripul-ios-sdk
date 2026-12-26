import Foundation
import RipulAgentCore

public struct FilesSearchResult: Decodable, Sendable {
    public struct File: Decodable, Sendable {
        public let path: String
        public let isDirectory: Bool
        public let sizeBytes: Int64?
        public let modifiedAt: Double?
    }
    public struct Hit: Decodable, Sendable {
        public let path: String
        public let line: Int
        public let snippet: String
    }
    public let files: [File]
    public let hits: [Hit]
    public let hasMore: Bool
}

public struct RemoteDirectoryEntry: Decodable, Sendable, Hashable, Identifiable {
    public let path: String
    public let isDirectory: Bool
    public let sizeBytes: Int64?
    public let modifiedAt: Double?
    public let isHidden: Bool?
    public let gitStatus: String?

    public var id: String { path }

    public init(
        path: String,
        isDirectory: Bool,
        sizeBytes: Int64? = nil,
        modifiedAt: Double? = nil,
        isHidden: Bool? = nil,
        gitStatus: String? = nil
    ) {
        self.path = path
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.isHidden = isHidden
        self.gitStatus = gitStatus
    }
}

public struct RemoteDirectoryListing: Decodable, Sendable {
    public let entries: [RemoteDirectoryEntry]
    public let resolvedPath: String?
    public let gitRepoRoot: String?
    public let gitBranch: String?
    public let gitDirtyCount: Int?
    public let error: String?

    public init(
        entries: [RemoteDirectoryEntry] = [],
        resolvedPath: String? = nil,
        gitRepoRoot: String? = nil,
        gitBranch: String? = nil,
        gitDirtyCount: Int? = nil,
        error: String? = nil
    ) {
        self.entries = entries
        self.resolvedPath = resolvedPath
        self.gitRepoRoot = gitRepoRoot
        self.gitBranch = gitBranch
        self.gitDirtyCount = gitDirtyCount
        self.error = error
    }
}

public struct FilesReadResult: Decodable, Sendable {
    public let content: String
    public let totalLines: Int?
    public let startLine: Int?
    public let endLine: Int?
    public let hasMore: Bool?
    public let sizeBytes: Int?
}

public struct FilesMediaResult: Decodable, Sendable {
    public let ok: Bool
    public let data: String?
    public let mediaType: String?
    public let width: Int?
    public let height: Int?
    public let size: Int?
    public let name: String?
    public let diff: String?
    public let gitStatus: String?
    public let isUntracked: Bool?
    public let repoRoot: String?
    public let error: String?
}

public struct FilesOpResult: Decodable, Sendable {
    public let ok: Bool
    public let path: String?
    public let error: String?
}

public struct FilesRepositories: Decodable, Sendable {
    public let repos: [RepoSummary]
    public let current: String?
}

private struct FilesUncheckedBox<T>: @unchecked Sendable {
    let value: T
}

@available(iOS 17.0, macOS 14.0, *)
extension AgentBridge {
    private static func decodeBridgeDictionary<T: Decodable & Sendable>(_ type: T.Type, from dict: [String: Any]) async throws -> T {
        let box = FilesUncheckedBox(value: dict)
        return try await Task.detached(priority: .userInitiated) {
            let data = try JSONSerialization.data(withJSONObject: box.value)
            return try JSONDecoder().decode(type, from: data)
        }.value
    }

    private func filesPayload<T: Decodable & Sendable>(_ type: T.Type, script: String, arguments: [String: Any]) async throws -> T {
        guard let value = try await callPageFunction(script, arguments: arguments) as? [String: Any] else {
            throw RepoNavigatorError("Files is still connecting. Try again.")
        }
        if let error = value["error"] as? String, !error.isEmpty { throw RepoNavigatorError(error) }
        return try await Self.decodeBridgeDictionary(type, from: value)
    }

    public func filesRepositories(machineId: String) async throws -> FilesRepositories {
        try await filesPayload(FilesRepositories.self,
            script: "return await window.__ripulFilesRepos?.(machineId) ?? {error:'Files is still connecting. Try again.'};",
            arguments: ["machineId": machineId])
    }

    public func searchRepositoryFiles(
        machineId: String,
        cwd: String,
        query: String,
        contents: Bool,
        offset: Int = 0,
        scope: String = "folder",
        includeHidden: Bool = false
    ) async throws -> FilesSearchResult {
        try await filesPayload(FilesSearchResult.self,
            script: "return await window.__ripulFilesSearch?.(machineId, cwd, query, contents, offset, scope, includeHidden) ?? {error:'Files is still connecting. Try again.'};",
            arguments: [
                "machineId": machineId,
                "cwd": cwd,
                "query": query,
                "contents": contents,
                "offset": offset,
                "scope": scope,
                "includeHidden": includeHidden,
            ])
    }

    public func filesDirectory(machineId: String, path: String, includeHidden: Bool = false) async -> RemoteDirectoryListing {
        do {
            guard let value = try await callPageFunction(
                "return await window.__ripulFilesDirectory?.(machineId, path, includeHidden) ?? {entries:[], error:'Files is still connecting. Try again.'};",
                arguments: ["machineId": machineId, "path": path, "includeHidden": includeHidden]
            ) as? [String: Any] else {
                return RemoteDirectoryListing(error: "Files is still connecting. Try again.")
            }
            return try await Self.decodeBridgeDictionary(RemoteDirectoryListing.self, from: value)
        } catch {
            return RemoteDirectoryListing(error: error.localizedDescription)
        }
    }

    public func filesReadPage(machineId: String, path: String, startLine: Int = 1, maxLines: Int = 2000) async throws -> FilesReadResult {
        try await filesPayload(FilesReadResult.self,
            script: "return await window.__ripulFilesRead?.(machineId, path, startLine, maxLines) ?? {error:'Files is still connecting. Try again.'};",
            arguments: ["machineId": machineId, "path": path, "startLine": startLine, "maxLines": maxLines])
    }

    public func filesMedia(machineId: String, path: String, mediaKind: String, maxPixelSize: Int? = nil) async throws -> FilesMediaResult {
        var args: [String: Any] = ["machineId": machineId, "path": path, "mediaKind": mediaKind]
        if let maxPixelSize { args["maxPixelSize"] = maxPixelSize }
        guard let value = try await callPageFunction(
            "return await window.__ripulFilesMedia?.(machineId, path, mediaKind, maxPixelSize) ?? {ok:false, error:'Files is still connecting. Try again.'};",
            arguments: args
        ) as? [String: Any] else {
            throw RepoNavigatorError("Files is still connecting. Try again.")
        }
        let decoded = try await Self.decodeBridgeDictionary(FilesMediaResult.self, from: value)
        if !decoded.ok, let err = decoded.error, !err.isEmpty {
            throw RepoNavigatorError(err)
        }
        return decoded
    }

    public func filesOp(machineId: String, op: String, path: String, newPath: String? = nil, dataBase64: String? = nil) async throws -> FilesOpResult {
        var args: [String: Any] = ["machineId": machineId, "op": op, "path": path]
        args["newPath"] = newPath ?? NSNull()
        args["dataBase64"] = dataBase64 ?? NSNull()
        guard let value = try await callPageFunction(
            "return await window.__ripulFilesOp?.(machineId, op, path, newPath, dataBase64) ?? {ok:false, error:'Files is still connecting. Try again.'};",
            arguments: args
        ) as? [String: Any] else {
            throw RepoNavigatorError("Files is still connecting. Try again.")
        }
        let decoded = try await Self.decodeBridgeDictionary(FilesOpResult.self, from: value)
        if !decoded.ok, let err = decoded.error, !err.isEmpty {
            throw RepoNavigatorError(err)
        }
        return decoded
    }
}
