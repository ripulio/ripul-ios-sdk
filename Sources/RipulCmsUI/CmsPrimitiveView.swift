import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// MARK: - Primitives: drawing a resolved tree (docs/plans/cms-native-primitives.md, "Native first")
//
// Each kind is the platform's own layout: a stack is a VStack, a row an
// HStack, a grid a cached non-lazy equal-column Layout (CmsColumnsLayout — no
// LazyVGrid scroll hitches), an overlay a ZStack, a scroll a horizontal
// ScrollView, text the system's text styles in the site's font (so it follows
// Dynamic Type), sparkline a pre-rendered CALayer.contents bitmap, meter a
// two-layer CALayer capsule, and rounded surfaces non-clipping CALayer fills
// (no per-frame offscreen roundedClip passes).

/// A tree read from a site's definition, resolved against a row and the
/// runtime's queries, and drawn. Used by `card.layout` and the `layout` block.
package struct CmsPrimitiveTree: View {
    let tree: CmsJSON
    let row: [String: CmsJSON]?
    /// Stable block identifier when rendered inside a `layout` block; lets the
    /// equatable gate skip recursive `CmsJSON` AST comparisons outside design mode.
    var blockId: String? = nil
    /// Host query slug supplying `row` (when `row` is the first row of a `host:*`
    /// dataset), allowing O(1) version comparison instead of deep row diffing.
    var rowHostQuery: String? = nil
    /// A slot's column, as the host defines it (a cards rows item's `columns`); unset, the slot's own format.
    var column: ((String) -> CmsColumnPresentation)? = nil
    /// True while the card's query is still loading: static layout nodes render crisply and only pending slots draw as placeholders.
    var queryWaiting: Bool = false
    /// View-source aliases still loading for the current row (e.g. `estimate` for `{estimate.net}`).
    var pendingAliases: Set<String> = []
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsViewportWidth) private var viewportWidth

    package var body: some View {
        let (slugs, widths) = CmsPrimitives.reads(tree)
        let depsVersions = slugs.map { runtime.queryVersion(for: $0) }
            + (rowHostQuery.map { [runtime.queryVersion(for: $0)] } ?? [])
        CmsPrimitiveTreeBody(
            blockId: blockId,
            isDesignMode: runtime.isDesignMode,
            usesRowVersionGate: rowHostQuery != nil,
            tree: tree,
            row: row,
            queryWaiting: queryWaiting,
            pendingAliases: pendingAliases,
            depsVersions: depsVersions,
            themeVersion: runtime.themeVersion,
            under: widths.first { viewportWidth < $0 },
            hostActions: Set(runtime.hostActions.keys),
            hasCatchAllHostAction: runtime.onHostAction != nil,
            hostSlots: runtime.hostSlots,
            theme: runtime.theme,
            rows: rows,
            column: column,
            perform: perform
        )
        .equatable()
        .task(id: slugs) {
            for slug in slugs { runtime.ensureLoaded(slug) }
            runtime.sizesChange(at: widths)
        }
    }

    /// Whether any of it shows with this row: a layout whose own `when` doesn't hold is nothing, and takes no room.
    static func hasSomething(in tree: CmsJSON, row: [String: CmsJSON]?) -> Bool {
        CmsPrimitives.resolve(tree, row: row, slot: slot, format: format).root != nil
    }

    private func rows(_ slug: String) -> CmsPrimitiveRows {
        switch runtime.state(for: slug) {
        case .ok(let result): return .ready(result.rows)
        case .error: return .error
        default: return .loading
        }
    }

    /// A slot's words: the column in its format, or the built-in `{today}` and
    /// `{timeOfDay}` when the row has no column of that name (the list rows' rule).
    package static func slot(_ column: String, _ format: String?, _ row: [String: CmsJSON]) -> String {
        if CmsPrimitives.rowValue(row, column) == nil, let builtIn = CmsLevers.builtIn(column, format: format) { return builtIn }
        var json: [String: CmsJSON] = ["valueFrom": .string(column)]
        if let format { json["format"] = .string(format) }
        return CmsColumnPresentation(key: column, json: json).text(row)
    }

    /// An expression's value in a column format.
    package static func format(_ value: CmsFormValue, _ format: String) -> String {
        let json: CmsJSON
        switch value {
        case .number(let n): json = .number(n)
        case .text(let t): json = .string(t)
        case .blank: return ""
        }
        return CmsColumnPresentation(key: "value", json: ["valueFrom": .string("value"), "format": .string(format)]).text(["value": json])
    }
}

/// Equatable gate around primitive resolution so updating one `host:*` dataset
/// never forces unrelated `layout` blocks to re-resolve or run recursive
/// `CmsPrimitive ==` diffs across the entire page.
private struct CmsPrimitiveTreeBody: View, Equatable {
    let blockId: String?
    let isDesignMode: Bool
    let usesRowVersionGate: Bool
    let tree: CmsJSON
    let row: [String: CmsJSON]?
    let queryWaiting: Bool
    let pendingAliases: Set<String>
    let depsVersions: [Int]
    let themeVersion: Int
    /// The narrowest of the tree's own widths (`sizeBelow`) that the screen is under. Nil where every size is as written.
    let under: Double?
    let hostActions: Set<String>
    let hasCatchAllHostAction: Bool
    let hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    let theme: CmsPortalTheme
    let rows: (String) -> CmsPrimitiveRows
    let column: ((String) -> CmsColumnPresentation)?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.depsVersions == rhs.depsVersions,
              lhs.themeVersion == rhs.themeVersion,
              lhs.under == rhs.under,
              lhs.queryWaiting == rhs.queryWaiting,
              lhs.pendingAliases == rhs.pendingAliases,
              lhs.hasCatchAllHostAction == rhs.hasCatchAllHostAction,
              lhs.hostActions == rhs.hostActions,
              Set(lhs.hostSlots.keys) == Set(rhs.hostSlots.keys),
              lhs.isDesignMode == rhs.isDesignMode,
              lhs.blockId == rhs.blockId,
              lhs.usesRowVersionGate == rhs.usesRowVersionGate
        else { return false }
        if !lhs.usesRowVersionGate && lhs.row != rhs.row { return false }
        if lhs.isDesignMode || lhs.blockId == nil {
            return lhs.tree == rhs.tree
        }
        return true
    }

    var body: some View {
        let column = self.column
        let slot: (String, String?, [String: CmsJSON]) -> String = { name, format, row in
            guard let column else { return CmsPrimitiveTree.slot(name, format, row) }
            if CmsPrimitives.rowValue(row, name) == nil, let builtIn = CmsLevers.builtIn(name, format: format) { return builtIn }
            return column(format.map { "\(name)|\($0)" } ?? name).text(row)
        }
        let pendingAliases = self.pendingAliases
        let queryWaiting = self.queryWaiting
        let rowSnap = self.row
        let slotPending: ((String) -> Bool)? = (queryWaiting || !pendingAliases.isEmpty) ? { col in
            if let dot = col.firstIndex(of: "."), pendingAliases.contains(String(col[..<dot])) { return true }
            return queryWaiting && CmsPrimitives.rowValue(rowSnap, col) == nil && CmsCards.slotWaitsOnQuery(col)
        } : nil
        let result = CmsPrimitives.resolve(tree, row: row, rows: rows, slot: slot, format: CmsPrimitiveTree.format,
                                           width: under.map { $0 - 1 }, queryWaiting: queryWaiting, slotPending: slotPending)
        if let root = result.root {
            CmsPrimitiveView(
                node: root,
                theme: theme,
                hostActions: hostActions,
                hasCatchAllHostAction: hasCatchAllHostAction,
                hostSlots: hostSlots,
                perform: perform
            )
        }
    }
}

extension CmsPrimitive {
    package var standaloneImageURL: URL? {
        guard kind == "image", asset?.isEmpty != false,
              let src, src.lowercased().hasPrefix("https://"),
              let url = URL(string: src), url.host != nil else { return nil }
        return url
    }
}

/// One resolved node and those inside it.
package struct CmsPrimitiveView: View {
    /// A standalone layout has no CMS runtime. Only its host can provide previews.
    package struct Standalone {
        package struct ImagePreview {
            package let label: String
            let open: () -> Void

            package init(label: String, open: @escaping () -> Void) {
                self.label = label
                self.open = open
            }
        }
        package var imagePreviews: [String: ImagePreview] = [:]

        package init(imagePreviews: [String: ImagePreview] = [:]) {
            self.imagePreviews = imagePreviews
        }
    }

    package let node: CmsPrimitive
    package let theme: CmsPortalTheme
    package var hostActions: Set<String> = []
    var hasCatchAllHostAction: Bool = false
    var hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:]
    package var standalone: Standalone?
    package let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    /// A grid's cell: it takes the row's full height, as a CSS grid's items do.
    var stretch = false

    package var body: some View {
        if let mark = node.mark { whole.modifier(CmsPieceMark(mark)) } else { whole }
    }

    @ViewBuilder private var whole: some View {
        if node.hold != nil || node.choice != nil {
            CmsPrimitiveHeldBody(node: node, drawn: drawnBody, theme: theme, available: available, perform: perform)
        } else {
            pressable
        }
    }

    private var drawnBody: CmsPrimitiveDrawnBody {
        CmsPrimitiveDrawnBody(
            node: node,
            theme: theme,
            hostActions: hostActions,
            hasCatchAllHostAction: hasCatchAllHostAction,
            hostSlots: hostSlots,
            standalone: standalone,
            perform: perform,
            stretch: stretch
        )
    }

    @ViewBuilder private var pressable: some View {
        let tap = node.tap.flatMap(CmsCardAction.init).flatMap(available)
        let longPress = node.longPress.flatMap(CmsCardAction.init).flatMap(available)
        let dropAction = node.drop.flatMap(CmsCardAction.init).flatMap(available)
        let tapMenuItems = CmsPrimitiveMenuEntry.all(node.menu, available)
        let menuItems = CmsPrimitiveMenuEntry.all(node.contextMenu, available)
        let drawn = drawnBody
        let preview = node.kind == "image" ? standalone?.imagePreviews[node.key] : nil
        let isTapButton = preview == nil && tapMenuItems.isEmpty && node.kind != "toggle" && tap != nil
        let hasDrag = !node.disabled && node.drag != nil
        let hasContextMenu = !node.disabled && !menuItems.isEmpty
        let hasDrop = !node.disabled && dropAction != nil

        let isPlain = !isTapButton && preview == nil && tapMenuItems.isEmpty && longPress == nil
            && !hasDrag && !hasContextMenu && !hasDrop
            && node.kind != "image" && node.tap == nil && node.menu == nil
            && node.label == nil && node.accessibilityValue == nil && !node.hidden
            && !node.disabled && (node.opacity ?? 1) == 1 && node.testId == nil

        if isPlain {
            drawn
        } else if isTapButton, let tap, !hasDrag, !hasContextMenu, !hasDrop,
           node.label == nil, node.accessibilityValue == nil, !node.hidden,
           (longPress == nil || !menuItems.isEmpty) {
            if node.disabled {
                CmsPrimitiveDisabledTapButton(node: node, drawn: drawn)
            } else if let testId = node.testId {
                CmsPrimitiveTapButton(node: node, tap: tap, drawn: drawn, hasDrag: false, perform: perform)
                    .accessibilityIdentifier(testId)
            } else {
                CmsPrimitiveTapButton(node: node, tap: tap, drawn: drawn, hasDrag: false, perform: perform)
            }
        } else if isTapButton, node.disabled {
            CmsPrimitiveDisabledTapButton(node: node, drawn: drawn)
        } else {
            CmsPrimitiveInteractiveBody(
                node: node,
                drawn: drawn,
                preview: preview,
                tap: tap,
                longPress: longPress,
                dropAction: dropAction,
                tapMenuItems: tapMenuItems,
                menuItems: menuItems,
                isTapButton: isTapButton,
                hasDrag: hasDrag,
                hasContextMenu: hasContextMenu,
                hasDrop: hasDrop,
                perform: perform
            )
        }
    }

    /// An `open: { host }` this app doesn't handle is left out, as on cards.
    private func available(_ action: CmsCardAction) -> CmsCardAction? {
        action.available(hostActions: hostActions, hasCatchAll: hasCatchAllHostAction) ? action : nil
    }

    static func rowPriority(_ child: CmsPrimitive) -> Double {
        CmsPrimitiveDrawnBody.rowPriority(child)
    }

    package init(
        node: CmsPrimitive,
        theme: CmsPortalTheme,
        hostActions: Set<String> = [],
        hasCatchAllHostAction: Bool = false,
        hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:],
        standalone: Standalone? = nil,
        perform: @escaping (CmsCardAction, [String: CmsJSON]?) -> Void,
        stretch: Bool = false
    ) {
        self.node = node
        self.theme = theme
        self.hostActions = hostActions
        self.hasCatchAllHostAction = hasCatchAllHostAction
        self.hostSlots = hostSlots
        self.standalone = standalone
        self.perform = perform
        self.stretch = stretch
    }
}

extension CmsPrimitiveDrawnBody {
    /// While the change a press made is being saved: in the control's own colour where that shows on the page.
    func working(_ action: CmsCardAction, _ slug: String?) -> CmsWorkingControl {
        var own = Color?.none
        if let spec = node.color, spec != .onFill { own = resolveColor(spec, defaultRole: .primary) }
        return CmsWorkingControl(on: slug != nil && action.mutation == slug, color: own ?? theme.primary)
    }
}

/// A node's tap. The block it sits in may take the press itself (`CmsPrimitiveDispatch`), with the control's
/// words and whether it is to ask first, and say which change is still being saved.
private struct CmsPrimitiveTapButton: View {
    let node: CmsPrimitive
    let tap: CmsCardAction
    let drawn: CmsPrimitiveDrawnBody
    let hasDrag: Bool
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @Environment(\.cmsPrimitiveDispatch) private var dispatch
    @Environment(\.cmsPrimitiveWorking) private var working

    private func trigger() {
        guard !node.disabled else { return }
        if let dispatch {
            dispatch.perform(tap, node.row, node.actionLabel(node.tap), node.tap?.objectValue?.bool("confirm") == false)
        } else {
            perform(tap, node.row)
        }
    }

