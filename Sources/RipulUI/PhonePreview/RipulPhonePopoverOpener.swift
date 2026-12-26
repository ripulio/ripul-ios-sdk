#if os(iOS)
import SwiftUI
import UIKit

/// A view's frame on its screen, in points, read when it is needed: in its window, or on its phone when it is on one in Sites.
package final class CmsWindowFrameReader {
    package init() {}
    package weak var view: UIView?

    package var frame: CGRect? {
        guard let view, view.window != nil else { return nil }
        return view.convert(view.bounds, to: RipulPhoneGlass.holding(view))
    }

    package var isOnGlass: Bool { view.flatMap(RipulPhoneGlass.holding) != nil }
}

/// An empty UIKit view behind a SwiftUI view, for `CmsWindowFrameReader`.
package struct CmsWindowFrameProbe: UIViewRepresentable {
    package let reader: CmsWindowFrameReader
    package init(reader: CmsWindowFrameReader) { self.reader = reader }

    package func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        reader.view = view
        return view
    }

    package func updateUIView(_ view: UIView, context: Context) { reader.view = view }
}

#if !targetEnvironment(macCatalyst)
/// A pop-over on a phone in Sites. It stands behind what opens it, and so knows where that is.
package struct CmsPopoverOnPhone<Inside: View>: View {
    @Binding package var isPresented: Bool
    package let layer: RipulPhoneLayer
    /// Where its arrow comes out of it, as SwiftUI is told. Nil leaves the side to it.
    var arrowEdge: Edge?
    /// As a sheet, where there is no room for all of it over or under what opens it.
    var orSheet = false
    var onClose: (() -> Void)?
    @ViewBuilder package let inside: () -> Inside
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

    package var body: some View {
        CmsWindowFrameProbe(reader: place)
            .background { RipulPhoneSheetOpener(isPresented: $isPresented, layer: layer, stance: .popover({ [place] in place.frame }, sides: sides, orSheet: orSheet), onDismiss: onClose) { RipulPhonePopover { inside() } } }
    }

    package init(
        isPresented: Binding<Bool>,
        layer: RipulPhoneLayer,
        arrowEdge: Edge? = nil,
        orSheet: Bool = false,
        onClose: (() -> Void)? = nil,
        @ViewBuilder inside: @escaping () -> Inside
    ) {
        self._isPresented = isPresented
        self.layer = layer
        self.arrowEdge = arrowEdge
        self.orSheet = orSheet
        self.onClose = onClose
        self.inside = inside
    }
}
#endif
#endif
