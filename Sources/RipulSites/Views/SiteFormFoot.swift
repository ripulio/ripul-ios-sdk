#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulThemeKit
import RipulUI

/// Under a phone while a form of the site's is open on it as a sheet, where the strip is that has the tools. iOS holds all of the
/// screen for a sheet, so the strip takes no taps: this takes up the first of the tools, and the form becomes a page that can be
/// changed as any other.
struct SiteFormFoot: View {
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var phone: SitePhone

    private var canChange: Bool { workspace.tool == nil && workspace.borrowsFrom == nil && !workspace.isFilled && phone.form.map { !$0.slug.isEmpty } == true }

    var body: some View {
        if canChange {
            Button {
                workspace.activeID = phone.id
                workspace.use(workspace.tools.first?.id)
            } label: {
                Label("Change This Form", systemImage: "square.and.pencil")
                    .font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text))
                    .padding(.horizontal, 20).frame(minHeight: 46)
                    .background(SiteShade.ground, in: Capsule())
                    .ripulGlassCapsule()
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
            .accessibilityIdentifier("Sites.form.change")
            .transition(.opacity)
        }
    }
}
#endif
