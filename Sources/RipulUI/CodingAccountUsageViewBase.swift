import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if canImport(UIKit)
/// CALayer-backed capsule fill that avoids `ColorShapeLayer` path rasterisation
/// and SwiftUI `ImageLayer` backing-store VRAM allocations.
package struct CapsulePillSurface: UIViewRepresentable {
    package let color: Color

    package func makeUIView(context: Context) -> PillView {
        let view = PillView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.insetsLayoutMarginsFromSafeArea = false
        return view
    }

    package func updateUIView(_ view: PillView, context: Context) {
        view.apply(color: UIColor(color))
    }

    package final class PillView: UIView {
        private var dynamicColor: UIColor = .clear

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerCurve = .continuous
            layer.masksToBounds = false
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.refreshColor()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func apply(color: UIColor) {
            dynamicColor = color
            refreshColor()
        }

        package override func layoutSubviews() {
            super.layoutSubviews()
            let radius = bounds.height / 2
            if layer.cornerRadius != radius { layer.cornerRadius = radius }
        }

        private func refreshColor() {
            layer.backgroundColor = dynamicColor.resolvedColor(with: traitCollection).cgColor
        }
    }

    package init(color: Color) {
        self.color = color
    }
}
#endif
