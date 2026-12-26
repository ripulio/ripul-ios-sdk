import SwiftUI

/// What the renderer draws with the app's own chat, which is a module it knows nothing of
/// (docs/modules.md). `RipulCmsScreens` fills these. Without it a page draws the plain version.
package enum CmsHostHooks {
    /// Markdown as the chat draws it, for a page in the app's own theme.
    package static let markdown = RipulHook<@MainActor (_ text: String, _ selectable: Bool) -> AnyView>()
    /// Words that fold to a height, with a button to copy them or see them as written.
    package static let prose = RipulHook<@MainActor (_ text: String, _ collapsedHeight: CGFloat, _ identifier: String, _ rawToggle: Bool) -> AnyView>()
    package static let code = RipulHook<@MainActor (CmsHostCode) -> AnyView>()
    package static let diff = RipulHook<@MainActor (_ lines: [NativeToolDiffLine], _ path: String, _ includesPrefix: Bool) -> AnyView>()
    /// A site's agent, in a page or a sheet.
    package static let agentChat = RipulHook<@MainActor (_ block: CmsBlock, _ runtime: CmsRuntime, _ ask: String?) -> AnyView>()
    /// Blocks only Ripul's own app has something to show for.
    package static let blocks = RipulHook<@MainActor () -> [String: CmsBlockRegistry.Renderer]>()
}

package struct CmsHostCode {
    package var text: String
    package var title: String?
    package var numbered: Bool
    package var firstLine: Int
    package var syntax: NativeToolCodeSyntax?
    package var compact: Bool
    package var preservesSource: Bool
    package var readLineNumbers: Bool
    package var commandBreakLines: [Int]
    package var commandPipeLines: [Int]
    package var identifier: String
}

/// The site's agent, where the app has the chat to show it with.
struct CmsHostAgentChat: View {
    let block: CmsBlock
    let runtime: CmsRuntime
    var ask: String?

    var body: some View {
        if let chat = CmsHostHooks.agentChat.value {
            chat(block, runtime, ask)
        } else {
            Label("This app has no chat to show here", systemImage: "message")
                .font(.footnote).foregroundColor(.secondary).padding(12)
        }
    }
}

/// Markdown as the app's chat draws it, or SwiftUI's own where there is no chat.
struct CmsHostMarkdownText: View {
    let text: String
    var selectable = false

    var body: some View {
        if let drawn = CmsHostHooks.markdown.value {
            drawn(text, selectable)
        } else {
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
        }
    }
}
