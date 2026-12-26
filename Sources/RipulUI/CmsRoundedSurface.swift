import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Non-clipping continuous rounded surface backed directly by `CALayer`, avoiding
/// Core Animation offscreen `roundedClip`, `CA::OGL::PathFiller`, and SwiftUI
/// `ImageLayer` backing-store VRAM allocations.
package struct CmsRoundedSurface: View {
    package let color: Color
    package let cornerRadius: CGFloat
    var borderColor: Color? = nil
    var borderWidth: CGFloat = 0

    package var body: some View {
        #if canImport(UIKit)
        if cornerRadius <= 0 && (borderColor == nil || borderWidth <= 0) {
            color
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            CmsUIKitRoundedSurface(color: color, cornerRadius: cornerRadius, borderColor: borderColor, borderWidth: borderWidth)
        }
        #else
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color)
            .overlay {
                if let borderColor, borderWidth > 0 {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                }
            }
        #endif
    }

    package init(color: Color, cornerRadius: CGFloat, borderColor: Color? = nil, borderWidth: CGFloat = 0) {
        self.color = color
        self.cornerRadius = cornerRadius
        self.borderColor = borderColor
        self.borderWidth = borderWidth
    }
}

#if canImport(UIKit)
private struct CmsUIKitRoundedSurface: UIViewRepresentable {
    let color: Color
    let cornerRadius: CGFloat
    let borderColor: Color?
    let borderWidth: CGFloat

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        view.layer.cornerCurve = .continuous
        view.layer.masksToBounds = false
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.apply(color: UIColor(color), cornerRadius: cornerRadius,
                   borderColor: borderColor.map { UIColor($0) }, borderWidth: borderWidth)
    }

    final class SurfaceView: UIView {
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

        func apply(color: UIColor, cornerRadius: CGFloat, borderColor: UIColor?, borderWidth: CGFloat) {
            dynamicColor = color
            dynamicBorderColor = borderColor
            if layer.cornerRadius != cornerRadius { layer.cornerRadius = cornerRadius }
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
