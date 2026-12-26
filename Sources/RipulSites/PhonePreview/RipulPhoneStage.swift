#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import RipulAgentCore

/// A phone on a stage in the Mac app: `content` drawn as an iPhone of the chosen size would draw it,
/// smaller where there is less room. The content is an app of its own: it gets none of the
/// environment around the stage, and it is made again only when `id` changes, so a drag of the
/// phone's corner lays it out and re-renders nothing else.
public struct RipulPhoneStage<ID: Hashable, Content: View>: View {
    @Binding var setup: RipulPhoneSetup
    var isDark: Bool?
    let id: ID
    let content: () -> Content
    @Environment(\.screenIsShown) private var screenIsShown
    /// The size a corner drag started from.
    @State private var dragStart: CGSize?
    /// The room there is on the stage.
    @State private var room = CGSize.zero
    /// Where the slot is in the app's window. The sidebar and a split move it without changing its size.
    @State private var slot = CGRect.zero

    /// - Parameter isDark: nil follows the Mac.
    public init(setup: Binding<RipulPhoneSetup>, isDark: Bool? = nil, id: ID, @ViewBuilder content: @escaping () -> Content) {
        _setup = setup
        self.isDark = isDark
        self.id = id
        self.content = content
    }

    private let edge: CGFloat = 10
    private let margin: CGFloat = 28

    public var body: some View {
        ZStack {
            Color.clear
            if room.width > 0 { phone(scale: setup.scale(fitting: CGSize(width: room.width - 2 * (margin + edge), height: room.height - 2 * (margin + edge)))) }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
    }

    private func phone(scale: CGFloat) -> some View {
        PhoneSlot(setup: setup, isDark: isDark, scale: scale, isShown: screenIsShown, slot: slot, id: id, content: content)
            .frame(width: setup.size.width * scale, height: setup.size.height * scale)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { slot = $0 }
            .background { chassis(corner: setup.phone.corner * scale) }
            .overlay(alignment: .bottomTrailing) { grip(scale: scale).offset(x: 30, y: 30) }
    }

    /// The phone's edge, drawn behind the screen.
    private func chassis(corner: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: corner + edge, style: .continuous)
            .fill(Color(white: 0.07)) // theme-exempt: the colour of a phone's edge
            .overlay {
                RoundedRectangle(cornerRadius: corner + edge, style: .continuous)
                    .strokeBorder(Color(white: 0.32), lineWidth: 1) // theme-exempt: the colour of a phone's edge
            }
            .padding(-edge)
            .shadow(color: .black.opacity(0.28), radius: 24, y: 12) // theme-exempt: the shadow a phone casts
    }

    private func grip(scale: CGFloat) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.ripul(.footnote))
            .foregroundStyle(.ripul(.textSecondary))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStart ?? setup.size
                        dragStart = start
                        // The phone is centred, so an edge keeps up with the pointer at twice its movement.
                        setup = setup.resized(to: CGSize(width: start.width + drag.translation.width * 2 / scale,
                                                         height: start.height + drag.translation.height * 2 / scale))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .help("Drag to try any size")
            .accessibilityIdentifier("PhonePreview.resize")
    }
}

/// The place on the stage the phone's window covers.
private struct PhoneSlot<ID: Hashable, Content: View>: UIViewRepresentable {
    let setup: RipulPhoneSetup
    let isDark: Bool?
    let scale: CGFloat
    let isShown: Bool
    /// Its place in the app's window.
    let slot: CGRect
    let id: ID
    let content: () -> Content

    func makeUIView(context: Context) -> PhoneSlotView { PhoneSlotView() }

    func updateUIView(_ view: PhoneSlotView, context: Context) {
        view.show(setup, isDark: isDark, scale: scale, isShown: isShown, slot: slot, id: AnyHashable(id)) {
            UIHostingController(rootView: content())
        }
    }

    static func dismantleUIView(_ view: PhoneSlotView, coordinator: ()) { view.close() }
}

/// Keeps the phone's window over its slot, and takes it away with it.
private final class PhoneSlotView: UIView {
    private var phone: RipulPhoneWindow?
    private var contentID: AnyHashable?
    private var makeContent: (() -> UIViewController)?
    private var setup = RipulPhoneSetup()
    private var isDark: Bool?
    private var scale: CGFloat = 1
    private var isShown = true
    /// Given by the stage: SwiftUI updates this view before it moves it, so its own frame is still
    /// the last one when `show` runs.
    private var slot = CGRect.zero
    private var isClosed = false
    private var cover: RipulPhoneCover?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        cover = RipulPhoneCover(over: self) { [weak self] in self?.place() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ setup: RipulPhoneSetup, isDark: Bool?, scale: CGFloat, isShown: Bool, slot: CGRect, id: AnyHashable, content: @escaping () -> UIViewController) {
        (self.setup, self.isDark, self.scale, self.isShown, self.slot) = (setup, isDark, scale, isShown, slot)
        if contentID != id {
            contentID = id
            makeContent = content
            phone?.rootViewController?.dismiss(animated: false)
            phone?.rootViewController = content()
        }
        place()
    }

    func close() {
        isClosed = true
        phone?.close()
        phone = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        place()
    }

    private func place() {
        guard !isClosed, let scene = window?.windowScene, slot.width > 0, cover?.isCovered != true else {
            phone?.isHidden = true
            return
        }
        let phone = phone ?? {
            let made = RipulPhoneWindow(windowScene: scene)
            made.rootViewController = makeContent?()
            return made
        }()
        self.phone = phone
        phone.overrideUserInterfaceStyle = isDark.map { $0 ? .dark : .light } ?? .unspecified
        phone.show(setup, centredAt: CGPoint(x: slot.midX, y: slot.midY), scale: scale)
        if phone.isHidden == isShown { phone.isHidden = !isShown }
    }
}
#endif
