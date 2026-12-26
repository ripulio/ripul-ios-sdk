import SwiftUI

// Glass container components used by the session list. The app has its own
// copies of these (Shared/GlassComponents.swift) which stay until the M7 rewire;
// these are the SDK-owned versions the extracted session list compiles against.
// Names are chosen to not collide with the SDK's existing glass modifiers
// (GlassButton.swift / GlassMastheadView.swift).

// MARK: - Glass Section Panel

private struct CompactSectionActionsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Section headers can trade action labels and shortcut strips for one
    /// icon before reducing the space available to their identity.
    var compactSectionActions: Bool {
        get { self[CompactSectionActionsKey.self] }
        set { self[CompactSectionActionsKey.self] = newValue }
    }
}

/// Collapsible container with a header row (chevron, title, optional chip
/// beside the title, optional subtitle, optional trailing actions) and a
/// content slot.
/// On iOS 26+ renders with `.glassEffect`; on older versions uses
/// `.ultraThinMaterial` with a rounded rect. Works on all iOS versions
/// so call sites don't need `if #available` branching.
public struct GlassSectionPanel<Content: View, Trailing: View, TitleAccessory: View, CollapsedAccessory: View, CompactSubtitle: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isExpanded: Bool
    /// Right after the title: a small chip that belongs to it, such as a count
    /// of what is waiting that also filters the panel to those.
    let titleAccessory: TitleAccessory
    /// Replaces the collapsed subtitle when names and actions cannot share
    /// the header. Machine panels use their configured machine icons here.
    let compactSubtitle: CompactSubtitle
    let trailing: Trailing
    /// Shown only while COLLAPSED. It rides the header row's trailing edge,
    /// with labels becoming icons before the subtitle becomes compact, so a
    /// closed panel stays on one row. On the header row it is inside
    /// the header's tap target, but Button hit-testing takes the tap over the
    /// header's onTapGesture, so using it never toggles the panel.
    let collapsedAccessory: CollapsedAccessory
    let content: Content
    /// A panel that is the screen's whole point has nothing to collapse FOR:
    /// closing it leaves a header and an empty screen. Such a panel keeps the
    /// glass and loses the chevron and the tap.
    var collapsible: Bool = true
    var followsContainerTopCorners: Bool = false
    var followsContainerBottomCorners: Bool = false
    var headerBottomPadding: CGFloat = 10

    public init(
        title: String,
        subtitle: String? = nil,
        isExpanded: Binding<Bool>,
        collapsible: Bool = true,
        followsContainerTopCorners: Bool = false,
        followsContainerBottomCorners: Bool = false,
        headerBottomPadding: CGFloat = 10,
        @ViewBuilder titleAccessory: () -> TitleAccessory = { EmptyView() },
        @ViewBuilder compactSubtitle: () -> CompactSubtitle = { EmptyView() },
        @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder collapsedAccessory: () -> CollapsedAccessory = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self._isExpanded = isExpanded
        self.collapsible = collapsible
        self.followsContainerTopCorners = followsContainerTopCorners
        self.followsContainerBottomCorners = followsContainerBottomCorners
        self.headerBottomPadding = headerBottomPadding
        self.titleAccessory = titleAccessory()
        self.compactSubtitle = compactSubtitle()
        self.trailing = trailing()
        self.collapsedAccessory = collapsedAccessory()
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            if CollapsedAccessory.self == EmptyView.self {
                header(accessory: nil)
            } else {
                // The first view is chosen whenever it fits, open or closed, so
                // the header keeps one identity and the chevron still turns.
                ViewThatFits(in: .horizontal) {
                    header(accessory: showsCollapsedAccessory ? collapsedAccessory : nil)
                    header(accessory: showsCollapsedAccessory ? collapsedAccessory : nil, compactActions: true)
                    header(accessory: showsCollapsedAccessory ? collapsedAccessory : nil,
                           compactActions: true, showsCompactSubtitle: true)
                }
            }

            if isExpanded || !collapsible {
                VStack(spacing: 0) {
                    content
                }
                .padding(.bottom, 8)
            }
        }
        .modifier(GlassPanelBackground(
            followsContainerTopCorners: followsContainerTopCorners,
            followsContainerBottomCorners: followsContainerBottomCorners
        ))
    }

    private var showsCollapsedAccessory: Bool { !isExpanded && collapsible }

    /// How much of the subtitle the one-row header keeps beside the accessory:
    /// "Studio", or the start of a list of names. Any less and the subtitle is
    /// left out rather than shown as an ellipsis.
    private static var subtitleReserve: CGFloat { 48 }

    @ViewBuilder
    private func header(accessory: CollapsedAccessory?, compactActions: Bool = false,
                        showsCompactSubtitle: Bool = false) -> some View {
        let row = HStack(spacing: 8) {
            if collapsible {
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(.caption2, weight: .semibold)) // theme-mapping: unchanged, moved into header()
                    .foregroundStyle(.ripul(.textSecondary)) // theme-mapping: unchanged, moved into header()
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(.easeInOut(duration: 0.2), value: isExpanded)
            }
            if !title.isEmpty {
                Text(title)
                    .font(.ripul(.subheadline, weight: .semibold)) // theme-mapping: unchanged, moved into header()
                    .foregroundStyle(.ripul(.textSecondary)) // theme-mapping: unchanged, moved into header()
                    .textCase(.uppercase)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if TitleAccessory.self != EmptyView.self, subtitle == nil, !showsCompactSubtitle {
                // Let the title accessory use the full strip between the title and trailing
                // controls (e.g. native tag filter tabs)
                // without an extra Spacer gap stealing horizontal room.
                titleAccessory
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                titleAccessory
                if showsCompactSubtitle, !isExpanded {
                    compactSubtitle
                } else if let subtitle, !subtitle.isEmpty, !isExpanded {
                    let label = Text(subtitle)
                        .font(.ripul(.caption)) // theme-mapping: unchanged, moved into header()
                        .foregroundStyle(.ripul(.textTertiary)) // theme-mapping: unchanged, moved into header()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if CompactSubtitle.self != EmptyView.self {
                        // Keep complete names while they fit; the next candidate
                        // replaces them with icons instead of an ellipsis.
                        label.fixedSize(horizontal: true, vertical: false)
                    } else if accessory != nil {
                        // ViewThatFits measures this row at its ideal width, which
                        // counts the subtitle at no more than the reserve, so a long
                        // subtitle truncates beside the accessory instead of pushing
                        // it onto its own row. Laid out, the frame is the text's own
                        // width, or the room that is left.
                        label.frame(minWidth: 0, idealWidth: Self.subtitleReserve, alignment: .leading)
                    } else {
                        label
                    }
                }
                Spacer(minLength: 8)
            }
            trailing
            if let accessory {
                if compactActions {
                    accessory.environment(\.compactSectionActions, true)
                } else {
                    accessory
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, headerBottomPadding)

        if collapsible {
            row
                .contentShape(Rectangle())
                .onTapGesture {
                    #if os(iOS)
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    #endif
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                }
        } else {
            // Keep tap-to-dismiss on the empty background only so native UIControls
            // (such as segmented tag tabs) inside `titleAccessory` receive taps and
            // thumb drags without an ancestor SwiftUI tap gesture competing with them.
            row.background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        #if os(iOS)
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        #endif
                    }
            }
        }
    }
}

