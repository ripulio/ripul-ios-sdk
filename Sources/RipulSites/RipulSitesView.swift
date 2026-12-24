#if os(iOS)
import SwiftUI
import RipulAgent

/// The Sites section: every site, and the one open for work, under the app's own bar.
public struct RipulSitesView: View {
    private let server: SiteServer
    private let clientConfig: CmsClientConfig
    /// Told which site or folder is open over the list, for the app to leave the left edge to its way back.
    @Binding private var openedSite: String?
    /// Told when a phone fills the screen, for the app to put its tabs away.
    @Binding private var fillsScreen: Bool
    /// The button at the left of the list's bar. Nil, there is none.
    private let openSidebar: (() -> Void)?
    /// What the bar has for help, by the screen's name.
    private let screenTip: ((String) -> AnyView)?
    @StateObject private var model: SitesModel

    public init(clientConfig: CmsClientConfig, openedSite: Binding<String?> = .constant(nil), fillsScreen: Binding<Bool> = .constant(false), server: SiteServer? = nil,
                openSidebar: (() -> Void)? = nil, screenTip: ((String) -> AnyView)? = nil) {
        let server = server ?? SitesClient(config: clientConfig)
        self.server = server
        self.clientConfig = clientConfig
        self.openSidebar = openSidebar
        self.screenTip = screenTip
        _openedSite = openedSite
        _fillsScreen = fillsScreen
        _model = StateObject(wrappedValue: SitesModel(server: server, clientConfig: clientConfig))
    }

    public var body: some View {
        content
            .modifier(SitesQuestions(model: model))
            .onChange(of: (model.isIn ? model.visit?.name : model.open?.site.name) ?? model.shelf.folder(model.folder)?.name) { _, name in openedSite = name }
            .onReceive(model.bar.$now.map(\.isFilled).removeDuplicates()) { if fillsScreen != $0 { fillsScreen = $0 } }
            .task { await model.load() }
            #if !targetEnvironment(macCatalyst)
            .onReceive(SitePhoneFloat.shared.$returns) { floated in
                guard let floated else { return }
                model.come(back: floated)
                DispatchQueue.main.async { SitePhoneFloat.shared.returns = nil }
            }
            #endif
    }

    #if targetEnvironment(macCatalyst)
    private var content: some View {
        Group { if let open = model.open { workspace(open) } else { SitesHome(model: model, folder: model.folder).id(model.folder) } }
            .ripulTopBarInset { if model.open == nil { SitesBar(model: model, state: model.bar, width: 0, openSidebar: openSidebar, screenTip: screenTip) } }
    }
    #else
    private var content: some View { SitesPages(model: model, state: model.bar, openSidebar: openSidebar, screenTip: screenTip) { workspace($0) } }
    #endif

    private func workspace(_ open: SitesModel.Open) -> some View {
        SiteWorkspaceView(workspace: open.workspace, name: open.site.name, close: { model.close() }) { site, draft in model.show(site ?? open.site, draft: draft) }
            .id(open.id)
    }
}
#endif
