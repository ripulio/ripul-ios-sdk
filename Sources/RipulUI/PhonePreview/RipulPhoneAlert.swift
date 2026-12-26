#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI

/// iOS's alert, drawn, for a phone that is a view in an app: iOS's own would come up in the middle of the real screen. Its
/// words, boxes and buttons are the ones iOS's was to have, dressed as iOS dresses them and put in its order. The measures are
/// iOS's, taken on an iPhone 16, iOS 27.0 (`docs/sites.md`).
struct RipulPhoneAlertPanel<A: View, M: View>: View {
    /// A question with several answers: a bubble beside what asked it, where a tap beside it is the way out.
    let isDialog: Bool
    let title: Text?
    let actions: A
    let message: M?
    let dismiss: () -> Void
    /// What it was given, in order. Nil until it has said.
    @State private var given: [RipulPhoneAlertPart]?

    private var hasMessage: Bool { message != nil }

    /// What iOS adds: OK where there is no button, and a way out where something would be lost.
    private var added: LocalizedStringKey? {
        guard !isDialog, let own = given?.filter({ $0 != .box && $0 != .added }) else { return nil }
        return own.isEmpty ? "OK" : own.contains(.losing) && !own.contains(.out) ? "Cancel" : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                // By itself it is a sentence, and not a heading.
                title?.font(.system(size: 17, weight: hasMessage ? .semibold : .regular)) // theme-exempt: iOS's own alert
                    .multilineTextAlignment(hasMessage ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: hasMessage ? .leading : .center)
                message?.font(.system(size: 15)).foregroundStyle(Color(.secondaryLabel)) // theme-exempt: iOS's own alert
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 30)
            RipulPhoneAlertParts(parts: given ?? [], isStacked: isDialog) {
                actions
                if let added { Button(added) {}.environment(\.ripulPhoneAlertAdds, true) }
            }
            .textFieldStyle(RipulPhoneAlertBox())
            .buttonStyle(RipulPhoneAlertLook(isDialog: isDialog, dismiss: dismiss))
        }
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(width: isDialog ? 240 : 320)
        .modifier(RipulPhoneGlassGround(shape: AnyShape(.rect(cornerRadius: RipulPhoneStand.corner, style: .continuous)), isDrawn: !isDialog))
        .onPreferenceChange(RipulPhoneAlertPartsTold.self) { told in MainActor.assumeIsolated { given = told } }
        .accessibilityAddTraits(.isModal)
    }
}

/// What an alert is made of, under its words.
enum RipulPhoneAlertPart: Equatable {
    case box
    /// A button: one that leaves things as they are, one that loses something, any other, and one that iOS adds itself.
    case out, losing, other, added

    /// iOS darkens its glass by a ninth for these, and lightens it when dark.
    static let ground = Color.primary.opacity(0.115) // theme-exempt: iOS's own alert
}

private struct RipulPhoneAlertPartsTold: PreferenceKey {
    static let defaultValue: [RipulPhoneAlertPart] = []
    static func reduce(value: inout [RipulPhoneAlertPart], nextValue: () -> [RipulPhoneAlertPart]) { value += nextValue() }
}

private struct RipulPhoneAlertAddsKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var ripulPhoneAlertAdds: Bool { get { self[RipulPhoneAlertAddsKey.self] } set { self[RipulPhoneAlertAddsKey.self] = newValue } }
}

/// An alert's button as iOS draws one. It does what it was given to do, and the alert goes.
private struct RipulPhoneAlertLook: PrimitiveButtonStyle {
    let isDialog: Bool
    let dismiss: () -> Void

    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, isDialog: isDialog, dismiss: dismiss) }

    private struct Drawn: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let isDialog: Bool
        let dismiss: () -> Void
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.ripulPhoneAlertAdds) private var isAdded

        private var part: RipulPhoneAlertPart { isAdded ? .added : configuration.role == .cancel ? .out : configuration.role == .destructive ? .losing : .other }

        var body: some View {
            Group {
                if isDialog, part == .out {
                    // A tap beside it is the way out, and iOS draws no button for that.
                    Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                } else {
                    Button {
                        configuration.trigger()
                        dismiss()
                    } label: {
                        configuration.label
                            .font(.system(size: 17, weight: .medium)) // theme-exempt: iOS's own alert
                            .foregroundStyle(!isEnabled ? Color(.tertiaryLabel) : part == .losing ? Color(.systemRed) : Color(.label)) // theme-exempt: iOS's own alert
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(RipulPhoneAlertPart.ground, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .preference(key: RipulPhoneAlertPartsTold.self, value: [part])
        }
    }
}

private struct RipulPhoneAlertBox: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(.system(size: 17)) // theme-exempt: iOS's own alert
            .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 48)
            .background(RipulPhoneAlertPart.ground, in: .capsule)
            .preference(key: RipulPhoneAlertPartsTold.self, value: [.box])
    }
}

