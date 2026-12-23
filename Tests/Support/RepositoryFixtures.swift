import Foundation

/// Locate shared fixtures from the test source, independent of the package's
/// depth in the monorepo or the directory that invoked SwiftPM.
public enum RepositoryFixtures {
    // Keep both workspace names intact through the source export's path rewriter.
    private static let legacyWeb = "chrome-" + "extension"

    public static func find(_ paths: [String], from file: StaticString) -> URL? {
        var directory = URL(fileURLWithPath: String(describing: file)).deletingLastPathComponent()
        while true {
            for path in paths {
                let candidate = directory.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                   !isDirectory.boolValue {
                    return candidate
                }
            }
            let parent = directory.deletingLastPathComponent()
            guard parent.path != directory.path else { return nil }
            directory = parent
        }
    }

    public static func required(_ paths: [String], from file: StaticString) throws -> URL {
        guard let url = find(paths, from: file) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "Could not find \(paths.joined(separator: " or ")) above \(file)"
            ])
        }
        return url
    }

    public static func sharedTypes(_ name: String, from file: StaticString) throws -> URL {
        try required(["packages/shared-types/src/\(name)", "\(legacyWeb)/packages/shared-types/src/\(name)"], from: file)
    }

    public static func web(_ path: String, from file: StaticString) throws -> URL {
        try required(["apps/web/\(path)", "\(legacyWeb)/\(path)"], from: file)
    }

    public static func sharedTable(_ name: String, from file: StaticString) throws -> [String: Any] {
        let url = try sharedTypes(name, from: file)
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let table = value as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return table
    }
}
