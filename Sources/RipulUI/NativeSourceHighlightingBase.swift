import SwiftUI

package enum NativeToolCodeSyntax: Hashable, Sendable {
    case json, javascript, shell, automatic
    case file(String)
    case language(String)

    package var language: String {
        switch self {
        case .json: return "json"
        case .javascript: return "javascript"
        case .shell: return "bash"
        case .automatic: return "auto"
        case .language(let language): return language
        case .file(let path):
            let name = (path as NSString).lastPathComponent.lowercased()
            if name == "dockerfile" || name.hasPrefix("dockerfile.") { return "dockerfile" }
            if name == "makefile" || name == "gnumakefile" { return "makefile" }
            let ext = (name as NSString).pathExtension
            return [
                "swift": "swift", "js": "javascript", "jsx": "javascript", "mjs": "javascript", "cjs": "javascript",
                "ts": "typescript", "tsx": "typescript", "json": "json", "jsonc": "json",
                "sh": "bash", "bash": "bash", "zsh": "bash", "py": "python", "rb": "ruby",
                "rs": "rust", "go": "go", "c": "c", "h": "c", "cpp": "cpp", "cc": "cpp", "hpp": "cpp",
                "m": "objectivec", "mm": "objectivec", "cs": "csharp", "java": "java", "kt": "kotlin",
                "html": "xml", "htm": "xml", "xml": "xml", "svg": "xml", "plist": "xml",
                "css": "css", "scss": "scss", "less": "less", "sql": "sql", "yaml": "yaml", "yml": "yaml",
                "toml": "toml", "md": "markdown", "markdown": "markdown", "php": "php", "lua": "lua",
                "dart": "dart", "graphql": "graphql", "gql": "graphql", "diff": "diff", "patch": "diff"
            ][ext] ?? "plaintext"
        }
    }
}
