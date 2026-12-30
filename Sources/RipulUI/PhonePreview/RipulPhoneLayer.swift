#if os(iOS)
import SwiftUI
import UIKit

/// The screen of a phone that is a view in an app, drawn smaller: a site's phones in Sites, on an iPhone. What is on it finds
/// where it is from here, in the phone's own points.
package final class RipulPhoneGlass: UIView {
    /// What the phone tells whatever is on it: its size, its size classes, light or dark, and the room it keeps clear.
    package weak var app: UIViewController?

    /// The one a view is on. Nil on a device, whose screen is the phone, and on a Mac, where such a phone is a window.
    package static func holding(_ view: UIView) -> RipulPhoneGlass? {
        sequence(first: view, next: \.superview).lazy.compactMap { $0 as? RipulPhoneGlass }.first
    }
}

/// What a site opens over everything, on a phone that is a view in an app. iOS has no idea of such a phone and would open it
/// over the whole of the real screen, so it is drawn on the phone: at its size, cut to its corners, with the app around it
/// still there to use.
///
/// Sites gives each of its phones one (`CmsBlockPlaces.layer`), and the renderer asks for it at the moment it opens something.
/// An app of its own has none: it is built as if there were no such thing, and iOS opens what it opens.
@MainActor
package final class RipulPhoneLayer: ObservableObject {
    package struct Cover: Identifiable {
        package let id: UUID
        /// Comes up from the foot, as iOS's does. One that doesn't has a way of its own to come and go.
        let slides: Bool
        let view: AnyView
        /// Its own way out.
        let close: () -> Void

        package init(id: UUID, slides: Bool, view: AnyView, close: @escaping () -> Void) { (self.id, self.slides, self.view, self.close) = (id, slides, view, close) }
    }

    @Published package private(set) var covers: [Cover] = []
    /// The phone's screen.
    package weak var glass: RipulPhoneGlass?
    /// A sheet over the phone has a layer as well, and what opens next opens over that.
    weak var over: RipulPhoneLayer?
    /// What whoever shows the phone has to say at the foot of the screen while a sheet of its is open: all else there waits for that.
    package var foot: (() -> AnyView)?

    package init() {}

    /// Who draws the alerts of what is on this. One, however often it is asked for: SwiftUI compares it.
    func presenter(under outer: RipulPointerMenuPresenter?) -> RipulPointerMenuPresenter {
        if let made, made.outer === outer { return made }
        let new = RipulPointerMenuPresenter(phone: self, outer: outer)
        made = new
        return new
    }
    private var made: RipulPointerMenuPresenter?

    package func show(_ cover: Cover) {
        if let over { return over.show(cover) }
        withAnimation(cover.slides ? .smooth(duration: 0.4) : nil) { covers = covers.filter { $0.id != cover.id } + [cover] }
    }

    package func take(_ id: UUID) {
        over?.take(id)
        guard let cover = covers.first(where: { $0.id == id }) else { return }
        withAnimation(cover.slides ? .smooth(duration: 0.35) : nil) { covers.removeAll { $0.id == id } }
    }

    /// For a phone that only does as another does, once that one has nothing open.
    package func closeAll() { covers.forEach { $0.close() } }

    /// The app on the phone is another one now.
    package func clear() { covers = [] }
}

private struct RipulPhoneLayerKey: EnvironmentKey { static let defaultValue: RipulPhoneLayer? = nil }

extension EnvironmentValues {
    package var ripulPhoneLayer: RipulPhoneLayer? { get { self[RipulPhoneLayerKey.self] } set { self[RipulPhoneLayerKey.self] = newValue } }
}

/// Around all there is on a phone that is a view in an app: what that opens over everything is drawn over it.
package struct RipulPhoneLayerPlace: ViewModifier {
    @ObservedObject private var layer: RipulPhoneLayer

    package init(_ layer: RipulPhoneLayer) { self.layer = layer }

    package func body(content: Content) -> some View {
        content
            // A touch on a page at rest goes straight to it, past whatever is drawn over it.
            .allowsHitTesting(layer.covers.isEmpty)
            .accessibilityHidden(!layer.covers.isEmpty)
            .overlay { RipulPhoneCovers(layer: layer) }
            .modifier(RipulPhoneLayerSaid(layer: layer))
    }
}

/// All that is open over everything, the last of it on top.
struct RipulPhoneCovers: View {
    @ObservedObject var layer: RipulPhoneLayer

    var body: some View {
        ZStack { ForEach(layer.covers) { $0.view.transition($0.slides ? .move(edge: .bottom) : .identity) } }
            .modifier(RipulPhoneLayerSaid(layer: layer))
    }
}

/// Tells whatever is on a phone where that phone's own things are drawn.
struct RipulPhoneLayerSaid: ViewModifier {
    let layer: RipulPhoneLayer

    func body(content: Content) -> some View {
        content
            .environment(\.ripulPhoneLayer, layer)
            .transformEnvironment(\.ripulPointerMenuPresenter) { $0 = layer.presenter(under: $0?.phone == nil ? $0 : $0?.outer) }
    }
}
#endif
