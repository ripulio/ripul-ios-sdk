import Foundation
import RipulAgentCore
import RipulCmsUI

extension CmsAgentChatBlockView {
    /// The chat a block shows: the site's agent, as whoever the page is signed in as.
    @MainActor
    static func configuration(for block: CmsBlock, runtime: CmsRuntime, ask: String? = nil) -> AgentConfiguration {
        // Block siteKey override, else INHERIT the portal's site key — the
        // web block's rule. Without it the embedded app rides the app's own
        // signed-in session and shows the user's chat instead of the
        // portal-scoped agent (view context, prompts).
        let explicitSiteKey = block.props.string("siteKey")
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? runtime.client.siteKeyPublishable
        let theme = block.props.string("theme")
            .flatMap(AgentTheme.init(rawValue:)) ?? .system
        let prompt = ask ?? block.props.string("initialPrompt")
            .flatMap { $0.isEmpty ? nil : $0 }
        let blockSelector = block.slug.flatMap { $0.isEmpty ? nil : $0 }
            ?? (block.id.isEmpty ? "shell" : block.id)
        var config = AgentConfiguration(
            baseURL: URL(string: RipulDomain.demoURL)!,
            siteKey: explicitSiteKey,
            sessionToken: runtime.client.visitorSessionToken,
            theme: theme,
            // A block chat is never the account's own last chat: on the web
            // it is a fresh, local-only conversation each page load
            // (AgentChatInline `block:agent:<key>:<pageSuffix>`) whatever
            // `newChat` says. The embedded app restores the account's last
            // chat unless told to start one, which put a person's own
            // coding chat under the site's "ask wac" header.
            newChat: true,
            prompt: prompt,
            hideHeader: true,
            hideTabSwitcher: true,
            // CMS block chats run inside `EmbeddedCmsChat` (portal theme,
            // `RuntimeActionMcpTools`, conversational app cards, and the
            // block's own mobile composer + suggested prompts) rather than the
            // native coding-agent transcript & composer.
            useNativeRenderer: false
        )
        config.cmsChatBlock = blockSelector
        config.suppressNativeChatInput = true
        config.validationOrigin = runtime.client.origin
        config.respectsContainerSafeArea = true
        return config
    }
}
