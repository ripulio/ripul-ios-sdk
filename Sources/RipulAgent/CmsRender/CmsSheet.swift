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
            .background { if let layer { RipulPhoneSheetOpener(isPresented: $isPresented, layer: layer, isWhole: true, onDismiss: nil, inside: inside) } }
    }
}

private struct CmsCoverOfItem<Item: Identifiable, Inside: View>: ViewModifier {
    @Binding var item: Item?
    let inside: (Item) -> Inside
    @Environment(\.ripulPhoneLayer) private var layer

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: layer == nil ? $item : .constant(nil), content: inside)
            .background { if let layer { CmsSheetOfItemOnPhone(item: $item, layer: layer, isWhole: true, onDismiss: nil, inside: inside) } }
    }
}

private struct CmsSheetOfItemOnPhone<Item: Identifiable, Inside: View>: View {
    @Binding var item: Item?
    let layer: RipulPhoneLayer
    var isWhole = false
    let onDismiss: (() -> Void)?
    let inside: (Item) -> Inside
    /// What it was opened for, while it goes down.
    @State private var last: Item?

    var body: some View {
        RipulPhoneSheetOpener(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), layer: layer, isWhole: isWhole, onDismiss: onDismiss) {
            if let one = item ?? last { inside(one).id(one.id) }
        }
        .onChange(of: item?.id, initial: true) { if let item { last = item } }
    }
}
#endif
