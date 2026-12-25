import SwiftUI

/// Native block registry — the Swift twin of the web's BlockRegistry.
/// Maps a block `type` discriminator to a SwiftUI renderer. VISUAL types
/// without a native twin render `CmsUnsupportedBlockView` (an honest native
/// placeholder, never a web view) so a page keeps rendering as new block
/// types ship on the web before their native twins exist. HEADLESS types
/// (no visual output on the web — they feed data/config channels) render
/// NOTHING when untwinned: absence of UI is the correct mirror. Their DATA
/// role simply doesn't run yet — e.g. a `condition` block's outputs stay
/// unresolved — which the runtime inspector surfaces.
@MainActor
public enum CmsBlockRegistry {
    public typealias Renderer = (CmsBlock, Axis) -> AnyView

    private static var renderers: [String: Renderer] = defaultRenderers()

    /// Web block types marked `headless: true` (or rendering null at
    /// runtime) that have no native twin yet. `parameterSetter` is headless
    /// too but has a twin, so it isn't listed.
    private static let headlessTypes: Set<String> = [
        "condition",
        "navContribution",
        "columnDefs",
    ]

    public static func register(_ type: String, renderer: @escaping Renderer) {
        renderers[type] = renderer
    }

    public static func supports(_ type: String) -> Bool {
        renderers[type] != nil
    }

    /// What this renderer draws beyond block types, sent with every CMS request
    /// as `X-Ripul-Cms-Capabilities`: the primitives container (`layout@1`),
    /// `node.<kind>` for each primitive kind, and generic form/fallback capabilities.
    public nonisolated static let capabilities: [String] = CmsPrimitives.capabilities + CmsPrimitives.featureCapabilities + [
        // The theme's own colours: its links followed, and `color.<own>` drawn. Without it the
        // server sends the site with every colour written out.
        "theme.tokens@1",
        // A site that sells: the store's rows, `{ store }` actions, `needs` and `entitled`.
        "subscriptions@1",
        "input.markdown",
        "input.tags",
        "input.fallback@1",
        "block.component@1",
        "block.component.slots@1",
        "node.image.loadedBackground@1",
        "block.simpleCalendar.dayDetails.tiles.image@1",
        "block.listSelector.image@1",
        "page.masthead.slots@1",
        "block.fallback@1",
        "block.comments",
        "block.elapsedTimer.style@1",
        "page.keepTabBarVisible@1",
        "tabBar.featureTab@1",
        "block.document.pathParams@1",
        "block.filterBar",
        "block.filterScope@1",
        "block.filterPills@1",
        "block.searchInput@1",
        "block.filterMenu@1",
        "block.recordForm",
        "block.recordForm.pendingReview@1",
        "block.recordForm.privateReceipt@1",
        "block.hostSlot",
        "block.richList@1",
        "host.data@1",
        "mutation.conflict@1",
        "pageTabs.pills@1",
        "block.ripulBug@1",
        "block.ripulBugList@1",
        "block.ripulQuestion@1",
        "block.ripulDecision@1",
        "block.ripulThread@1",
        "block.ripulChecklist@1",
        "block.ripulComparison@1",
        "block.ripulObservation@1",
        "block.ripulObservationList@1",
        "block.ripulBuild@1",
        "block.htmlEmbed@1",
    ]

    public static var supportedTypes: [String] {
        renderers.keys.sorted()
    }

    @ViewBuilder
    static func render(_ block: CmsBlock, axis: Axis, depth: Int = 0) -> some View {
        if let renderer = renderers[block.type] {
            renderer(block, axis)
        } else if headlessTypes.contains(block.type) {
            EmptyView()
        } else if depth < 3, let fallback = block.fallbackBlock {
            AnyView(render(fallback, axis: axis, depth: depth + 1))
        } else {
            CmsUnsupportedBlockView(block: block)
        }
    }

