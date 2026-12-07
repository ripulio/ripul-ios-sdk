import SwiftUI

// MARK: - JSON Model

public struct ProviderDef: Codable {
    public let retired: Bool?
    public let id: String
    public let providerKey: String?
    public let label: String
    public let fullLabel: String?
    public let keywords: [String]
    public let color: String
    public let sfSymbol: String
    public let modelPrefixes: [String]
    public let defaultModelId: String?

    // Not in JSON, but useful downstream
    public let webIcon: String?
    /// Pre-parsed SwiftUI colour so row bodies never re-scan hex strings.
    public let resolvedColor: Color

    /// Whether this provider represents a CLI (has a providerKey).
    public var isCli: Bool { providerKey != nil }

    /// Full display label (e.g. "Claude Code"), falling back to short label.
    public var displayLabel: String { fullLabel ?? label }

    /// Model prefix for filtering (e.g. "claude-cli-raw-"), derived from modelPrefixes.
    public var modelIdPrefix: String? {
        guard let first = modelPrefixes.first else { return nil }
        return first + "-raw-"
    }

    enum CodingKeys: String, CodingKey {
        case retired, id, providerKey, label, fullLabel, keywords, color, sfSymbol, modelPrefixes, defaultModelId, webIcon
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        retired = try c.decodeIfPresent(Bool.self, forKey: .retired)
        id = try c.decode(String.self, forKey: .id)
        providerKey = try c.decodeIfPresent(String.self, forKey: .providerKey)
        label = try c.decode(String.self, forKey: .label)
        fullLabel = try c.decodeIfPresent(String.self, forKey: .fullLabel)
        keywords = try c.decode([String].self, forKey: .keywords)
        let colorHex = try c.decode(String.self, forKey: .color)
        color = colorHex
        resolvedColor = Color(hex: colorHex)  // theme-exempt: a provider's colour is data
        sfSymbol = try c.decode(String.self, forKey: .sfSymbol)
        modelPrefixes = try c.decode([String].self, forKey: .modelPrefixes)
        defaultModelId = try c.decodeIfPresent(String.self, forKey: .defaultModelId)
        webIcon = try c.decodeIfPresent(String.self, forKey: .webIcon)
    }
}

private struct ProvidersFile: Codable {
    let providers: [ProviderDef]
    let defaultColor: String
    let defaultLabel: String
}

// MARK: - ProviderConstants

/// Provider constants derived from shared/providers.json (single source of truth).
/// The same JSON is consumed by the web app via providerConstants.ts.
///
/// Loaded from the SDK's own bundle (`Bundle.module`), which packages
/// `Resources/providers.json`.
public enum ProviderConstants {

    // MARK: Loaded data