// MARK: - Glass Search Field

#if os(iOS)
#endif

// MARK: - Glass Select Button

// MARK: - Background modifiers

// MARK: - Glass List Section (ported from native Shared/GlassComponents.swift for M8)

/// Expandable glass panel hosting a List of rows — used by the metadata
/// panel's Files/Deployments/Participants sections.
public struct GlassListSection<Data: RandomAccessCollection, ID: Hashable, RowContent: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isExpanded: Bool
    let data: Data
    let id: KeyPath<Data.Element, ID>
    var searchPlaceholder: String? = nil
    var searchText: Binding<String>? = nil
    var scrollable: Bool = false
    var maxVisibleItems: Int? = nil
    var onRefresh: (() async -> Void)? = nil
    /// Supplying this turns on drag-to-reorder. Offsets are into `data` as
    /// given, so a caller that filters or searches its collection must either
    /// pass `nil` while a query is active or map the offsets back itself.
    var onMove: ((IndexSet, Int) -> Void)? = nil
    /// Per-row veto for reordering — rows answering `true` won't lift. Lets a
    /// partly-reorderable list (a pinned prefix followed by a read-only tail)
    /// refuse the drag up front rather than animating it and snapping back.
    var moveDisabled: ((Data.Element) -> Bool)? = nil
    /// A row's swipe actions (`GlassSwipeSet`, the vocabulary every shared list takes).
    var swipeActions: ((Data.Element) -> GlassSwipeSet)? = nil
    let trailing: Trailing
    let rowContent: (Data.Element) -> RowContent

    /// Approximate height per row (content padding + divider).
    private let rowHeight: CGFloat = 44

    public init(
        title: String,
        subtitle: String? = nil,
        isExpanded: Binding<Bool>,
        data: Data,
        id: KeyPath<Data.Element, ID>,
        searchPlaceholder: String? = nil,
        searchText: Binding<String>? = nil,
        scrollable: Bool = false,
        maxVisibleItems: Int? = nil,
        onRefresh: (() async -> Void)? = nil,
        onMove: ((IndexSet, Int) -> Void)? = nil,
        moveDisabled: ((Data.Element) -> Bool)? = nil,
        swipeActions: ((Data.Element) -> GlassSwipeSet)? = nil,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder row: @escaping (Data.Element) -> RowContent
    ) {
        self.swipeActions = swipeActions
        self.title = title
        self.subtitle = subtitle
        self._isExpanded = isExpanded
        self.data = data
        self.id = id
        self.searchPlaceholder = searchPlaceholder
        self.searchText = searchText
        self.scrollable = scrollable
        self.maxVisibleItems = maxVisibleItems
        self.onRefresh = onRefresh
        self.onMove = onMove
        self.moveDisabled = moveDisabled
        self.trailing = trailing()
        self.rowContent = row
    }

    private var needsScroll: Bool {
        if let max = maxVisibleItems, data.count > max { return true }
        return scrollable
    }

    public var body: some View {
        let panel = GlassSectionPanel(title: title, subtitle: subtitle ?? "\(data.count)", isExpanded: $isExpanded, trailing: { trailing }) {
            if let searchText, let placeholder = searchPlaceholder {
                GlassSearchField(placeholder, text: searchText)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }

            let items = Array(data)
            let list = List {
                // `onMove` is attached unconditionally so the ForEach keeps one
                // concrete type (wrapping it in _ConditionalContent stops List
                // recognising it as reorderable). Sections that didn't ask for
                // reordering disable every row instead, which is inert.
                ForEach(items, id: id) { item in
                    rowContent(item)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.visible)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 44 }
                        .listRowBackground(Color.clear)
                        .moveDisabled(onMove == nil || moveDisabled?(item) == true)
                        .glassSwipeActions(swipeActions?(item) ?? .none)
                }
                .onMove { offsets, destination in onMove?(offsets, destination) }
            }
            .ripulThemedList(.customChrome)
            .environment(\.defaultMinListRowHeight, 0)

            if needsScroll {
                if let max = maxVisibleItems {
                    if let onRefresh {
                        list.frame(height: CGFloat(min(data.count, max)) * rowHeight)
                            .refreshable { await onRefresh() }
                    } else {
                        list.frame(height: CGFloat(min(data.count, max)) * rowHeight)
                    }
                } else {
                    if let onRefresh {
                        list.refreshable { await onRefresh() }
                    } else {
                        list
                    }
                }
            } else {
                list.frame(height: CGFloat(items.count) * rowHeight)
            }
        }

        if scrollable {
            panel.frame(maxHeight: .infinity, alignment: .top)
        } else {
            panel
        }
    }
}