    private static func defaultRenderers() -> [String: Renderer] {
        var map: [String: Renderer] = [:]
        map["text"] = { block, axis in AnyView(CmsTextBlockView(block: block, axis: axis)) }
        map["markdown"] = { block, _ in AnyView(CmsMarkdownBlockView(block: block)) }
        map["image"] = { block, _ in AnyView(CmsImageBlockView(block: block)) }
        map["divider"] = { block, _ in AnyView(CmsDividerBlockView(block: block)) }
        // Its parts belong to the shared block and are not on the page, so to an editor the whole of it is one block.
        map["component"] = { block, _ in AnyView(CmsContainerBlockView(block: block).environment(\.cmsBlockPlaces, nil)) }
        map["slot"] = { _, _ in AnyView(EmptyView()) }
        map["section"] = { block, _ in AnyView(CmsSectionBlockView(block: block)) }
        map["container"] = { block, _ in AnyView(CmsContainerBlockView(block: block)) }
        map["recordCards"] = { block, _ in AnyView(CmsRecordCardsBlockView(block: block)) }
        map["simpleCalendar"] = { block, _ in AnyView(CmsSimpleCalendarBlockView(block: block)) }
        map["selectionMenu"] = { block, _ in AnyView(CmsSelectionMenuBlockView(block: block)) }
        map["kpiStrip"] = { block, _ in AnyView(CmsKpiStripBlockView(block: block)) }
        map["agGrid"] = { block, _ in AnyView(CmsAgGridBlockView(block: block)) }
        map["parameterSetter"] = { block, _ in AnyView(CmsParameterSetterBlockView(block: block)) }
        map["gridViewSwitcher"] = { block, _ in AnyView(CmsGridViewSwitcherBlockView(block: block)) }
        map["agentChat"] = { block, _ in AnyView(CmsAgentChatBlockView(block: block)) }
        map["sidebarNav"] = { block, _ in AnyView(CmsSidebarNavBlockView(block: block)) }
        map["listSelector"] = { block, _ in AnyView(CmsListSelectorBlockView(block: block)) }
        map["filterBar"] = { block, _ in AnyView(CmsFilterBarBlockView(block: block)) }
        map["filterScope"] = { block, _ in AnyView(CmsFilterScopeBlockView(block: block)) }
        map["filterPills"] = { block, _ in AnyView(CmsFilterPillsBlockView(block: block)) }
        map["searchInput"] = { block, _ in AnyView(CmsSearchInputBlockView(block: block)) }
        map["filterMenu"] = { block, _ in AnyView(CmsFilterMenuBlockView(block: block)) }
        map["comments"] = { block, _ in AnyView(CmsCommentsBlockView(block: block)) }
        map["recordForm"] = { block, _ in AnyView(CmsRecordFormBlockView(block: block)) }
        map["topNav"] = { block, _ in AnyView(CmsTopNavBlockView(block: block)) }
        map["linkList"] = { block, _ in AnyView(CmsLinkListBlockView(block: block)) }
        map["masthead"] = { block, _ in AnyView(CmsMastheadBlockView(block: block)) }
        map["elapsedTimer"] = { block, _ in AnyView(CmsElapsedTimerBlockView(block: block)) }
        map["deviceSetting"] = { block, _ in AnyView(CmsDeviceSettingBlockView(block: block)) }
        map["cards"] = { block, _ in AnyView(CmsCardsBlockView(block: block)) }
        map["pageOutlet"] = { block, _ in AnyView(CmsPageOutletBlockView(block: block)) }
        // Drawn by CmsAppView as the system tab bar; nothing in a page.
        map["tabBar"] = { _, _ in AnyView(EmptyView()) }
        map["detailHeader"] = { block, _ in AnyView(CmsDetailHeaderBlockView(block: block)) }
        map["fieldGrid"] = { block, _ in AnyView(CmsFieldGridBlockView(block: block)) }
        map["modal"] = { block, _ in AnyView(CmsModalBlockView(block: block)) }
        map["recordNavigator"] = { block, _ in AnyView(CmsRecordNavigatorBlockView(block: block)) }
        map["trailMap"] = { block, _ in AnyView(CmsTrailMapBlockView(block: block)) }
        map["featurePanel"] = { block, _ in AnyView(CmsFeaturePanelBlockView(block: block)) }
        map["stepProgress"] = { block, _ in AnyView(CmsStepProgressBlockView(block: block)) }
        map["actionButton"] = { block, _ in AnyView(CmsActionButtonBlockView(block: block)) }
        map["workspaceCard"] = { block, _ in AnyView(CmsWorkspaceCardBlockView(block: block)) }
        map["notificationCentre"] = { block, _ in AnyView(CmsNotificationCentreBlockView(block: block)) }
        map["userAccount"] = { block, _ in AnyView(CmsUserAccountBlockView(block: block)) }
        map["pageTabs"] = { block, _ in AnyView(CmsPageTabsBlockView(block: block)) }
        map["offerGrid"] = { block, _ in AnyView(CmsOfferGridBlockView(block: block)) }
        map["planSummary"] = { block, _ in AnyView(CmsPlanSummaryBlockView(block: block)) }
        map["varianceImpact"] = { block, _ in AnyView(CmsVarianceImpactBlockView(block: block)) }
        map["document"] = { block, _ in AnyView(CmsDocumentBlockView(block: block)) }
        map["reportLibrary"] = { block, _ in AnyView(CmsReportLibraryBlockView(block: block)) }
        map["activityThreads"] = { block, _ in AnyView(CmsActivityThreadsBlockView(block: block)) }
        map["fileLibrary"] = { block, _ in AnyView(CmsFileLibraryBlockView(block: block)) }
        map["actionList"] = { block, _ in AnyView(CmsActionListBlockView(block: block)) }
        map["rotaTeam"] = { block, _ in AnyView(CmsRotaTeamBlockView(block: block)) }
        map["rotaBuilder"] = { block, _ in AnyView(CmsRotaBuilderBlockView(block: block)) }
        map["resourceTimeline"] = { block, _ in AnyView(CmsResourceTimelineBlockView(block: block)) }
        map["banner"] = { block, _ in AnyView(CmsBannerBlockView(block: block)) }
        map["dropdown"] = { block, _ in AnyView(CmsDropdownBlockView(block: block)) }
        map["layout"] = { block, axis in AnyView(CmsLayoutBlockView(block: block, axis: axis)) }
        map["hostSlot"] = { block, axis in AnyView(CmsHostSlotBlockView(block: block, axis: axis)) }
        map["richList"] = { block, _ in AnyView(CmsRichListBlockView(block: block)) }
        map["chart"] = { block, _ in AnyView(CmsChartBlockView(block: block)) }
        map["textEntry"] = { block, _ in AnyView(CmsTextEntryBlockView(block: block)) }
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
        map["htmlEmbed"] = { block, _ in AnyView(CmsHtmlEmbedBlockView(block: block)) }
        #if os(iOS)
        map["gallery"] = { block, _ in AnyView(CmsGalleryBlockView(block: block)) }
        map["availabilityCalendar"] = { block, _ in AnyView(CmsAvailabilityCalendarBlockView(block: block)) }
        if #available(iOS 26.0, *) {
            map["bugForm"] = { block, _ in AnyView(CmsBugFormBlockView(block: block)) }
        }
        // A site's own sign-in by an emailed code, and its bookings (CmsSiteSignIn.swift, CmsBookings.swift).
        map["authForm"] = { block, _ in AnyView(CmsAuthFormBlockView(block: block)) }
        map["guestBookings"] = { block, _ in AnyView(CmsGuestBookingsBlockView(block: block)) }
        map["websiteBookings"] = { block, _ in AnyView(CmsWebsiteBookingsBlockView(block: block)) }
        map["extraNights"] = { block, _ in AnyView(CmsExtraNightsBlockView(block: block)) }
        #endif
        return map
    }
}