    private static let data: ProvidersFile = {
        // Prefer the SDK's packaged resource; fall back to the host app bundle.
        let url = Bundle.module.url(forResource: "providers", withExtension: "json")
            ?? Bundle.main.url(forResource: "providers", withExtension: "json")
            ?? Bundle.allBundles.lazy.compactMap { $0.url(forResource: "providers", withExtension: "json") }.first
        guard let url,
              let raw = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ProvidersFile.self, from: raw)
        else {
            // Fallback so the app never crashes if the resource is missing during development.
            return ProvidersFile(providers: [], defaultColor: "#94a3b8", defaultLabel: "Session")
        }
        return decoded
    }()

    public static let providers: [ProviderDef] = data.providers
    public static let defaultLabel: String = data.defaultLabel
    private static let defaultFallbackColor: Color = Color(hex: data.defaultColor)  // theme-exempt: a provider's colour is data
    private static let byProviderKeyIndex: [String: ProviderDef] = {
        var index: [String: ProviderDef] = [:]
        for p in providers {
            if let key = p.providerKey, index[key] == nil { index[key] = p }
        }
        return index
    }()
    private static let byLabelIndex: [String: ProviderDef] = {
        var index: [String: ProviderDef] = [:]
        for p in providers where index[p.label] == nil { index[p.label] = p }
        return index
    }()
    private static let keywordProviders: [ProviderDef] = providers.filter { !$0.keywords.isEmpty }
    private static let fallbackProvider: ProviderDef? = providers.first(where: { $0.keywords.isEmpty })

    // MARK: Well-known providers

    /// Resolved definition for Claude Code sessions.
    public static let claude = providers.first(where: { $0.id == "claudeCode" })!
    /// Resolved definition for the retired original Codex provider ("Codex
    /// Legacy"), kept to match the chats it made. Not the name to show someone
    /// choosing or setting up Codex: that is `codexShared`.
    public static let codex = providers.first(where: { $0.id == "codex" })!
    /// Resolved definition for Codex as it is used today.
    public static let codexShared = providers.first(where: { $0.id == "codexShared" })!
    /// Resolved definition for Antigravity sessions.
    public static let antigravity = providers.first(where: { $0.id == "antigravity" })!
    /// Resolved definition for Ripul agent sessions.
    public static let ripul = providers.first(where: { $0.id == "ripul" })!

    /// Shell is a CLI provider with no model behind it: each message runs as a
    /// command on the Mac. Copy that talks about sign-ins or allowances must
    /// not be used for it.
    public static let shellProviderKey = "shell-cli"

    /// Legacy persistence label for Claude Code sessions stored in UserDefaults.
    /// Existing sessions were saved with this value — used for matching, not display.
    public static let claudeCodeLegacyLabel = "Claude Code"
    /// Persistence label for Codex sessions stored in UserDefaults.
    public static let codexLegacyLabel = "Codex"
    /// Persistence label for Antigravity sessions stored in UserDefaults.
    public static let antigravityLegacyLabel = "Antigravity"

    /// All CLI providers (those with a providerKey).
    public static let cliProviders: [ProviderDef] = providers.filter { $0.isCli && $0.retired != true }

    /// The first CLI provider — used as fallback when no provider is specified.
    public static let defaultCliProvider: ProviderDef = cliProviders[0]

    // MARK: CLI Lookup

    /// Look up a CLI provider by its providerKey (e.g. "claude-cli").
    public static func byProviderKey(_ key: String) -> ProviderDef? {
        byProviderKeyIndex[key]
    }

    /// Infer CLI provider from a model ID string (e.g. "antigravity-cli-raw-default" → antigravity).
    public static func byModelId(_ modelId: String?) -> ProviderDef? {
        guard let modelId else { return nil }
        return providers.first { $0.modelPrefixes.contains(where: { modelId.hasPrefix($0) }) }
    }

    /// Whether a providerKey or provider string refers to a CLI provider.
    public static func isCliProvider(_ key: String?) -> Bool {
        guard let key else { return false }
        return byProviderKeyIndex[key] != nil
    }

    /// Default model ID for a CLI provider (e.g. "claude-cli" → "claude-cli-raw-sonnet").
    public static func defaultModelId(for providerKey: String) -> String {
        byProviderKey(providerKey)?.defaultModelId ?? "\(providerKey)-raw-default"
    }

    /// Legacy persistence label for a provider key (e.g. "claude-cli" → "Claude Code").
    public static func legacyLabel(for providerKey: String) -> String {
        byProviderKey(providerKey)?.displayLabel ?? providerKey
    }

    // MARK: Resolution

    /// Resolve a provider definition from the raw `provider` / `providerLabel` strings
    /// that come from `RemoteSessionInfo` or `ChatSession`.
    public static func resolve(provider: String?, providerLabel: String?) -> ProviderDef? {
        let raw = provider ?? ""
        let label = providerLabel ?? ""

        // 1. Exact match on providerKey (e.g. "claude-cli")
        if !raw.isEmpty, let match = byProviderKeyIndex[raw] {
            return match
        }
        // 2. Exact match on label (e.g. "Claude")
        if !label.isEmpty, let match = byLabelIndex[label] {
            return match
        }
        // 3. Keyword match (case-insensitive)
        if !raw.isEmpty || !label.isEmpty {
            let combined = (raw + " " + label).lowercased()
            for p in keywordProviders {
                if p.keywords.contains(where: { combined.contains($0) }) {
                    return p
                }
            }
        }
        // 4. Default provider (ripul — the one with no keywords)
        return fallbackProvider
    }

    // MARK: Convenience accessors

    public static func color(for provider: String?, providerLabel: String?) -> Color {
        resolve(provider: provider, providerLabel: providerLabel)?.resolvedColor ?? defaultFallbackColor
    }

    public static func icon(for provider: String?, providerLabel: String?) -> String {
        resolve(provider: provider, providerLabel: providerLabel)?.sfSymbol ?? "message.fill"
    }

    public static func label(for provider: String?, providerLabel: String?) -> String {
        resolve(provider: provider, providerLabel: providerLabel)?.label ?? data.defaultLabel
    }
}

// MARK: - Color hex init

public extension Color {
    init(hex: String) {
        var rgb: UInt64 = 0
        var started = false
        for byte in hex.utf8 {
            if !started && (byte == 0x23 || byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
                continue
            }
            let digit: UInt64
            switch byte {
            case 0x30...0x39: digit = UInt64(byte - 0x30)
            case 0x41...0x46: digit = UInt64(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt64(byte - 0x61 + 10)
            default:
                self.init(
                    red: Double((rgb >> 16) & 0xFF) / 255,
                    green: Double((rgb >> 8) & 0xFF) / 255,
                    blue: Double(rgb & 0xFF) / 255
                )
                return
            }
            started = true
            rgb = (rgb << 4) | digit
        }
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
