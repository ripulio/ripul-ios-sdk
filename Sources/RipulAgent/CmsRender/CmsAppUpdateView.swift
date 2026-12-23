import SwiftUI

/// Shown in place of a site by an app that is too old for it (`CmsSiteApp`): which app, why, and the way to the
/// newest one. The site is still read behind it, so an app the site takes back goes on by itself.
struct CmsAppUpdateView: View {
    let update: CmsSiteApp
    @ObservedObject var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(CmsPageBackground(runtime: runtime))
        .tint(runtime.theme.primary)
    }

    private var content: some View {
        VStack(spacing: 14) {
            if let icon = Self.icon {
                icon
                    .resizable()
                    .scaledToFit()
                    .frame(width: 76, height: 76)
                    .clipShape(.rect(cornerRadius: 17, style: .continuous))
                    .accessibilityHidden(true)
                    .padding(.bottom, 6)
            }
            Text("Update \(runtime.words.brandName ?? Self.name ?? "the app")")
                .font(runtime.theme.words(.title2, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("Cms.appUpdate.title")
            Text(update.updateMessage ?? "This version no longer works. Get the newest one to carry on.")
                .font(runtime.theme.words(.body))
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityIdentifier("Cms.appUpdate.message")
            if let store = update.store {
                Button { openURL(store) } label: {
                    Text("Update").font(runtime.theme.words(.headline)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(runtime.theme.buttonShape)
                .controlSize(.large)
                .padding(.top, 10)
                .accessibilityIdentifier("Cms.appUpdate.update")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(28)
        .frame(maxWidth: .infinity)
    }

    /// The app's own name and icon, as on the Home Screen: what somebody looks for in the store.
    private static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    private static let icon: Image? = {
        #if canImport(UIKit)
        return CmsSiteApp.icon.map(Image.init(uiImage:))
        #else
        return nil
        #endif
    }()
}
