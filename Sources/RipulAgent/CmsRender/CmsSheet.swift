import SwiftUI

extension View {
    /// A sheet a site opens: `ripulSheet`, and on a phone in Sites the same one drawn on that phone. Such a phone is a view in
    /// an app, and iOS would bring its sheet up over the whole of the real screen.
    func cmsSheet<Inside: View>(isPresented: Binding<Bool>, size: RipulSheetSize = .page, onDismiss: (() -> Void)? = nil,
                                @ViewBuilder content: @escaping () -> Inside) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(CmsSheet(isPresented: isPresented, size: size, onDismiss: onDismiss, inside: content))
        #else
        ripulSheet(isPresented: isPresented, size: size, onDismiss: onDismiss, content: content)
        #endif
    }

    func cmsSheet<Item: Identifiable, Inside: View>(item: Binding<Item?>, size: RipulSheetSize = .page, onDismiss: (() -> Void)? = nil,
                                                    @ViewBuilder content: @escaping (Item) -> Inside) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(CmsSheetOfItem(item: item, size: size, onDismiss: onDismiss, inside: content))
        #else
        ripulSheet(item: item, size: size, onDismiss: onDismiss, content: content)
        #endif
    }

    #if os(iOS)
    /// A page a site opens over the whole screen: iOS's cover, and on a phone in Sites the whole of that phone.
    func cmsCover<Inside: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Inside) -> some View {
        #if targetEnvironment(macCatalyst)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        modifier(CmsCover(isPresented: isPresented, inside: content))
        #endif
    }

    func cmsCover<Item: Identifiable, Inside: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Inside) -> some View {
        #if targetEnvironment(macCatalyst)
        fullScreenCover(item: item, content: content)
        #else
        modifier(CmsCoverOfItem(item: item, inside: content))
        #endif
    }
    #endif

    /// A pop-over a site opens, and one on a phone too: iOS's, and on a phone in Sites one drawn there, beside what opened it.
    func cmsPopover<Inside: View>(isPresented: Binding<Bool>, arrowEdge: Edge? = nil, @ViewBuilder content: @escaping () -> Inside) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(CmsPopover(isPresented: isPresented, arrowEdge: arrowEdge, inside: content))
        #else
        popover(isPresented: isPresented, arrowEdge: arrowEdge) { content().presentationCompactAdaptation(.popover) }
        #endif
    }

    func cmsPopover<Item: Identifiable, Inside: View>(item: Binding<Item?>, arrowEdge: Edge? = nil, @ViewBuilder content: @escaping (Item) -> Inside) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(CmsPopoverOfItem(item: item, arrowEdge: arrowEdge, inside: content))
        #else
        popover(item: item, arrowEdge: arrowEdge) { content($0).presentationCompactAdaptation(.popover) }
        #endif
    }

    /// One beside a part of what opens it: `rect`, in that view's own points.
    func cmsPopover<Item: Identifiable, Inside: View>(item: Binding<Item?>, from rect: CGRect, @ViewBuilder content: @escaping (Item) -> Inside) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        modifier(CmsPopoverFromPart(item: item, rect: rect, inside: content))
        #else
        popover(item: item, attachmentAnchor: .rect(.rect(rect)), content: content)
        #endif
    }

    /// `presentationDetents`, which a sheet drawn on a phone in Sites hears too.
    func cmsSheetHeights(_ heights: Set<PresentationDetent>) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        presentationDetents(heights).preference(key: RipulPhoneSheetAsks.self, value: .init(detents: heights))
        #else
        presentationDetents(heights)
        #endif
    }

    /// `interactiveDismissDisabled`, which a sheet drawn on a phone in Sites hears too.
    func cmsInteractiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        interactiveDismissDisabled(isDisabled).preference(key: RipulPhoneSheetAsks.self, value: .init(isHeld: isDisabled))
        #else
        interactiveDismissDisabled(isDisabled)
        #endif
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// iOS's sheet, with nothing around what opens it. What a phone in Sites has in its place stands behind that, and in an app of
/// its own there is nothing there.
private struct CmsSheet<Inside: View>: ViewModifier {
    @Binding var isPresented: Bool
    let size: RipulSheetSize
    let onDismiss: (() -> Void)?
    let inside: () -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .ripulSheet(isPresented: layer == nil ? $isPresented : .constant(false), size: size, onDismiss: onDismiss, content: inside)
            .background {
                if let layer { RipulPhoneSheetOpener(isPresented: $isPresented, layer: layer, onDismiss: onDismiss) { inside().ripulSheet(size).ripulThemeRoot() } }
            }
    }
}

