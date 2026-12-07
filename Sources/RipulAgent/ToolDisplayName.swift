import Foundation

/// Display-only tool names, matching the web's formatToolDisplayName.
enum ToolDisplayName {
    static func format(_ name: String) -> String {
        let words = name
            .replacingOccurrences(of: "^functions[._]+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^mcp_+ripul_(?:tools|permissions)_+", with: "", options: .regularExpression)
            // camelCase names carry their word breaks in capitals; keep them before lowercasing.
            .replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "([A-Z]+)([A-Z][a-z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func activity(toolName: String, label: String?) -> String {
        // Shell activity already carries the shared executable identity (e.g.
        // "Python + Status"); retain its individual command labels.
        if NativeToolRendererKind.resolve(toolName) == .terminal,
           let label, !label.isEmpty, !label.contains("_") {
            return label
        }
        return format(label.flatMap { $0.isEmpty ? nil : $0 } ?? toolName)
    }
}