/// Puts an alert's parts in iOS's order: its boxes, then two buttons side by side where both fit, the way out first, and else one
/// under another with that last.
private struct RipulPhoneAlertParts: Layout {
    let parts: [RipulPhoneAlertPart]
    let isStacked: Bool
    private let gap: CGFloat = 8, edge: CGFloat = 16

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (places: [(index: Int, frame: CGRect)], height: CGFloat) {
        // Told by each in the order they are in. Before they have, they are taken as they come.
        let kinds = parts.count == subviews.count ? parts : Array(repeating: .other, count: subviews.count)
        let boxes = subviews.indices.filter { kinds[$0] == .box }, answers = subviews.indices.filter { kinds[$0] != .box }
        func isOut(_ one: Int) -> Bool { kinds[one] == .out || kinds[one] == .added }
        let shown = isStacked ? answers.filter { !isOut($0) } : answers, room = width - 2 * edge
        var places: [(Int, CGRect)] = [], y: CGFloat = 0
        for (place, box) in boxes.enumerated() {
            if place == 0 { y += 16 }
            let height = subviews[box].sizeThatFits(.init(width: width - 30, height: nil)).height
            places.append((box, CGRect(x: 15, y: y, width: width - 30, height: height)))
            y += height
        }
        guard !shown.isEmpty else { return (places, y) }
        y += 20
        func height(_ one: Int, _ width: CGFloat) -> CGFloat { subviews[one].sizeThatFits(.init(width: width, height: nil)).height }
        let half = (room - gap) / 2, isBeside = !isStacked && shown.count == 2 && shown.allSatisfy { subviews[$0].sizeThatFits(.unspecified).width <= half }
        if isBeside {
            let inOrder = shown.filter(isOut) + shown.filter { !isOut($0) }, tall = inOrder.map { height($0, half) }.max() ?? 0
            for (place, one) in inOrder.enumerated() { places.append((one, CGRect(x: edge + CGFloat(place) * (half + gap), y: y, width: half, height: tall))) }
            return (places, y + tall)
        }
        for one in shown.filter({ !isOut($0) }) + shown.filter(isOut) {
            let tall = height(one, room)
            places.append((one, CGRect(x: edge, y: y, width: room, height: tall)))
            y += tall + gap
        }
        return (places, y - gap)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: rows(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = rows(bounds.width, subviews).places
        for (one, frame) in places { subviews[one].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size)) }
        for one in subviews.indices where !places.contains(where: { $0.index == one }) { subviews[one].place(at: bounds.origin, proposal: .zero) }
    }
}

/// The glass iOS stands its alerts and pop-overs on, and before there was glass its material.
struct RipulPhoneGlassGround: ViewModifier {
    let shape: AnyShape
    var isDrawn = true

    func body(content: Content) -> some View {
        if !isDrawn {
            content
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background { shape.fill(.regularMaterial) }
        }
    }
}

/// How a pop-over stands, for what is drawn of it.
@MainActor
final class RipulPhoneBubble: ObservableObject {
    /// The side of what opened it that it is on. Nil for one with no arrow.
    @Published var side: RipulPhoneStand.Side?
    /// Where the arrow's point is, along the edge it comes out of.
    @Published var point: CGFloat = 0
    /// The room round it for its shadow, which is cut off where the view it is in ends.
    @Published var room: CGFloat = 0
    /// There was no room for it, and it is a sheet.
    @Published var isSheet = false
    static let shadow: CGFloat = 48

    struct Room: ViewModifier {
        @EnvironmentObject private var bubble: RipulPhoneBubble
        func body(content: Content) -> some View { content.padding(bubble.room) }
    }
}

/// iOS's pop-over, drawn: a bubble with its arrow at what opened it.
package struct RipulPhonePopover<Inside: View>: View {
    @ViewBuilder let inside: () -> Inside
    @EnvironmentObject private var bubble: RipulPhoneBubble

    private var edge: Edge.Set {
        switch bubble.side { case .above: .bottom; case .below: .top; case .before: .trailing; case .after: .leading; case nil: [] }
    }

    package var body: some View {
        inside()
            .padding(edge, RipulPhoneStand.arrow)
            .padding(.top, bubble.isSheet ? 8 : 0)
            .frame(maxWidth: bubble.isSheet ? .infinity : nil, maxHeight: bubble.isSheet ? .infinity : nil, alignment: .top)
            .modifier(RipulPhoneGlassGround(shape: AnyShape(RipulPhoneBubbleShape(side: bubble.side, point: bubble.point)), isDrawn: !bubble.isSheet))
    }

    package init(@ViewBuilder inside: @escaping () -> Inside) {
        self.inside = inside
    }
}

private struct RipulPhoneBubbleShape: Shape {
    let side: RipulPhoneStand.Side?
    let point: CGFloat

    /// Drawn with its arrow at the foot, and turned to where that is.
    func path(in rect: CGRect) -> Path {
        guard let side else { return Path(roundedRect: rect, cornerRadius: min(RipulPhoneStand.corner, rect.height / 2), style: .continuous) }
        let (width, height) = side == .above || side == .below ? (rect.width, rect.height) : (rect.height, rect.width)
        let turn = switch side {
        case .above: CGAffineTransform.identity
        case .below: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case .before: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .after: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        }
        let body = CGRect(x: 0, y: 0, width: width, height: height - RipulPhoneStand.arrow), corner = min(RipulPhoneStand.corner, body.height / 2), half = RipulPhoneStand.arrowWidth / 2
        let x = min(max(point, corner + half - 4), width - corner - half + 4), root = body.maxY, tip = height
        var path = Path(roundedRect: body, cornerRadius: corner, style: .continuous)
        path.move(to: CGPoint(x: x - half, y: root - 1))
        path.addLine(to: CGPoint(x: x - half, y: root))
        path.addCurve(to: CGPoint(x: x - 3, y: tip - 1.5), control1: CGPoint(x: x - half * 0.5, y: root), control2: CGPoint(x: x - half * 0.4, y: tip - 4))
        path.addQuadCurve(to: CGPoint(x: x + 3, y: tip - 1.5), control: CGPoint(x: x, y: tip))
        path.addCurve(to: CGPoint(x: x + half, y: root), control1: CGPoint(x: x + half * 0.4, y: tip - 4), control2: CGPoint(x: x + half * 0.5, y: root))
        path.addLine(to: CGPoint(x: x + half, y: root - 1))
        path.closeSubpath()
        return path.applying(turn).offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

#endif