private struct CmsSheetOfItem<Item: Identifiable, Inside: View>: ViewModifier {
    @Binding var item: Item?
    let size: RipulSheetSize
    let onDismiss: (() -> Void)?
    let inside: (Item) -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .ripulSheet(item: layer == nil ? $item : .constant(nil), size: size, onDismiss: onDismiss, content: inside)
            .background { if let layer { CmsSheetOfItemOnPhone(item: $item, layer: layer, onDismiss: onDismiss) { inside($0).ripulSheet(size).ripulThemeRoot() } } }
    }
}

private struct CmsCover<Inside: View>: ViewModifier {
    @Binding var isPresented: Bool
    let inside: () -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: layer == nil ? $isPresented : .constant(false), content: inside)
            .background { if let layer { RipulPhoneSheetOpener(isPresented: $isPresented, layer: layer, stance: .whole, onDismiss: nil, inside: inside) } }
    }
}

private struct CmsCoverOfItem<Item: Identifiable, Inside: View>: ViewModifier {
    @Binding var item: Item?
    let inside: (Item) -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: layer == nil ? $item : .constant(nil), content: inside)
            .background { if let layer { CmsSheetOfItemOnPhone(item: $item, layer: layer, stance: .whole, onDismiss: nil, inside: inside) } }
    }
}

private struct CmsPopover<Inside: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge?
    let inside: () -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .popover(isPresented: layer == nil ? $isPresented : .constant(false), arrowEdge: arrowEdge) { inside().presentationCompactAdaptation(.popover) }
            .background { if let layer { CmsPopoverOnPhone(isPresented: $isPresented, layer: layer, arrowEdge: arrowEdge, inside: inside) } }
    }
}

private struct CmsPopoverOfItem<Item: Identifiable, Inside: View>: ViewModifier {
    @Binding var item: Item?
    let arrowEdge: Edge?
    let inside: (Item) -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .popover(item: layer == nil ? $item : .constant(nil), arrowEdge: arrowEdge) { inside($0).presentationCompactAdaptation(.popover) }
            .background {
                if let layer {
                    CmsPopoverOnPhone(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), layer: layer, arrowEdge: arrowEdge) {
                        if let item { inside(item).id(item.id) }
                    }
                }
            }
    }
}

private struct CmsPopoverFromPart<Item: Identifiable, Inside: View>: ViewModifier {
    @Binding var item: Item?
    let rect: CGRect
    let inside: (Item) -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .popover(item: layer == nil ? $item : .constant(nil), attachmentAnchor: .rect(.rect(rect)), content: inside)
            .background(alignment: .topLeading) {
                if let layer {
                    CmsPopoverOnPhone(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), layer: layer) {
                        if let item { inside(item).id(item.id) }
                    }
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                }
            }
    }
}

/// A pop-over on a phone in Sites. It stands behind what opens it, and so knows where that is.
struct CmsPopoverOnPhone<Inside: View>: View {
    @Binding var isPresented: Bool
    let layer: RipulPhoneLayer
    /// Where its arrow comes out of it, as SwiftUI is told. Nil leaves the side to it.
    var arrowEdge: Edge?
    /// As a sheet, where there is no room for all of it over or under what opens it.
    var orSheet = false
    var onClose: (() -> Void)?
    @ViewBuilder let inside: () -> Inside
    @State private var place = CmsWindowFrameReader()

    private var sides: [RipulPhoneStand.Side] {
        switch arrowEdge {
        case .top: [.below]
        case .bottom: [.above]
        case .leading: [.after]
        case .trailing: [.before]
        case nil: orSheet ? [.below, .above] : RipulPhoneStand.Side.allCases
        }
    }

    var body: some View {
        CmsWindowFrameProbe(reader: place)
            .background { RipulPhoneSheetOpener(isPresented: $isPresented, layer: layer, stance: .popover({ [place] in place.frame }, sides: sides, orSheet: orSheet), onDismiss: onClose) { RipulPhonePopover { inside() } } }
    }
}

private struct CmsSheetOfItemOnPhone<Item: Identifiable, Inside: View>: View {
    @Binding var item: Item?
    let layer: RipulPhoneLayer
    var stance = RipulPhoneStance.sheet
    let onDismiss: (() -> Void)?
    let inside: (Item) -> Inside
    /// What it was opened for, while it goes down.
    @State private var last: Item?

    var body: some View {
        RipulPhoneSheetOpener(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), layer: layer, stance: stance, onDismiss: onDismiss) {
            if let one = item ?? last { inside(one).id(one.id) }
        }
        .onChange(of: item?.id, initial: true) { if let item { last = item } }
    }
}
#endif
