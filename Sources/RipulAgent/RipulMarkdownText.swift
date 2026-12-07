import SwiftUI

/// Markdown drawn as a chat message draws it (the same parsing, theme and
/// selectable text), for a host app's own screens: the Memories screen shows
/// a memory's text with it.
public struct RipulMarkdownText: View {
    private let content: String

    public init(_ content: String) {
        self.content = content
    }

    public var body: some View {
        NativeChatMarkdownBody(content: content, selectable: true)
    }
}