    var body: some View {
        #if targetEnvironment(macCatalyst)
        // On Mac Catalyst, attaching `.onDrag` directly to a plain SwiftUI `Button` causes
        // `UIDragInteraction` to hijack indirect pointer clicks on mouse-down. Using a
        // high-priority `TapGesture` on the drawn surface lets single clicks fire immediately
        // while drags (pointer-down + movement) and context menus continue to work.
        if hasDrag {
            face
                .opacity((node.opacity ?? 1) * (node.disabled ? 0.45 : 1))
                .contentShape(Rectangle())
                .highPriorityGesture(TapGesture().onEnded { trigger() })
                .accessibilityAddTraits(.isButton)
        } else {
            Button(action: trigger) {
                face
                    .opacity((node.opacity ?? 1) * (node.disabled ? 0.45 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        #else
        Button(action: trigger) {
            face
                .opacity((node.opacity ?? 1) * (node.disabled ? 0.45 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #endif
    }

    @ViewBuilder private var face: some View {
        if dispatch?.showsWorking == true { drawn.modifier(drawn.working(tap, working)) } else { drawn }
    }
}

/// A node pressed and held until its ring closes, or one that asks which of a few before it acts.
private struct CmsPrimitiveHeldBody: View {
    let node: CmsPrimitive
    let drawn: CmsPrimitiveDrawnBody
    let theme: CmsPortalTheme
    let available: (CmsCardAction) -> CmsCardAction?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @Environment(\.cmsPrimitiveDispatch) private var dispatch
    @Environment(\.cmsPrimitiveWorking) private var working

    private func send(_ action: CmsCardAction, row: [String: CmsJSON]?, label: String, held: Bool = false) {
        if let dispatch { dispatch.perform(action, row, label, held) } else { perform(action, row) }
    }

    var body: some View {
        Group {
            if let hold = CmsTimedHold(node), let action = available(hold.action) {
                CmsHoldControl(hold: hold, row: node.row, color: theme.color(role: hold.ring), theme: theme, perform: {
                    send(action, row: node.row, label: hold.label, held: true)
                }) { drawn.allowsHitTesting(false).modifier(drawn.working(action, working)) }
            } else if let choice = CmsActionChoice(node), let action = available(choice.action) {
                CmsChoiceControl(choice: choice, perform: { row in
                    send(action, row: row, label: node.actionLabel(node.choice))
                }) { drawn.allowsHitTesting(false).modifier(drawn.working(action, working)) }
            } else {
                drawn.disabled(true)
            }
        }
        .opacity(node.opacity ?? 1)
        .modifier(CmsPrimitiveAccessibility(node: node, hasPreview: false))
    }
}

private struct CmsPrimitiveInteractiveBody: View {
    let node: CmsPrimitive
    let drawn: CmsPrimitiveDrawnBody
    let preview: CmsPrimitiveView.Standalone.ImagePreview?
    let tap: CmsCardAction?
    let longPress: CmsCardAction?
    let dropAction: CmsCardAction?
    let tapMenuItems: [CmsPrimitiveMenuEntry]
    let menuItems: [CmsPrimitiveMenuEntry]
    let isTapButton: Bool
    let hasDrag: Bool
    let hasContextMenu: Bool
    let hasDrop: Bool
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @State private var dropTargeted = false
    @Environment(\.cmsPrimitiveDispatch) private var dispatch

    private func sendLongPress(_ action: CmsCardAction) {
        if let dispatch { dispatch.perform(action, node.row, node.actionLabel(node.longPress), false) } else { perform(action, node.row) }
    }

    var body: some View {
        Group {
            if let preview {
                Button(action: preview.open) { drawn.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preview.label)
                    .accessibilityHint("Opens a larger view with zoom")
            } else if !tapMenuItems.isEmpty {
                RipulMenu {
                    MenuIcons { CmsPrimitiveMenuRows(entries: tapMenuItems, row: node.row, perform: perform) }.tint(Color.primary)
                } label: {
                    drawn.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(node.disabled)
            } else if node.kind != "toggle", let tap {
                let btn = CmsPrimitiveTapButton(node: node, tap: tap, drawn: drawn, hasDrag: hasDrag, perform: perform)
                    .disabled(node.disabled)
                if menuItems.isEmpty, let longPress, !node.disabled {
                    btn.simultaneousGesture(LongPressGesture().onEnded { _ in sendLongPress(longPress) })
                } else {
                    btn
                }
            } else if let longPress, menuItems.isEmpty {
                drawn.onLongPressGesture { if !node.disabled { sendLongPress(longPress) } }
                    .accessibilityAddTraits(.isButton)
            } else {
                drawn
            }
        }
        .modifier(CmsPrimitiveDragSource(payload: hasDrag ? node.drag : nil))
        .modifier(CmsPrimitiveContextMenu(items: hasContextMenu ? menuItems : [], row: node.row, perform: perform))
        .modifier(CmsPrimitiveSpringLoad(isOn: hasDrop && node.springLoads))
        .modifier(CmsPrimitiveDropTarget(
            action: hasDrop ? dropAction : nil,
            refuses: node.dropRefuses ?? [],
            isBetween: node.dropsBetween,
            row: node.row,
            radius: CGFloat(node.radius ?? 0),
            isTargeted: $dropTargeted,
            perform: perform
        ))
        .opacity(isTapButton ? 1 : (node.opacity ?? 1) * (node.disabled ? 0.45 : 1))
        .modifier(CmsPrimitiveAccessibility(node: node, hasPreview: preview != nil))
        .modifier(CmsPrimitiveDisabled(isDisabled: !isTapButton && node.disabled))
    }
}

private struct CmsPrimitiveDisabledTapButton: View {
    let node: CmsPrimitive
    let drawn: CmsPrimitiveDrawnBody

    var body: some View {
        #if canImport(UIKit)
        drawn
            .opacity((node.opacity ?? 1) * 0.45)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .overlay {
                if !node.hidden {
                    CmsDisabledButtonAccessibilityOverlay(
                        label: CmsPrimitiveDrawnBody.accessibleText(for: node),
                        identifier: node.testId,
                        value: node.accessibilityValue
                    )
                }
            }
        #else
        Button {} label: {
            drawn
                .opacity((node.opacity ?? 1) * 0.45)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(true)
        .modifier(CmsPrimitiveAccessibility(node: node, hasPreview: false))
        #endif
    }
}

/// Core layout and drawing body of a primitive node, separated from interactive
/// modifiers so plain nodes allocate zero `@State` storage and Swift never
/// forms a same-struct opaque-type cycle across recursive children.
struct CmsPrimitiveDrawnBody: View {
    let node: CmsPrimitive
    let theme: CmsPortalTheme
    let hostActions: Set<String>
    let hasCatchAllHostAction: Bool
    let hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    let standalone: CmsPrimitiveView.Standalone?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    let stretch: Bool

    var body: some View {
        drawnNode
    }

    // MARK: Color resolution

    fileprivate func resolveColor(_ spec: CmsPrimitive.ColorSpec?, defaultRole: CmsPaletteRole = .text) -> Color {
        guard let spec else { return theme.color(role: defaultRole) }
        switch spec {
        case .role(let r):
            return theme.color(role: r)
        case .onFill:
            return Color.white // theme-exempt: contrasting white ink on a solid accent or semantic tint tile
        case .tint(let name):
            return Self.semanticTint(name)
        case .hex(let hex):
            return Self.hexColor(hex) ?? theme.color(role: defaultRole)
        }
    }

    private static func semanticTint(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "indigo": return .indigo
        case "purple": return .purple
        case "orange": return .orange
        case "green": return .green
        case "teal": return .teal
        case "cyan": return .cyan
        case "mint": return .mint
        case "pink": return .pink
        case "red": return .red
        case "yellow": return .yellow
        case "gray": return .gray
        case "brown": return .brown
        default: return .accentColor
        }
    }

    private static func hexColor(_ hex: String) -> Color? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6 || cleaned.count == 8, let value = UInt64(cleaned, radix: 16) else { return nil }
        if cleaned.count == 6 {
            let r = Double((value >> 16) & 0xFF) / 255
            let g = Double((value >> 8) & 0xFF) / 255
            let b = Double(value & 0xFF) / 255
            return Color(red: r, green: g, blue: b)
        } else {
            let r = Double((value >> 24) & 0xFF) / 255
            let g = Double((value >> 16) & 0xFF) / 255
            let b = Double((value >> 8) & 0xFF) / 255
            let a = Double(value & 0xFF) / 255
            return Color(red: r, green: g, blue: b, opacity: a)
        }
    }

    @ViewBuilder
    private var drawnNode: some View {
        if node.kind == "stack", let expanded = node.expanded {
            CmsCollapsibleStackView(expanded: expanded, children: node.children ?? []) { activeChildren in
                framed(
                    VStack(alignment: horizontal(node.align), spacing: CGFloat(node.gap ?? 0)) {
                        ForEach(activeChildren) { child in
                            CmsPrimitiveView(
                                node: child,
                                theme: theme,
                                hostActions: hostActions,
                                hasCatchAllHostAction: hasCatchAllHostAction,
                                hostSlots: hostSlots,
                                standalone: standalone,
                                perform: perform
                            )
                        }
                    }
                )
            }
        } else {
            framed(content)
        }
    }

    // MARK: The box every node has

    /// iOS's glass, in the node's own shape. It answers a finger where there is something to press.
    private var glass: CmsOptGlass.Kind? {
        guard node.isGlass else { return nil }
        let corner = CGFloat(node.radius ?? 0)
        return .init(corner: corner >= 999 ? nil : corner, tint: node.background.map { resolveColor($0).opacity(node.backgroundOpacity ?? 1) },
                     isPressed: !node.disabled && (node.tap != nil || node.menu?.isEmpty == false))
    }

    // Named no more often than it is: each mention of `inner` here doubles the type of everything in it, and the optimiser
    // gives up on that long before a debug build does.
    @ViewBuilder
    private func framed<V: View>(_ inner: V) -> some View {
        // A ring round some words sizes itself: it grows with them.
        let sizesItself = node.kind == "ring" && node.children?.isEmpty == false
        let widthPts = sizesItself ? nil : points(node.width)
        let heightPts = sizesItself ? nil : points(node.height)
        let minH = node.minHeight.map { CGFloat($0) }
        let maxW: CGFloat? = node.width == .fill ? .infinity : nil
        let maxH: CGFloat? = (node.height == .fill && node.kind != "spacer") || stretch ? .infinity : nil
        let aspect: CGFloat? = (node.aspect ?? 0) > 0 && node.kind != "image" ? CGFloat(node.aspect!) : nil
        let paddingInsets: EdgeInsets? = node.padding.map {
            EdgeInsets(top: $0.top, leading: $0.leading, bottom: $0.bottom, trailing: $0.trailing)
        }
        let hasBoxFrame = paddingInsets != nil || aspect != nil || widthPts != nil || heightPts != nil || minH != nil || maxW != nil || maxH != nil

        let card = node.isCard ? theme.cardGround : nil
        let bgColor: Color? = node.isGlass ? nil : node.background.map { resolveColor($0).opacity(node.backgroundOpacity ?? 1) } ?? card?.fill ?? (node.mayHaveBackground ? .clear : nil)
        let runsTo: Color? = node.isGlass ? nil : node.background.flatMap { spec in
            if case .role(let role) = spec { theme.run(role.rawValue)?.opacity(node.backgroundOpacity ?? 1) } else { nil }
        }
        let borderColor: Color? = node.border.map { resolveColor($0).opacity(node.borderOpacity ?? 1) } ?? card?.line ?? (node.mayHaveBorder ? .clear : nil)
        let borderWidth = node.border == nil ? card?.lineWidth ?? 1 : CGFloat(node.borderWidth ?? 1)
        let isDashed = node.borderStyle == "dashed"
        let cornerRadius = node.radius.map { CGFloat($0) } ?? card?.corner ?? 0
        let isCapsuleOrCircle = ((node.kind == "shape" || node.kind == "image") && node.shape == "circle")
            || (node.kind == "shape" && node.shape == "capsule")
            || cornerRadius >= 999
        let clipCapsuleOverlay = isCapsuleOrCircle && node.kind == "overlay"
        let shouldClip = clipCapsuleOverlay || (!isCapsuleOrCircle && needsRoundedClip)

        let glass = glass
        if !hasBoxFrame && bgColor == nil && borderColor == nil && !shouldClip && glass == nil && node.hover == nil {
            inner
        } else {
            // Under them it would be hidden: they are drawn to their edges.
            let overlayBorder = borderColor != nil && !isDashed && ["overlay", "image", "shape", "hostSlot"].contains(node.kind)
            inner.modifier(CmsPrimitiveBoxModifier(
                padding: paddingInsets,
                aspect: aspect,
                widthPts: widthPts,
                heightPts: heightPts,
                minH: minH,
                maxW: maxW,
                maxH: maxH,
                boxAlignment: boxAlignment,
                fixedAlignment: node.kind == "overlay" ? boxAlignment : .center,
                bgColor: bgColor,
                runsTo: runsTo,
                borderColor: borderColor,
                borderWidth: borderWidth,
                isDashed: isDashed,
                overlayBorder: overlayBorder,
                cornerRadius: cornerRadius,
                isCapsuleOrCircle: isCapsuleOrCircle,
                shouldClip: shouldClip,
                boxShape: (shouldClip || (borderColor != nil && isDashed && isCapsuleOrCircle)) ? boxShape : nil,
                shadow: card?.shadow,
                gradient: node.background == nil && card?.hasGradient == true ? theme : nil,
                inside: card != nil && hasPictureToItsEdge ? boxCorners(cornerRadius) : nil,
                glass: glass,
                hover: node.hover == nil ? nil : { say(node.hover, ["hovering": $0 ? "true" : "false"]) }
            ))
        }
    }

    /// Only clip rounded corners when the node actually draws bleeding image pixels
    /// without its own leaf clip. Padded icon wells, card surfaces, and leaf
    /// `data:image` views stay non-clipping so Core Animation creates zero offscreen
    /// `roundedClip` passes.
    private var needsRoundedClip: Bool {
        guard node.radius != nil else { return false }
        if node.kind == "image" {
            // `var image` handles its own rounding (including zero-offscreen leaf CALayer clipping for data URIs).
            return false
        }
        if node.kind == "overlay" {
            return (node.children ?? []).contains { child in
                child.kind == "image" && child.fit != "fit" && (child.radius ?? 0) <= 0
            }
        }
        return false
    }

    /// A picture that fills it to an edge, which a card's corners cut.
    private var hasPictureToItsEdge: Bool {
        node.padding == nil && (node.children ?? []).contains { $0.kind == "image" && $0.fit != "fit" && ($0.radius ?? 0) <= 0 }
    }

    private func boxCorners(_ radius: CGFloat) -> AnyShape {
        radius >= 999 ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The box's outline: a circle or capsule shape's own, an image's circle, else its radius.
    private var boxShape: AnyShape {
        if (node.kind == "shape" || node.kind == "image") && node.shape == "circle" { return AnyShape(Circle()) }
        if node.kind == "shape" && node.shape == "capsule" { return AnyShape(Capsule()) }
        if let r = node.radius, r >= 999 { return AnyShape(Capsule()) }
        return AnyShape(RoundedRectangle(cornerRadius: CGFloat(node.radius ?? 0), style: .continuous))
    }

    private func points(_ size: CmsPrimitive.Size) -> CGFloat? {
        if case .points(let n) = size { return CGFloat(n) }
        return nil
    }

    /// Where the content sits in a box wider than it: text by its own alignment, a stack by its.
    private var boxAlignment: Alignment {
        switch node.kind {
        case "text", "timer": return node.align == "center" ? .center : node.align == "trailing" ? .trailing : .leading
        case "stack": return node.align == "center" ? .top : node.align == "trailing" ? .topTrailing : .topLeading
        // What is taller than an overlay is cut at the far end, and not at both.
        case "overlay": return alignment(node.align) ?? .center
        case "image", "shape", "icon", "ring", "loading": return .center
        default: return .leading
        }
    }

    // MARK: Each kind

    private var inARow: some View {
        CmsPrimitiveChildList(items: node.children ?? []) { child in
            CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                .layoutPriority(Self.rowPriority(child))
        }
    }

    /// Nothing in it takes the room that is left, and something in it is more than words: what a stack may cut with room to spare.
    private var isOfContent: Bool {
        guard let children = node.children, children.count > 1 else { return false }
        return children.contains { ["row", "stack", "overlay"].contains($0.kind) } && children.allSatisfy { $0.rowPriority == 1 && !$0.holdsTyping }
    }

    @ViewBuilder
    private var content: some View {
        switch node.kind {
        case "stack":
            // By the theme, which stays: a column that changed with what is in it would be made anew, and take the keyboard from
            // whoever is typing in it. Ripul's own screens (the host theme) lay theirs out themselves.
            if theme.isHostTheme {
                VStack(alignment: horizontal(node.align), spacing: CGFloat(node.gap ?? 0)) { children }
            } else {
                CmsContentColumnLayout(stack: VStackLayout(alignment: horizontal(node.align), spacing: CGFloat(node.gap ?? 0))) { children }
            }
        case "row":
            if node.stackAtLargeText {
                CmsStackAtLargeTextRow(
                    spacing: CGFloat(node.gap ?? 0),
                    room: node.roomWhenStacked,
                    verticalAlignment: vertical(node.align),
                    items: node.children ?? [],
                    theme: theme,
                    hostActions: hostActions,
                    hasCatchAllHostAction: hasCatchAllHostAction,
                    hostSlots: hostSlots,
                    standalone: standalone,
                    perform: perform
                )
            } else if node.wrap {
                CmsFlowLayout(
                    spacing: CGFloat(node.gap ?? 0),
                    lineSpacing: CGFloat(node.rowGap ?? node.gap ?? 0)
                ) {
                    ForEach(node.children ?? []) { child in
                        CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                    }
                }
            } else if isOfContent {
                CmsContentRowLayout(stack: HStackLayout(alignment: vertical(node.align), spacing: CGFloat(node.gap ?? 0))) { inARow }
            } else {
                // The web's flex row: each child that fits its content takes its ideal
                // width first, and a spacer (or a `fill` child) has what is left.
                HStack(alignment: vertical(node.align), spacing: CGFloat(node.gap ?? 0)) { inARow }
            }
        case "grid":
            let gap = CGFloat(node.gap ?? 0)
            let rowGap = CGFloat(node.rowGap ?? node.gap ?? 0)
            let fillHeight = node.fillsRowHeight ?? (node.minWidth == nil)
            let mode: CmsColumnsLayout.Mode = node.minWidth.map { .adaptive(minimum: CGFloat($0)) } ?? .fixed(node.columns ?? 2)
            CmsColumnsLayout(mode: mode, spacing: gap, rowSpacing: rowGap, fillsRowHeight: fillHeight) {
                ForEach(node.children ?? []) {
                    CmsPrimitiveView(node: $0, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform, stretch: fillHeight)
                }
            }
        case "overlay":
            overlay
        case "fits":
            // The fullest of them that fits, and only that one is there.
            ViewThatFits(in: .horizontal) { children }
        case "scroll":
            scroll
        case "spacer":
            Spacer(minLength: CGFloat(node.min ?? 0))
        case "timer":
            timer
        case "text":
            text
        case "image":
            image
        case "icon":
            icon
        case "shape":
            shape
        case "badge":
            badge
        case "divider":
            Divider()
                .overlay(resolveColor(node.color, defaultRole: .divider))
                .padding(.leading, CGFloat(node.insetLeading ?? 0))
        case "sparkline":
            sparkline
        case "meter":
            meter
        case "ring":
            ring
        case "qrCode":
            if let code = node.qrCode {
                CmsQRCodeView(code: code, ink: resolveColor(node.color, defaultRole: .text), paper: resolveColor(node.bgColor, defaultRole: .paper), label: node.label)
            }
        case "spinner":
            spinner
        case "toggle":
            toggle
        case "hostSlot":
            hostSlot
        case "markdown":
            markdown
        case "code":
            code
        case "diff":
            diff
        case "searchField":
            searchField
        case "textField":
            CmsTextFieldControl(node: node, theme: theme, color: resolveColor(node.color, defaultRole: .text), hint: node.placeholderColor.map { resolveColor($0) }, say: say)
        case "stepper":
            CmsStepperControl(node: node, say: say)
        case "colorWell":
            CmsColorWellControl(node: node, say: say)
        case "disclosure":
            disclosure
        case "segmented":
            segmented
        case "loading":
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var overlay: some View {
        let all = node.children ?? []
        let base = all.filter { $0.place == nil }
        let placed = all.filter { $0.place != nil }
        let layers = ZStack(alignment: alignment(node.align) ?? .center) {
            ForEach(base) { CmsPrimitiveView(node: $0, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform) }
        }
        if base.isEmpty {
            ZStack(alignment: .top) {
                ForEach(placed) { child in
                    CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                        .frame(maxWidth: .infinity, alignment: alignment(child.place) ?? .center)
                }
            }
        } else {
            placed.reduce(AnyView(layers)) { view, child in
                AnyView(view.overlay(alignment: alignment(child.place) ?? .center) {
                    CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                })
            }
        }
    }

    private var children: some View {
        CmsPrimitiveChildList(items: node.children ?? []) {
            CmsPrimitiveView(node: $0, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
        }
    }

    @ViewBuilder
    private var scroll: some View {
        let items = node.children ?? []
        let useEagerHStack = items.count <= 12
        if node.paging {
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if useEagerHStack {
                        HStack(alignment: .top, spacing: CGFloat(node.gap ?? 0)) {
                            ForEach(items) { child in
                                CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                                    .containerRelativeFrame(.horizontal)
                            }
                        }
                    } else {
                        LazyHStack(alignment: .top, spacing: CGFloat(node.gap ?? 0)) {
                            ForEach(items) { child in
                                CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                                    .containerRelativeFrame(.horizontal)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if useEagerHStack {
                        // At its own width: with room to spare, iOS gave a row inside this one less than its words need,
                        // and "Tests" was drawn "T…".
                        HStack(alignment: .top, spacing: CGFloat(node.gap ?? 0)) { children }.fixedSize(horizontal: true, vertical: false)
                    } else {
                        LazyHStack(alignment: .top, spacing: CGFloat(node.gap ?? 0)) { children }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    /// A time or an amount that moves with the clock: once a second, and only while it is on screen.
    @ViewBuilder
    private var timer: some View {
        if let timer = node.timer, timer.state(row: node.row, now: .now).mode != .empty {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let face = timer.state(row: node.row, now: context.date)
                VStack(alignment: node.align == "center" ? .center : node.align == "trailing" ? .trailing : .leading, spacing: 2) {
                    if !face.label.isEmpty { caption(face.label.uppercased(), weight: .semibold) }
                    text(face.main)
                    if !face.sub.isEmpty { caption(face.sub) }
                    if let accrued = face.accrued { caption(accrued, weight: .semibold) }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private func caption(_ words: String, weight: Font.Weight = .regular) -> some View {
        Text(words).monospacedDigit()
            .modifier(CmsScaledFont(theme: theme, size: 12, weight: weight, relativeTo: .caption))
            .foregroundStyle(resolveColor(node.color, defaultRole: .text).opacity(0.78))
    }

    private var text: some View { text(node.text ?? "") }

    /// The one written on the node, if any is.
    private var explicitWeight: Font.Weight? {
        switch node.weight {
        case "medium": .medium
        case "semibold": .semibold
        case "bold": .bold
        case "regular": .regular
        default: nil
        }
    }

    @ViewBuilder
    private func text(_ rawText: String) -> some View {
        // The theme's name for these words says how they are lettered, and what is written here stands in for it: in apps from
        // before a name could, and where the text asks for its own.
        let named = theme.lettering(of: node)
        let style = named?.size.map(CmsLettering.style(near:)) ?? node.style ?? "body"
        let explicitWeight = CmsLettering.weight(named?.weight) ?? explicitWeight
        let weight: Font.Weight = explicitWeight ?? ((node.style ?? "body") == "headline" ? .semibold : .regular)
        let hasWaiting = rawText.contains(CmsPrimitives.waitingMark)
        let pureWaiting = hasWaiting && rawText.replacingOccurrences(of: CmsPrimitives.waitingMark, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let base: Text = {
            if pureWaiting {
                return Text(node.monospacedDigits ? "00h 00m" : "1st – 31st Month")
            }
            if hasWaiting {
                let collapsed = rawText.replacingOccurrences(of: "\(CmsPrimitives.waitingMark)+", with: CmsPrimitives.waitingMark, options: .regularExpression)
                var out = AttributedString()
                for seg in CmsCards.waitingSegments(collapsed) {
                    if seg.placeholder {
                        var mark = AttributedString("\u{2007}\u{2007}\u{2007}\u{2007}\u{2007}\u{2007}")
                        mark.backgroundColor = Color.ripul(system: .systemFill)
                        out += mark
                    } else {
                        out += AttributedString(seg.text)
                    }
                }
                return Text(out)
            }
            return Text(rawText)
        }()
        let styled = node.italic ? base.italic() : base
        let underlined = node.underline ? styled.underline() : styled
        let struck = node.strikethrough ? underlined.strikethrough() : underlined
        let digitized = node.monospacedDigits ? struck.monospacedDigit() : struck
        let fonted = Group {
            if let pieces = node.pieces, !hasWaiting {
                CmsTextInPieces(pieces: pieces, node: node, size: CGFloat(named?.size ?? CmsPrimitives.textStyles[style] ?? 17), weight: weight, relativeTo: Self.textStyle(style),
                                colour: { resolveColor($0) }, named: { [theme] in CmsLettering.weight(theme.lettering(of: $0)?.weight) },
                                font: { [theme, face = theme.face(of: named)] size, weight in
                                    theme.isHostTheme ? .ripul(Self.ripulTextRole(style), weight: weight, family: node.fontFamily == "code" ? .code : nil)
                                        : CmsScaledFont.font(theme, size: size, weight: weight, monospaced: node.fontFamily == "code", face: face)
                                })
            } else if theme.isHostTheme {
                digitized.font(.ripul(Self.ripulTextRole(style), weight: explicitWeight, family: node.fontFamily == "code" ? .code : nil))
            } else {
                digitized.modifier(CmsScaledFont(theme: theme, size: CGFloat(named?.size ?? CmsPrimitives.textStyles[style] ?? 17), weight: weight,
                                                 relativeTo: Self.textStyle(style), monospaced: node.fontFamily == "code", face: theme.face(of: named)))
            }
        }
        // A site's few short words are drawn whole, in no more lines than the page gives them. Ripul's own screens (the host theme)
        // lay theirs out themselves.
        let boxed: Bool = if case .points = node.height { true } else { false }
        let whole = !theme.isHostTheme && !boxed && !hasWaiting && node.minScale == nil && CmsWholeWords.fit(rawText, in: node.lines)
        let colored = fonted
            .foregroundStyle(resolveColor(node.color, defaultRole: .text))
            .multilineTextAlignment(node.align == "center" ? .center : node.align == "trailing" ? .trailing : .leading)
            .lineSpacing(CGFloat(node.gap ?? 0))
        let limited = Group {
            if whole {
                let words = colored.cmsWholeWords(rawText, relativeTo: Self.textStyle(style))
                if let lines = node.lines, node.reserveLines {
                    // As tall as all its lines, as the ones beside it are, however few it needs.
                    ZStack(alignment: .top) {
                        fonted.lineLimit(lines, reservesSpace: true).fixedSize(horizontal: false, vertical: true).hidden()
                        words
                    }
                } else {
                    words
                }
            } else if let lines = node.lines, node.reserveLines {
                colored.lineLimit(lines, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
            } else {
                colored.lineLimit(node.lines)
            }
        }
        let sized = Group {
            if let minScale = node.minScale {
                // To the width it has. In a box of its own it may shrink to that; a stack a point too short is no reason to.
                limited.minimumScaleFactor(CGFloat(minScale)).fixedSize(horizontal: false, vertical: node.lines != nil && !boxed)
            } else {
                limited
            }
        }
        let scaled = Group {
            if node.trim { CmsLettersOnly(capitals: theme.capitals(of: named, weight: weight)) { sized } } else { sized }
        }
        if pureWaiting {
            scaled.redacted(reason: .placeholder)
        } else if node.redacted {
            scaled
                .blur(radius: (style == "display" || style == "largeTitle") ? 10 : 5)
                .accessibilityLabel(node.label ?? "Hidden content")
        } else if node.selectable && !hasWaiting {
            scaled.textSelection(.enabled)
        } else {
            scaled
        }
    }

    @ViewBuilder
    private var disclosure: some View {
        let style = node.titleStyle ?? "subheadline"
        let weight: Font.Weight = switch node.titleWeight {
        case "medium": .medium
        case "semibold": .semibold
        case "bold": .bold
        case "regular": .regular
        default: style == "headline" ? .semibold : .regular
        }
        CmsDisclosurePrimitiveView(
            title: node.title ?? "",
            openTitle: node.openTitle,
            defaultOpen: node.defaultOpen,
            fontSize: CGFloat(CmsPrimitives.textStyles[style] ?? 15),
            fontWeight: weight,
            relativeTo: Self.textStyle(style),
            titleColor: resolveColor(node.titleColor, defaultRole: .text),
            iconColor: resolveColor(node.iconColor, defaultRole: .accent),
            gap: CGFloat(node.gap ?? 8),
            theme: theme,
            children: node.children ?? [],
            accessibilityLabel: node.label,
            renderChild: { child in
                CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
            }
        )
    }

    @ViewBuilder
    private var segmented: some View {
        let options = node.segmentedOptions ?? []
        CmsSegmentedPrimitiveView(
            value: node.segmentedValue ?? "",
            options: options,
            accent: resolveColor(node.color, defaultRole: .accent),
            inactiveColor: resolveColor(node.inactiveColor, defaultRole: .text),
            disabled: node.disabled,
            look: node.look,
            theme: theme,
            name: node.testId,
            height: points(node.height),
            onSelect: { opt in
                if let rawAction = opt.action, let act = CmsCardAction(rawAction) {
                    perform(act, opt.row ?? node.row)
                }
            }
        )
    }

    private var imageCropAlignment: Alignment {
        switch node.align {
        case "top": return .top
        case "bottom": return .bottom
        default: return .center
        }
    }

    @ViewBuilder
    private var image: some View {
        let shape: AnyShape = node.shape == "circle" ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: CGFloat(node.radius ?? 0), style: .continuous))
        let cropAlign = imageCropAlignment
        if node.waiting {
            shape.fill(theme.surfaceMuted)
                .frame(width: points(node.width) ?? points(node.height) ?? 24,
                       height: points(node.height) ?? points(node.width) ?? 24)
        } else if let asset = node.asset, !asset.isEmpty {
            let img = Image(asset)
                .renderingMode(node.template ? .template : .original)
                .resizable()
            Group {
                if node.fit == "fit" {
                    img.scaledToFit()
                } else {
                    img.scaledToFill()
                }
            }
            .foregroundStyle(resolveColor(node.color, defaultRole: .text))
        } else if let src = node.src, src.utf8.count < 65_536 || standalone != nil, let dataImage = CmsDataImageCache.image(forDataURL: src) {
            #if canImport(UIKit)
            let leaf = CmsLeafDataImageView(
                image: dataImage,
                fit: node.fit == "fit",
                align: node.align ?? "center",
                cornerRadius: CGFloat(node.radius ?? 0),
                isCircle: node.shape == "circle"
            )
            if let aspect = node.aspect {
                leaf.aspectRatio(CGFloat(aspect), contentMode: .fit)
            } else {
                leaf
            }
            #else
            let img = Image(cmsPlatformImage: dataImage).resizable()
            if let aspect = node.aspect {
                if node.fit == "fit" {
                    img.scaledToFit().aspectRatio(CGFloat(aspect), contentMode: .fit).clipShape(shape)
                } else {
                    Color.clear
                        .aspectRatio(CGFloat(aspect), contentMode: .fit)
                        .overlay(alignment: cropAlign) { img.scaledToFill() }
                        .clipShape(shape)
                }
            } else if node.fit != "fit", node.align != nil {
                let cropped = Color.clear
                    .overlay(alignment: cropAlign) { img.scaledToFill() }
                    .clipped()
                if (node.radius ?? 0) > 0 || node.shape == "circle" {
                    cropped.clipShape(shape)
                } else {
                    cropped
                }
            } else {
                let sized = Group {
                    if node.fit == "fit" {
                        img.scaledToFit()
                    } else {
                        img.scaledToFill()
                    }
                }
                if (node.radius ?? 0) > 0 || node.shape == "circle" {
                    sized.clipShape(shape)
                } else {
                    sized
                }
            }
            #endif
        } else if standalone != nil {
            if let url = node.standaloneImageURL {
                let asyncImg = CmsRemoteImage(url: url) { phase in
                    if case .success(let img) = phase {
                        if node.fit == "fit" {
                            img.resizable().scaledToFit()
                        } else {
                            img.resizable().scaledToFill()
                        }
                    } else {
                        Color.clear
                    }
                }
                if let aspect = node.aspect {
                    if node.fit == "fit" {
                        asyncImg.aspectRatio(CGFloat(aspect), contentMode: .fit).clipShape(shape)
                    } else {
                        Color.clear
                            .aspectRatio(CGFloat(aspect), contentMode: .fit)
                            .overlay(alignment: cropAlign) { asyncImg }
                            .clipShape(shape)
                    }
                } else {
                    asyncImg.clipShape(shape)
                }
            }
        } else {
            let candidates = imageCandidates
            if node.template {
                CmsColumnPicture(candidates: candidates, size: points(node.width) ?? points(node.height) ?? 24, cornerRadius: 0,
                                 template: resolveColor(node.color, defaultRole: .text))
            } else {
                #if canImport(UIKit)
                let picture = CmsChainImage(
                    candidates: candidates,
                    fit: node.fit == "fit" ? "contain" : "cover",
                    align: node.align ?? "center",
                    cornerRadius: CGFloat(node.radius ?? 0),
                    isCircle: node.shape == "circle",
                    clearPlaceholder: node.shape == "circle" || node.transparentPlaceholder,
                    loadedBackground: node.loadedBackground.map { resolveColor($0) }
                )
                if let aspect = node.aspect {
                    picture.aspectRatio(CGFloat(aspect), contentMode: .fit)
                } else {
                    picture
                }
                #else
                let picture = CmsChainImage(
                    candidates: candidates,
                    fit: node.fit == "fit" ? "contain" : "cover",
                    align: node.align ?? "center",
                    cornerRadius: CGFloat(node.radius ?? 0),
                    isCircle: node.shape == "circle",
                    clearPlaceholder: node.shape == "circle" || node.transparentPlaceholder,
                    loadedBackground: node.loadedBackground.map { resolveColor($0) }
                )
                if let aspect = node.aspect {
                    if node.fit == "fit" {
                        picture.aspectRatio(CGFloat(aspect), contentMode: .fit).clipShape(shape)
                    } else {
                        Color.clear
                            .aspectRatio(CGFloat(aspect), contentMode: .fit)
                            .overlay(alignment: cropAlign) { picture }
                            .clipShape(shape)
                    }
                } else {
                    picture.clipShape(shape)
                }
                #endif
            }
        }
    }

    private var imageCandidates: [CmsCalendarDecorations.ImageCandidate] {
        var out: [CmsCalendarDecorations.ImageCandidate] = []
        if let row = node.row, let chain = node.chain {
            out += CmsCalendarDecorations.imageCandidates(row, CmsCalendarDecorations.imageChain(.array(chain)))
        }
        if let src = node.src, !out.contains(.url(src)) { out.append(.url(src)) }
        return out
    }

    @ViewBuilder
    private var icon: some View {
        // An SF Symbol on iPhone; a nav icon key maps to its symbol. Material names are the web's and Android's.
        if node.waiting {
            let size = CGFloat(node.size ?? 20)
            Circle().fill(theme.surfaceMuted).frame(width: size, height: size)
        } else if let symbol = node.sf ?? node.name.map({ CmsNavIcon.symbol(for: $0) ?? $0 }) {
            let size = CGFloat(node.size ?? 20), weight = explicitWeight ?? .regular
            let glyph = Group {
                if node.fit == "fit" {
                    Image(systemName: symbol).resizable().scaledToFit().fontWeight(weight).frame(width: size, height: size)
                } else {
                    Image(systemName: symbol).font(.system(size: size, weight: weight))
                }
            }
            .foregroundStyle(resolveColor(node.color, defaultRole: .text))
            if let degrees = node.rotate {
                CmsRotatableIcon(glyph: glyph, degrees: degrees)
            } else if let effect = node.effect {
                CmsAnimatedIcon(glyph: glyph, effect: effect)
            } else {
                glyph
            }
        }
    }

    @ViewBuilder
    private var shape: some View {
        let colour = resolveColor(node.fill, defaultRole: .surfaceMuted)
        switch node.shape {
        case "capsule", "circle": CmsCapsuleSurface(color: colour)
        // `radius: 'full'` on a box is a capsule: a layer isn't held to half its shorter side by itself.
        default:
            if (node.radius ?? 0) >= 999 {
                CmsCapsuleSurface(color: colour)
            } else {
                CmsRoundedSurface(color: colour, cornerRadius: CGFloat(node.radius ?? 0))
            }
        }
    }

    @ViewBuilder
    private var badge: some View {
        if node.waiting || (node.text?.contains(CmsPrimitives.waitingMark) == true) {
            Text("All 2 jobs")
                .modifier(CmsScaledFont(theme: theme, size: 12, weight: .semibold, relativeTo: .caption))
                .foregroundStyle(theme.color(role: .mutedText))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background { CmsCapsuleSurface(color: theme.surfaceMuted) }
                .redacted(reason: .placeholder)
        } else {
            let role = resolveColor(node.color, defaultRole: node.look == "neutral" ? .mutedText : .primary)
            let filled = node.look == "filled"
            let neutral = node.look == "neutral"
            let symbol = node.sf ?? node.icon.map { CmsNavIcon.symbol(for: $0) ?? $0 }
            let fg: Color = filled ? Color.white : role // theme-exempt: white on a filled badge, the web's rule
            let bg: Color = filled ? role : neutral ? theme.surfaceMuted : role.opacity(0.15)
            HStack(spacing: 4) {
                if let symbol, !symbol.isEmpty {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(node.text ?? "")
                    .modifier(CmsScaledFont(theme: theme, size: 12, weight: node.fontFamily == "code" ? .bold : .semibold,
                                            relativeTo: .caption, monospaced: node.fontFamily == "code"))
            }
            .foregroundStyle(fg)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background { CmsCapsuleSurface(color: bg) }
            // It never wraps, so past this size a few words would be wider than a phone.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    @ViewBuilder
    private var sparkline: some View {
        let pts = node.points ?? []
        let tint = resolveColor(node.color, defaultRole: .primary)
        let h = points(node.height) ?? 36
        CmsSparklineView(
            points: pts,
            domainMin: node.domainMin,
            domainMax: node.domainMax,
            tint: tint,
            showDot: node.showDot ?? true
        )
        .frame(height: h)
        .accessibilityHidden(node.label == nil)
    }

    @ViewBuilder
    private var meter: some View {
        let frac = node.meterFraction ?? 0
        let fill = resolveColor(node.color, defaultRole: .primary)
        let track = resolveColor(node.trackColor, defaultRole: .surfaceMuted)
        let h = points(node.height) ?? 6
        CmsMeterView(fraction: frac, tint: fill, track: track)
            .frame(height: h)
    }

    @ViewBuilder
    private var ring: some View {
        if let ring = node.ring {
            CmsRingView(ring: ring, side: CGFloat(node.size ?? 120), fraction: node.meterFraction ?? 0,
                        tint: resolveColor(node.color, defaultRole: .primary), track: resolveColor(node.trackColor, defaultRole: .surfaceMuted),
                        hasMiddle: node.children?.isEmpty == false) { children }
        }
    }

    @ViewBuilder
    private var spinner: some View {
        let base = ProgressView()
            .controlSize(node.spinnerSize == "regular" ? .regular : .small)
        if let color = node.color {
            base.tint(resolveColor(color, defaultRole: .mutedText))
        } else {
            base
        }
    }

    @ViewBuilder
    private var toggle: some View {
        let tap = node.tap.flatMap(CmsCardAction.init).flatMap(available)
        let control = Toggle(node.label ?? "", isOn: Binding(
            get: { node.checked ?? false },
            set: { next in
                guard !node.disabled, let tap else { return }
                var nextRow = node.row ?? [:]
                nextRow["nextChecked"] = .string(next ? "true" : "false")
                perform(tap, nextRow)
            }
        ))
        .labelsHidden()
        .disabled(node.disabled || tap == nil)
        if let color = node.color {
            control.tint(resolveColor(color, defaultRole: .primary))
        } else {
            control
        }
    }

    @ViewBuilder
    private var hostSlot: some View {
        if let key = node.slotKey, let builder = hostSlots[key] {
            builder(node.slotParams ?? [:])
        } else if let fallback = node.resolvedFallback {
            CmsPrimitiveView(
                node: fallback,
                theme: theme,
                hostActions: hostActions,
                hasCatchAllHostAction: hasCatchAllHostAction,
                hostSlots: hostSlots,
                standalone: standalone,
                perform: perform
            )
        }
    }

    @ViewBuilder
    private var markdown: some View {
        let text = node.text ?? ""
        if node.collapsedHeight != nil || node.copyable || node.rawToggle {
            if let prose = CmsHostHooks.prose.value {
                prose(text, CGFloat(node.collapsedHeight ?? 10_000), node.testId ?? "CmsPrimitive.markdown", node.rawToggle)
            } else {
                CmsHostMarkdownText(text: text)
            }
        } else {
            CmsHostMarkdownText(text: text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var code: some View {
        let syntax: NativeToolCodeSyntax? = {
            if let fp = node.filePath, !fp.isEmpty { return .file(fp) }
            guard let lang = node.language?.lowercased(), !lang.isEmpty else { return nil }
            switch lang {
            case "shell", "bash", "sh", "zsh": return .shell
            case "javascript", "js": return .javascript
            case "json": return .json
            case "auto", "automatic": return .automatic
            default: return .language(lang)
            }
        }()
        let block = CmsHostCode(
            text: node.text ?? "",
            title: node.title,
            numbered: node.numbered,
            firstLine: node.firstLine ?? 1,
            syntax: syntax,
            compact: node.compact,
            preservesSource: node.preservesSource,
            readLineNumbers: node.readLineNumbers,
            commandBreakLines: node.commandBreakLines ?? [],
            commandPipeLines: node.commandPipeLines ?? [],
            identifier: node.testId ?? "CmsPrimitive.code"
        )
        if let code = CmsHostHooks.code.value { code(block) } else { Text(block.text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
    }

    @ViewBuilder
    private var diff: some View {
        let lines: [NativeToolDiffLine] = {
            if let patch = node.patch, !patch.isEmpty {
                return NativeToolDiffLine.unified(patch)
            }
            return NativeToolDiffLine.compare(old: node.oldText ?? "", new: node.newText ?? "")
        }()
        if let diff = CmsHostHooks.diff.value {
            diff(lines, node.filePath ?? "", node.includesPrefix || node.patch != nil)
        }
    }

    @ViewBuilder
    private var searchField: some View {
        CmsSearchFieldPrimitiveView(
            placeholder: node.placeholder ?? "Search",
            value: node.text ?? "",
            identifier: node.testId ?? "CmsPrimitive.searchField",
            onValueChange: { say(node.onChange, ["value": $0]) }
        )
    }

    /// Runs what a control asks for, on the node's row with what it says in it.
    private func say(_ action: CmsJSON?, _ said: [String: String]) {
        guard let action = action.flatMap({ CmsCardAction($0) }).flatMap(available) else { return }
        perform(action, (node.row ?? [:]).merging(said.mapValues(CmsJSON.string)) { $1 })
    }

    private func available(_ action: CmsCardAction) -> CmsCardAction? {
        action.available(hostActions: hostActions, hasCatchAll: hasCatchAllHostAction) ? action : nil
    }

    // MARK: Mapping words to SwiftUI

    static func rowPriority(_ child: CmsPrimitive) -> Double { child.rowPriority }

    static func textStyle(_ name: String) -> Font.TextStyle {
        switch name {
        case "display", "largeTitle": .largeTitle
        case "title": .title
        case "title2": .title2
        case "title3": .title3
        case "headline": .headline
        case "callout": .callout
        case "subheadline": .subheadline
        case "footnote": .footnote
        case "caption": .caption
        case "caption2": .caption2
        default: .body
        }
    }

    static func ripulTextRole(_ name: String) -> RipulTextRole {
        switch name {
        case "display", "largeTitle": .largeTitle
        case "title": .title
        case "title2": .title2
        case "title3": .title3
        case "headline": .headline
        case "callout": .callout
        case "subheadline": .subheadline
        case "footnote": .footnote
        case "caption": .caption
        case "caption2": .caption2
        default: .body
        }
    }

    private func horizontal(_ align: String?) -> HorizontalAlignment {
        align == "center" ? .center : align == "trailing" ? .trailing : .leading
    }

    private func vertical(_ align: String?) -> VerticalAlignment {
        switch align {
        case "top": .top
        case "bottom": .bottom
        case "baseline": .firstTextBaseline
        default: .center
        }
    }

    private func alignment(_ place: String?) -> Alignment? {
        switch place {
        case "topLeading": .topLeading
        case "top": .top
        case "topTrailing": .topTrailing
        case "leading": .leading
        case "center": .center
        case "trailing": .trailing
        case "bottomLeading": .bottomLeading
        case "bottom": .bottom
        case "bottomTrailing": .bottomTrailing
        default: nil
        }
    }

    /// Clips overlays and images to their rounded outline without introducing
    /// offscreen rounded clips on plain card/list backgrounds.
    private struct Clip: ViewModifier {
        let shape: AnyShape?

        func body(content: Content) -> some View {
            if let shape { content.clipShape(shape) } else { content }
        }
    }

    /// Collects readable text labels from a primitive subtree for VoiceOver / disabled button representation.
    static func accessibleText(for node: CmsPrimitive) -> String {
        if let label = node.label, !label.isEmpty { return label }
        var parts: [String] = []
        func walk(_ n: CmsPrimitive) {
            guard !n.hidden else { return }
            if let t = n.text, !t.isEmpty {
                parts.append(t)
            }
            for child in n.children ?? [] {
                walk(child)
            }
        }
        walk(node)
        return parts.joined(separator: ", ")
    }
}

/// Native SwiftUI context menu attached when a primitive defines `contextMenu` items.
private struct CmsPrimitiveContextMenu: ViewModifier {
    let items: [CmsPrimitiveMenuEntry]
    let row: [String: CmsJSON]?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void

    func body(content: Content) -> some View {
        if items.isEmpty {
            content
        } else {
            content.contextMenu { MenuIcons { CmsPrimitiveMenuRows(entries: items, row: row, perform: perform) } }
        }
    }
}

/// An entry of a node's menu that this app can carry out: what it does, or the menu behind it.
struct CmsPrimitiveMenuEntry: Identifiable {
    let item: CmsPrimitive.MenuItem
    let action: CmsCardAction?
    let behind: [CmsPrimitiveMenuEntry]
    var id: String { item.id }

    static func all(_ items: [CmsPrimitive.MenuItem]?, _ available: (CmsCardAction) -> CmsCardAction?) -> [CmsPrimitiveMenuEntry] {
        (items ?? []).compactMap { item in
            let action = item.action.flatMap { CmsCardAction($0) }.flatMap(available), behind = all(item.items, available)
            return action == nil && behind.isEmpty ? nil : CmsPrimitiveMenuEntry(item: item, action: action, behind: behind)
        }
    }
}

private struct CmsPrimitiveMenuRows: View {
    let entries: [CmsPrimitiveMenuEntry]
    let row: [String: CmsJSON]?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void

    var body: some View {
        ForEach(entries) { entry in
            if entry.item.dividerBefore { Divider() }
            if entry.behind.isEmpty {
                Button(role: entry.item.destructive ? .destructive : nil) {
                    if let action = entry.action { perform(action, entry.item.row ?? row) }
                } label: { label(entry.item) }
                    .disabled(entry.item.disabled)
            } else {
                // Erased: a view that holds itself has no type of its own.
                RipulMenu { MenuIcons { AnyView(CmsPrimitiveMenuRows(entries: entry.behind, row: row, perform: perform)) } } label: { label(entry.item) }
            }
        }
    }

    @ViewBuilder
    private func label(_ item: CmsPrimitive.MenuItem) -> some View {
        let symbol = item.checked ? "checkmark" : item.sf ?? item.icon.map { CmsNavIcon.symbol(for: $0) ?? $0 }
        if let colour = CmsCss.color(item.color) {
            #if canImport(UIKit)
            Label { Text(item.label) } icon: { Image(uiImage: CmsMenuDot.image(colour, isChosen: item.checked)) }
            #else
            Label { Text(item.label) } icon: { Image(systemName: item.checked ? "checkmark.circle.fill" : "circle.fill").foregroundStyle(colour) }
            #endif
        } else if let symbol, !symbol.isEmpty { Label(item.label, systemImage: symbol) } else { Text(item.label) }
    }
}

/// The words of what was picked up last on a page. iOS doesn't say what is held over a place until it is let go of there.
@MainActor
package enum CmsDragged {
    package static var text: String?
}

/// Plain-text drag source attached when a primitive defines `drag`.
private struct CmsPrimitiveDragSource: ViewModifier {
    let payload: String?

    func body(content: Content) -> some View {
        if let payload, !payload.isEmpty {
            content.onDrag {
                CmsDragged.text = payload
                return NSItemProvider(object: payload as NSString)
            }
        } else {
            content
        }
    }
}

/// What is held over a button for a moment presses it: a folder opens to be dropped into.
private struct CmsPrimitiveSpringLoad: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.springLoadingBehavior(.enabled) } else { content }
    }
}

/// Plain-text drag-and-drop target attached when a primitive defines `drop`.
private struct CmsPrimitiveDropTarget: ViewModifier {
    let action: CmsCardAction?
    /// What doesn't go here.
    let refuses: [String]
    /// What is let go of goes beside it, on the side a line is on.
    let isBetween: Bool
    let row: [String: CmsJSON]?
    let radius: CGFloat
    @Binding var isTargeted: Bool
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @State private var height: CGFloat = 0
    @State private var isAfter = false

    func body(content: Content) -> some View {
        #if canImport(UniformTypeIdentifiers)
        if let action {
            content
                .overlay {
                    if isTargeted, !isBetween {
                        RoundedRectangle(cornerRadius: radius > 0 ? radius : 14, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: isAfter ? .bottom : .top) {
                    if isTargeted, isBetween { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: isAfter ? 1.5 : -1.5).allowsHitTesting(false) }
                }
                .onGeometryChange(for: CGFloat.self) { [isBetween] in isBetween ? $0.size.height : 0 } action: { height = $0 }
                .onDrop(of: Self.texts, delegate: Drop(refuses: refuses, isTargeted: $isTargeted, moved: { if isBetween { isAfter = $0.y > height / 2 } }) { text in
                    var nextRow = row ?? [:]
                    nextRow["payload"] = .string(text)
                    if isBetween { nextRow["edge"] = .string(isAfter ? "after" : "before") }
                    perform(action, nextRow)
                })
                .animation(.snappy, value: isTargeted)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if canImport(UniformTypeIdentifiers)
private extension CmsPrimitiveDropTarget {
    static let texts: [UTType] = [.utf8PlainText, .plainText, .text]

    struct Drop: DropDelegate {
        let refuses: [String]
        @Binding var isTargeted: Bool
        let moved: (CGPoint) -> Void
        let take: @MainActor (String) -> Void

        private var isRefused: Bool { CmsDragged.text.map(refuses.contains) ?? false }

        // One that doesn't go here is taken all the same, to say so quietly: turned away, what is dragged wears a sign.
        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: texts) }
        func dropEntered(info: DropInfo) { moved(info.location); isTargeted = !isRefused }
        func dropExited(info: DropInfo) { isTargeted = false }
        func dropUpdated(info: DropInfo) -> DropProposal? { moved(info.location); return DropProposal(operation: isRefused ? .cancel : .move) }

        func performDrop(info: DropInfo) -> Bool {
            moved(info.location)
            isTargeted = false
            guard !isRefused, let provider = info.itemProviders(for: texts).first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? NSString as String?, !refuses.contains(text) else { return }
                Task { @MainActor in take(text) }
            }
            return true
        }
    }
}
#endif

/// Only applies `.disabled(true)` when actually disabled, avoiding redundant `.disabled(false)` on nested labels.
private struct CmsPrimitiveDisabled: ViewModifier {
    let isDisabled: Bool
    func body(content: Content) -> some View {
        if isDisabled {
            content.disabled(true)
        } else {
            content
        }
    }
}

/// `label`, `hidden` and `testId`. A node with a tap and no label reads its text children.
private struct CmsPrimitiveAccessibility: ViewModifier {
    let node: CmsPrimitive
    let hasPreview: Bool

    func body(content: Content) -> some View {
        let hasTaggedDescendant: Bool = {
            func walk(_ children: [CmsPrimitive]?) -> Bool {
                guard let children else { return false }
                for child in children {
                    if child.testId != nil || walk(child.children) { return true }
                }
                return false
            }
            return walk(node.children)
        }()
        let ownsOwnAccessibility = hasPreview || ["toggle", "code", "diff", "markdown", "searchField", "textField", "stepper", "colorWell"].contains(node.kind)
        let labelled = Group {
            if ownsOwnAccessibility {
                content
            } else if node.hidden || (node.kind == "image" && node.label == nil) {
                content.accessibilityHidden(true)
            } else if node.hold != nil {
                content
            } else if let label = node.label {
                // Its words are its label's, and what it is goes with them: the control inside isn't read.
                content.accessibilityElement(children: .ignore).accessibilityLabel(label)
                    .accessibilityAddTraits(node.tap != nil || node.menu != nil || node.choice != nil ? .isButton : [])
            } else if (node.tap != nil || node.menu != nil) && !hasTaggedDescendant && !node.disabled {
                content.accessibilityElement(children: .combine)
            } else {
                content
            }
        }
        let withValue = Group {
            if let accVal = node.accessibilityValue {
                labelled.accessibilityValue(accVal)
            } else {
                labelled
            }
        }
        let withId = Group {
            if let testId = node.testId, !["code", "diff", "markdown", "searchField", "textField"].contains(node.kind) {
                if hasTaggedDescendant && !ownsOwnAccessibility && node.tap == nil && node.menu == nil && node.label == nil {
                    withValue.accessibilityElement(children: .contain).accessibilityIdentifier(testId)
                } else {
                    withValue.accessibilityIdentifier(testId)
                }
            } else {
                withValue
            }
        }
        #if targetEnvironment(macCatalyst) || os(macOS)
        let isInteractive = node.tap != nil || node.menu != nil || node.choice != nil || node.hold != nil
            || ["segmented", "toggle", "stepper"].contains(node.kind)
        if !node.hidden, isInteractive, let tip = node.label, !tip.isEmpty {
            withId.help(Text(verbatim: tip))
        } else {
            withId
        }
        #else
        withId
        #endif
    }
}

/// Words in a box that is their letters and no more (`trim`): from the top of their capitals to the line the last of them stand on.
struct CmsLettersOnly: Layout {
    /// How much of a line's height over the letters' feet its capitals are.
    let capitals: CGFloat

    /// Where the box begins in the words' own, and how tall it is.
    static func box(first: CGFloat, last: CGFloat, capitals: CGFloat) -> (top: CGFloat, height: CGFloat) {
        let top = first * (1 - capitals)
        return (top, max(0, last - top))
    }

    private func box(_ words: LayoutSubview, _ proposal: ProposedViewSize) -> (width: CGFloat, top: CGFloat, height: CGFloat) {
        let all = words.dimensions(in: proposal), box = Self.box(first: all[.firstTextBaseline], last: all[.lastTextBaseline], capitals: capitals)
        return (all.width, box.top, box.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let words = subviews.first else { return .zero }
        let box = box(words, .init(width: proposal.width, height: nil))
        return CGSize(width: box.width, height: box.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let words = subviews.first else { return }
        let room = ProposedViewSize(width: bounds.width, height: nil)
        words.place(at: CGPoint(x: bounds.minX, y: bounds.minY - box(words, room).top), anchor: .topLeading, proposal: room)
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard let words = subviews.first, guide == .firstTextBaseline || guide == .lastTextBaseline else { return nil }
        let all = words.dimensions(in: .init(width: bounds.width, height: nil))
        return bounds.minY + all[guide] - all[.firstTextBaseline] * (1 - capitals)
    }
}

/// A node's words in the site's type, or in Ripul's own on its own screens.
struct CmsPrimitiveFont: ViewModifier {
    let theme: CmsPortalTheme
    let style: String
    let weight: String?
    let isCode: Bool

    func body(content: Content) -> some View {
        let own: Font.Weight? = switch weight { case "medium": .medium; case "semibold": .semibold; case "bold": .bold; case "regular": .regular; default: nil }
        if theme.isHostTheme {
            content.font(.ripul(CmsPrimitiveDrawnBody.ripulTextRole(style), weight: own, family: isCode ? .code : nil))
        } else {
            content.modifier(CmsScaledFont(theme: theme, size: CGFloat(CmsPrimitives.textStyles[style] ?? 17), weight: own ?? (style == "headline" ? .semibold : .regular),
                                           relativeTo: CmsPrimitiveDrawnBody.textStyle(style), monospaced: isCode))
        }
    }
}

/// Unrolls static primitive child lists (`<= 8` children) into a `TupleView`
/// instead of `ForEach`, eliminating hundreds of `ForEachState.Evictor` nodes
/// inside CMS `UIHostingController` sections while preserving exact `.id` identity.
private struct CmsPrimitiveChildList<Content: View>: View {
    let items: [CmsPrimitive]
    @ViewBuilder let content: (CmsPrimitive) -> Content

    var body: some View {
        if items.contains(where: \.holdsTyping) {
            // Each by its name. Counted, as below, one that comes or goes beside a box to type in would make the box
            // anew, and take the keyboard from whoever is typing in it.
            ForEach(items) { content($0) }
        } else {
            counted
        }
    }

    @ViewBuilder
    private var counted: some View {
        switch items.count {
        case 0:
            EmptyView()
        case 1:
            content(items[0]).id(items[0].id)
        case 2:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
        case 3:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
        case 4:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
            content(items[3]).id(items[3].id)
        case 5:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
            content(items[3]).id(items[3].id)
            content(items[4]).id(items[4].id)
        case 6:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
            content(items[3]).id(items[3].id)
            content(items[4]).id(items[4].id)
            content(items[5]).id(items[5].id)
        case 7:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
            content(items[3]).id(items[3].id)
            content(items[4]).id(items[4].id)
            content(items[5]).id(items[5].id)
            content(items[6]).id(items[6].id)
        case 8:
            content(items[0]).id(items[0].id)
            content(items[1]).id(items[1].id)
            content(items[2]).id(items[2].id)
            content(items[3]).id(items[3].id)
            content(items[4]).id(items[4].id)
            content(items[5]).id(items[5].id)
            content(items[6]).id(items[6].id)
            content(items[7]).id(items[7].id)
        default:
            ForEach(items) { item in
                content(item)
            }
        }
    }
}

/// A text in pieces, in one run of words that breaks as any text does: each with the weight, the colour or the line it was given, and the
/// size of the whole.
private struct CmsTextInPieces: View {
    let pieces: [CmsPrimitive.TextPiece]
    let node: CmsPrimitive
    let weight: Font.Weight
    let colour: (CmsPrimitive.ColorSpec) -> Color
    /// The weight the name of a colour says.
    let named: (CmsPrimitive.ColorSpec) -> Font.Weight?
    let font: (CGFloat, Font.Weight) -> Font
    @ScaledMetric private var size: CGFloat

    init(pieces: [CmsPrimitive.TextPiece], node: CmsPrimitive, size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle,
         colour: @escaping (CmsPrimitive.ColorSpec) -> Color, named: @escaping (CmsPrimitive.ColorSpec) -> Font.Weight?,
         font: @escaping (CGFloat, Font.Weight) -> Font) {
        (self.pieces, self.node, self.weight, self.colour, self.named, self.font) = (pieces, node, weight, colour, named, font)
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: some View {
        Text(pieces.reduce(into: AttributedString()) { whole, piece in
            var words = AttributedString(piece.text)
            // What it says itself, then what its colour's name does, then the whole's.
            var lettering = font(size, CmsLettering.weight(piece.weight) ?? piece.color.flatMap(named) ?? weight)
            if piece.italic || node.italic { lettering = lettering.italic() }
            if node.monospacedDigits { lettering = lettering.monospacedDigit() }
            words.font = lettering
            if let own = piece.color { words.foregroundColor = colour(own) }
            if piece.underline || node.underline { words.underlineStyle = .single }
            if piece.strikethrough || node.strikethrough { words.strikethroughStyle = .single }
            whole += words
        })
    }
}

/// Linearly composes optional box layout & surface modifiers so plain nodes skip
/// unused `.background`/`.overlay`/`.clipShape` AttributeGraph registrations
/// without creating exponential nested `_ConditionalContent` generic types.
private struct CmsPrimitiveBoxModifier: ViewModifier {
    let padding: EdgeInsets?
    let aspect: CGFloat?
    let widthPts: CGFloat?
    let heightPts: CGFloat?
    let minH: CGFloat?
    let maxW: CGFloat?
    let maxH: CGFloat?
    let boxAlignment: Alignment
    let fixedAlignment: Alignment
    let bgColor: Color?
    /// What the background runs to, across it.
    let runsTo: Color?
    let borderColor: Color?
    let borderWidth: CGFloat
    let isDashed: Bool
    let overlayBorder: Bool
    let cornerRadius: CGFloat
    let isCapsuleOrCircle: Bool
    let shouldClip: Bool
    let boxShape: AnyShape?
    /// A card's, under its ground alone: on all of it, its words would have one too.
    let shadow: CmsCardShadow?
    /// The site's gradient, as its ground.
    let gradient: CmsPortalTheme?
    /// What is in it is cut to this, and its ground isn't: the shadow is past it.
    let inside: AnyShape?
    let glass: CmsOptGlass.Kind?
    /// Told as a pointer comes over it and as it leaves.
    let hover: ((Bool) -> Void)?

    func body(content: Content) -> some View {
        content
            .modifier(CmsOptPadding(insets: padding))
            .modifier(CmsOptAspect(aspect: aspect))
            .modifier(CmsOptFixedFrame(width: widthPts, height: heightPts, alignment: fixedAlignment))
            .modifier(CmsOptFlexFrame(maxWidth: maxW, minHeight: minH, maxHeight: maxH, alignment: boxAlignment))
            .modifier(CmsOptClip(shape: inside))
            .modifier(CmsOptSurfaceBg(
                bgColor: bgColor,
                runsTo: runsTo,
                borderColor: (!isDashed && !overlayBorder) ? borderColor : nil,
                borderWidth: (!isDashed && !overlayBorder && borderColor != nil) ? borderWidth : 0,
                cornerRadius: cornerRadius,
                isCapsuleOrCircle: isCapsuleOrCircle,
                shadow: shadow,
                gradient: gradient
            ))
            .modifier(CmsOptSurfaceOverlayBorder(
                borderColor: (isDashed || overlayBorder) ? borderColor : nil,
                borderWidth: borderWidth,
                isDashed: isDashed,
                cornerRadius: cornerRadius,
                isCapsuleOrCircle: isCapsuleOrCircle,
                boxShape: boxShape
            ))
            .modifier(CmsOptClip(shape: shouldClip ? boxShape : nil))
            .modifier(CmsOptGlass(glass: glass))
            .modifier(CmsOptHover(over: hover))
    }
}

/// iOS's glass behind something, in its own shape.
private struct CmsOptGlass: ViewModifier {
    struct Kind { let corner: CGFloat?; let tint: Color?; let isPressed: Bool }
    let glass: Kind?

    func body(content: Content) -> some View {
        if let glass {
            if let corner = glass.corner {
                content.modifier(RipulGlassSurfaceModifier(shape: RoundedRectangle(cornerRadius: corner, style: .continuous), interactive: glass.isPressed, tint: glass.tint, liveGlass: true))
            } else {
                content.ripulGlassCapsule(interactive: glass.isPressed, tint: glass.tint)
            }
        } else { content }
    }
}

private struct CmsOptHover: ViewModifier {
    let over: ((Bool) -> Void)?

    func body(content: Content) -> some View {
        if let over { content.onHover(perform: over) } else { content }
    }
}

private struct CmsOptPadding: ViewModifier {
    let insets: EdgeInsets?
    func body(content: Content) -> some View {
        if let insets { content.padding(insets) } else { content }
    }
}

private struct CmsOptAspect: ViewModifier {
    let aspect: CGFloat?
    func body(content: Content) -> some View {
        if let aspect, aspect > 0 {
            Color.clear.aspectRatio(aspect, contentMode: .fit).overlay { content }
        } else {
            content
        }
    }
}

private struct CmsOptFixedFrame: ViewModifier {
    let width: CGFloat?
    let height: CGFloat?
    let alignment: Alignment
    func body(content: Content) -> some View {
        if width != nil || height != nil { content.frame(width: width, height: height, alignment: alignment) } else { content }
    }
}

private struct CmsOptFlexFrame: ViewModifier {
    let maxWidth: CGFloat?
    let minHeight: CGFloat?
    let maxHeight: CGFloat?
    let alignment: Alignment
    func body(content: Content) -> some View {
        if minHeight != nil || maxWidth != nil || maxHeight != nil {
            content.frame(maxWidth: maxWidth, minHeight: minHeight, maxHeight: maxHeight, alignment: alignment)
        } else {
            content
        }
    }
}

private struct CmsOptSurfaceBg: ViewModifier {
    let bgColor: Color?
    let runsTo: Color?
    let borderColor: Color?
    let borderWidth: CGFloat
    let cornerRadius: CGFloat
    let isCapsuleOrCircle: Bool
    let shadow: CmsCardShadow?
    let gradient: CmsPortalTheme?

    func body(content: Content) -> some View {
        if bgColor != nil || borderColor != nil {
            let fill = bgColor ?? .clear
            content.background {
                if shadow != nil || gradient != nil {
                    let shape = isCapsuleOrCircle ? AnyShape(Capsule(style: .circular)) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    if let gradient {
                        // scroll-ok: one behind a card that has it, whose size a gradient from corner to corner is worked out from
                        GeometryReader { shape.fill(gradient.gradient(across: $0.size)).cmsCardShadow(shadow) }
                    } else {
                        shape.fill(runsTo.map { AnyShapeStyle(CmsPortalTheme.fill(fill, to: $0)) } ?? AnyShapeStyle(fill)).cmsCardShadow(shadow)
                    }
                    if let borderColor, borderWidth > 0 { shape.stroke(borderColor, lineWidth: borderWidth) }
                } else if let runsTo {
                    let shape = isCapsuleOrCircle ? AnyShape(Capsule(style: .circular)) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    shape.fill(CmsPortalTheme.fill(fill, to: runsTo))
                    if let borderColor, borderWidth > 0 { shape.stroke(borderColor, lineWidth: borderWidth) }
                } else if isCapsuleOrCircle {
                    CmsCapsuleSurface(color: fill, borderColor: borderColor, borderWidth: borderWidth)
                } else {
                    CmsRoundedSurface(color: fill, cornerRadius: cornerRadius, borderColor: borderColor, borderWidth: borderWidth)
                }
            }
        } else {
            content
        }
    }
}

private struct CmsOptSurfaceOverlayBorder: ViewModifier {
    let borderColor: Color?
    let borderWidth: CGFloat
    let isDashed: Bool
    let cornerRadius: CGFloat
    let isCapsuleOrCircle: Bool
    let boxShape: AnyShape?

    func body(content: Content) -> some View {
        if let borderColor {
            if isDashed {
                content.overlay {
                    if isCapsuleOrCircle, let boxShape {
                        boxShape.stroke(borderColor, style: StrokeStyle(lineWidth: borderWidth, dash: [5, 4]))
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(borderColor, style: StrokeStyle(lineWidth: borderWidth, dash: [5, 4]))
                    }
                }
            } else {
                content.overlay {
                    if isCapsuleOrCircle {
                        CmsCapsuleSurface(color: .clear, borderColor: borderColor, borderWidth: borderWidth)
                            .allowsHitTesting(false)
                    } else {
                        CmsRoundedSurface(color: .clear, cornerRadius: cornerRadius, borderColor: borderColor, borderWidth: borderWidth)
                            .allowsHitTesting(false)
                    }
                }
            }
        } else {
            content
        }
    }
}

private struct CmsOptClip: ViewModifier {
    let shape: AnyShape?
    func body(content: Content) -> some View {
        if let shape { content.clipShape(shape) } else { content }
    }
}

// MARK: - Zero-hitch generic surfaces, grids, sparklines, and meters

extension CmsPrimitive {
    /// What a row with a least height of its own, which is a card's whole row, needs more of at each side once its parts are one under another:
    /// the most it has at any. That height was its room above and under, and its parts are taller than it by then.
    var roomWhenStacked: EdgeInsets {
        guard minHeight != nil, let own = padding else { return EdgeInsets() }
        let most = max(own.top, own.bottom, own.leading, own.trailing)
        return EdgeInsets(top: most - own.top, leading: most - own.leading, bottom: most - own.bottom, trailing: most - own.trailing)
    }
}

/// Isolated `@Environment(\.dynamicTypeSize)` reader used ONLY for rows with
/// `stackAtLargeText: true` so the ~250 plain primitives on Home never register
/// Dynamic Type graph subscriptions.
private struct CmsStackAtLargeTextRow: View {
    let spacing: CGFloat
    let room: EdgeInsets
    let verticalAlignment: VerticalAlignment
    let items: [CmsPrimitive]
    let theme: CmsPortalTheme
    let hostActions: Set<String>
    let hasCatchAllHostAction: Bool
    let hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    let standalone: CmsPrimitiveView.Standalone?
    let perform: (CmsCardAction, [String: CmsJSON]?) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Under one another, a child is no longer a column of the row: a width that was for its words at an ordinary size would
    /// break them ("3" over "1"). A picture keeps its own, and so does a button drawn as a box with nothing round its words.
    static func column(_ node: CmsPrimitive) -> CmsPrimitive {
        guard case .points = node.width, ["stack", "row", "text"].contains(node.kind) else { return node }
        let sides = (node.padding?.leading ?? 0) + (node.padding?.trailing ?? 0)
        if sides == 0, node.background != nil || node.border != nil { return node }
        var node = node
        node.width = .fit
        return node
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            CmsContentColumnLayout(stack: VStackLayout(alignment: .leading, spacing: spacing)) {
                CmsPrimitiveChildList(items: items.map(Self.column)) { child in
                    CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                }
            }
            .padding(room)
        } else {
            HStack(alignment: verticalAlignment, spacing: spacing) {
                CmsPrimitiveChildList(items: items) { child in
                    CmsPrimitiveView(node: child, theme: theme, hostActions: hostActions, hasCatchAllHostAction: hasCatchAllHostAction, hostSlots: hostSlots, standalone: standalone, perform: perform)
                        .layoutPriority(CmsPrimitiveDrawnBody.rowPriority(child))
                }
            }
        }
    }
}

/// Isolated `@Environment(\.accessibilityReduceMotion)` reader used ONLY for
/// rotated icons so plain primitives never register Reduce Motion subscriptions.
private struct CmsRotatableIcon<Glyph: View>: View {
    let glyph: Glyph
    let degrees: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        glyph
            .rotationEffect(.degrees(degrees))
            .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: degrees)
    }
}

/// Isolated `@Environment(\.accessibilityReduceMotion)` reader used ONLY for
/// animated SF Symbol icons (`pulse` | `breathe` | `rotate` | `variableColor`),
/// so plain icons never register Reduce Motion subscriptions.
private struct CmsAnimatedIcon<Glyph: View>: View {
    let glyph: Glyph
    let effect: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    var body: some View {
        let active = !reduceMotion
        switch effect {
        case "rotate":
            if #available(iOS 18.0, macOS 15.0, *) {
                glyph.symbolEffect(.rotate, options: .repeating.speed(0.55), isActive: active)
            } else {
                glyph.symbolEffect(.pulse, options: .repeating, isActive: active)
            }
        case "breathe":
            if #available(iOS 18.0, macOS 15.0, *) {
                glyph.symbolEffect(.breathe, options: .repeating, isActive: active)
            } else {
                glyph.symbolEffect(.pulse, options: .repeating, isActive: active)
            }
        case "variableColor":
            glyph.symbolEffect(.variableColor.iterative, options: .repeating, isActive: active)
        default:
            glyph.symbolEffect(.pulse, options: .repeating, isActive: active)
        }
    }
}

/// Non-clipping capsule/circle surface backed directly by `CALayer`
/// (`cornerRadius = min(width, height) / 2`), eliminating `ColorShapeLayer`
/// `CA::OGL::PathFiller` rasterization with zero GPU backing-store VRAM.
struct CmsCapsuleSurface: View {
    let color: Color
    var borderColor: Color? = nil
    var borderWidth: CGFloat = 0

    var body: some View {
        #if canImport(UIKit)
        CmsUIKitCapsuleSurface(color: color, borderColor: borderColor, borderWidth: borderWidth)
        #else
        Capsule()
            .fill(color)
            .overlay {
                if let borderColor, borderWidth > 0 {
                    Capsule().strokeBorder(borderColor, lineWidth: borderWidth)
                }
            }
        #endif
    }
}

#if canImport(UIKit)
private struct CmsUIKitCapsuleSurface: UIViewRepresentable {
    let color: Color
    let borderColor: Color?
    let borderWidth: CGFloat

    func makeUIView(context: Context) -> CapsuleSurfaceView {
        let view = CapsuleSurfaceView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        view.layer.cornerCurve = .circular
        view.layer.masksToBounds = false
        return view
    }

    func updateUIView(_ view: CapsuleSurfaceView, context: Context) {
        view.apply(color: UIColor(color), borderColor: borderColor.map { UIColor($0) }, borderWidth: borderWidth)
    }

    final class CapsuleSurfaceView: UIView {
        private var dynamicColor: UIColor = .clear
        private var dynamicBorderColor: UIColor?

        override init(frame: CGRect) {
            super.init(frame: frame)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.refreshColor()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let r = min(bounds.width, bounds.height) * 0.5
            if abs(layer.cornerRadius - r) > 0.01 {
                layer.cornerRadius = r
            }
        }

        func apply(color: UIColor, borderColor: UIColor?, borderWidth: CGFloat) {
            dynamicColor = color
            dynamicBorderColor = borderColor
            if layer.borderWidth != borderWidth { layer.borderWidth = borderWidth }
            refreshColor()
        }

        private func refreshColor() {
            layer.backgroundColor = dynamicColor.resolvedColor(with: traitCollection).cgColor
            layer.borderColor = dynamicBorderColor?.resolvedColor(with: traitCollection).cgColor
        }
    }
}
#endif


/// Cached non-lazy equal-column grid `Layout` (avoids `LazyVGrid` per-scroll
/// cell-creation and re-measurement hitches in vertical page scroll views).
struct CmsColumnsLayout: Layout {
    enum Mode: Equatable {
        case fixed(Int)
        case adaptive(minimum: CGFloat)

        func columns(width: CGFloat, spacing: CGFloat) -> Int {
            switch self {
            case .fixed(let n):
                return max(1, n)
            case .adaptive(let minimum):
                guard width.isFinite, width > 0, minimum > 0 else { return 1 }
                return max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
            }
        }
    }

    var mode: Mode
    var spacing: CGFloat
    var rowSpacing: CGFloat
    var fillsRowHeight: Bool = true

    struct Rows {
        var columns: Int
        var cellWidth: CGFloat
        var heights: [CGFloat]
        var rowSpacing: CGFloat
        var height: CGFloat { heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * rowSpacing }
    }

    struct Cache {
        var width: CGFloat = -1
        var count: Int = -1
        var rows: Rows?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.rows = nil
    }

    private func computeRows(width: CGFloat, subviews: Subviews, cache: inout Cache) -> Rows {
        if let cached = cache.rows, abs(cache.width - width) < 0.01, cache.count == subviews.count {
            return cached
        }
        let cols = mode.columns(width: width, spacing: spacing)
        let cellWidth = max(0, (width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        var heights: [CGFloat] = []
        var start = 0
        while start < subviews.count {
            let slice = subviews[start..<min(start + cols, subviews.count)]
            heights.append(slice.map { $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }.max() ?? 0)
            start += cols
        }
        let result = Rows(columns: cols, cellWidth: cellWidth, heights: heights, rowSpacing: rowSpacing)
        cache = Cache(width: width, count: subviews.count, rows: result)
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            let cols = mode.columns(width: .infinity, spacing: spacing)
            let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = widest * CGFloat(cols) + CGFloat(cols - 1) * spacing
        }
        return CGSize(width: width, height: computeRows(width: width, subviews: subviews, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let rows = computeRows(width: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for (rowIdx, height) in rows.heights.enumerated() {
            for col in 0..<rows.columns {
                let idx = rowIdx * rows.columns + col
                guard idx < subviews.count else { break }
                subviews[idx].place(
                    at: CGPoint(x: bounds.minX + CGFloat(col) * (rows.cellWidth + spacing), y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: rows.cellWidth, height: fillsRowHeight ? height : nil)
                )
            }
            y += height + rowSpacing
        }
    }
}

/// Pure two-layer `CALayer` capsule progress bar (zero `GeometryReader`, zero `PathFiller`).
struct CmsMeterView: View {
    let fraction: Double
    let tint: Color
    let track: Color

    var body: some View {
        #if canImport(UIKit)
        CmsUIKitMeterView(fraction: fraction, tint: tint, track: track)
        #else
        Canvas { ctx, size in
            let r = size.height / 2
            let clamped = max(0, min(1, fraction))
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: r), with: .color(track))
            if clamped > 0 {
                let w = max(min(size.width, size.height), size.width * clamped)
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: size.height), cornerRadius: r), with: .color(tint))
            }
        }
        #endif
    }
}

#if canImport(UIKit)
private struct CmsUIKitMeterView: UIViewRepresentable {
    let fraction: Double
    let tint: Color
    let track: Color

    func makeUIView(context: Context) -> BarView {
        let view = BarView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        return view
    }

    func updateUIView(_ view: BarView, context: Context) {
        view.apply(fraction: fraction, tint: UIColor(tint), track: UIColor(track))
    }

    final class BarView: UIView {
        private let fillLayer = CALayer()
        private var fraction: Double = 0
        private var dynamicTint: UIColor = .systemBlue // theme-exempt: overwritten by apply
        private var dynamicTrack: UIColor = .systemFill // theme-exempt: overwritten by apply

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerCurve = .continuous
            fillLayer.cornerCurve = .continuous
            layer.addSublayer(fillLayer)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.refreshColors()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(fraction: Double, tint: UIColor, track: UIColor) {
            self.fraction = max(0, min(1, fraction))
            self.dynamicTint = tint
            self.dynamicTrack = track
            refreshColors()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let h = bounds.height
            let r = h / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = r
            fillLayer.cornerRadius = r
            let fillW: CGFloat = fraction > 0 ? max(min(bounds.width, h), bounds.width * CGFloat(fraction)) : 0
            fillLayer.frame = CGRect(x: 0, y: 0, width: fillW, height: h)
            CATransaction.commit()
        }

        private func refreshColors() {
            layer.backgroundColor = dynamicTrack.resolvedColor(with: traitCollection).cgColor
            fillLayer.backgroundColor = dynamicTint.resolvedColor(with: traitCollection).cgColor
        }
    }
}
#endif

/// Pre-rendered bitmap sparkline on a single `CALayer`, avoiding per-frame path
/// rasterisation (`CA::OGL::PathFiller`) during scroll.
struct CmsSparklineView: View {
    let points: [CmsPrimitive.SparklinePoint?]
    let domainMin: Double?
    let domainMax: Double?
    let tint: Color
    let showDot: Bool

    var body: some View {
        #if canImport(UIKit)
        CmsUIKitSparklineView(points: points, domainMin: domainMin, domainMax: domainMax, tint: tint, showDot: showDot)
        #else
        Canvas { ctx, size in
            let finite = points.compactMap { $0 }
            guard !finite.isEmpty, size.width > 0, size.height > 0 else { return }
            let lo = domainMin ?? finite.map(\.y).min() ?? 0
            let hi = domainMax ?? finite.map(\.y).max() ?? 1
            let span = hi > lo ? hi - lo : 1
            let padY: CGFloat = 3
            let plotH = max(2, size.height - padY * 2)
            func pt(_ p: CmsPrimitive.SparklinePoint) -> CGPoint {
                let nx = max(0, min(1, p.x))
                let ny = max(0, min(1, (p.y - lo) / span))
                return CGPoint(x: CGFloat(nx) * size.width, y: padY + (1 - CGFloat(ny)) * plotH)
            }
            var segments: [[CGPoint]] = []
            var cur: [CGPoint] = []
            for p in points {
                if let p { cur.append(pt(p)) } else if !cur.isEmpty { segments.append(cur); cur = [] }
            }
            if !cur.isEmpty { segments.append(cur) }
            for seg in segments where seg.count >= 2 {
                var line = Path()
                line.move(to: seg[0])
                for p in seg.dropFirst() { line.addLine(to: p) }
                var area = line
                area.addLine(to: CGPoint(x: seg[seg.count - 1].x, y: size.height))
                area.addLine(to: CGPoint(x: seg[0].x, y: size.height))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.3), tint.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            if showDot, let last = finite.last {
                let c = pt(last)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(tint))
            }
        }
        #endif
    }
}

#if canImport(UIKit)
private struct CmsUIKitSparklineView: UIViewRepresentable {
    let points: [CmsPrimitive.SparklinePoint?]
    let domainMin: Double?
    let domainMax: Double?
    let tint: Color
    let showDot: Bool

    func makeUIView(context: Context) -> CanvasView {
        let view = CanvasView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        return view
    }

    func updateUIView(_ view: CanvasView, context: Context) {
        view.apply(points: points, domainMin: domainMin, domainMax: domainMax, tint: UIColor(tint), showDot: showDot)
    }

    final class CanvasView: UIView {
        private struct RenderKey: Equatable, Hashable, Sendable {
            let points: [CmsPrimitive.SparklinePoint?]
            let domainMin: Double?
            let domainMax: Double?
            let showDot: Bool
            let width: CGFloat
            let height: CGFloat
            let r: CGFloat
            let g: CGFloat
            let b: CGFloat
            let a: CGFloat
            let scale: CGFloat
        }

        private var points: [CmsPrimitive.SparklinePoint?] = []
        private var domainMin: Double?
        private var domainMax: Double?
        private var showDot = true
        private var dynamicTint: UIColor = .systemBlue // theme-exempt: overwritten immediately by apply
        private var renderedKey: RenderKey?

        private static let renderQueue = DispatchQueue(label: "io.ripul.cms.sparkline.render", qos: .userInitiated)
        @MainActor private static var imageCache: [RenderKey: CGImage] = [:]

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            layer.contentsGravity = .center
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.redrawIfNeeded()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(points: [CmsPrimitive.SparklinePoint?], domainMin: Double?, domainMax: Double?, tint: UIColor, showDot: Bool) {
            self.points = points
            self.domainMin = domainMin
            self.domainMax = domainMax
            self.dynamicTint = tint
            self.showDot = showDot
            redrawIfNeeded()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            redrawIfNeeded()
        }

        private func redrawIfNeeded() {
            let size = bounds.size
            guard !points.isEmpty, size.width > 0, size.height > 0 else { return }
            let scale = max(1, window?.screen.scale ?? traitCollection.displayScale)
            let resolved = dynamicTint.resolvedColor(with: traitCollection)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
            let key = RenderKey(points: points, domainMin: domainMin, domainMax: domainMax, showDot: showDot,
                                width: size.width, height: size.height, r: r, g: g, b: b, a: a, scale: scale)
            guard renderedKey != key else { return }
            renderedKey = key

            if let cached = Self.imageCache[key] {
                layer.contentsScale = scale
                layer.contents = cached
                return
            }

            Self.renderQueue.async { [weak self] in
                guard let cgImage = Self.renderCGImage(for: key) else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if Self.imageCache.count > 64 { Self.imageCache.removeAll(keepingCapacity: true) }
                        Self.imageCache[key] = cgImage
                        guard self.renderedKey == key else { return }
                        self.layer.contentsScale = key.scale
                        self.layer.contents = cgImage
                    }
                }
            }
        }

        nonisolated private static func renderCGImage(for key: RenderKey) -> CGImage? {
            let finite = key.points.compactMap { $0 }
            guard !finite.isEmpty else { return nil }
            let pxW = max(1, Int((key.width * key.scale).rounded(.up)))
            let pxH = max(1, Int((key.height * key.scale).rounded(.up)))
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let cg = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return nil }

            cg.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
            cg.translateBy(x: 0, y: CGFloat(pxH))
            cg.scaleBy(x: key.scale, y: -key.scale)

            let size = CGSize(width: key.width, height: key.height)
            let lo = key.domainMin ?? finite.map(\.y).min() ?? 0
            let hi = key.domainMax ?? finite.map(\.y).max() ?? 1
            let span = hi > lo ? hi - lo : 1
            let padY: CGFloat = 3
            let padX: CGFloat = 2.5
            let plotW = max(2, size.width - padX * 2)
            let plotH = max(2, size.height - padY * 2)
            func place(_ p: CmsPrimitive.SparklinePoint) -> CGPoint {
                let nx = max(0, min(1, p.x))
                let ny = max(0, min(1, (p.y - lo) / span))
                return CGPoint(x: padX + CGFloat(nx) * plotW, y: padY + (1 - CGFloat(ny)) * plotH)
            }

            var segments: [[CGPoint]] = []
            var cur: [CGPoint] = []
            for p in key.points {
                if let p { cur.append(place(p)) } else if !cur.isEmpty { segments.append(cur); cur = [] }
            }
            if !cur.isEmpty { segments.append(cur) }

            let topColor = CGColor(colorSpace: colorSpace, components: [key.r, key.g, key.b, key.a * 0.34])!
            let bottomColor = CGColor(colorSpace: colorSpace, components: [key.r, key.g, key.b, key.a * 0.02])!
            let strokeColor = CGColor(colorSpace: colorSpace, components: [key.r, key.g, key.b, key.a])!

            for seg in segments where seg.count >= 2 {
                let area = CGMutablePath()
                area.move(to: seg[0])
                for p in seg.dropFirst() { area.addLine(to: p) }
                area.addLine(to: CGPoint(x: seg[seg.count - 1].x, y: size.height))
                area.addLine(to: CGPoint(x: seg[0].x, y: size.height))
                area.closeSubpath()

                cg.saveGState()
                cg.addPath(area)
                cg.clip()
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: [topColor, bottomColor] as CFArray, locations: [0, 1]) {
                    cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
                }
                cg.restoreGState()

                let line = CGMutablePath()
                line.move(to: seg[0])
                for p in seg.dropFirst() { line.addLine(to: p) }
                cg.setStrokeColor(strokeColor)
                cg.setLineWidth(1.75)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.addPath(line)
                cg.strokePath()
            }

            if key.showDot, let last = finite.last {
                let c = place(last)
                cg.setFillColor(strokeColor)
                cg.fillEllipse(in: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5))
            }

            return cg.makeImage()
        }
    }
}

/// Zero-offscreen single-layer rounded image view for `data:image/...` and cached remote images.
/// Because the view has no sublayers, Core Animation composites its continuous corner radius
/// and top/center/bottom `contentsRect` cover crop in one GPU pass (`roundedClip = 0`).
struct CmsLeafDataImageView: UIViewRepresentable {
    let image: UIImage
    let fit: Bool
    let align: String
    let cornerRadius: CGFloat
    let isCircle: Bool

    func makeUIView(context: Context) -> CmsLeafDataImageUIView {
        let v = CmsLeafDataImageUIView()
        v.apply(image: image, fit: fit, align: align, cornerRadius: cornerRadius, isCircle: isCircle)
        return v
    }

    func updateUIView(_ uiView: CmsLeafDataImageUIView, context: Context) {
        uiView.apply(image: image, fit: fit, align: align, cornerRadius: cornerRadius, isCircle: isCircle)
    }

    final class CmsLeafDataImageUIView: UIView {
        private var currentImage: UIImage?
        private var fit = false
        private var align = "center"
        private var radius: CGFloat = 0
        private var isCircle = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            backgroundColor = .clear
            layer.cornerCurve = .continuous
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var intrinsicContentSize: CGSize {
            CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }

        func apply(image: UIImage, fit: Bool, align: String, cornerRadius: CGFloat, isCircle: Bool) {
            let imageChanged = currentImage !== image
            self.currentImage = image
            self.fit = fit
            self.align = align
            self.radius = cornerRadius
            self.isCircle = isCircle
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if imageChanged {
                layer.contents = image.cgImage
                layer.contentsScale = image.scale
            }
            updateGeometry()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateGeometry()
        }

        private func updateGeometry() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let bw = bounds.width
            let bh = bounds.height
            let effectiveRadius = isCircle
                ? min(bw, bh) * 0.5
                : CGFloat(CmsPrimitives.layerRadius(Double(radius), width: Double(bw), height: Double(bh)))
            layer.cornerRadius = effectiveRadius
            layer.masksToBounds = isCircle || effectiveRadius > 0 || !fit

            guard let image = currentImage else { return }
            if fit {
                layer.contentsGravity = .resizeAspect
                layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
                return
            }
            let iw = image.size.width
            let ih = image.size.height
            guard iw > 0, ih > 0, bw > 0, bh > 0 else {
                layer.contentsGravity = .resizeAspectFill
                layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
                return
            }
            let scale = max(bw / iw, bh / ih)
            let visW = min(1, bw / (iw * scale))
            let visH = min(1, bh / (ih * scale))
            let ox = (1 - visW) * 0.5
            let oy: CGFloat
            switch align {
            case "top": oy = 0
            case "bottom": oy = 1 - visH
            default: oy = (1 - visH) * 0.5
            }
            layer.contentsGravity = .resize
            layer.contentsRect = CGRect(x: ox, y: oy, width: visW, height: visH)
        }
    }
}
#endif

// MARK: - Generic Animated Disclosure Stack (`stack.expanded`)

/// Animatable vertical reveal layout for collapsible CMS `stack` nodes (`expanded: ...`).
/// Interpolates reported height smoothly between `0` and the child's natural height at
/// 120fps without `GeometryReader` or offscreen rounded-clip passes (the container uses a
/// plain rectangular scissor clip).
private struct CmsCollapseRevealLayout: Layout, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let clamped = max(0, min(1, progress))
        guard let child = subviews.first, clamped > 0.001 else {
            return CGSize(width: proposal.width ?? 0, height: 0)
        }
        let measured = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? measured.width, height: measured.height * clamped)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
    }
}

/// Hosts a collapsible CMS `stack` across `expanded: false <-> true` transitions.
/// Retains the previously rendered children during the closing spring animation even
/// when the host dataset empties child rows immediately on collapse, then drops them
/// on completion so collapsed disclosures hold zero child views at rest.
private struct CmsCollapsibleStackView<Content: View>: View {
    let expanded: Bool
    let children: [CmsPrimitive]
    @ViewBuilder let content: ([CmsPrimitive]) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealProgress: CGFloat
    @State private var renderedChildren: [CmsPrimitive]
    @State private var animationGeneration: Int = 0

    init(expanded: Bool, children: [CmsPrimitive], @ViewBuilder content: @escaping ([CmsPrimitive]) -> Content) {
        self.expanded = expanded
        self.children = children
        self.content = content
        _revealProgress = State(initialValue: expanded ? 1 : 0)
        _renderedChildren = State(initialValue: expanded ? children : [])
    }

    var body: some View {
        CmsCollapseRevealLayout(progress: revealProgress) {
            if !renderedChildren.isEmpty {
                content(renderedChildren)
                    .opacity(Double(max(0, min(1, revealProgress))))
            }
        }
        .clipped()
        .allowsHitTesting(expanded && revealProgress > 0.5)
        .accessibilityHidden(!expanded)
        .onChange(of: expanded) { _, isNowExpanded in
            animationGeneration += 1
            let gen = animationGeneration
            if isNowExpanded {
                renderedChildren = children
                if reduceMotion {
                    revealProgress = 1
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                        revealProgress = 1
                    }
                }
            } else {
                if reduceMotion || renderedChildren.isEmpty {
                    revealProgress = 0
                    renderedChildren = []
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.90)) {
                        revealProgress = 0
                    } completion: {
                        if animationGeneration == gen {
                            renderedChildren = []
                        }
                    }
                }
            }
        }
        .onChange(of: children) { _, next in
            if expanded {
                renderedChildren = next
            }
        }
    }
}

#if canImport(UIKit)
/// Exposes reliable `[.button, .notEnabled]` UIKit accessibility traits for disabled
/// primitive tap targets (works around SwiftUI losing `.notEnabled` inside `ScrollView` / `LazyVStack`).
private struct CmsDisabledButtonAccessibilityOverlay: UIViewRepresentable {
    let label: String
    let identifier: String?
    let value: String?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = true
        view.accessibilityTraits = [.button, .notEnabled]
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        view.isAccessibilityElement = true
        view.accessibilityTraits = [.button, .notEnabled]
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
        view.accessibilityValue = value
    }
}
#endif

private struct CmsSearchFieldPrimitiveView: View {
    let placeholder: String
    let value: String
    let identifier: String
    let onValueChange: (String) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool

    init(placeholder: String, value: String, identifier: String, onValueChange: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.value = value
        self.identifier = identifier
        self.onValueChange = onValueChange
        _draft = State(initialValue: value)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityHidden(true)
            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                #if os(iOS)
                .autocorrectionDisabled()
                #endif
                .focused($focused)
                .onSubmit { focused = false }
                .accessibilityIdentifier(identifier)
            if !draft.isEmpty {
                Button {
                    draft = ""
                    onValueChange("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityLabel("Clear search")
            }
        }
        .padding(10)
        .background(.ripul(.text).opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onChange(of: draft) { _, next in
            if next != value { onValueChange(next) }
        }
        .onChange(of: value) { _, next in
            if next != draft { draft = next }
        }
    }
}

private struct CmsDisclosurePrimitiveView<ChildView: View>: View {
    let title: String
    let openTitle: String?
    let fontSize: CGFloat
    let fontWeight: Font.Weight
    let relativeTo: Font.TextStyle
    let titleColor: Color
    let iconColor: Color
    let gap: CGFloat
    let theme: CmsPortalTheme
    let children: [CmsPrimitive]
    let accessibilityLabel: String?
    let renderChild: (CmsPrimitive) -> ChildView

    @State private var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        openTitle: String?,
        defaultOpen: Bool,
        fontSize: CGFloat,
        fontWeight: Font.Weight,
        relativeTo: Font.TextStyle,
        titleColor: Color,
        iconColor: Color,
        gap: CGFloat,
        theme: CmsPortalTheme,
        children: [CmsPrimitive],
        accessibilityLabel: String?,
        renderChild: @escaping (CmsPrimitive) -> ChildView
    ) {
        self.title = title
        self.openTitle = openTitle
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.relativeTo = relativeTo
        self.titleColor = titleColor
        self.iconColor = iconColor
        self.gap = gap
        self.theme = theme
        self.children = children
        self.accessibilityLabel = accessibilityLabel
        self.renderChild = renderChild
        _isOpen = State(initialValue: defaultOpen)
    }

    var body: some View {
        let heading = isOpen ? (openTitle ?? title) : title
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if reduceMotion {
                    isOpen.toggle()
                } else {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isOpen.toggle()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(heading)
                        .modifier(CmsScaledFont(theme: theme, size: fontSize, weight: fontWeight, relativeTo: relativeTo, monospaced: false))
                        .foregroundStyle(titleColor)
                    Image(systemName: "chevron.down.circle")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(iconColor)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel ?? heading)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")

            if isOpen && !children.isEmpty {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(children) { child in
                        renderChild(child)
                    }
                }
                .padding(.top, 10)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CmsSegmentedPrimitiveView: View {
    let value: String
    let options: [CmsPrimitive.SegmentedOption]
    let accent: Color
    let inactiveColor: Color
    let disabled: Bool
    let look: String?
    let theme: CmsPortalTheme
    /// What a test finds it by. Each of its options is that and its own value.
    let name: String?
    let height: CGFloat?
    let onSelect: (CmsPrimitive.SegmentedOption) -> Void

    @State private var localValue: String
    /// What was pressed a moment ago, and over what. It shows at once, until the page says what it has now.
    @State private var pressed: Pressed?
    private struct Pressed: Equatable { let value: String, over: String }

    init(
        value: String,
        options: [CmsPrimitive.SegmentedOption],
        accent: Color,
        inactiveColor: Color,
        disabled: Bool,
        look: String?,
        theme: CmsPortalTheme,
        name: String?,
        height: CGFloat?,
        onSelect: @escaping (CmsPrimitive.SegmentedOption) -> Void
    ) {
        self.value = value
        self.options = options
        self.accent = accent
        self.inactiveColor = inactiveColor
        self.disabled = disabled
        self.look = look
        self.name = name
        self.height = height
        self.theme = theme
        self.onSelect = onSelect
        _localValue = State(initialValue: value)
    }

    private var activeValue: String {
        options.contains(where: { $0.action != nil }) ? value : localValue
    }

    private func choose(_ option: CmsPrimitive.SegmentedOption) {
        guard !disabled, !option.disabled, option.value != activeValue else { return }
        if option.action != nil { onSelect(option) } else { localValue = option.value }
    }

    var body: some View {
        Group {
            switch look {
            case "track": raised
            case "glass": glass
            default: outlined
            }
        }
        .opacity(disabled ? 0.55 : 1)
        .onChange(of: value) { _, next in
            localValue = next
        }
    }

    private var raised: some View {
        CmsSegmentedTrack(
            theme: theme,
            options: options.map { .init(value: $0.value, label: $0.label, symbol: $0.sf, disabled: $0.disabled) },
            selection: Binding(get: { activeValue }, set: { next in options.first { $0.value == next }.map(choose) }),
            disabled: disabled, chosen: accent, other: inactiveColor, height: height
        )
    }

    private func identifier(of option: CmsPrimitive.SegmentedOption) -> String? { name.map { "\($0).\(option.value)" } }

    /// The app's own, for what stands over other things.
    ///
    /// Worked out from the page's value and never kept beside it: one of several versions of a row (`fits`) is made before
    /// it is shown and told of nothing meanwhile, so a value it kept would be the one there was when it was made.
    private var glass: some View {
        let named = options.filter { $0.hasLabel || $0.sf == nil }.count, acts = options.contains { $0.action != nil }
        let shown = !acts ? localValue : pressed.flatMap { $0.over == value ? $0.value : nil } ?? value
        return RipulGlassSegmentedControl(
            selection: Binding(get: { shown }, set: { next in
                guard !disabled, let option = options.first(where: { $0.value == next }), !option.disabled, next != shown else { return }
                if option.action != nil { pressed = Pressed(value: next, over: value); onSelect(option) } else { localValue = next }
            }),
            segments: options.map { .init(option: $0.value, title: $0.hasLabel || $0.sf == nil ? $0.label : nil, systemImage: $0.sf, accessibilityLabel: $0.label, accessibilityIdentifier: identifier(of: $0)) },
            denseLabels: named > 0 && named < options.count
        )
        // Not taken up by whoever was asked, it goes back.
        .task(id: pressed) {
            guard pressed != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            pressed = nil
        }
        // Their own names, whatever the whole of it is called.
        .accessibilityElement(children: .contain)
    }

    private var outlined: some View {
        CmsSegmentedOutline(
            theme: theme,
            options: options.map { .init(value: $0.value, label: $0.label, symbol: $0.sf, disabled: $0.disabled) },
            selection: Binding(get: { activeValue }, set: { next in options.first { $0.value == next }.map(choose) }),
            disabled: disabled, chosen: accent, other: inactiveColor
        )
    }
}
