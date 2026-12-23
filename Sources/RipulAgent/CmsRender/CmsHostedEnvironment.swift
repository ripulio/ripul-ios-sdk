import SwiftUI

extension View {
    /// The environment a hosting controller's content stands in, which it doesn't inherit by itself.
    ///
    /// All of it but one thing. Whether something reads the screen aloud is found out by each hosting
    /// controller for itself, when it is first asked what it says. Handed its parent's answer from
    /// before then, it says nothing from then on: VoiceOver, and every UI test, found no words on any
    /// CMS page from 12 to 22 December 2026.
    func cmsInheriting(_ environment: EnvironmentValues) -> some View { modifier(CmsInheritedEnvironment(environment: environment)) }
}

private struct CmsInheritedEnvironment: ViewModifier {
    let environment: EnvironmentValues
    @Environment(\.accessibilityEnabled) private var accessibilityEnabled

    func body(content: Content) -> some View {
        var values = environment
        values.accessibilityEnabled = accessibilityEnabled
        return content.environment(\.self, values)
    }
}
