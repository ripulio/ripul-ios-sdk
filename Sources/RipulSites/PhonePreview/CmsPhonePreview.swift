#if targetEnvironment(macCatalyst)
import SwiftUI
import RipulCmsCore
import RipulCmsUI
import RipulAgentCore

/// A CMS site's native iPhone screens in the Mac app, on a phone whose model and size change at a
/// click or a drag. The same `CmsAppView` a site's own app is built on, in a `RipulPhoneStage`.
public struct CmsPhonePreview: View {
    let target: CmsPreviewTarget
    let clientConfig: CmsClientConfig
    /// Back to the list of sites, where the window has no room for both.
    let onShowSites: (() -> Void)?

    @State private var setup: RipulPhoneSetup
    @StateObject private var look = Look()
    /// Counts presses of Reload: each opens the site afresh.
    @State private var openings = 0

    /// The phone's own light or dark, as chosen above it or with the site's setting. Nil is as the site starts.
    @MainActor private final class Look: ObservableObject {
        @Published var mode: CmsColorMode?
        /// As the site is held to it, whether it starts so or somebody chose.
        @Published var worn: ColorScheme?
        var isDark: Bool? { (worn ?? mode?.forcedColorScheme).map { $0 == .dark } }
    }

    private struct Site<Content: View>: View {
        @ObservedObject var look: Look
        @ViewBuilder let content: Content
        var body: some View {
            content.environment(\.cmsPhoneColorMode, CmsPhoneColorMode(chosen: look.mode, choose: { [weak look] in look?.mode = $0 }, wear: { [weak look] in look?.worn = $0 }))
        }
    }

    private struct Opening: Hashable {
        let target: CmsPreviewTarget
        let count: Int
    }

    private static let phoneKey = "io.ripul.cms.preview.phone"

    public init(_ target: CmsPreviewTarget, clientConfig: CmsClientConfig, onShowSites: (() -> Void)? = nil) {
        self.target = target
        self.clientConfig = clientConfig
        self.onShowSites = onShowSites
        let last = UserDefaults.standard.string(forKey: Self.phoneKey)
        _setup = State(initialValue: RipulPhoneSetup(phone: RipulPhone.all.first { $0.id == last } ?? .standard))
    }

    public var body: some View {
        VStack(spacing: 0) {
            bar
            if !RipulPhoneSystemParts.missing.isEmpty { missingNote }
            RipulPhoneStage(setup: $setup, isDark: look.isDark, id: Opening(target: target, count: openings)) { [target, clientConfig, look] in
                Site(look: look) {
                    CmsAppView(cmsId: target.cmsId, clientConfig: clientConfig, visitorSiteKey: target.visitorKey,
                               initialPageSlug: target.pageSlug.isEmpty ? nil : target.pageSlug)
                }
            }
        }
        .background(Color.ripul(system: .secondarySystemBackground))
        .onAppear { RipulPhoneSystemParts.install() }
    }

    private var bar: some View {
        HStack(spacing: 14) {
            if let onShowSites {
                Button("Sites", systemImage: "chevron.left", action: onShowSites)
                    .accessibilityIdentifier("PhonePreview.sites")
            }
            RipulMenu { SitePhoneChoices(chosen: setup.custom == nil ? setup.phone : nil) { phone.wrappedValue = $0.id } } label: { Label(setup.phone.name, systemImage: setup.phone.symbol) }
                .fixedSize()
            .accessibilityIdentifier("PhonePreview.models")
            Text(verbatim: "\(Int(setup.size.width)) × \(Int(setup.size.height))")
                .font(.ripul(.footnote).monospacedDigit())
                .foregroundStyle(.ripul(.textSecondary))
                .fixedSize()
                .accessibilityIdentifier("PhonePreview.size")
            Spacer(minLength: 0)
            Button("Turn", systemImage: "rotate.right") {
                setup.isTurned.toggle()
                setup.custom = setup.custom.map { CGSize(width: $0.height, height: $0.width) }
            }
            .help("Turn the phone")
            .accessibilityIdentifier("PhonePreview.turn")
            RipulMenu {
                Picker("Appearance", selection: $look.mode) {
                    Text("As the site starts").tag(CmsColorMode?.none)
                    Text("As this Mac").tag(CmsColorMode?.some(.system))
                    Text(CmsColorMode.light.label).tag(CmsColorMode?.some(.light))
                    Text(CmsColorMode.dark.label).tag(CmsColorMode?.some(.dark))
                }
                .pickerStyle(.inline)
            } label: {
                Label("Appearance", systemImage: "circle.lefthalf.filled")
            }
            .help("Light or dark")
            .accessibilityIdentifier("PhonePreview.appearance")
            Button("Reload", systemImage: "arrow.clockwise") { openings += 1 }
                .help("Open the site again, with its latest changes")
                .accessibilityIdentifier("PhonePreview.reload")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// The chosen model. None is chosen once a corner has been dragged, so choosing the same one
    /// again puts its own size back.
    private var phone: Binding<String?> {
        Binding(get: { setup.custom == nil ? setup.phone.id : nil }, set: { id in
            guard let next = RipulPhone.all.first(where: { $0.id == id }) else { return }
            setup = RipulPhoneSetup(phone: next, isTurned: setup.isTurned)
            UserDefaults.standard.set(next.id, forKey: Self.phoneKey)
        })
    }

    private var missingNote: some View {
        Label("This macOS draws \(RipulPhoneSystemParts.missing.formatted(.list(type: .and))) its own way, so they won't match an iPhone.",
              systemImage: "exclamationmark.triangle")
            .font(.ripul(.footnote))
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
