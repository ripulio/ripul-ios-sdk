#if os(iOS)
import SwiftUI

/// A name in the theme that is being asked for, for what is picked on the page.
struct SiteNaming {
    /// The name it goes by now, which the new one follows.
    let follows: String
    /// Make it. What is wrong with it, or nil once it is made.
    let make: @MainActor (String) -> String?
}

/// Asks what a new name in the theme is to be.
struct SiteNewName: ViewModifier {
    @ObservedObject var workspace: SiteWorkspace
    @State private var name = ""

    func body(content: Content) -> some View {
        content.ripulAlert("New Name", isPresented: Binding(get: { workspace.naming != nil }, set: { if !$0 { workspace.naming = nil } }), presenting: workspace.naming) { asked in
            TextField("Settings subtitle", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Add") {
                let typed = name.trimmingCharacters(in: .whitespaces)
                name = ""
                if !typed.isEmpty { workspace.problem = asked.make(typed) }
            }
        } message: { asked in
            Text("Say what it is, not how it looks. It follows “\(asked.follows)”, so nothing changes until you change it in the theme.")
        }
    }
}
#endif