// Convenience for Identifiable data (no explicit id: needed)
public extension GlassListSection where ID == Data.Element.ID, Data.Element: Identifiable {
    public init(
        title: String,
        subtitle: String? = nil,
        isExpanded: Binding<Bool>,
        data: Data,
        searchPlaceholder: String? = nil,
        searchText: Binding<String>? = nil,
        scrollable: Bool = false,
        maxVisibleItems: Int? = nil,
        onRefresh: (() async -> Void)? = nil,
        onMove: ((IndexSet, Int) -> Void)? = nil,
        moveDisabled: ((Data.Element) -> Bool)? = nil,
        swipeActions: ((Data.Element) -> GlassSwipeSet)? = nil,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder row: @escaping (Data.Element) -> RowContent
    ) {
        self.init(title: title, subtitle: subtitle, isExpanded: isExpanded, data: data, id: \.id, searchPlaceholder: searchPlaceholder, searchText: searchText, scrollable: scrollable, maxVisibleItems: maxVisibleItems, onRefresh: onRefresh, onMove: onMove, moveDisabled: moveDisabled, swipeActions: swipeActions, trailing: trailing, row: row)
    }
}

// MARK: - File Type Icons (ported from native Shared/GlassComponents.swift for M8)

/// Shared SF Symbol name and colour for file extensions, used in FilesScreen and CommitsScreen.
public enum FileTypeIcon {
    public static func icon(for path: String) -> String {
        let ext = pathExtension(path)
        switch ext {
        case "swift": return "swift"
        case "js", "ts", "jsx", "tsx": return "chevron.left.forwardslash.chevron.right"
        case "py": return "text.word.spacing"
        case "json", "yaml", "yml", "toml": return "doc.text"
        case "md", "txt", "rtf": return "doc.plaintext"
        case "png", "jpg", "jpeg", "gif", "svg", "webp": return "photo"
        case "css", "scss", "less": return "paintbrush"
        case "html": return "globe"
        case "sh", "bash", "zsh": return "terminal"
        default: return "doc"
        }
    }

    public static func color(for path: String) -> Color {
        let ext = pathExtension(path)
        switch ext {
        case "swift": return .orange  // theme-exempt: a file type's colour is data
        case "js", "jsx": return .yellow  // theme-exempt: a file type's colour is data
        case "ts", "tsx": return .blue  // theme-exempt: a file type's colour is data
        case "py": return .green  // theme-exempt: a file type's colour is data
        case "json": return .yellow  // theme-exempt: a file type's colour is data
        case "yaml", "yml", "toml": return .purple  // theme-exempt: a file type's colour is data
        case "md", "txt", "rtf": return .gray  // theme-exempt: a file type's colour is data
        case "png", "jpg", "jpeg", "gif", "svg", "webp": return .pink  // theme-exempt: a file type's colour is data
        case "css", "scss", "less": return .cyan  // theme-exempt: a file type's colour is data
        case "html": return .orange  // theme-exempt: a file type's colour is data
        case "sh", "bash", "zsh": return .green  // theme-exempt: a file type's colour is data
        default: return .secondary  // theme-exempt: a file type's colour is data
        }
    }

    private static func pathExtension(_ path: String) -> String {
        URL(fileURLWithPath: path).pathExtension.lowercased()
    }
}

// MARK: - Content on a panel whose glass is behind it
