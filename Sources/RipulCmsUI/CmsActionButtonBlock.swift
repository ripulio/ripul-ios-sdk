import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Native twin of `actionButton` (ActionButtonBlock.tsx + useBlockActionRunner).
///
/// Semantics mirrored: every action type's empty state, `clearSelection`'s
/// auto-hide until its query has a selection, mutation params (the
/// mutation's paramSources, then the button's paramMap), "Waiting for
/// selection…" while a bound row is missing, the mutation's confirm message,
/// success message (or "Done — N row(s) affected") and its query refreshes.
/// A mutation whose action contract names inputs nothing on the page
/// supplies asks for them first in a sheet (`CmsActionInputSheet`).
///
/// Presentation is the system button: Filled → `.borderedProminent`,
/// Outlined → `.bordered`, Text → `.borderless`, tinted with the theme colour
/// or the authored fill; content size → `controlSize`. The confirm is a
/// system alert. The result shows as a line under the button for a few
/// seconds (the web's snackbar), a failure as an alert.
///
/// Degraded: `exportSheet` and `computeLookup` need the web grid's own
/// machinery (spreadsheet capture, Firestore lookups) and show disabled with
/// a note.
struct CmsActionButtonBlockView: View {
    let block: CmsBlock
    /// How the button is drawn: the block's own look, or a smaller chrome
    /// another block gives an action of its own (a choice list's row action
    /// and add row, a section's header button, a calendar's header button).
    /// The action is the same code either way.
    var chrome: CmsActionChrome = .block
    /// How large an `icon` one's symbol is.
    var iconSize: CGFloat = 16
    /// A `row`'s room before its words, as the rows over it have; nil, its icon's.
    var leadingWidth: CGFloat?
    /// A `row` drawn as the rows it is among are, in place of its own look.
    var face: AnyView?
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL
    @Environment(\.cmsFilterScope) private var filterScope

    @State private var running = false
    @State private var confirming = false
    @State private var result: String?
    @State private var failure: String?
    @State private var asking = false
    /// `menu`: open, where the button is on screen, the action being run
    /// (a row's, or nil for the button's own), and a placeholder's note.
    @State private var menuOpen = false
    @State private var anchor: CGRect = .zero
    #if os(iOS)
    @State private var anchorReader = CmsWindowFrameReader()
    @State private var menuOnPhone = UUID()
    #endif
    @State private var acting: [String: CmsJSON]?
    @State private var note: String?
    /// `form` on a sidebar part (a choice's row action, an add row, a header
    /// button): a record form, filled from the part's row (`_formRow`).
    @State private var rowForm: CmsRecordFormRequest?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    /// The action's fields: a menu row's while it runs one, else the button's.
    private var act: [String: CmsJSON] { acting ?? props }
    private var actionType: String { act.string("actionType") ?? "mutation" }
    private var mutationSlug: String { act.string("mutationSlug") ?? "" }
    private var menu: CmsButtonMenu? {
        CmsButtonMenu(props["menu"]) { runtime.conditionHolds($0) }
    }

    /// True where the page draws its floating button (CmsLevers).
    @Environment(\.cmsFloatingHost) private var floatingHost

    private var floating: Bool { props.string("placement") == "floating" }
    private var toolbar: Bool { props.string("placement") == "toolbar" }

    var body: some View {
        if conditionHidden {
            EmptyView()
        } else if actionType == "permission", let channel = permission {
            #if os(iOS)
            // There only while there is something to turn on.
            CmsWhileNotAllowed(channel) { placed }
            #endif
        } else {
            placed
        }
    }

    /// What `actionType: "permission"` turns on: one of the channels the permission rows have.
    private var permission: CmsPermissionChannel? { act.string("channel").flatMap(CmsPermissionChannel.init(rawValue:)) }

