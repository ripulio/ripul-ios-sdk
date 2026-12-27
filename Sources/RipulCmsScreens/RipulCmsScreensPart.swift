import RipulAgentCore
import RipulCmsUI
import SwiftUI

/// Joins the chat and the CMS renderer, which know nothing of each other (`RipulParts`,
/// docs/modules.md). It only fills: reading a hook here would wait for itself.
@objc(RipulCmsScreensPart)
final class RipulCmsScreensPart: NSObject, RipulPart {
    static func fillHooks() {
        fillChat()
        fillRenderer()
    }

    /// What the chat and Ripul's screens show of the renderer.
    private static func fillChat() {
        RipulCmsHooks.page.fill { AnyView(RipulCmsPageBody(page: $0)) }
        #if os(iOS)
        RipulCmsHooks.shell.fill { AnyView(RipulCmsShellBody(shell: $0)) }
        RipulCmsHooks.coldBootLayout.fill { siteKey, snapshot, tabs, isAdmin, hasAccount, slots in
            RipulCmsShellBody.coldBootLayout(siteKey: siteKey, snapshot: snapshot, hostTabs: tabs, isAdmin: isAdmin, hasAccount: hasAccount, barSlots: slots)
        }
        #endif
        RipulSitesHooks.browser.fill { account in
            let token = account.getToken
            return AnyView(CmsBrowserView(clientConfig: CmsClientConfig(getToken: { token() }, baseUrl: account.baseURL, userName: account.userName, userEmail: account.userEmail)))
        }
        RipulCmsHooks.forgetSiteSignIns.fill { CmsKeychainAccountSessionStore.forgetAll() }
        RipulCmsHooks.purgeMessageBlocks.fill { NativeCmsBlockParser.purgeCache() }
        #if os(iOS)
        if #available(iOS 26.0, *) {
            RipulCmsHooks.messageBlock.fill { AnyView(NativeMarkdownCmsBlockView(source: $0)) }
        }
        #endif
    }

    /// What a page draws with the chat.
    private static func fillRenderer() {
        CmsHostHooks.agentChat.fill { block, runtime, ask in
            AnyView(AgentView(configuration: CmsAgentChatBlockView.configuration(for: block, runtime: runtime, ask: ask), topBar: { _ in EmptyView() }))
        }
        CmsHostHooks.blocks.fill {
            var map: [String: CmsBlockRegistry.Renderer] = [:]
            map["ripulBug"] = { block, _ in AnyView(CmsRipulBugBlockView(block: block)) }
            map["ripulBugList"] = { block, _ in AnyView(CmsRipulBugListBlockView(block: block)) }
            map["ripulQuestion"] = { block, _ in AnyView(CmsRipulQuestionBlockView(block: block)) }
            map["ripulDecision"] = { block, _ in AnyView(CmsRipulDecisionBlockView(block: block)) }
            map["ripulThread"] = { block, _ in AnyView(CmsRipulThreadBlockView(block: block)) }
            map["ripulChecklist"] = { block, _ in AnyView(CmsRipulChecklistBlockView(block: block)) }
            map["ripulComparison"] = { block, _ in AnyView(CmsRipulComparisonBlockView(block: block)) }
            map["ripulObservation"] = { block, _ in AnyView(CmsRipulObservationBlockView(block: block)) }
            map["ripulObservationList"] = { block, _ in AnyView(CmsRipulObservationListBlockView(block: block)) }
            map["ripulBuild"] = { block, _ in AnyView(CmsRipulBuildBlockView(block: block)) }
            map["ripulMeters"] = { block, _ in AnyView(CmsRipulMetersBlockView(block: block)) }
            map["ripulRegister"] = { block, _ in AnyView(CmsRipulRegisterBlockView(block: block)) }
            map["htmlEmbed"] = { block, _ in AnyView(CmsHtmlEmbedBlockView(block: block)) }
            #if os(iOS)
            if #available(iOS 26.0, macOS 26.0, *) {
                map["bugForm"] = { block, _ in AnyView(CmsBugFormBlockView(block: block)) }
            }
            #endif
            return map
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            CmsHostHooks.markdown.fill { AnyView(NativeChatMarkdownBody(content: $0, selectable: $1).equatable()) }
            CmsHostHooks.prose.fill { AnyView(NativeToolProse(text: $0, collapsedHeight: $1, identifier: $2, rawToggle: $3)) }
            CmsHostHooks.code.fill {
                AnyView(NativeToolCodeBlock(
                    text: $0.text, title: $0.title, numbered: $0.numbered, firstLine: $0.firstLine, syntax: $0.syntax, compact: $0.compact,
                    preservesSource: $0.preservesSource, readLineNumbers: $0.readLineNumbers, commandBreakLines: $0.commandBreakLines,
                    commandPipeLines: $0.commandPipeLines, identifier: $0.identifier
                ))
            }
            CmsHostHooks.diff.fill { AnyView(NativeToolDiffView(lines: $0, path: $1, includesPrefix: $2)) }
        }
    }
}

