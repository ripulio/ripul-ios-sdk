#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent

/// The list of sites on an iPhone, and the page of the one gone to: it slides in over the list under the app's one bar,
/// as a repo's page and a file's do, and goes back by the bar's button or a swipe from the left edge.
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
            SitesHome(model: model)
                .allowsHitTesting(!model.isIn)
                .accessibilityHidden(model.isIn)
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
#endif