/// True inside a block rendered offstage (hidden, off-device, or in a closed
/// `pageTabs` tab). Heavy visual blocks (`comments` `LazyVStack`, inline
/// editors) check this so they keep lightweight query loaders running without
/// mounting expensive SwiftUI/UIKit layout subtrees inside a zero-height
/// `.background` container.
private struct CmsBlockHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var cmsBlockHidden: Bool {
        get { self[CmsBlockHiddenKey.self] }
        set { self[CmsBlockHiddenKey.self] = newValue }
    }
}

/// Renders one block: registry lookup wrapped in the block's frame semantics.
/// Hidden / off-device blocks stay MOUNTED but invisible — same rule as the
/// web, where they keep feeding block outputs (a hidden AG Grid publishing
/// aggregates to a KPI strip) and selections.
///
/// DESIGN MODE (`runtime.isDesignMode`): the runtime IS the canvas — no
/// forked designer surface. Every block gets selection chrome (dashed
/// outline, solid accent when picked) and a HIGH-priority tap that selects
/// it. High priority beats the block's internal controls (a tap selects
/// instead of toggling — the web's edit-mode reading) while innermost
/// resolution still picks the DEEPEST nested block. Hidden/off-device
/// blocks render visibly but dimmed with a marker chip, mirroring the web
/// ("fully visible and editable in edit mode").
struct CmsBlockView: View {
    let block: CmsBlock
    let axis: Axis
    @EnvironmentObject var runtime: CmsRuntime

