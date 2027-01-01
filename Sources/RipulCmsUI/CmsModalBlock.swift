import SwiftUI

/// Native twin of `modal` (ModalBlock.tsx) — a selection-driven container:
/// it opens when the watched query has a selected row and dismissing it
/// (any route) CLEARS that selection, so visibility is pure shared-selection
/// state. Children render inside with the full shared runtime, so an
/// embedded fieldGrid/detailHeader binds to the same row for free.
///
/// Presentation by platform idiom, not the web's variant names:
///  - `dialog` and `drawer(bottom)` → a native SHEET with medium/large
///    detents (the iOS record-detail surface; `maxWidth` is the sheet's own
///    business per platform).
///  - `drawer(left/right)` → the page-level drawer overlay (same spring,
///    scrim, drag-dismiss as the sidebars), authored `drawerWidth` capped
///    to the viewport, title + close header.
///  - `drawerNonModal`/`push` (the docked resizable desktop side panel)
///    degrades to the modal drawer at phone width.
/// `backdropCloses: false` disables interactive dismissal (sheet swipe /
/// scrim tap still shows the explicit close).
struct CmsModalBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @State private var sheetPresented = false

    private var watchSlug: String { block.props.string("watchQuerySlug") ?? "" }
    private var openKey: String { CmsCardAction.modalOpenKey(block.slug ?? "") }
    private var activeRow: [String: CmsJSON]? {
        if !watchSlug.isEmpty, let row = runtime.selections[watchSlug]?.first { return row }
        if !openKey.isEmpty, let row = runtime.selections[openKey]?.first { return row }
        return nil
    }
    private var hasSelection: Bool { activeRow != nil }
    private var title: String {
        let raw = block.props.string("title") ?? "Edit record"
        guard raw.contains("{"), let row = activeRow else { return raw }
        let filled = (CmsListRowLayout.fill(raw, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return filled.isEmpty ? raw : filled
    }
    private var backdropCloses: Bool { block.props.bool("backdropCloses") ?? true }
    private var children: CmsPageBlocks {
        block.children ?? .list(items: [], frame: nil)
    }
    /// Sheet for dialog + bottom drawer; overlay drawer for left/right.
    private var usesSheet: Bool {
        let variant = block.props.string("variant") ?? "dialog"
        return variant != "drawer" || (block.props.string("drawerAnchor") ?? "right") == "bottom"
    }

    var body: some View {
        // In-flow but invisible — the block IS its presentation.
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                runtime.registerWatchedSelectionQuery(watchSlug)
                sync(hasSelection)
            }
            .onDisappear {
                runtime.unregisterWatchedSelectionQuery(watchSlug)
            }
            .onChange(of: hasSelection) { has in sync(has) }
            .cmsSheet(isPresented: $sheetPresented, onDismiss: clearSelection) {
                sheetBody
            }
    }

    private func sync(_ has: Bool) {
        guard !watchSlug.isEmpty || !openKey.isEmpty else { return }
        if usesSheet {
            if sheetPresented != has { sheetPresented = has }
        } else if has {
            guard runtime.openDrawer == nil else { return }
            let edge: CmsRuntime.DrawerRequest.Edge =
                (block.props.string("drawerAnchor") ?? "right") == "left" ? .leading : .trailing
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                runtime.openDrawer = .init(
                    edge: edge,
                    slot: children,
                    title: title,
                    width: block.props.double("drawerWidth").map { CGFloat($0) } ?? 440,
                    onDismiss: clearSelection
                )
            }
        } else if runtime.openDrawer?.slot == children {
            // Selection cleared elsewhere (e.g. a detailHeader back) — take
            // our drawer down without re-firing the dismiss hook's clear.
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                runtime.openDrawer = nil
            }
        }
    }

    private func clearSelection() {
        if !watchSlug.isEmpty, !(runtime.selections[watchSlug] ?? []).isEmpty {
            runtime.setSelectedRows(watchSlug, rows: [])
        }
        if !openKey.isEmpty, !(runtime.selections[openKey] ?? []).isEmpty {
            runtime.setSelectedRows(openKey, rows: [])
        }
    }

    private var sheetBody: some View {
        CmsModalSheet(title: title, children: children, backdropCloses: backdropCloses) {
            sheetPresented = false
            clearSelection()
        }
        .environmentObject(runtime)
    }
}

/// How tall a modal's sheet stands: as tall as what is in it where that is less than half the screen, and otherwise half of it, pulled up for the rest.
enum CmsModalHeight {
    static func detents(content: CGFloat, screen: CGFloat) -> Set<PresentationDetent> {
        content > 0 && content < (screen * 0.5).rounded(.down) ? [.height(content.rounded(.up))] : [.medium, .large]
    }
}

/// A modal as a sheet.
private struct CmsModalSheet: View {
    let title: String
    let children: CmsPageBlocks
    let backdropCloses: Bool
    let close: () -> Void
    @EnvironmentObject var runtime: CmsRuntime

    var body: some View {
        CmsTitledSheet(title: title, theme: runtime.theme, fills: CmsDrawerOverlay.containsFill(children), close: close) {
            CmsBlockContainerView(container: children)
        }
        .cmsInteractiveDismissDisabled(!backdropCloses)
    }
}

/// What comes up over a page on a sheet: a title and a cross over it, and as tall as what is in it (`CmsModalHeight`). With no title the cross stands over
/// the corner of that, and takes no row of its own. One that `fills` is as tall as the sheet it is given.
struct CmsTitledSheet<Inside: View>: View {
    let title: String
    let theme: CmsPortalTheme
    var fills = false
    let close: () -> Void
    @ViewBuilder let inside: () -> Inside
    @Environment(\.cmsViewportHeight) private var screen
    @State private var header: CGFloat = 0
    @State private var content: CGFloat = 0

    private var isUntitled: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if !isUntitled {
                HStack {
                    Text(title)
                        .font(theme.font(.headline, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    cross
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(theme.paper)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { header = $0 + 1 } // and the line under it
                Divider()
            }
            if fills {
                inside()
                    .padding(16)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    inside()
                        .padding(16)
                        .padding(.top, isUntitled ? 8 : 0)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { content = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isUntitled { cross.padding(.horizontal, 16).padding(.vertical, 12) }
        }
        .background(theme.background.ignoresSafeArea())
        .ripulSheet(.page, detents: fills || content == 0 ? [.medium, .large] : CmsModalHeight.detents(content: header + content, screen: screen))
        .presentationDragIndicator(.visible) // iOS leaves it out of a sheet with one height
    }

    private var cross: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.textSecondary)
                .padding(8)
                .background(Circle().fill(theme.surfaceMuted))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}
