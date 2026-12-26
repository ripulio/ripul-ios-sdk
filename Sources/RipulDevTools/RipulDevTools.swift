import SwiftUI
import RipulAgentCore

/// The developer tools for a site's app, for its dev build alone.
///
/// Link this product to the app target your developers run and to no other, and put its one line
/// behind that target's own flag. The build people get then has none of it to find: no card, no
/// tools, no block list (`docs/dev-and-prod-builds.md`, which also has the check for a built app).
public extension View {
    /// Around a `CmsAppView`: a card at the foot of the site's Settings page opens the tools. The card
    /// is drawn here and never saved to the site.
    /// - Parameters:
    ///   - cmsId: The site the app shows, which is the one its builder edits.
    ///   - settingsPage: The slug of the page the card goes on.
    @ViewBuilder
    func ripulDeveloperTools(cmsId: String, settingsPage: String = "settings") -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(SiteDeveloperTools(tools: DevTools(cmsId: cmsId, settingsPage: settingsPage)))
        #else
        self
        #endif
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
struct SiteDeveloperTools: ViewModifier {
    @StateObject private var tools: DevTools

    init(tools: @autoclosure @escaping () -> DevTools) { _tools = StateObject(wrappedValue: tools()) }

    func body(content: Content) -> some View {
        content
            .environment(\.cmsSiteOverlay, tools.overlay)
            .ripulSheet(isPresented: $tools.isOpen, onDismiss: tools.closed) { DevToolsView(tools: tools, account: tools.account) }
            // The app went to a screen of its own, as it does when somebody signs out.
            .onDisappear { tools.stopEditing() }
    }
}
#endif
