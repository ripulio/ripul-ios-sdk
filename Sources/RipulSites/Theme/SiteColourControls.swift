#if os(iOS)
import SwiftUI
import UIKit
import RipulAgent

/// Mixing a colour, on lines of a card: which one, how strong, how light, or its exact value. Each step of a
/// slider looks like an equal step, which red, green and blue don't give.
struct SiteColourControls: View {
    let css: String
    /// A slider was taken in hand, or let go.
    let adjusting: (Bool) -> Void
    /// A step on the way to a colour, many a second.
    let mix: (String) -> Void
    /// A colour, all at once.
    let set: (String) -> Void

    /// What the sliders are at. A grey has no hue and black no strength, so the value can't say.
    @State private var colour = SiteColour(lightness: 0.5, strength: 0.1, hue: 0)
    @State private var opacity = 1.0
    /// The value `colour` makes: any other came from somewhere else.
    @State private var made = ""
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        // The names take what the longest of them needs, whatever the size of the text.
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            slider("Hue", $colour.hue, 0...360) { SiteColour(lightness: 0.72, strength: 0.14, hue: $0) }
            slider("Strength", $colour.strength, 0...0.32) { SiteColour(lightness: colour.lightness, strength: $0, hue: colour.hue) }
            slider("Lightness", $colour.lightness, 0...1) { SiteColour(lightness: $0, strength: colour.strength, hue: colour.hue) }
        }
        .padding(.horizontal, SitePanelRoom.line)
        .onAppear(perform: read)
        .onChange(of: css) { if css != made { read() } else if !isTyping { typed = css } }
        SiteThemeRule()
        HStack(spacing: 10) {
            SiteSettingName("Exact colour")
            Spacer(minLength: 8)
            TextField("#4C2258", text: $typed)
                .monospaced()
                .textInputAutocapitalization(.characters)
                .focused($isTyping)
                .fixedSize(horizontal: true, vertical: false)
                .modifier(SiteThemeBox(isTyping: $isTyping))
                .onSubmit(use)
                .onChange(of: isTyping) { _, typing in if !typing { use() } }
                .accessibilityLabel("Exact colour")
                .accessibilityIdentifier("Sites.theme.exact")
            ColorPicker("Another colour", selection: Binding(get: { CmsCss.color(css) ?? .clear }, set: { mix(CmsHex.of($0)) }), supportsOpacity: false) // theme-exempt: a colour of the site's own
                .labelsHidden()
        }
        .siteThemeLine()
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, at: @escaping (Double) -> SiteColour) -> some View {
        GridRow {
            SiteSettingName(name).lineLimit(1)
            SiteColourSlider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; give() }), range: range,
                             colours: (0...12).map { at(range.lowerBound + (range.upperBound - range.lowerBound) * Double($0) / 12).rgba.color }, adjusting: adjusting)
                .accessibilityLabel(name)
                .accessibilityIdentifier("Sites.theme.slider.\(name)")
        }
    }

    private func read() {
        guard let rgba = CmsRGBA(css: css) else { return }
        var next = SiteColour(rgba)
        if next.strength < 0.004 { next.hue = colour.hue }
        (colour, opacity, made, typed) = (next, rgba.a, css, css)
    }

    private func give() {
        var rgba = colour.rgba
        rgba.a = opacity
        guard rgba.css != made else { return }
        made = rgba.css
        mix(made)
    }

    private func use() {
        let words = typed.trimmingCharacters(in: .whitespaces)
        // "6F2D80" is as good as "#6F2D80".
        guard let rgba = CmsRGBA(css: words) ?? CmsRGBA(css: "#" + words) else { typed = css; return }
        typed = rgba.css
        if rgba.css != css { set(rgba.css) }
    }
}

