import Foundation

// ---------------------------------------------------------------------------
// Domain configuration (iOS SDK)
// ---------------------------------------------------------------------------
// Default Ripul-owned hostnames the SDK falls back to when an embedding app
// doesn't provide its own. Consumers always have the option to override (the
// AgentConfiguration initializer accepts any URL), so
// these constants are *defaults*, not invariants — but if you rebrand the
// hosted Ripul service, change rootDomain and every default updates with it.
//
// The same shape is duplicated in each other package's constants file
// (chrome-extension/src/config/constants.ts, packages/api,
// packages/stripe-webhook, ripul-native-app). Keep them in sync — there is
// intentionally no shared package between SDK, native, web, and workers, so
// the constants are the contract.
// ---------------------------------------------------------------------------

public enum RipulDomain {
    public static let rootDomain = "ripul.io"

    public static let demoURL = configuredOrigin("RIPUL_APP_URL", fallback: "https://demo.\(rootDomain)")
    public static let llmProxyURL = configuredOrigin("RIPUL_API_URL", fallback: "https://llm-proxy.\(rootDomain)")
    public static let siteURL = configuredOrigin("RIPUL_SITE_URL", fallback: "https://app.\(rootDomain)")

    public static let demoHost = URL(string: demoURL)!.host!
    public static let llmProxyHost = URL(string: llmProxyURL)!.host!

    private static func configuredOrigin(_ key: String, fallback: String) -> String {
        let input = ProcessInfo.processInfo.environment[key] ?? Bundle.main.object(forInfoDictionaryKey: key) as? String
        guard let input, var url = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return fallback }
        url.scheme = "https"
        url.host = host
        url.path = ""
        return url.string ?? fallback
    }

    /// The page that installs Ripul Host and Ripul on a Mac
    /// (`chrome-extension/functions/mac.ts`).
    public static let macDownloadURL = "\(demoURL)/mac"
}