    @ViewBuilder
    private var placed: some View {
        if chrome != .block {
            presented(chromeButton)
        } else if toolbar {
            // Toolbar buttons are drawn by the page's navigation toolbar host.
            EmptyView()
        } else if floating {
            // Floating: the page draws it in its overlay; its own place in the
            // page stays empty. The action is the same, input sheet included.
            if floatingHost && emptyMessage == nil && !autoHidden {
                presented(floatingButton)
            }
        } else if let empty = emptyMessage {
            Label(empty, systemImage: "info.circle")
                .font(runtime.theme.font(exactly: 13, weight: .regular))
                .foregroundColor(runtime.theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).stroke(runtime.theme.divider))
        } else if !autoHidden {
            content
        }
    }

    private var conditionHidden: Bool {
        if let dragGroup = props.string("hideWhenDragGroup"), !dragGroup.isEmpty,
           runtime.dragChannel.isDragging(group: dragGroup) {
            return true
        }
        guard let cond = props.object("visibleWhen"), !runtime.isHeld(block) else { return false }
        return !runtime.conditionHolds(cond)
    }

    private var stateRow: [String: CmsJSON]? {
        guard let sq = props.string("stateQuery"), !sq.isEmpty,
              case .ok(let res) = runtime.state(for: sq) else { return nil }
        return res.rows.first
    }

    private var isStateActive: Bool {
        guard let col = props.string("activeColumn"), !col.isEmpty, let stateRow else { return false }
        return CmsRichListRow.bool(stateRow, col)
    }

    private var isStateDisabled: Bool {
        guard let col = props.string("disabledColumn"), !col.isEmpty, let stateRow else { return false }
        return CmsRichListRow.bool(stateRow, col)
    }

    // MARK: - Semantics

    private var emptyMessage: String? {
        // A menu without `primary` only opens and closes: no action of its own.
        if let menu, menu.primary == nil { return nil }
        if props.bool("placeholder") == true { return nil }
        guard acting == nil else { return nil }
        switch actionType {
        case "navigatePage":
            return (props.string("targetPageSlug") ?? "").isEmpty ? "Pick a target page in the block editor." : nil
        case "openUrl":
            let url = props.string("url") ?? ""
            return url.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) == nil
                ? "Enter a web address starting https:// in the block editor." : nil
        case "switchGridView":
            return (props.string("targetGridId") ?? "").isEmpty || (props.string("targetViewId") ?? "").isEmpty
                ? "Configure a Grid ID and View in the block editor." : nil
        case "computeLookup":
            return (props.string("targetGridId") ?? "").isEmpty
                ? "Set the Grid ID of the grid whose lookup column this button computes." : nil
        case "clearSelection":
            return (props.string("clearSelectionSlug") ?? "").isEmpty ? "Pick a query to clear in the block editor." : nil
        case "hostAction":
            return (props.string("hostAction") ?? "").isEmpty ? "Set a hostAction in the block editor." : nil
        case "editSections":
            return nil
        case "permission":
            return permission == nil ? "Set what it turns on (channel) in the block editor." : nil
        case "mutation":
            return mutationSlug.isEmpty ? "No mutation selected. Pick one in the block editor." : nil
        default:
            return nil
        }
    }

    private var autoHidden: Bool {
        guard actionType == "clearSelection", props.bool("autoHide") ?? true else { return false }
        let slug = props.string("clearSelectionSlug") ?? ""
        return (runtime.selections[slug] ?? []).isEmpty
    }

    /// Mutation params; `.some(nil)` while a bound selection is missing.
    private var params: [String: CmsJSON]?? {
        actionType == "mutation" ? runtime.mutationParams(mutationSlug, paramMap: act.object("paramMap")) : .none
    }

    private var waiting: Bool {
        if case .some(.none) = params { return true }
        return false
    }

    /// The mutation's declared inputs that the page does not supply.
    private var askedInputs: [CmsActionInputDef] {
        actionType == "mutation"
            ? CmsActionForm.askedInputs(runtime.mutationDefs[mutationSlug], paramMap: act.object("paramMap")) : []
    }

    private var webOnly: Bool { actionType == "exportSheet" || actionType == "computeLookup" }

    /// The button pressed: with a menu, it opens (or closes) the menu;
    /// otherwise it runs its action.
    private func trigger() {
        if props.bool("placeholder") == true {
            let label = props.string("label") ?? "This"
            Task { await showNote("\(label) is coming soon") }
        } else if menu != nil {
            setMenu(!menuOpen)
        } else {
            acting = nil
            perform()
        }
    }

    /// The full-screen cover the menu draws in appears and goes without the
    /// system's slide: the rows' own animation is the transition.
    private func setMenu(_ open: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            #if os(iOS)
            if open, let frame = anchorReader.frame { anchor = frame }
            #endif
            menuOpen = open
        }
        #if os(iOS)
        guard let layer = runtime.phoneLayer else { return }
        if open, let menu {
            layer.show(.init(id: menuOnPhone, slides: false, view: AnyView(menuOverlay(menu, at: anchorReader.frame ?? anchor)), close: { setMenu(false) }))
        } else {
            layer.take(menuOnPhone)
        }
        #endif
    }

    #if os(iOS)
    private func menuOverlay(_ menu: CmsButtonMenu, at anchor: CGRect) -> some View {
        CmsButtonMenuOverlay(menu: menu, anchor: anchor, floating: floating, mark: CmsFloatingMark(props),
                             primaryLabel: props.string("label") ?? "Add", run: runMenuItem, close: { setMenu(false) })
            .environmentObject(runtime)
    }
    #endif

    /// A menu row chosen (nil: `primary`, the button's own action). A
    /// placeholder only says it is coming soon.
    private func runMenuItem(_ item: CmsButtonMenu.Item?) {
        guard runtime.conditionHolds(item?.accessRule) else {
            Task { await showNote("Options changed. Please choose again.") }
            return
        }
        if let item, item.placeholder {
            Task { await showNote(item.comingSoon) }
            return
        }
        acting = item?.action
        perform()
    }

    private func showNote(_ message: String) async {
        withAnimation { note = message }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        withAnimation { if note == message { note = nil } }
    }

    /// What the button gives its form, which isn't asked for in it.
    private var keptAs: CmsKeptFormSource {
        if case .some(.some(let given)) = params { return .given(given) }
        return .given([:])
    }
    private func formPresetValues() -> [String: CmsJSON] {
        guard let fv = act.object("formValues"),
              let querySlug = fv.string("querySlug"), !querySlug.isEmpty,
              let rawTemplates = fv.object("values"),
              let row = runtime.recordRow(for: querySlug, fallback: fv.string("fallbackQuery")) else { return [:] }
        var templates: [String: String] = [:]
        for (k, v) in rawTemplates {
            if case .string(let s) = v { templates[k] = s }
        }
        return CmsRecordFormRequest.values(templates: templates, row: row)
    }

    private func perform() {
        // A form that starts with something in it waits for another tap after a purchase: it would open empty.
        if let need = CmsNeed(act["needs"]),
           !runtime.allows(need, row: act.object("_formRow"), then: act["formValues"] == nil ? CmsCardAction(menuRow: act)?.inner : nil, query: nil) { return }
        if runtime.navigateFromRow(act) { return }
        if let spec = CmsRowFormSpec(act["form"]) {
            let row = act.object("_formRow")
                ?? act.string("sourceQuerySlug").flatMap { runtime.selectedRow($0) }
                ?? [:]
            rowForm = .opening(spec, row: row, runtime: runtime)
            return
        }
        switch actionType {
        // "link" is the navigation's word for the same thing, and the web takes it in a menu too.
        case "navigatePage", "link":
            if let raw = act.string("targetPageSlug"), !raw.isEmpty {
                let slug = CmsSiteOnboarding.resolveTargetSlug(runtime.resolveTemplate(raw)) ?? raw
                runtime.navigate(toPage: slug)
            }
            else if actionType == "link", let url = act.string("url").flatMap(URL.init(string:)) { openURL(url) }
        case "completeOnboarding":
            runtime.completeOnboarding(page: act.string("targetPageSlug"))
        case "resetOnboarding":
            runtime.resetOnboarding()
        case "openUrl":
            if let url = act.string("url").flatMap(URL.init(string:)) { openURL(url) }
        case "switchGridView":
            if let grid = act.string("targetGridId"), let view = act.string("targetViewId") {
                runtime.gridViewRequest = CmsRuntime.GridViewRequest(gridId: grid, viewId: view)
            }
        case "clearSelection":
            if let slug = act.string("clearSelectionSlug") { runtime.setSelectedRows(slug, rows: []) }
        case "openSidebar":
            runtime.openSidebar(edge: act.string("edge"))
        #if os(iOS)
        case "permission":
            // iOS asks for itself. Once refused it is for Settings, and a site may say why before the app is left.
            if let permission, CmsPermissions.shared.standing[permission] == .notAsked || question == nil { turnOn(permission) } else { confirming = true }
        #endif
        case "hostAction":
            if let name = act.string("hostAction"), !name.isEmpty {
                var hostParams = act.object("hostParams") ?? [:]
                if props.bool("toggleActiveParam") == true {
                    hostParams["active"] = .string(isStateActive ? "false" : "true")
                }
                runtime.invokeHostAction(name, params: hostParams)
            }
        case "editSections":
            runtime.invokeHostAction("cms.editSections")
        case "mutation":
            // A mutation with a record form (`action.form`) always opens it.
            // As the site sets, a sheet or a page (CmsRecordFormPresenter); a plain input list stays a sheet.
            if runtime.mutationDefs[mutationSlug]?.opensRecordForm == true {
                rowForm = CmsRecordFormRequest(
                    mutationSlug: mutationSlug,
                    inputs: askedInputs,
                    values: formPresetValues(),
                    kept: keptAs,
                    onSave: executeWithInputs
                )
            } else if !askedInputs.isEmpty { asking = true }
            else if question == nil { execute() } else { confirming = true }
        default:
            break
        }
    }

    #if os(iOS)
    private func turnOn(_ channel: CmsPermissionChannel) { CmsPermissions.shared.change(channel) { openURL($0) } }
    #endif

    private func execute() {
        #if os(iOS)
        if actionType == "permission", let permission { return turnOn(permission) }
        #endif
        let resolved: [String: CmsJSON]?
        switch params {
        case .some(.some(let p)): resolved = p
        case .some(.none): return
        case .none: resolved = nil
        }
        running = true
        Task {
            let outcome = await runtime.runMutation(mutationSlug, params: resolved)
            running = false
            switch outcome {
            case .done(_, let message):
                if let next = act.string("afterNavigatePage"), !next.isEmpty {
                    runtime.navigate(toPage: next)
                }
                await showResult(message)
            case .failed(let message):
                failure = message
            }
        }
    }

    /// Save in the input sheet: the form's values over the page's params,
    /// then the ordinary run. Returns the server's refusal for the sheet.
    private func executeWithInputs(_ formParams: [String: CmsJSON]) async -> String? {
        var merged: [String: CmsJSON] = [:]
        if case .some(.some(let p)) = params { merged = p }
        merged.merge(formParams) { _, form in form }
        // As `execute`: the button reads "Running…" meanwhile. The change of
        // title is also what makes the page measure the block again, so the
        // result line below it shows.
        running = true
        let outcome = await runtime.runMutation(mutationSlug, params: merged)
        running = false
        switch outcome {
        case .done(_, let message):
            // A record form's success shows at the page's foot, where a
            // floating button has no line of its own.
            if runtime.mutationDefs[mutationSlug]?.opensRecordForm == true { runtime.showNotice(message) }
            else { Task { await showResult(message) } }
            if let next = act.string("afterNavigatePage"), !next.isEmpty {
                runtime.navigate(toPage: next)
            }
            return nil
        case .failed(let message):
            return message
        }
    }

    private func showResult(_ message: String) async {
        guard !message.isEmpty else { return }
        withAnimation { result = message }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        withAnimation { if result == message { result = nil } }
    }

    // MARK: - Presentation

    private var tint: Color {
        if let fill = runtime.color(props.string("backgroundColor")) { return fill }
        let theme = runtime.theme
        switch props.string("color") ?? "primary" {
        case "secondary": return theme.secondary
        case "error": return theme.error
        case "warning": return theme.warning
        case "info": return theme.info
        case "success": return theme.success
        case "muted", "neutral": return theme.textSecondary
        // One of the site's own (`color.primaryButton`), or a role by its `color.` name.
        case let name where name.hasPrefix("color."): return runtime.color(name) ?? theme.primary
        default: return theme.primary
        }
    }

    private var labelColor: Color? {
        guard runtime.color(props.string("backgroundColor")) != nil else { return nil }
        return runtime.color(props.string("textColor")) ?? .white
    }

    private var controlSize: ControlSize {
        switch props.string("size") ?? "medium" {
        case "small": return .small
        case "large": return .large
        default: return .regular
        }
    }

    /// The words of a button the system draws, in the site's typeface as on the web; nil, the system's own, for a
    /// site that names none.
    private var siteFont: Font? {
        guard runtime.themeSource != .host, runtime.theme.fontFamily != nil else { return nil }
        return runtime.theme.font(controlSize == .small ? .subheadline : .body, weight: .semibold)
    }

    /// `fullWidth` on the web comes from the block frame's width, not a prop.
    private var fullWidth: Bool {
        let width = block.frame?.width ?? ""
        return block.frame?.size == "fill" || (!width.isEmpty && width != "hug" && width != "fit-content")
    }

    private var title: String {
        if running { return "Running…" }
        if waiting { return "Waiting for selection…" }
        if isStateActive, let activeLabel = props.string("activeLabel"), !activeLabel.isEmpty {
            return activeLabel
        }
        return props.string("label") ?? "Submit"
    }

    private var resolvedSymbol: String? {
        let rawIcon = (isStateActive ? props.string("activeIcon").flatMap { $0.isEmpty ? nil : $0 } : nil)
            ?? props.string("icon")
        return CmsButtonMenu.symbolName(rawIcon) ?? rawIcon.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Round, 56 points or as the site's control style has it, the accent fill, the icon (a nav icon key, else +)
    /// in paper; its label is its accessible name.
    private var floatingButton: some View {
        let size = runtime.theme.controls.floatingSize
        return Button(action: trigger) {
            ZStack {
                if running {
                    ProgressView().tint(runtime.theme.color(role: .paper))
                } else {
                    CmsFloatingMark(props).foregroundStyle(runtime.theme.color(role: .paper))
                }
            }
            .frame(width: size, height: size)
            .background { CmsCapsuleSurface(color: runtime.theme.accent).modifier(CmsFloatingShadow(theme: runtime.theme)) }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(menu == nil && (running || waiting || webOnly))
        // The open menu draws its own copy of the button where this one is.
        .opacity(menuOpen ? 0 : 1)
        .accessibilityLabel(props.string("label") ?? "Add")
        .accessibilityHint(menu == nil ? "" : "Opens a menu")
        .modifier(CmsPieceMark("button"))
        .cmsInspectorID("Cms.actionButton.floating")
        .overlay(alignment: .bottomTrailing) {
            if let note {
                noteView(note)
                    .fixedSize()
                    .offset(y: -68)
                    .transition(.opacity)
            }
        }
    }

    /// The chrome's button: an icon, a pill, plain words or a row.
    @ViewBuilder
    private var chromeButton: some View {
        let label = props.string("label") ?? ""
        let symbol = CmsButtonMenu.symbolName(props.object("media")?.string("symbol") ?? props.string("icon"))
        let image = props.object("media")?.string("image")
        let isGlyph = props.object("media")?.bool("template") == true
        // As the button itself is coloured: `color`, the site's own colour where it names none.
        let accent = tint
        Group {
            switch chrome {
            case .block:
                EmptyView()
            case .icon:
                Button(action: trigger) {
                    // Its colour is the place's (a calendar's surface text, a row's tint).
                    let glyph = Image(systemName: symbol ?? "ellipsis").font(.system(size: iconSize, weight: .medium))
                    Group {
                        if let image, !image.isEmpty {
                            CmsColumnPicture(candidates: [.url(image)], size: iconSize + 2, cornerRadius: 0, fallback: AnyView(glyph), isGlyph: isGlyph, fit: true)
                        } else {
                            glyph
                        }
                    }
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label.isEmpty ? "Action" : label)
            case .pill, .plain:
                let pill = chrome == .pill
                let font: Font = !pill && runtime.themeSource == .host ? .ripul(.subheadline) : runtime.theme.font(size: 15, weight: .semibold)
                Button(action: trigger) {
                    HStack(spacing: pill ? 8 : 6) {
                        if !label.isEmpty {
                            Text(label).font(font)
                        }
                        // The words say how tall it is, so that one with an icon is no taller than one without.
                        if symbol != nil || image?.isEmpty == false {
                            CmsActionChromeIcon(symbol: symbol, image: image, size: 15,
                                                template: isGlyph ? (pill ? Color.white : accent) : nil) // theme-exempt: white ink on filled pill
                                .ripulEvenLoneIcon(font)
                        }
                    }
                    .foregroundStyle(pill ? Color.white : accent) // theme-exempt: white ink on filled pill
                    .padding(.horizontal, pill ? 14 : 0)
                    .padding(.vertical, pill ? 8 : 0)
                    .background { if pill { CmsCapsuleSurface(color: accent) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
            case .toolbar:
                if let menu {
                    let visibleItems = menu.items.filter { runtime.conditionHolds($0.visibleWhen) }
                    RipulMenu {
                        ForEach(visibleItems) { item in
                            if item.dividerBefore {
                                Divider()
                            }
                            Button(role: item.destructive ? .destructive : nil) {
                                runMenuItem(item)
                            } label: {
                                if let itemSymbol = CmsButtonMenu.symbolName(item.badgeSymbol ?? item.symbol) {
                                    Label(item.label, systemImage: itemSymbol)
                                } else {
                                    Text(item.label)
                                }
                            }
                            .accessibilityLabel(item.accessibilityName)
                        }
                    } label: {
                        Image(systemName: symbol ?? "ellipsis.circle")
                    }
                    .accessibilityLabel(label.isEmpty ? "Actions" : label)
                    .cmsInspectorID("Cms.actionButton.toolbarMenu")
                } else {
                    Button(action: trigger) {
                        if let symbol {
                            Label(label.isEmpty ? "Action" : label, systemImage: symbol)
                        } else {
                            Text(label)
                        }
                    }
                    .disabled(running || waiting || webOnly)
                    .accessibilityLabel(label.isEmpty ? "Action" : label)
                    .cmsInspectorID("Cms.actionButton.toolbar")
                }
            case .row:
                Button(action: trigger) {
                    if let face {
                        face
                    } else {
                        let room = props.double("leadingWidth").map { CGFloat($0) } ?? leadingWidth
                        HStack(spacing: room == nil ? 12 : 0) {
                            CmsActionChromeIcon(symbol: symbol ?? "plus.circle.fill", image: image, size: 18,
                                                template: isGlyph ? runtime.theme.accent : nil)
                                .foregroundStyle(runtime.theme.accent)
                                .frame(width: room, alignment: .leading)
                            Text(label)
                                .font(runtime.theme.font(size: 17, weight: .semibold))
                                .foregroundStyle(runtime.theme.accent)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 40)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let note {
                noteView(note).fixedSize().offset(y: 40).transition(.opacity)
            }
        }
    }

    private func noteView(_ text: String) -> some View {
        Label(text, systemImage: "clock")
            .font(runtime.theme.font(size: 14, weight: .medium))
            .foregroundStyle(runtime.theme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private var content: some View {
        presented(inlineContent.modifier(CmsPieceMark("button")))
    }

    private var inlineContent: some View {
        let variant = props.string("variant") ?? "contained"
        let isPill = variant == "pill"
        let isGlassPill = variant == "glassPill"
        let isChip = variant == "chip"
        let symbol = resolvedSymbol
        let customTestId = props.string("testId").flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: fullWidth ? .center : .leading, spacing: 6) {
            if let menu, runtime.themeSource == .host, menu.primary == nil {
                let visibleItems = menu.items.filter { runtime.conditionHolds($0.visibleWhen) }
                RipulMenu {
                    ForEach(visibleItems) { item in
                        if item.dividerBefore { Divider() }
                        Button(role: item.destructive ? .destructive : nil) {
                            runMenuItem(item)
                        } label: {
                            if let itemSymbol = CmsButtonMenu.symbolName(item.badgeSymbol ?? item.symbol) {
                                Label(item.label, systemImage: itemSymbol)
                            } else {
                                Text(item.label)
                            }
                        }
                        .accessibilityLabel(item.accessibilityName)
                    }
                } label: {
                    if let symbol {
                        Label(title, systemImage: symbol)
                    } else {
                        Text(title)
                    }
                }
                .ripulEvenButtons()
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .font(runtime.theme.words(.subheadline))
                .cmsInspectorID(customTestId ?? "Cms.actionButton.menu")
            } else if isGlassPill {
                let matchedHeight = filterScope?.matchedHeight
                let matched = matchedHeight != nil
                let syncWidth = props.bool("syncTrailingWidth") == true
                let canCompact = syncWidth && symbol != nil
                let isCompact = canCompact && (filterScope?.prefersCompactTrailing == true)
                Button(action: trigger) {
                    if isCompact {
                        let side = matchedHeight ?? 28
                        Group {
                            if running {
                                ProgressView().controlSize(.mini)
                            } else if let symbol {
                                Image(systemName: symbol)
                                    .font(.ripulIcon(matched ? .footnote : .caption2, weight: .semibold))
                            }
                        }
                        .frame(width: side, height: side)
                        .modifier(GlassCapsuleBackground())
                        .contentShape(Capsule())
                    } else {
                        let font = Font.ripul(matched ? .footnote : .caption, weight: .medium)
                        HStack(spacing: matched ? 5 : 4) {
                            if running {
                                ProgressView().controlSize(.mini).ripulEvenLoneIcon(font)
                            } else if let symbol {
                                Image(systemName: symbol)
                                    .font(.ripulIcon(matched ? .footnote : .caption2, weight: .semibold))
                                    .ripulEvenLoneIcon(font)
                            }
                            Text(title).ripulText()
                                .font(font)
                                .lineLimit(1)
                        }
                        .textCase(nil)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, matched ? 12 : 8)
                        .padding(.vertical, matched ? 0 : 4)
                        .frame(height: matchedHeight)
                        .modifier(GlassCapsuleBackground())
                        .contentShape(Capsule())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .fixedSize(horizontal: true, vertical: false)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if syncWidth {
                        filterScope?.setTrailingWidth(width, canCompact: canCompact)
                    }
                }
                .opacity(isStateDisabled ? 0 : 1)
                .disabled(isStateDisabled || (menu == nil && (running || waiting || webOnly)))
                .uiKitIdentifier(customTestId ?? "Cms.actionButton.glassPill")
                .cmsInspectorID(customTestId ?? "Cms.actionButton.glassPill")
            } else if isChip {
                Button(action: trigger) {
                    HStack(spacing: 4) {
                        if running {
                            ProgressView().controlSize(.mini).ripulEvenLoneIcon(runtime.theme.words(.caption))
                        } else if let symbol {
                            Image(systemName: symbol)
                                .font(.ripulIcon(.caption2))
                                .ripulEvenLoneIcon(runtime.theme.words(.caption))
                        }
                        Text(title)
                            .font(runtime.theme.words(.caption))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isStateActive ? Color.accentColor : Color.ripul(.textSecondary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        CmsCapsuleSurface(color: isStateActive
                                          ? Color.accentColor.opacity(0.14)
                                          : Color.ripul(.textSecondary).opacity(0.12))
                    }
                }
                .buttonStyle(.plain)
                .disabled(isStateDisabled || (menu == nil && (running || waiting || webOnly)))
                .uiKitIdentifier(customTestId ?? "Cms.actionButton.chip")
                .cmsInspectorID(customTestId ?? "Cms.actionButton.chip")
            } else if isPill {
                let font = runtime.theme.font(size: 15, weight: .semibold)
                Button(action: trigger) {
                    HStack(spacing: 6) {
                        if running {
                            ProgressView().controlSize(.small).ripulEvenLoneIcon(font)
                        } else if let symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .ripulEvenLoneIcon(font)
                        }
                        Text(title)
                            .font(font)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background { CmsCapsuleSurface(color: tint.opacity(0.14)) }
                    .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
                .disabled(isStateDisabled || (menu == nil && (running || waiting || webOnly)))
                .cmsInspectorID(customTestId ?? "Cms.actionButton.pill")
            } else {
                let isTextVariant = props.string("variant") == "text"
                let isCompactText = isTextVariant && (props.string("size") == "small")
                let font: Font? = isCompactText
                    ? runtime.theme.font(size: 12, weight: .semibold)
                    : (isTextVariant && runtime.themeSource == .host ? .ripul(.subheadline) : siteFont)
                styled(
                    Button(action: trigger) {
                        HStack(spacing: isCompactText ? 4 : 6) {
                            if running {
                                ProgressView().controlSize(.small).ripulEvenLoneIcon(font)
                            } else if let symbol {
                                Image(systemName: symbol)
                                    .font(.system(size: isCompactText ? 12 : 14, weight: .semibold))
                                    .ripulEvenLoneIcon(font)
                            }
                            Text(title)
                                .font(font)
                                .foregroundColor(labelColor)
                        }
                        .frame(maxWidth: fullWidth ? .infinity : nil)
                        .frame(minHeight: (isTextVariant && !isCompactText) ? 44 : nil)
                    }
                )
                .tint(tint)
                .controlSize(controlSize)
                .disabled(isStateDisabled || (menu == nil && (running || waiting || webOnly)))
                .accessibilityHint(menu == nil ? "" : "Opens a menu")
                .cmsInspectorID(customTestId ?? "Cms.actionButton.button")
            }
            if let note {
                Label(note, systemImage: "clock")
                    .font(runtime.theme.font(size: 13, weight: .regular))
                    .foregroundColor(runtime.theme.textSecondary)
                    .transition(.opacity)
            }
            if webOnly {
                Text(actionType == "exportSheet" ? "Export is available on the web." : "Computing lookups is available on the web.")
                    .font(runtime.theme.font(exactly: 12, weight: .regular))
                    .foregroundColor(runtime.theme.textSecondary)
            }
            if let result {
                Label(result, systemImage: "checkmark.circle.fill")
                    .font(runtime.theme.font(exactly: 13, weight: .regular))
                    .foregroundColor(runtime.theme.success)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
        .onAppear {
            if let sq = props.string("stateQuery"), !sq.isEmpty {
                runtime.ensureLoaded(sq)
            }
        }
    }

    /// What the action asks before it runs.
    private var question: CmsQuestion? {
        if actionType == "permission" {
            return act.string("confirmMessage").map { CmsQuestion(title: act.string("confirmTitle"), message: $0, label: act.string("confirmLabel") ?? "Open Settings") }
        }
        return runtime.mutationDefs[mutationSlug]?.question(acting == nil ? props.string("label") ?? "Run" : "Run")
    }

    /// The button's confirmation, input sheet and failure alert.
    @ViewBuilder
    private func presented<V: View>(_ view: V) -> some View {
        let menuSpec = menu
        view
        #if os(iOS)
        // Only mount the UIKit window-frame probe & fullScreenCover menu presenter
        // when this action button actually defines a `menu` — avoids 6+ idle
        // UIViewRepresentables (`RootTransform` + `_updateSafeAreaInsets`) on Home.
        .modifier(CmsOptionalWindowFrameProbe(enabled: menuSpec != nil, reader: anchorReader))
        #endif
        .modifier(CmsOptionalButtonMenuPresenter(
            open: Binding(get: { menuOpen }, set: { setMenu($0) }),
            menu: menuSpec, anchor: anchor, floating: floating,
            mark: CmsFloatingMark(props),
            primaryLabel: props.string("label") ?? "Add",
            run: runMenuItem))
        .modifier(CmsRecordFormPresenter(runtime: runtime, request: $rowForm))
        .ripulAlert(question?.heading ?? "", isPresented: $confirming) {
            Button(question?.cancel ?? "Cancel", role: .cancel) {}
            Button(question?.label ?? "Run", role: question?.destructive == true ? .destructive : nil) { execute() }
        } message: {
            if let detail = question?.detail { Text(detail) }
        }
        .cmsSheet(isPresented: $asking) {
            let def = runtime.mutationDefs[mutationSlug]
            if let def, def.opensRecordForm {
                CmsRecordFormSheet(runtime: runtime, mutation: def, inputs: askedInputs, values: formPresetValues(),
                                   onSave: executeWithInputs, kept: keptAs)
            } else {
            CmsActionInputSheet(
                runtime: runtime,
                title: def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? props.string("label") ?? "Details",
                inputs: askedInputs, mutation: def,
                question: def?.question(props.string("label") ?? "Run"),
                onSave: executeWithInputs
            )
            }
        }
        .ripulAlert("That didn’t work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder
    private func styled<B: View>(_ button: B) -> some View {
        // The site's own button corners (shape.buttonRadius; 999 or more is a pill), as the
        // web's; a site that sets none keeps the system's button shape.
        let shape = runtime.theme.buttonShape
        switch props.string("variant") ?? "contained" {
        case "outlined": button.buttonStyle(.bordered).buttonBorderShape(shape)
        case "text": button.buttonStyle(.borderless)
        default: button.buttonStyle(.borderedProminent).buttonBorderShape(shape)
        }
    }
}

/// Conditionally attaches `CmsButtonMenuPresenter` only when `menu != nil`.
private struct CmsOptionalButtonMenuPresenter: ViewModifier {
    @Binding var open: Bool
    let menu: CmsButtonMenu?
    let anchor: CGRect
    let floating: Bool
    let mark: CmsFloatingMark
    let primaryLabel: String
    let run: (CmsButtonMenu.Item?) -> Void

    func body(content: Content) -> some View {
        if menu != nil {
            content.modifier(CmsButtonMenuPresenter(
                open: $open, menu: menu, anchor: anchor, floating: floating,
                mark: mark, primaryLabel: primaryLabel, run: run
            ))
        } else {
            content
        }
    }
}

#if os(iOS)
private struct CmsOptionalWindowFrameProbe: ViewModifier {
    let enabled: Bool
    let reader: CmsWindowFrameReader

    func body(content: Content) -> some View {
        if enabled {
            content.background(CmsWindowFrameProbe(reader: reader))
        } else {
            content
        }
    }
}
#endif

/// Presents an open menu in a clear full-screen cover over everything, the
/// way WAC presents its own, so the backdrop covers the page and tab bar.
private struct CmsButtonMenuPresenter: ViewModifier {
    @Binding var open: Bool
    let menu: CmsButtonMenu?
    let anchor: CGRect
    let floating: Bool
    let mark: CmsFloatingMark
    let primaryLabel: String
    let run: (CmsButtonMenu.Item?) -> Void
    @EnvironmentObject private var runtime: CmsRuntime

    func body(content: Content) -> some View {
        #if os(iOS)
        // On a phone in Sites it is drawn on that phone (`setMenu`).
        content.fullScreenCover(isPresented: runtime.phoneLayer == nil ? $open : .constant(false)) {
            if let menu {
                CmsButtonMenuOverlay(menu: menu, anchor: anchor, floating: floating, mark: mark,
                                     primaryLabel: primaryLabel, run: run, close: { open = false })
                    .environmentObject(runtime)
                    .cmsSeeThroughCover()
            }
        }
        #else
        content
        #endif
    }
}


/// How an action is drawn when another block gives it (see
/// `CmsActionButtonBlockView.chrome`).
enum CmsActionChrome: Equatable {
    /// The action button block's own look.
    case block
    /// An icon button (a row's trailing action, a calendar's ☰).
    case icon
    /// A native iOS navigation bar toolbar item (icon button or native overflow menu).
    case toolbar
    /// A filled capsule, or plain words in the accent (a section's header button).
    case pill, plain
    /// A list row with a leading icon (a choice list's add row).
    case row
}

/// What a floating button shows: its symbol, a + when it names none, or a picture of the site's own (`media.image`, with `template` a glyph
/// in the button's ink). The button and the copy of it its open menu draws show the same.
struct CmsFloatingMark: View {
    let symbol: String
    let image: String?
    let isGlyph: Bool
    var isPlus: Bool { symbol == "plus" }

    init(_ props: [String: CmsJSON]) {
        let media = props.object("media")
        symbol = CmsNavIcon.symbol(for: props.string("icon")) ?? "plus"
        image = media?.string("image").flatMap { $0.isEmpty ? nil : $0 }
        isGlyph = media?.bool("template") == true
    }

    var body: some View {
        let drawn = Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
        if let image {
            CmsColumnPicture(candidates: [.url(image)], size: 20, cornerRadius: 0, fallback: AnyView(drawn), isGlyph: isGlyph, fit: true)
        } else {
            drawn
        }
    }
}

/// Under a floating button: an edge close beneath it, which stands it off the page, and a wide faint one round it. It is put on the
/// disc alone: on the whole button the icon would cast one too.
struct CmsFloatingShadow: ViewModifier {
    let theme: CmsPortalTheme

    func body(content: Content) -> some View {
        // In the dark the words are white, and a shadow of theirs would be a glow.
        let ink = theme.isDark ? CmsRGBA(r: 0, g: 0, b: 0) : theme.rgba(role: .text)
        content.shadow(color: ink.withAlpha(0.28).color, radius: 2, y: 3).shadow(color: ink.withAlpha(0.1).color, radius: 8, y: 3)
    }
}

/// An action's icon: a symbol (a nav icon key or an SF Symbol name) or an image address.
struct CmsActionChromeIcon: View {
    let symbol: String?
    let image: String?
    let size: CGFloat
    /// The image as a glyph in this colour (its media's `template`); nil, in its own colours.
    var template: Color? = nil

    var body: some View {
        if let image, !image.isEmpty {
            CmsColumnPicture(candidates: [.url(image)], size: size + 4, cornerRadius: 0, template: template, fit: true)
        } else if let symbol {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
        }
    }
}

extension CmsRuntime {
    /// A row's detail page can read a different selection from the list's
    /// filter output. Older builds can still use the action's inline form.
    func navigateFromRow(_ action: [String: CmsJSON]) -> Bool {
        guard action.string("actionType") == "navigatePage",
              let query = action.string("selectRowForQuery"), !query.isEmpty,
              let page = action.string("targetPageSlug"), !page.isEmpty,
              let row = action.object("_formRow") else { return false }
        setSelectedRows(query, rows: [row])
        navigate(toPage: page)
        return true
    }
}

extension CmsBlock {
    /// An action given inside another block (`rowAction`, `addRow`,
    /// `headerAction`, a calendar's `headerActions`): a block of the action
    /// button's type with those fields, drawn by the action button's code.
    static func action(id: String, props: [String: CmsJSON]) -> CmsBlock {
        CmsBlock(id: id, type: "actionButton", props: props)
    }
}