/// A slider along the colours it goes through.
private struct SiteColourSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let colours: [Color]
    let adjusting: (Bool) -> Void
    @State private var width: CGFloat = 0

    #if targetEnvironment(macCatalyst)
    @GestureState private var isHeld = false
    private static let thumb: CGFloat = 18, track: CGFloat = 12
    #else
    @State private var isHeld = false
    /// Where it was when a finger took hold of it.
    @State private var start = 0.0
    private static let thumb: CGFloat = 26, track: CGFloat = 16
    #endif

    private var part: Double { min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1) }
    private var run: CGFloat { max(1, width - Self.thumb) }
    private func move(to part: Double) { value = range.lowerBound + (range.upperBound - range.lowerBound) * min(max(part, 0), 1) }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing)).frame(height: Self.track)
                .overlay { Capsule().strokeBorder(Color.ripul(.separator)) }
            Circle().fill(.white) // theme-exempt: a handle that shows on any colour
                .overlay { Circle().strokeBorder(.black.opacity(0.25)) } // theme-exempt: a handle that shows on any colour
                .shadow(color: .black.opacity(isHeld ? 0.35 : 0.2), radius: isHeld ? 4 : 2, y: 1) // theme-exempt: the shadow of a handle
                .frame(width: Self.thumb, height: Self.thumb)
                .offset(x: run * part)
        }
        .frame(maxWidth: .infinity)
        .frame(height: SiteRow.height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        #if targetEnvironment(macCatalyst)
        .gesture(DragGesture(minimumDistance: 0)
            .updating($isHeld) { _, held, _ in held = true }
            .onChanged { move(to: Double(($0.location.x - Self.thumb / 2) / run)) })
        #else
        .overlay {
            SiteSlidePad { held in
                if held { start = part }
                isHeld = held
            } slid: { move(to: start + Double($0 / run)) } tapped: { move(to: Double(($0 - Self.thumb / 2) / run)) }
        }
        #endif
        .onChange(of: isHeld) { _, held in adjusting(held) }
        // Gone from under the finger, it is let go of: what it was mixing would otherwise stay on the phones and out of the draft.
        .onDisappear { if isHeld { adjusting(false) } }
        .accessibilityElement()
        .accessibilityValue(Text(verbatim: "\(Int((part * 100).rounded()))%"))
        .accessibilityAdjustableAction { direction in move(to: part + (direction == .increment ? 0.025 : -0.025)) }
    }
}

#if !targetEnvironment(macCatalyst)
/// A finger on a slider. Sideways is the slider's, from wherever on it the finger is. Up and down is the
/// panel's, which scrolls: with a few sliders in it there is little else to scroll it by.
private struct SiteSlidePad: UIViewRepresentable {
    let held: (Bool) -> Void
    /// How far along the finger is from where it took hold.
    let slid: (CGFloat) -> Void
    let tapped: (CGFloat) -> Void

    func makeUIView(context: Context) -> Pad { Pad() }
    func updateUIView(_ pad: Pad, context: Context) { pad.told = self }

    final class Pad: UIView {
        var told: SiteSlidePad?
        private let pan = UIPanGestureRecognizer()

        init() {
            super.init(frame: .zero)
            pan.addTarget(self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pressed)))
        }

        required init?(coder: NSCoder) { nil }

        /// Asked of the panel's own scrolling too: iOS puts that to whatever is under the finger.
        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let asking = recognizer as? UIPanGestureRecognizer else { return true }
            let way = asking.velocity(in: self), isAlong = abs(way.x) > abs(way.y)
            return asking === pan ? isAlong : !isAlong
        }

        @objc private func panned() {
            switch pan.state {
            case .began:
                // What it took to know it was sideways is not a step.
                pan.setTranslation(.zero, in: self)
                told?.held(true)
            case .changed: told?.slid(pan.translation(in: self).x)
            default: told?.held(false)
            }
        }

        @objc private func pressed(_ tap: UITapGestureRecognizer) { told?.tapped(tap.location(in: self).x) }
    }
}
#endif

/// A box to type in. The words are a thin line in it, and a finger lands anywhere on it.
struct SiteThemeBox: ViewModifier {
    @FocusState.Binding var isTyping: Bool

    #if targetEnvironment(macCatalyst)
    private static let side: CGFloat = 6, height: CGFloat = 24
    #else
    private static let side: CGFloat = 10, height: CGFloat = 36
    #endif

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            .font(.ripul(SiteText.setting))
            .padding(.horizontal, Self.side)
            .frame(minHeight: Self.height)
            .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { isTyping = true }
    }
}
#endif