    private var isSuppressed: Bool {
        block.hidden == true
            || excludedOnMobile
            || runtime.isSectionHidden(block)
            || (block.props.object("visibleWhen").map { !runtime.conditionHolds($0) } ?? false)
    }
    private var isSelected: Bool { runtime.selectedBlockId == block.id }

    /// A Page tabs block has hidden it (its tab is closed) — in the designer
    /// too, as on the web.
    private var tabHidden: Bool { runtime.isTabHidden(block) }

    /// Block types that publish initial selections/parameters even while suppressed
    /// (e.g. a filter bar or choice list tucked inside a closed drawer or hidden tab).
    /// Pure display/container blocks skip rendering altogether when suppressed so they
    /// don't build invisible layer subtrees or diff on every runtime tick.
    private static let offstagePublisherTypes: Set<String> = [
        "filterBar", "filterScope", "filterPills", "searchInput", "filterMenu",
        "search", "choiceList", "calendar", "parameterControl", "agGrid",
    ]

    /// True when a hidden/offstage block still needs to remain mounted off-screen
    /// because it publishes initial selections or query parameters. A record navigator
    /// that stands aside does too; one that is hidden is left out, as before.
    static func keepsMountedOffstage(_ block: CmsBlock) -> Bool {
        offstagePublisherTypes.contains(block.type) || block.type == "recordNavigator"
    }

    var body: some View {
        if (isSuppressed && !runtime.isDesignMode) || tabHidden {
            if Self.offstagePublisherTypes.contains(block.type) {
                CmsBlockRegistry.render(block, axis: axis)
                    .environment(\.cmsBlockHidden, true)
                    .frame(height: 0)
                    .clipped()
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if !tabHidden, let query = runtime.unread(block.props.object("visibleWhen")) {
                // It shows only while this query says so, and nothing else on the page may read it.
                Color.clear.frame(width: 0, height: 0).onAppear { runtime.ensureLoaded(query) }
            } else {
                EmptyView()
            }
        } else {
            let content = CmsBlockRegistry.render(block, axis: axis)
                .modifier(CmsBlockFrameModifier(frame: block.presentationFrame, axis: axis, resolve: { runtime.color($0) },
                                                fill: { runtime.fill($0) }, radius: { runtime.radius($0) }))
                // `bleed`: the page's side margins given back (and, first on a
                // title-hidden page, the room under the status bar).
                .modifier(CmsBleedModifier(block: block))
                // `overlap`: what follows starts higher, over the block's grown surface.
                .modifier(CmsOverlapModifier(block: block))
                // `pin: 'behind'`: an invisible copy holds the pinned block's place.
                .modifier(CmsPinnedPlaceModifier(block: block))
                // View Explorer: every block reports `Cms.<type>.<slug>` so the
                // inspector can name it (the native twin of `data-ui`).
                .modifier(CmsNameAround(isKept: block.keepsItsOwnName))
                .cmsInspectorID("Cms.\(block.type).\(block.slug ?? block.id)")
                .modifier(CmsBlockPlaceModifier(blockId: block.id))
            if runtime.isDesignMode {
                let designContent = content
                    .opacity(isSuppressed ? 0.45 : 1)
                    .overlay { designChrome }
                    .contentShape(Rectangle())
                if isContainer {
                    // Containers pass taps through to nested blocks first; empty
                    // space still selects the container via contentShape.
                    designContent
                        .gesture(
                            TapGesture().onEnded {
                                runtime.selectedBlockId = isSelected ? nil : block.id
                            }
                        )
                } else {
                    // Leaf blocks beat their own inner controls in design mode
                    // (a tap selects instead of toggling).
                    designContent
                        .highPriorityGesture(
                            TapGesture().onEnded {
                                runtime.selectedBlockId = isSelected ? nil : block.id
                            }
                        )
                }
            } else {
                content
            }
        }
    }

    @ViewBuilder private var designChrome: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [5, 4])
                )
            if isSelected {
                Text(block.type)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor))
                    .padding(3)
            } else if isSuppressed {
                Image(systemName: suppressionIcon)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .padding(4)
                    .background(Circle().fill(Color.secondary.opacity(0.12)))
                    .padding(3)
            }
        }
        .overlay(alignment: .center) {
            if isSuppressed {
                HStack(spacing: 4) {
                    Image(systemName: suppressionIcon)
                    Text(suppressionLabel)
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.red.opacity(0.85)))
                .shadow(radius: 2)
                .padding(8)
            }
        }
        .allowsHitTesting(false)
    }

    private var suppressionIcon: String {
        if block.hidden == true { return "eye.slash" }
        if excludedOnMobile { return "desktopcomputer" }
        return "eye.slash"
    }
    private var suppressionLabel: String {
        if block.hidden == true { return "Hidden" }
        if excludedOnMobile { return "Desktop only" }
        return "Hidden"
    }

    private var excludedOnMobile: Bool {
        guard let visibleOn = block.visibleOn, !visibleOn.isEmpty else { return false }
        return !visibleOn.contains("mobile")
    }

    /// Block types whose native renderer embeds other blocks. For these we
    /// want taps to reach the deepest nested child first; empty space still
    /// selects the container itself.
    private var isContainer: Bool {
        ["section", "container", "filterScope", "template", "sidebar", "pageOutlet", "modal", "recordNavigator", "trailMap", "fieldGrid"]
            .contains(block.type)
    }
}

