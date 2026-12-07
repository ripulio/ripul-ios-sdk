import Foundation

/// How chats are drawn on iPhone and Catalyst: natively, unless the person
/// chooses the web view in Settings > Advanced (Peter, 10 November 2026:
/// "move to the native render being the default, with the option to refer to
/// web … in a sub section advanced").
///
/// A new key rather than the old `showNativeChatScroller` (off by default, and
/// switched on by hand where it was on), so every install starts native and the
/// web view is only ever a choice someone made in Advanced.
public enum ChatRenderSetting {
    /// True when chats are drawn by the web view instead of natively.
    public static let webViewKey = "chatsInWebView"
    /// Posted when the choice changes, so an open chat follows it at once.
    public static let changed = Notification.Name("ripulChatRenderSettingChanged")

    /// Whether chats are drawn natively, read from `cache`.
    public static func drawsNatively(_ cache: RipulSessionCache) -> Bool {
        !cache.bool(forKey: webViewKey)
    }
}