/// A `RipulCmsPage`, drawn.
private struct RipulCmsPageBody: View {
    let page: RipulCmsPage
    @ObservedObject private var config = RipulFirstPartyCms.shared

    private var client: CmsClientConfig {
        guard let signIn = page.signIn else { return config.clientConfig() }
        return CmsClientConfig(getToken: { signIn.getToken() }, baseUrl: signIn.baseURL, userRole: signIn.userRole,
                               origin: RipulDomain.siteURL, preferClerkToken: true)
    }

    var body: some View {
        CmsPageView(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            pageSlug: page.pageSlug,
            clientConfig: client,
            visitorSiteKey: page.siteKey ?? config.siteKey,
            edgeSwipeEnabled: page.edgeSwipeEnabled,
            themeSource: .host,
            navigationPath: page.navigationPath,
            initialSelections: page.initialSelections,
            embeddedInScrollView: page.embeddedInScrollView,
            embeddedPadding: page.embeddedPadding,
            authReady: page.authReady,
            reloadSignal: page.reloadSignal,
            onDrillNavigation: page.onDrillNavigation.map { drill in { slug, runtime in drill(slug) { runtime.selectedRow($0) } } },
            hostData: page.hostData,
            hostDataRevision: page.hostDataRevision,
            hostActionHandler: page.hostActionHandler,
            hostSlots: page.hostSlots,
            onHostRefresh: page.onHostRefresh,
            sectionOrder: page.sectionOrder,
            hiddenSections: page.hiddenSections,
            foldedSections: page.foldedSections,
            onSectionLayoutChange: page.onSectionLayoutChange,
            showsDesignTools: page.showsDesignTools,
            scrollPerfPath: page.scrollPerfPath,
            managesNavigationTitle: page.managesNavigationTitle,
            hidesTopEdgeEffect: page.hidesTopEdgeEffect,
            ignoresTopSafeArea: page.ignoresTopSafeArea,
            bundledSnapshot: page.bundledSnapshot,
            enableOfflineSnapshotCache: page.enableOfflineSnapshotCache,
            fallbackPage: page.fallbackPageJSON.flatMap(RipulCmsFallbackPages.page),
            scrollToRow: page.scrollToRow.map { .init(rowId: $0.rowId, token: $0.token) }
        )
    }
}

/// Pages an app carries for when its site can't be read, each decoded once.
@MainActor
enum RipulCmsFallbackPages {
    private static var decoded: [String: CmsPage?] = [:]

    static func page(_ json: String) -> CmsPage? {
        if let known = decoded[json] { return known }
        let page = try? JSONDecoder().decode(CmsPage.self, from: Data(json.utf8)) // main-thread-ok: one-time decode of a bundled fallback page
        decoded[json] = page
        return page
    }
}

extension RipulFirstPartyCms {
    /// Who the app is signed in as, for a page of Ripul's own site.
    public func clientConfig() -> CmsClientConfig {
        let user = signedInUser
        return CmsClientConfig(getToken: { user.token() }, userName: user.name, userEmail: user.email,
                               userRole: user.isAdmin ? "admin" : "member", origin: origin, preferClerkToken: true)
    }
}

extension SiteDomainsScreen {
    public init(clientConfig: CmsClientConfig, cmsId: String? = nil) {
        self.init(getToken: clientConfig.getToken, baseURL: clientConfig.baseUrl, cmsId: cmsId)
    }
}
