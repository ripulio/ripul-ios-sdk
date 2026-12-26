#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgentCore
import RipulCmsUI

/// The list of sites on an iPhone, and the page of the one gone to: it slides in over the list under the app's one bar,
/// as a repo's page and a file's do, and goes back by the bar's button or a swipe from the left edge. So does a folder's.
struct SitesPages<Page: View>: View {
    @ObservedObject var model: SitesModel
    @ObservedObject var state: SitesBarState
    let openSidebar: (() -> Void)?
    let screenTip: ((String) -> AnyView)?
    @ViewBuilder let page: (SitesModel.Open) -> Page
    /// How far out to the right the page is.
    @State private var offset: CGFloat = 1
    @State private var width: CGFloat = 0

    var body: some View {
        ZStack {
            SitesHome(model: model).modifier(SitesBehind(isBehind: model.isIn || model.folder != nil))
            ForEach(model.pages) { page in
                SitesFolderPage(model: model, page: page, width: width, isBehind: model.isIn || page.id != model.pages.last(where: \.isIn)?.id)
            }
            SlidePanelOverlay(isPresented: $model.isIn, offset: $offset, showsScrim: false, topInset: 0, edgeSwipeEnabled: !isFilled, swipesFromStrip: true) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onDisappear { model.left() }
            }
            .allowsHitTesting(model.isIn)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .ripulTopBarInset { if !isFilled { SitesBar(model: model, state: state, width: width, openSidebar: openSidebar, screenTip: screenTip) } }
    }

    /// Then the left edge is the app's on the phone, to go back in by.
    private var isFilled: Bool { model.isIn && state.now.isFilled }

    @ViewBuilder
    private var content: some View {
        if let open = model.shown {
            page(open)
        } else if let problem = model.openProblem, let site = model.visit {
            ContentUnavailableView {
                RipulEmptyStateLabel("Couldn't open it", systemImage: "wifi.exclamationmark")
            } description: { Text(verbatim: problem) } actions: { Button("Try Again") { model.choose(site) } }
        } else {
            ProgressView().controlSize(.large).accessibilityIdentifier("Sites.opening")
        }
    }
}

/// A list with another page over it: no finger reaches it, VoiceOver passes over it and nothing in it runs. It stays
/// drawn, as a swipe from the left edge can uncover it at any moment.
private struct SitesBehind: ViewModifier {
    let isBehind: Bool
    @Environment(\.screenIsShown) private var isShown

    func body(content: Content) -> some View {
        content
            .cmsKeepsSectionsInPlace(isShown)
            .environment(\.screenIsShown, isShown && !isBehind)
            .allowsHitTesting(!isBehind)
            .accessibilityHidden(isBehind)
    }
}

/// A folder's page, over the one it was gone into from.
private struct SitesFolderPage: View {
    let model: SitesModel
    let page: SitesModel.FolderPage
    let isBehind: Bool
    @State private var offset: CGFloat

    init(model: SitesModel, page: SitesModel.FolderPage, width: CGFloat, isBehind: Bool) {
        (self.model, self.page, self.isBehind) = (model, page, isBehind)
        // It is made as it is gone to, and comes in from beyond the right.
        _offset = State(initialValue: width)
    }

    var body: some View {
        SlidePanelOverlay(isPresented: Binding(get: { page.isIn }, set: { if !$0 { model.leave(page.id) } }), offset: $offset, showsScrim: false, topInset: 0, swipesFromStrip: true) {
            SitesHome(model: model, folder: page.folder).modifier(SitesBehind(isBehind: isBehind)).onDisappear { model.left(page.id) }
        }
        .allowsHitTesting(page.isIn)
    }
}
#endif