/// Renders a CmsPageBlocks container recursively. `list` gets full column/row
/// semantics; template and sidebar slots stack vertically on the phone
/// (matching the web's own mobile collapse); canvas and carousel items stack —
/// a documented PoC simplification.
struct CmsBlockContainerView: View {
    let container: CmsPageBlocks
    var paddingOverride: EdgeInsets? = nil
    var defaultGap: CGFloat = 16
    @EnvironmentObject var runtime: CmsRuntime

    var body: some View {
        let frame = container.containerFrame
        Group {
            switch container {
            case .list(let items, _), .canvas(let items, _, _, _):
                stack(items: items, frame: frame)
            case .carousel(let items, _):
                carousel(items: items)
            case .sidebar(let variant, let slots, let sidebarFrame):
                CmsSidebarLayoutView(variant: variant, slots: slots, frame: sidebarFrame)
            case .template(_, let slots, _):
                VStack(alignment: .leading, spacing: frame?.gapPoints ?? 16) {
                    ForEach(orderedSlotKeys(slots), id: \.self) { key in
                        if let slot = slots[key] {
                            CmsBlockContainerView(container: slot)
                        }
                    }
                }
            }
        }
        .modifier(CmsContainerFrameModifier(frame: frame, resolve: { runtime.color($0) },
                                            fill: { runtime.fill($0) }, radius: { runtime.radius($0) },
                                            paddingOverride: paddingOverride))
    }

    /// Rendered elsewhere by the page chrome (`tabBar`, floating/toolbar action
    /// buttons, pinned `pageTabs`): skipped completely inside the scroll stack
    /// so we never mount a duplicate view or paint a ghost behind the page.
    static func hostedByChrome(_ block: CmsBlock, runtime: CmsRuntime) -> Bool {
        guard !runtime.isDesignMode else { return false }
        if block.type == CmsTabBarConfig.blockType { return true }
        return CmsLevers.isFloatingButton(block)
            || CmsLevers.isToolbarButton(block)
            || CmsLevers.isPinnedPageTabs(block)
    }

    private func hostedByChrome(_ block: CmsBlock) -> Bool {
        Self.hostedByChrome(block, runtime: runtime)
    }

