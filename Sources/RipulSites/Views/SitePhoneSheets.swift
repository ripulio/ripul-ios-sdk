#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import SwiftUI
import UIKit
import RipulThemeKit
import RipulUI

/// What comes up over the page while a site is edited on an iPhone: the settings of what is picked, at
/// its foot, and a sheet for anything else asked for.
struct SitePhoneSheets: ViewModifier {
    @ObservedObject var workspace: SiteWorkspace
    @Binding var sheet: SitePanel?
    @Binding var lists: SitePhoneList?
    /// The settings stand beside the page, and don't come up over it.
    let hasSidePanel: Bool
    let panel: (SitePanel) -> AnyView

    /// How much of the screen the keyboard has.
    @State private var keyboard: CGFloat = 0

    private static func told(_ name: Notification.Name) -> NotificationCenter.Publisher { NotificationCenter.default.publisher(for: name) } // perf-ok: the keyboard's own word, heard only while a site is open for work
    private static let beganTyping = told(UITextField.textDidBeginEditingNotification).merge(with: told(UITextView.textDidBeginEditingNotification))

    private enum Up: Hashable, Identifiable {
        case adds(UUID), site(SitePanel), list(SitePhoneList)
        var id: Self { self }
    }

    private var showsSettings: Bool { workspace.showsPanel && !hasSidePanel }

    func body(content: Content) -> some View {
        content
            // The settings go up with the keyboard, and the page stays where it is.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay {
                if showsSettings, let tool = workspace.tool {
                    SiteFootPanel(workspace: workspace, tool: tool, isTyping: keyboard > 0) {
                        workspace.showsPanel = false
                        tool.closedPanel(workspace)
                    }
                    .transition(.move(edge: .bottom))
                }
            }
            .animation(.snappy, value: showsSettings)
            .onChange(of: workspace.editor.selection) { _, selection in
                // Another tool may have been taken up, with a panel of its own (`changeInTheme`).
                if selection != nil || workspace.tool is SiteBlocksTool || workspace.tool == nil { workspace.showsPanel = selection != nil }
                if selection != nil { lists = nil }
            }
            // Another part of the same thing: a box of the form that is picked already.
            .onChange(of: workspace.editor.selectedPart) { _, part in
                guard part != nil, workspace.editor.selection != nil else { return }
                workspace.showsPanel = true
                lists = nil
            }
            .onReceive(Self.told(UIResponder.keyboardWillShowNotification)) { note in
                keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.height ?? 0
            }
            .onReceive(Self.told(UIResponder.keyboardWillHideNotification)) { _ in keyboard = 0 }
            .onChange(of: keyboard) {
                workspace.isTyping = keyboard > 0
                // Beside the page the settings cover none of it, and the keyboard its foot.
                if hasSidePanel { workspace.panelTop = keyboard > 0 ? UIScreen.main.bounds.height - keyboard : nil }
            }
            .environment(\.siteIsTyping, keyboard > 0)
            .onReceive(Self.beganTyping) { note in
                guard workspace.tool != nil, workspace.showsPanel || hasSidePanel, let box = note.object as? UIView else { return }
                // Once the settings have the height they have beside a keyboard.
                Task { try? await Task.sleep(for: .milliseconds(400)); box.showWhileTyping() }
            }
            .ripulSheet(item: Binding(get: { up }, set: { if $0 == nil { putAway() } })) { up in
                switch up {
                case .adds: if let to = workspace.adds { SiteAddView(workspace: workspace, to: to) }
                case .site(let sheet): panel(sheet)
                case .list(let list): self.list(list)
                }
            }
    }

    private var up: Up? {
        if let to = workspace.adds { return .adds(to.id) }
        if let sheet { return .site(sheet) }
        return lists.map(Up.list)
    }

    private func putAway() {
        switch up {
        case .adds: workspace.adds = nil
        case .site: sheet = nil
        case .list: lists = nil
        case nil: break
        }
    }

    private func list(_ list: SitePhoneList) -> some View {
        NavigationStack {
            Group {
                switch list {
                case .pages: SitePageList(workspace: workspace) { lists = nil }
                case .tool: workspace.tool?.list(workspace)
                }
            }
            .navigationTitle(list == .pages ? "Pages" : workspace.openForm != nil && workspace.tool is SiteBlocksTool ? "On This Form" : workspace.tool?.listTitle ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if list == .pages { ToolbarItem(placement: .primaryAction) { Button("New Page", systemImage: "plus") { lists = nil; Task { try? await Task.sleep(for: .milliseconds(450)); workspace.isNamingPage = true } } } }
                ToolbarItem(placement: .cancellationAction) { Button("Done", systemImage: "xmark") { lists = nil } }
            }
        }
        .presentationDetents([.medium, .large])
        // The pages are on a card, and a tool's own list is plain.
        .presentationBackground(Color.ripul(list == .pages ? .surfaceSunken : .canvas))
    }
}
#endif
