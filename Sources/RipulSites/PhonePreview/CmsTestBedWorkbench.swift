import RipulAgentCore
import RipulCmsScreens
import RipulCmsUI
import SwiftUI

#if targetEnvironment(macCatalyst)
/// The Mac's test bed: the sites and their pages on the left, and the chosen one on the right as an
/// iPhone draws it (ripul-ios-sdk/docs/cms-phone-preview.md). A window too narrow for both shows one
/// at a time.
struct CmsTestBedWorkbench: View {
    let clientConfig: CmsClientConfig
    @State private var target: CmsPreviewTarget?
    /// In a narrow window, whether the list is showing in place of the phone.
    @State private var showsList = true

    /// The width there is; wide until it is known, so a wide window's first picture is right.
    @State private var room: CGFloat = 1_000

    private let listWidth: CGFloat = 320

    var body: some View {
        let isNarrow = room < listWidth + 480
        HStack(spacing: 0) {
            NavigationStack {
                CmsBrowserView(clientConfig: clientConfig) { chosen in
                    target = chosen
                    showsList = false
                }
                .navigationBarTitleDisplayMode(.inline)
            }
            .frame(width: isNarrow ? (showsList ? room : 0) : listWidth)
            .clipped()
            if !isNarrow { Divider() }
            if !isNarrow || !showsList {
                if let target {
                    CmsPhonePreview(target, clientConfig: clientConfig, onShowSites: isNarrow ? { showsList = true } : nil)
                } else {
                    ContentUnavailableView(themed: "Choose a page", systemImage: "iphone",
                                           description: Text("It opens here as an iPhone draws it."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }
}
#endif