    /// Not on the page right now (hidden, off this device, gated off by
    /// `visibleWhen`, or in a closed tab), so drawn out of the stack's flow:
    /// mounted, so it keeps feeding outputs and what it loaded, but taking no
    /// space or gap — the web renders such blocks off-screen.
    static func isOffstage(_ block: CmsBlock, runtime: CmsRuntime) -> Bool {
        if runtime.isTabHidden(block) { return true }
        guard !runtime.isDesignMode else { return false }
        if block.hidden == true { return true }
        if runtime.isSectionHidden(block) { return true }
        if let on = block.visibleOn, !on.isEmpty, !on.contains("mobile") { return true }
        if let cond = block.props.object("visibleWhen"), !runtime.conditionHolds(cond) { return true }
        if block.type == "recordNavigator" { return CmsRecordNavigatorBlockView.standsAside(block, runtime: runtime) }
        return false
    }

    private func offstage(_ block: CmsBlock) -> Bool {
        Self.isOffstage(block, runtime: runtime)
    }

    @ViewBuilder
    private func stack(items: [CmsBlock], frame: CmsContainerFrame?) -> some View {
        let gap = frame?.gapPoints ?? defaultGap
        let ordered = runtime.isDesignMode ? items : runtime.orderedBlockItems(items)
        let eligible = ordered.filter { !hostedByChrome($0) }
        let shown = eligible.filter { !offstage($0) }
        let away = eligible.filter { offstage($0) && CmsBlockView.keepsMountedOffstage($0) }
        Group {
            if frame?.stackAxis == .horizontal {
                if frame?.wrap == "wrap" {
                    CmsFlowLayout(spacing: gap, lineSpacing: gap) {
                        ForEach(shown) { CmsBlockView(block: $0, axis: .horizontal) }
                    }
                } else if frame?.justifyContent == "space-between", shown.count >= 2 {
                    HStack(alignment: frame?.verticalAlignment ?? .top, spacing: gap) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Spacer(minLength: 0) }
                            CmsBlockView(block: item, axis: .horizontal)
                        }
                    }
                } else {
                    HStack(alignment: frame?.verticalAlignment ?? .top, spacing: gap) {
                        ForEach(shown) { CmsBlockView(block: $0, axis: .horizontal) }
                    }
                }
            } else {
                VStack(alignment: frame?.horizontalAlignment ?? .leading, spacing: gap) {
                    ForEach(shown) { CmsBlockView(block: $0, axis: .vertical) }
                }
                .environment(\.cmsStackGap, gap)
            }
        }
        .background(alignment: .topLeading) {
            if !away.isEmpty {
                ZStack { ForEach(away) { CmsBlockView(block: $0, axis: .vertical) } }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// A section's carousel: its blocks as pages of a paged sideways scroll
    /// view with the system's page dots, as the `cards` block's carousel.
    @ViewBuilder
    private func carousel(items: [CmsBlock]) -> some View {
        let eligible = items.filter { !hostedByChrome($0) }
        let shown = eligible.filter { !offstage($0) }
        let away = eligible.filter { offstage($0) && CmsBlockView.keepsMountedOffstage($0) }
        CmsPagedCarousel(ids: shown.map(\.id), options: CmsCardsProps.Carousel(indicator: "dots"),
                         style: CmsResolvedCardStyle(config: runtime.themeConfig, block: nil, theme: runtime.theme)) { id in
            if let block = shown.first(where: { $0.id == id }) {
                CmsBlockView(block: block, axis: .vertical)
            }
        }
        .background(alignment: .topLeading) {
            if !away.isEmpty {
                ZStack { ForEach(away) { CmsBlockView(block: $0, axis: .vertical) } }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// 'main' first, then remaining slots in name order — keeps the primary
    /// content above sidebars when a sidebar layout collapses to a phone column.
    private func orderedSlotKeys(_ slots: [String: CmsPageBlocks]) -> [String] {
        var keys = slots.keys.sorted()
        if let mainIndex = keys.firstIndex(of: "main") {
            keys.remove(at: mainIndex)
            keys.insert("main", at: 0)
        }
        return keys
    }
}

/// Graceful native fallback when a live CMS site introduces a block type
/// this installed binary does not yet include. Never crashes; explains cleanly
/// that an app update is needed (and names the missing type in dev builds).
struct CmsUnsupportedBlockView: View {
    let block: CmsBlock

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(block.name?.isEmpty == false ? block.name! : "Update available")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("This section requires a newer version of the app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #if DEBUG || RIPUL_DEVELOPER_BUILD
                Text("Missing native block '\(block.type)'")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                #endif
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .accessibilityIdentifier("Cms.unsupportedBlock.\(block.type)")
    }
}
