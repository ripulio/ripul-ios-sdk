import SwiftUI

/// Puts words in the message box of the chat this is drawn in. Nil outside one.
private struct NativeChatInsertPromptKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> Void)? = nil
}

extension EnvironmentValues {
    package var nativeChatInsertPrompt: (@MainActor (String) -> Void)? {
        get { self[NativeChatInsertPromptKey.self] }
        set { self[NativeChatInsertPromptKey.self] = newValue }
    }
}
