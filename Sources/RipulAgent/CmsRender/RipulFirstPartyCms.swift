import SwiftUI

/// Host-supplied configuration for first-party Ripul screens backed by the
/// `ripul-app` CMS site (`cms_je7w1zilnjfk`). Configured once by the host app
/// alongside `PendingQuestionStore.shared.configure(...)`, so embedded SDK
/// surfaces (Projects → Bugs tab, Decisions, inline chat bug cards) can open
/// the exact same CMS pages as the top-level Bugs screen.
@MainActor
public final class RipulFirstPartyCms: ObservableObject {
    public static let shared = RipulFirstPartyCms()
    public static let ripulAppCmsId = "cms_je7w1zilnjfk"

    @Published public private(set) var siteKey: String?
    @Published public private(set) var origin: String = RipulDomain.siteURL
    @Published public private(set) var authRevision: Int = 0
    /// Optional bundled offline snapshot of the `ripul-app` CMS site, enabling
    /// synchronous frame-0 cold boot across both `CmsAppView` and standalone
    /// `CmsPageView` surfaces.
    public var bundledSnapshotData: Data?

    private var tokenProvider: (() -> String?)?
    private var userNameProvider: (() -> String?)?
    private var userEmailProvider: (() -> String?)?
    private var isAdminProvider: (() -> Bool)?

    private init() {}

    public var isConfigured: Bool {
        guard let siteKey, !siteKey.isEmpty else { return false }
        return true
    }

    public var hasAuthToken: Bool {
        guard let token = tokenProvider?(), !token.isEmpty else { return false }
        return true
    }

    public func configure(
        siteKey: String?,
        origin: String = RipulDomain.siteURL,
        getToken: @escaping () -> String?,
        userName: (() -> String?)? = nil,
        userEmail: (() -> String?)? = nil,
        isAdmin: (() -> Bool)? = nil,
        bundledSnapshot: Data? = nil
    ) {
        self.siteKey = siteKey
        self.origin = origin
        self.tokenProvider = getToken
        self.userNameProvider = userName
        self.userEmailProvider = userEmail
        if let isAdmin { self.isAdminProvider = isAdmin }
        if let bundledSnapshot { self.bundledSnapshotData = bundledSnapshot }
        self.authRevision += 1
    }

    public func notifyAuthChanged() {
        authRevision += 1
    }

    public func clientConfig() -> CmsClientConfig {
        let tokenFn = self.tokenProvider
        return CmsClientConfig(
            getToken: { tokenFn?() },
            userName: userNameProvider?(),
            userEmail: userEmailProvider?(),
            userRole: (isAdminProvider?() == true) ? "admin" : "member",
            origin: origin,
            preferClerkToken: true
        )
    }
}

/// Reusable CMS-backed Bugs list view (optionally pre-filtered to a project and
/// embeddable inside a parent `ScrollView`, such as `ProjectPageView`).
public struct RipulCmsBugsListView: View {
    public var projectId: String?
    public var embedded: Bool
    public var reloadToken: Int
    public var onOpenBugId: ((String) -> Void)?

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @State private var internalPath = NavigationPath()

    public init(
        projectId: String? = nil,
        embedded: Bool = false,
        reloadToken: Int = 0,
        onOpenBugId: ((String) -> Void)? = nil
    ) {
        self.projectId = projectId
        self.embedded = embedded
        self.reloadToken = reloadToken
        self.onOpenBugId = onOpenBugId
    }

    private var initialSelections: [String: [[String: CmsJSON]]] {
        guard let projectId, !projectId.isEmpty else { return [:] }
        return ["bugs_filters": [["status": .string("active"), "project": .string(projectId)]]]
    }

    public var body: some View {
        if let siteKey = config.siteKey, !siteKey.isEmpty {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: "bugs",
                clientConfig: config.clientConfig(),
                visitorSiteKey: siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                navigationPath: (embedded || onOpenBugId != nil) ? nil : $internalPath,
                initialSelections: initialSelections,
                embeddedInScrollView: embedded,
                authReady: config.hasAuthToken,
                reloadSignal: reloadToken,
                onDrillNavigation: (embedded || onOpenBugId != nil) ? { slug, runtime in
                    guard slug == "bug_detail",
                          let id = runtime.selectedRow("list_bugs")?["id"]?.displayString,
                          !id.isEmpty else { return }
                    onOpenBugId?(id)
                } : nil,
                bundledSnapshot: config.bundledSnapshotData,
                enableOfflineSnapshotCache: true
            )
            .background {
                if !embedded {
                    Color.ripul(.surfaceSunken).ignoresSafeArea()
                }
            }
            .uiKitIdentifier("RipulCmsBugsListView")
        } else {
            RipulCmsUnavailableView(
                title: "Bugs unavailable",
                message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Bugs."
            )
        }
    }
}

/// Reusable CMS-backed Bug Detail view opened directly by `bugId` (e.g. from
/// Projects, Decisions, or an inline chat `CmsBugFormView` confirmation card).
public struct RipulCmsBugDetailView: View {
    public let bugId: String
    public var onDeleted: (() -> Void)?

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @Environment(\.dismiss) private var dismiss

    public init(bugId: String, onDeleted: (() -> Void)? = nil) {
        self.bugId = bugId
        self.onDeleted = onDeleted
    }

    public var body: some View {
        if let siteKey = config.siteKey, !siteKey.isEmpty {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: "bug_detail",
                clientConfig: config.clientConfig(),
                visitorSiteKey: siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                initialSelections: ["list_bugs": [["id": .string(bugId)]]],
                authReady: config.hasAuthToken,
                onDrillNavigation: { slug, _ in
                    if slug == "bugs" {
                        onDeleted?()
                        dismiss()
                    }
                },
                bundledSnapshot: config.bundledSnapshotData,
                enableOfflineSnapshotCache: true
            )
            .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            #endif
            .uiKitIdentifier("RipulCmsBugDetailView")
        } else {
            RipulCmsUnavailableView(
                title: "Bug unavailable",
                message: "Configure RIPUL_BUGS_SITE_KEY to view bugs."
            )
        }
    }
}

struct RipulCmsUnavailableView: View {
    let title: String
    let message: String
    var systemImage: String = "ladybug"

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.ripul(.title))
                .foregroundStyle(.ripul(.textSecondary))
            Text(title)
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.text))
            Text(message)
                .font(.ripul(.footnote))
                .foregroundStyle(.ripul(.textSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
