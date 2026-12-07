import SwiftUI

/// Glass card background for sheet chrome — headers, content cards, chips.
///
/// iOS/macOS 26+ get the real glass effect; older systems fall back to
/// `.thinMaterial` with a hairline border and a soft shadow.
@available(iOS 15.0, macOS 13.0, *)
struct GlassCardModifier: ViewModifier {
    var isSelected: Bool = false

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
                .background(.clear)
                .ripulGlassEffect(.clear, in: .rect(cornerRadius: 14), site: "button")
                .tint(isSelected ? Color.ripul(system: .systemBlue).opacity(0.3) : nil)
        } else {
            content
                .background(
                    isSelected ? AnyShapeStyle(.blue.opacity(0.15)) : AnyShapeStyle(.thinMaterial),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.ripul(.text).opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.ripul(system: .black).opacity(0.06), radius: 4, y: 2)
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content
                .background(.clear)
                .ripulGlassEffect(.clear, in: .rect(cornerRadius: 14), site: "button")
                .tint(isSelected ? Color.ripul(system: .systemBlue).opacity(0.3) : nil)
        } else {
            content
                .background(
                    isSelected ? AnyShapeStyle(.blue.opacity(0.15)) : AnyShapeStyle(.thinMaterial),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.ripul(.text).opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.ripul(system: .black).opacity(0.06), radius: 4, y: 2)
        }
        #endif
    }
}

/// Interactive glass circle for close buttons and other round sheet controls.
@available(iOS 15.0, macOS 13.0, *)
struct InteractiveGlassCircleModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
                .background(.clear)
                .ripulGlassEffect(.clear.interactive(), in: .circle, site: "button")
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content
                .background(.clear)
                .ripulGlassEffect(.clear.interactive(), in: .circle, site: "button")
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
        }
        #endif
    }
}
