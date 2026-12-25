#if os(iOS)
import SwiftUI
import RipulAgent

/// What is asked and said over the list, whichever folder of it is on screen.
struct SitesQuestions: ViewModifier {
    @ObservedObject var model: SitesModel
    /// The name being typed. Nil until something is: the box has the one there is.
    @State private var typed: String?

    private func isUp<Value>(_ asked: ReferenceWritableKeyPath<SitesModel, Value?>) -> Binding<Bool> {
        Binding(get: { model[keyPath: asked] != nil }, set: { if !$0 { model[keyPath: asked] = nil; typed = nil } })
    }
    private func name(_ now: String?) -> Binding<String> { Binding(get: { typed ?? now ?? "" }, set: { typed = $0 }) }

    func body(content: Content) -> some View {
        content
            // An iPhone's page says it itself while there is nothing else on it.
            .ripulAlert("Couldn't open it", isPresented: Binding(get: { model.openProblem != nil && (!model.isIn || model.shown != nil) }, set: { if !$0 { model.openProblem = nil } })) {
                Button("OK") {}
            } message: { Text(verbatim: model.openProblem ?? "") }
            #if targetEnvironment(macCatalyst)
            .ripulConfirmationDialog(model.choice.map { "\($0.site.name) has \($0.drafts.count == 1 ? "a draft" : "\($0.drafts.count) drafts")" } ?? "",
                                     isPresented: isUp(\.choice), titleVisibility: .visible) {
                if let choice = model.choice {
                    ForEach(choice.drafts.prefix(6)) { draft in Button("Carry On With \(draft.name)") { model.show(choice.site, draft: draft) } }
                    Button("Open the Live Site") { model.show(choice.site) }
                }
            }
            #endif
            .ripulAlert("Rename Site", isPresented: isUp(\.renames)) {
                TextField("Name", text: name(model.renames?.name))
                Button("Cancel", role: .cancel) {}
                Button("Rename") { if let site = model.renames { model.rename(site, to: name(site.name).wrappedValue) } }
            } message: { Text("Its address stays as it is.") }
            .ripulAlert(model.naming?.folder == nil ? "New Folder" : "Rename Folder", isPresented: isUp(\.naming)) {
                TextField("Name", text: name(model.naming?.folder?.name))
                Button("Cancel", role: .cancel) {}
                Button(model.naming?.folder == nil ? "Create" : "Rename") { if let naming = model.naming { model.name(naming, name(naming.folder?.name).wrappedValue) } }
            } message: { if let words = held { Text(verbatim: words) } }
            .ripulConfirmationDialog("Delete “\(model.folderRemoval?.name ?? "")”?", isPresented: isUp(\.folderRemoval), titleVisibility: .visible) {
                if let folder = model.folderRemoval { Button("Delete Folder", role: .destructive) { model.delete(folder) } }
            } message: { Text("Only the folder goes. What is in it moves out, and stays as it is.") }
            .ripulAlert("Couldn't change it", isPresented: isUp(\.changeProblem)) {
                Button("OK") {}
            } message: { Text(verbatim: model.changeProblem ?? "") }
            .ripulAlert(model.removal?.question ?? "", isPresented: isUp(\.removal)) {
                if let removal = model.removal, removal.canGo {
                    if removal.asksForItsName { TextField(removal.site.name, text: name(nil)).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    Button("Cancel", role: .cancel) {}
                    Button("Delete Site", role: .destructive) { if removal.isAgreed(typed ?? "") { model.delete(removal.site) } }.disabled(!removal.isAgreed(typed ?? ""))
                } else {
                    Button("OK") {}
                }
            } message: { Text(verbatim: model.removal?.words ?? "") }
    }

    /// The sites a new folder is made for.
    private var held: String? {
        guard let ids = model.naming?.sites, !ids.isEmpty else { return nil }
        return "For \(ids.compactMap { id in model.sites?.first { $0.id == id }.map { "“\($0.name)”" } }.formatted(.list(type: .and)))."
    }
}
#endif
