import SwiftUI
import QuartzCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Looping decorations that run for a whole agent turn, animated by Core
// Animation in the render server instead of by SwiftUI.
//
// A SwiftUI `repeatForever` animation or `TimelineView(.animation)` is
// interpolated on the main thread: every display refresh re-evaluates the view
// graph and commits a frame, for as long as the loop runs. Measured on iPhone
// ([PERFMIN], 2026-09-25): an open agent turn with nothing arriving doubled
// main-thread wake time (14% idle -> 30%) — the composer's waiting glow and
// "Waiting on agent…" shimmer. A CAAnimation is handed to the render server
// once; the main thread does no per-frame work.
//
// The render server still draws every frame, and that work is in no counter of
// this process. Measured on a simulator on 8 October 2026 with the
// `layer_animations` tool: during a turn the simulator's render server used 41%
// of a core with the three loops below running and 1% with them frozen; any one
// alone cost about 33%, because one moving layer makes it compose the screen
// again every refresh; the session list's indicator did so from behind the open
// chat, one left on a hidden row kept it at 35% with the app idle, and the
// composer's two kept running with the chat moved off the screen. So a loop here
// runs only while it can be seen (`canBeDrawn`, and `animates` for the list's),
// and at a limited rate (`turnLoopFramesPerSecond`).

/// A rounded-rect stroke whose opacity pulses between `low` and `high`.
package struct RenderServerPulseStroke: View {
    var cornerRadius: CGFloat
    var lineWidth: CGFloat
    var color: Color
    var low: Float
    var high: Float
    var duration: CFTimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package var body: some View {
        PulseStrokeRepresentable(cornerRadius: cornerRadius, lineWidth: lineWidth, color: color,
                                 low: low, high: high, duration: duration, animates: !reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    package init(cornerRadius: CGFloat, lineWidth: CGFloat, color: Color, low: Float, high: Float, duration: CFTimeInterval) {
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.color = color
        self.low = low
        self.high = high
        self.duration = duration
    }
}

/// A highlight band sweeping left to right on a loop; mask it with the content.
package struct RenderServerShimmerBand: View {
    var highlight: Color
    var duration: CFTimeInterval

    package var body: some View {
        ShimmerBandRepresentable(highlight: highlight, duration: duration)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    package init(highlight: Color, duration: CFTimeInterval) {
        self.highlight = highlight
        self.duration = duration
    }
}

/// An SF Symbol whose opacity pulses: the running-chat indicator in the session
/// list, drawn as the icon of the machine the chat runs on. It replaces three
/// dots lighting in sequence, which in turn replaced `.symbolEffect(
/// .variableColor.iterative, options: .repeating)`: SwiftUI redrew that on the
/// main thread every frame for every running chat, even with the list slid off
/// screen behind the chat. On an iPhone 16 with a turn open ([PERFMIN],
/// 2026-09-26) that was 24-26% CPU against 13-14% with it off, 67% of
/// main-thread samples in RenderBox. So the symbol is drawn once and pulsed by
/// Core Animation; do not animate it with a symbol effect.
public struct RenderServerPulsingSymbol: View {
    public var systemName: String
    public var color: Color
    /// False where the symbol cannot be seen: it is then drawn still.
    public var animates = true
    /// Draws the symbol so that what it draws meets the box's trailing edge,
    /// instead of sitting in its middle, for a column lined up by what is
    /// drawn (the session list's time, spinner and icons). Symbols differ in
    /// width and carry blank space inside their images (`SymbolInk`), so a
    /// centred one stopped short of the time above it: by 2 points for a Mac,
    /// 5 for a phone.
    public var hugsTrailingEdge = false
    public var pointSize: CGFloat = 12
    public var canvasWidth: CGFloat = 18
    public var canvasHeight: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    public init(
        systemName: String,
        color: Color,
        animates: Bool = true,
        hugsTrailingEdge: Bool = false,
        pointSize: CGFloat = 12,
        canvasWidth: CGFloat = 18,
        canvasHeight: CGFloat = 16
    ) {
        self.systemName = systemName
        self.color = color
        self.animates = animates
        self.hugsTrailingEdge = hugsTrailingEdge
        self.pointSize = pointSize
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    public var body: some View {
        PulsingSymbolRepresentable(systemName: systemName, color: color, animates: animates && !reduceMotion,
                                   placement: !hugsTrailingEdge ? .centre : layoutDirection == .rightToLeft ? .left : .right,
                                   pointSize: pointSize)
            .frame(width: canvasWidth, height: canvasHeight)
            .allowsHitTesting(false)
    }

    /// The width of what the symbol draws inside its canvas, in points: scaled
    /// as `symbolRect` scales it.
    @MainActor
    package static func inkWidth(
        _ systemName: String,
        pointSize: CGFloat = 12,
        canvasWidth: CGFloat = 18,
        canvasHeight: CGFloat = 16
    ) -> CGFloat {
        // The image `rasterisedSymbol` draws, scaled as `symbolRect` scales it.
        let image = SymbolInk.measure(systemName, pointSize: pointSize, weight: .medium)
        guard image.width > 0, image.height > 0 else { return 0 }
        let fit = min(1, canvasWidth / image.width, canvasHeight / image.height)
        return image.inkWidth * fit
    }

    /// With `hugsTrailingEdge`, the blank between the box's leading edge and
    /// what the symbol draws, in points: the session list takes it off the
    /// box when the symbol is first in the icons under a row's time.
    @MainActor
    package static func leadingBlankHuggingTrailingEdge(
        _ systemName: String,
        pointSize: CGFloat = 12,
        canvasWidth: CGFloat = 18,
        canvasHeight: CGFloat = 16
    ) -> CGFloat {
        let drawn = inkWidth(systemName, pointSize: pointSize, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        guard drawn > 0 else { return 0 }
        return max(0, canvasWidth - drawn)
    }
}

/// A busy spinner for a row in a chat: eight spokes, the brightest stepping
/// round once a second, the way the system's does. It replaces `ProgressView()`
/// in chat rows, whose `UIActivityIndicatorView` turns at the display's full
/// rate and keeps turning wherever its row is mounted: the window band keeps
/// about a screen of rows above and below the one read, and one moving layer
/// makes the render server compose the whole screen every refresh. A stuck
/// thinking row's spinner, off the screen, cost 5-7% of a core with the app
/// idle (simulator, 26 October 2026). This one steps eight times a second (no
/// more than the loop limit), and only while it can be seen (`canBeDrawn`).
public struct RenderServerSpinner: View {
    public var color: Color = .ripul(.textSecondary)
    public var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Settings > Debug > Native Chat Performance > Paced spinners: off draws
    // the system spinner these replaced, to compare. Read here so a change
    // redraws the spinners already on screen.
    @StoredDefault(NativeChatPerformance.allKey) private var allNew = true
    @StoredDefault(NativeChatPerformance.key(.pacedSpinners)) private var paced = true

    public init(color: Color = .ripul(.textSecondary), size: CGFloat = 14) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        if allNew && paced {
            SpinnerRepresentable(color: color, animates: !reduceMotion)
                .frame(width: size, height: size)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("In progress")
        } else {
            ProgressView()
                .controlSize(size <= 14 ? .mini : size <= 16 ? .small : .regular)
                .tint(color)
                .frame(width: size, height: size)
        }
    }
}

/// Glyphs drawn one after another in place, a step every `step` seconds, by
/// Core Animation: the composer's working star (`✢ ✳ ✶ ✻ ✽`). It replaces a
/// `@State` index moved every 150 ms for the whole turn, each move a SwiftUI
/// update, a text layout and a commit of the composer over glass. Draws the
/// first glyph still where it cannot animate. Drawn in the theme's text family
/// at `fontSize` and `weight`: size it with the text it sits beside.
package struct RenderServerGlyphCycle: View {
    var glyphs: [String]
    var fontSize: CGFloat
    var weight: Font.Weight = .regular
    var color: Color
    var step: CFTimeInterval = 0.15
    var animates = true

    package var body: some View {
        #if os(iOS)
        GlyphCycleRepresentable(glyphs: glyphs, fontSize: fontSize, weight: weight.uiFontWeight, color: color,
                                step: step, animates: animates)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
        Text(glyphs.first ?? "")
            .font(.ripul(size: fontSize, weight: weight)) // theme-mapping: the text family, as the status beside it (Peter, 1 November 2026)
            .foregroundStyle(color)
            .accessibilityHidden(true)
        #endif
    }

    package init(
        glyphs: [String],
        fontSize: CGFloat,
        weight: Font.Weight = .regular,
        color: Color,
        step: CFTimeInterval = 0.15,
        animates: Bool = true
    ) {
        self.glyphs = glyphs
        self.fontSize = fontSize
        self.weight = weight
        self.color = color
        self.step = step
        self.animates = animates
    }
}

/// Where a symbol sits across the box it is drawn in.
private enum SymbolPlacement {
    case centre, left, right
}

/// The most frames a second a turn-long loop asks the render server for.
///
/// Thirty frames a second keeps the composer's glow, shimmer and session-list
/// pulse visually smooth while capping ProMotion's 120 Hz display rate during
/// long turns.
private let turnLoopFramesPerSecond: Float = 30

/// The session list's running indicator shares the smooth 30 fps rate and
/// only runs while the list can be seen.
private var listIndicatorFramesPerSecond: Float {
    NativeChatPerformance.isEnabled(.listPulseHalfRate) ? 15 : 30
}

/// The shimmer on waiting text: a smooth sweep, then a rest, for as long as it waits.
private let shimmerFramesPerSecond: Float = 30
private let shimmerEvery: TimeInterval = 5

/// Caps for the slow, low-contrast loops, applied whatever the Working
/// Animations setting says (Settings > Debug, `-perfLoopFps`): the setting
/// raises or lowers how fast loops may run, and these two never benefit from
/// more frames, because the extra frames are invisible. The render server
/// draws the whole screen at the rate of the fastest thing moving, and with
/// the setting at 40 the composer's glow alone held it at 40 frames a second
/// for the whole turn (Duo simulator, 27 October 2026: render server 18.8% of
/// a core while streaming, 15.1% with the glow off, 8.5% with every turn loop
/// off). `-perfOff slowLoops` puts back the setting's rate.
///
/// The composer's glow (the one pulse stroke) breathes its opacity between
/// 0.12 and 0.35 over six seconds each way: at its steepest that is under
/// 0.006 of opacity a frame at 12 frames a second, on a 1.25 pt line, which no
/// eye can see step.
private let glowFramesPerSecond: Float = 12
/// The shimmer's band is a soft gradient across dim placeholder text; at 20
/// frames a second it moves about 10-15 points a frame across a composer-wide
/// line, inside a soft band about ten times as wide (a fifth of four text widths).
private let shimmerCapFramesPerSecond: Float = 20

/// The spinner's steps a second: eight spokes, round once a second. Each step
/// is one frame for the render server, and nothing moves between them.
private let spinnerStepsPerSecond: Float = 8

/// Gives a loop its frame limit: the shipped one, or the one being tried
/// (`PerfSwitch.loopFramesPerSecond`), and never above `cap` for a loop whose
/// extra frames cannot be seen (unless `-perfOff slowLoops`).
private func paced(_ animation: CABasicAnimation, shipped: Float = turnLoopFramesPerSecond,
                   cap: Float? = nil) -> CABasicAnimation {
    var limit = PerfSwitch.loopFramesPerSecond ?? shipped
    if let cap, !PerfSwitch.isOff("slowLoops"), NativeChatPerformance.isEnabled(.slowLoops) { limit = min(limit, cap) }
    if limit < 120 {
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: max(1, limit / 2), maximum: limit, preferred: limit)
    }
    return animation
}

/// The frames a stepping loop (the spinner, the waiting glyph) asks for, capped by the
/// current loop frame-rate limit.
private func steppingLoopRate(ownRate: Float) -> Float {
    let limit = PerfSwitch.loopFramesPerSecond ?? turnLoopFramesPerSecond
    return min(ownRate, limit)
}

// MARK: - Layer views

private final class SpinnerLayerView: PlatformLayerView {
    let spokes = CAReplicatorLayer()
    let spoke = CALayer()
    var animates = true
    /// The step rate the running animation was given, so a new loop limit restarts it.
    private var runningRate: Float?

    override func setUpLayer() {
        spokes.instanceCount = 8
        // Each spoke after the first sits an eighth further back and fainter,
        // so the brightest leads as the whole steps round.
        spokes.instanceAlphaOffset = -0.1
        spokes.addSublayer(spoke)
        hostLayer.addSublayer(spokes)
    }

    override func layoutLayer() {
        let bounds = hostLayer.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let side = min(bounds.width, bounds.height)
        let length = side * 0.28
        let thickness = max(1, side * 0.11)
        #if os(iOS)
        let back: CGFloat = -1
        #else
        let back: CGFloat = 1
        #endif
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spokes.frame = bounds
        spokes.instanceTransform = CATransform3DMakeRotation(back * .pi / 4, 0, 0, 1)
        spoke.bounds = CGRect(x: 0, y: 0, width: thickness, height: length)
        spoke.cornerRadius = thickness / 2
        #if os(iOS)
        spoke.position = CGPoint(x: bounds.midX, y: bounds.midY - side / 2 + length / 2)
        #else
        spoke.position = CGPoint(x: bounds.midX, y: bounds.midY + side / 2 - length / 2)
        #endif
        CATransaction.commit()

        let rate = steppingLoopRate(ownRate: spinnerStepsPerSecond)
        guard animates, canBeDrawn, !PerfSwitch.loopsAreOff, !PerfSwitch.isOff("spinner") else {
            spokes.removeAnimation(forKey: "spin")
            runningRate = nil
            return
        }
        // A layout pass leaves a turn that is under way alone.
        if runningRate == rate, spokes.animation(forKey: "spin") != nil { return }
        let steps = Int(spinnerStepsPerSecond)
        let spin = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        spin.values = (0..<steps).map { NSNumber(value: Double(-back) * Double($0) * 2 * .pi / Double(steps)) }
        // Discrete: one more key time than values, from 0 to 1.
        spin.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        spin.calculationMode = .discrete
        spin.duration = 1
        spin.repeatCount = .infinity
        // Survives the view leaving and re-entering a window.
        spin.isRemovedOnCompletion = false
        spin.preferredFrameRateRange = CAFrameRateRange(minimum: max(1, rate / 2), maximum: rate, preferred: rate)
        spokes.add(spin, forKey: "spin")
        runningRate = rate
    }
}

private final class PulsingSymbolLayerView: PlatformLayerView {
    /// Drawn directly as a pre-tinted raster image so the layer needs no
    /// `CALayer.mask` offscreen pass in the render server on every frame.
    let tint = CALayer()
    var systemName = ""
    var animates = true
    var placement = SymbolPlacement.centre
    var pointSize: CGFloat = 12
    #if os(iOS)
    var symbolColor: UIColor = .ripul(.text)
    #else
    var symbolColor: NSColor = .ripul(.text)
    #endif
    private struct DrawnKey: Equatable {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let placement: SymbolPlacement
        let pointSize: CGFloat
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat
        let scale: CGFloat
    }
    private var drawn: DrawnKey?
    private var runningRate: Float?

    override func setUpLayer() {
        tint.contentsGravity = .center
        hostLayer.addSublayer(tint)
        #if os(iOS)
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PulsingSymbolLayerView, _) in
                view.setNeedsLayout()
            }
        }
        #endif
    }

    #if !os(iOS)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }
    #endif

    override func layoutLayer() {
        let bounds = hostLayer.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        #if os(iOS)
        let resolved = symbolColor.resolvedColor(with: traitCollection)
        let scale = window?.screen.scale ?? traitCollection.displayScale
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        var resolved = symbolColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = symbolColor.usingColorSpace(.sRGB) ?? symbolColor
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if let srgb = resolved.usingColorSpace(.sRGB) {
            srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        }
        #endif
        let key = DrawnKey(name: systemName, width: bounds.width, height: bounds.height,
                           placement: placement, pointSize: pointSize,
                           r: r, g: g, b: b, a: a, scale: scale)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.frame = bounds
        tint.contentsScale = scale
        if drawn != key {
            tint.contents = rasterisedSymbol(systemName, pointSize: pointSize, canvas: bounds.size,
                                             placement: placement, color: resolved, scale: scale)
            drawn = key
        }
        tint.opacity = animates ? 0.35 : 1
        CATransaction.commit()

        let rate = PerfSwitch.loopFramesPerSecond ?? listIndicatorFramesPerSecond
        guard animates, canBeDrawn, !PerfSwitch.loopsAreOff, !PerfSwitch.isOff("listPulse") else {
            tint.removeAnimation(forKey: "pulse")
            runningRate = nil
            return
        }
        if runningRate == rate, tint.animation(forKey: "pulse") != nil { return }
        tint.removeAnimation(forKey: "pulse")
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.35
        pulse.toValue = 1
        // Dim to full in 1.2 s and back: half the speed it first shipped with.
        pulse.duration = 1.2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Survives the view leaving and re-entering a window.
        pulse.isRemovedOnCompletion = false
        tint.add(paced(pulse, shipped: listIndicatorFramesPerSecond), forKey: "pulse")
        runningRate = rate
    }
}

/// Where a symbol's image sits in `canvas`: centred top to bottom, across as
/// `placement` says, and scaled down only when it would not otherwise fit.
/// Against a side, it is what the symbol draws that meets the side, not its
/// image: the image's own blank there (`SymbolInk`) hangs outside the canvas.
private func symbolRect(_ image: PlatformImage, in canvas: CGSize, placement: SymbolPlacement) -> CGRect {
    let size = image.size
    guard size.width > 0, size.height > 0 else { return .zero }
    let fit = min(1, canvas.width / size.width, canvas.height / size.height)
    let width = size.width * fit, height = size.height * fit
    let x: CGFloat = switch placement {
    case .centre: (canvas.width - width) / 2
    case .left: -SymbolInk.blanks(of: image).left * fit
    case .right: canvas.width - width + SymbolInk.blanks(of: image).right * fit
    }
    return CGRect(x: x, y: (canvas.height - height) / 2, width: width, height: height)
}

private final class PulseStrokeLayerView: PlatformLayerView {
    let shape = CAShapeLayer()
    var cornerRadius: CGFloat = 0
    var lineWidth: CGFloat = 1
    var low: Float = 0
    var high: Float = 1
    var duration: CFTimeInterval = 1
    var animates = true

    override func setUpLayer() {
        shape.fillColor = nil
        hostLayer.addSublayer(shape)
    }

    /// What the running pulse was started with. A new size needs only a new path:
    /// started again in every layout, the pulse put a new animation on the render
    /// server in each frame the composer moved, all through the bars' fold
    /// (13 November 2026). A changed setting, rate or visibility starts it again.
    private struct Pulse: Equatable {
        let low: Float, high: Float, duration: CFTimeInterval, runs: Bool
        /// The loop limit `paced` gives it, so a new Working Animations rate restarts it.
        let rate: Float?, capped: Bool
    }
    private var started: Pulse?

    override func layoutLayer() {
        let inset = lineWidth / 2
        let rect = hostLayer.bounds.insetBy(dx: inset, dy: inset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = hostLayer.bounds
        shape.lineWidth = lineWidth
        shape.path = CGPath(roundedRect: rect, cornerWidth: max(0, cornerRadius - inset),
                            cornerHeight: max(0, cornerRadius - inset), transform: nil)
        CATransaction.commit()
        let wanted = Pulse(low: low, high: high, duration: duration,
                           runs: animates && canBeDrawn && !PerfSwitch.loopsAreOff,
                           rate: PerfSwitch.loopFramesPerSecond,
                           capped: !PerfSwitch.isOff("slowLoops") && NativeChatPerformance.isEnabled(.slowLoops))
        guard wanted != started || (wanted.runs && shape.animation(forKey: "pulse") == nil) else { return }
        started = wanted
        restart()
    }

    func restart() {
        shape.removeAnimation(forKey: "pulse")
        guard animates, canBeDrawn, !PerfSwitch.loopsAreOff else { shape.opacity = (low + high) / 2; return }
        shape.opacity = low
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = low
        pulse.toValue = high
        pulse.duration = duration
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Survives the view leaving and re-entering a window.
        pulse.isRemovedOnCompletion = false
        shape.add(paced(pulse, cap: glowFramesPerSecond), forKey: "pulse")
    }
}

private final class ShimmerBandLayerView: PlatformLayerView {
    let gradient = CAGradientLayer()
    var duration: CFTimeInterval = 2
    private var width: CGFloat = 0
    /// Whether the text has had its first sweep since it could last be seen.
    private var started = false

    override func setUpLayer() {
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = [0.40, 0.50, 0.60]
        hostLayer.addSublayer(gradient)
        hostLayer.masksToBounds = true
        // One sweep every few seconds for as long as the text waits, each a
        // single animation that ends: between sweeps nothing is moving and the
        // render server draws nothing. A band moving across text needs 30
        // frames a second to look smooth, and running without a break at that
        // rate cost two and a half times what the glow does. Sweeping only for
        // the first six seconds, which this replaced, read as the shimmer
        // having gone (Peter, 11 October 2026).
        let timer = Timer(timeInterval: shimmerEvery, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.sweepOnce()
            }
        }
        timer.tolerance = 0.5
        // Default mode: no sweep starts while a scroll is moving (it starts when
        // the scroll rests), so none adds work under a finger.
        RunLoop.main.add(timer, forMode: .default)
    }

    override func layoutLayer() {
        let bounds = hostLayer.bounds
        guard bounds.width > 0 else { return }
        width = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Band is 4x the text width; its highlight crosses the text once per sweep
        // and rests off the text, to its left.
        gradient.bounds = CGRect(x: 0, y: 0, width: width * 4, height: bounds.height)
        gradient.anchorPoint = CGPoint(x: 0, y: 0.5)
        gradient.position = CGPoint(x: -3 * width, y: bounds.midY)
        CATransaction.commit()
        guard canBeDrawn else {
            gradient.removeAnimation(forKey: "sweep")
            started = false
            return
        }
        // The first sweep comes as the text appears, not at the timer's next
        // turn. A layout pass leaves a sweep that is under way alone.
        if !started { started = true; sweepOnce() }
    }

    private func sweepOnce() {
        guard width > 0, canBeDrawn, !PerfSwitch.loopsAreOff, gradient.animation(forKey: "sweep") == nil else { return }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -3 * width
        sweep.toValue = 0
        sweep.duration = duration
        gradient.add(paced(sweep, shipped: shimmerFramesPerSecond, cap: shimmerCapFramesPerSecond), forKey: "sweep")
    }
}

// MARK: - Platform plumbing

#if os(iOS)
private class PlatformLayerView: UIView {
    var hostLayer: CALayer { layer }
    private var watch: Timer?
    private var couldBeDrawn = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        setUpLayer()
        // A loop that is running takes a new rate from Settings at once.
        NotificationCenter.default.addObserver(self, selector: #selector(rateChanged), name: PerfSwitch.loopRateChanged, object: nil)
    }
    @objc private func rateChanged() { layoutLayer() }
    required init?(coder: NSCoder) { fatalError("not used") }
    func setUpLayer() {}
    /// Sets the layer up for its size and starts the loop, or stops it when the
    /// view should not animate or `canBeDrawn` is false.
    func layoutLayer() {}
    override func layoutSubviews() { super.layoutSubviews(); layoutLayer() }

    /// False outside a window, under a hidden or clear ancestor, and moved off
    /// the screen. UIKit tells a subview none of these. A list keeps the rows it
    /// is not showing, loops and all: one such row's indicator kept the render
    /// server composing every refresh with the app idle on its list. A chat
    /// stays in place beside the session list, a screen's width to the right:
    /// its composer's glow and shimmer ran there for the rest of the turn.
    var canBeDrawn: Bool {
        guard let window else { return false }
        var node: CALayer? = layer
        while let current = node {
            if current.isHidden || current.opacity < 0.01 { return false }
            node = current.superlayer
        }
        return convert(bounds, to: window).intersects(window.bounds)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watch?.invalidate()
        watch = nil
        guard window != nil else { return }
        couldBeDrawn = canBeDrawn
        layoutLayer()
        // Nothing announces an ancestor being hidden or moved, so look. Once a
        // second, for as long as the view is in a window: a comparison, not a frame.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let can = self.canBeDrawn
                if can != self.couldBeDrawn { self.couldBeDrawn = can; self.layoutLayer() }
            }
        }
        timer.tolerance = 0.5
        // Default mode, not common: every animated view in every row, hidden
        // lists' too, walked its layers once a second under a scrolling finger
        // (Peter's Duo, 5 November 2026). A scroll's rest is soon enough to
        // notice it was hidden or shown.
        RunLoop.main.add(timer, forMode: .default)
        watch = timer
    }
}

private struct PulseStrokeRepresentable: UIViewRepresentable {
    var cornerRadius: CGFloat, lineWidth: CGFloat, color: Color, low: Float, high: Float
    var duration: CFTimeInterval, animates: Bool
    func makeUIView(context: Context) -> PulseStrokeLayerView { PulseStrokeLayerView(frame: .zero) }
    func updateUIView(_ view: PulseStrokeLayerView, context: Context) {
        view.shape.strokeColor = UIColor(color).cgColor
        let changed = view.cornerRadius != cornerRadius || view.lineWidth != lineWidth || view.low != low
            || view.high != high || view.duration != duration || view.animates != animates
        view.cornerRadius = cornerRadius; view.lineWidth = lineWidth; view.low = low; view.high = high
        view.duration = duration; view.animates = animates
        if changed { view.setNeedsLayout() }
    }
}

private struct PulsingSymbolRepresentable: UIViewRepresentable {
    var systemName: String, color: Color, animates: Bool, placement: SymbolPlacement, pointSize: CGFloat
    func makeUIView(context: Context) -> PulsingSymbolLayerView { PulsingSymbolLayerView(frame: .zero) }
    func updateUIView(_ view: PulsingSymbolLayerView, context: Context) {
        let nextColor = UIColor(color)
        if view.systemName != systemName || view.animates != animates || view.placement != placement
            || view.pointSize != pointSize || !view.symbolColor.isEqual(nextColor) {
            view.symbolColor = nextColor
            view.systemName = systemName; view.animates = animates; view.placement = placement; view.pointSize = pointSize
            view.setNeedsLayout()
        }
    }
}

private final class GlyphCycleLayerView: PlatformLayerView {
    let glyph = CALayer()
    var glyphs: [String] = []
    var fontSize: CGFloat = 13.5
    var weight = UIFont.Weight.regular
    var color = UIColor.ripul(.textSecondary)
    var step: CFTimeInterval = 0.15
    var animates = true
    private var drawn: (key: String, size: CGSize)?
    private var frames: [CGImage] = []
    private var runningRate: Float?

    override func setUpLayer() {
        glyph.contentsGravity = .center
        hostLayer.addSublayer(glyph)
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: GlyphCycleLayerView, _) in
                view.setNeedsLayout()
            }
        }
    }

    override func layoutLayer() {
        let bounds = hostLayer.bounds
        guard bounds.width > 0, bounds.height > 0, !glyphs.isEmpty else { return }
        let scale = window?.screen.scale ?? traitCollection.displayScale
        // The glyphs are pictures: drawn in the colour as it resolves now, and
        // again when light or dark mode changes it.
        let resolved = color.resolvedColor(with: traitCollection)
        let key = "\(glyphs.joined())|\(fontSize)|\(weight.rawValue)|\(resolved.description)|\(scale)"
        if drawn?.key != key || drawn?.size != bounds.size {
            frames = glyphs.compactMap { render($0, colour: resolved, size: bounds.size, scale: scale) }
            drawn = (key, bounds.size)
            runningRate = nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyph.frame = bounds
        glyph.contentsScale = scale
        glyph.contents = frames.first
        CATransaction.commit()
        let rate = steppingLoopRate(ownRate: Float(1 / step))
        guard animates, frames.count > 1, canBeDrawn, !PerfSwitch.loopsAreOff, !PerfSwitch.isOff("shimmer") else {
            glyph.removeAnimation(forKey: "cycle")
            runningRate = nil
            return
        }
        if runningRate == rate, glyph.animation(forKey: "cycle") != nil { return }
        let cycle = CAKeyframeAnimation(keyPath: "contents")
        cycle.values = frames
        // Discrete: one more key time than values, from 0 to 1.
        cycle.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        cycle.calculationMode = .discrete
        cycle.duration = step * Double(frames.count)
        cycle.repeatCount = .infinity
        // Survives the view leaving and re-entering a window.
        cycle.isRemovedOnCompletion = false
        cycle.preferredFrameRateRange = CAFrameRateRange(minimum: max(1, rate / 2), maximum: rate, preferred: rate)
        glyph.add(cycle, forKey: "cycle")
        runningRate = rate
    }

    private func render(_ text: String, colour: UIColor, size: CGSize, scale: CGFloat) -> CGImage? {
        let font = UIFont.ripul(size: fontSize, weight: weight) // theme-mapping: the text family, as the status beside it (Peter, 1 November 2026)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour])
        let measured = string.size()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            string.draw(at: CGPoint(x: (size.width - measured.width) / 2, y: (size.height - measured.height) / 2))
        }.cgImage
    }
}

private struct GlyphCycleRepresentable: UIViewRepresentable {
    var glyphs: [String], fontSize: CGFloat, weight: UIFont.Weight, color: Color, step: CFTimeInterval, animates: Bool
    func makeUIView(context: Context) -> GlyphCycleLayerView { GlyphCycleLayerView(frame: .zero) }
    func updateUIView(_ view: GlyphCycleLayerView, context: Context) {
        let colour = UIColor(color)
        if view.glyphs != glyphs || view.fontSize != fontSize || view.weight != weight || view.step != step
            || view.animates != animates || !view.color.isEqual(colour) {
            view.glyphs = glyphs; view.fontSize = fontSize; view.weight = weight; view.step = step
            view.animates = animates
            view.color = colour
            view.setNeedsLayout()
        }
    }
}

private extension Font.Weight {
    /// UIKit's weight of the same name, for glyphs drawn by UIKit.
    var uiFontWeight: UIFont.Weight {
        switch self {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black  // theme-exempt: a font weight, not a colour
        default: return .regular
        }
    }
}

private struct SpinnerRepresentable: UIViewRepresentable {
    var color: Color, animates: Bool
    func makeUIView(context: Context) -> SpinnerLayerView { SpinnerLayerView(frame: .zero) }
    func updateUIView(_ view: SpinnerLayerView, context: Context) {
        view.spoke.backgroundColor = UIColor(color).cgColor
        if view.animates != animates { view.animates = animates; view.setNeedsLayout() }
    }
}

/// The symbol drawn pre-tinted into a `canvas`-sized image at screen scale so no
/// `CALayer.mask` offscreen pass is needed.
private func rasterisedSymbol(_ name: String, pointSize: CGFloat, canvas: CGSize,
                              placement: SymbolPlacement, color: UIColor, scale: CGFloat) -> CGImage? {
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
    guard let symbol = UIImage(systemName: name, withConfiguration: configuration) else { return nil }
    let rect = symbolRect(symbol, in: canvas, placement: placement)
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
        symbol.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: rect)
    }.cgImage
}

private struct ShimmerBandRepresentable: UIViewRepresentable {
    var highlight: Color, duration: CFTimeInterval
    func makeUIView(context: Context) -> ShimmerBandLayerView { ShimmerBandLayerView(frame: .zero) }
    func updateUIView(_ view: ShimmerBandLayerView, context: Context) {
        let colour = UIColor(highlight)
        view.gradient.colors = [colour.withAlphaComponent(0).cgColor, colour.cgColor, colour.withAlphaComponent(0).cgColor]
        if view.duration != duration { view.duration = duration; view.setNeedsLayout() }
    }
}
#else
private class PlatformLayerView: NSView {
    var hostLayer: CALayer { layer! }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setUpLayer()
        NotificationCenter.default.addObserver(self, selector: #selector(rateChanged), name: PerfSwitch.loopRateChanged, object: nil)
    }
    @objc private func rateChanged() { layoutLayer() }
    required init?(coder: NSCoder) { fatalError("not used") }
    func setUpLayer() {}
    func layoutLayer() {}
    var canBeDrawn: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
    override func viewDidHide() { super.viewDidHide(); layoutLayer() }
    override func viewDidUnhide() { super.viewDidUnhide(); layoutLayer() }
    override func layout() { super.layout(); layoutLayer() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { layoutLayer() } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct PulseStrokeRepresentable: NSViewRepresentable {
    var cornerRadius: CGFloat, lineWidth: CGFloat, color: Color, low: Float, high: Float
    var duration: CFTimeInterval, animates: Bool
    func makeNSView(context: Context) -> PulseStrokeLayerView { PulseStrokeLayerView(frame: .zero) }
    func updateNSView(_ view: PulseStrokeLayerView, context: Context) {
        view.shape.strokeColor = NSColor(color).cgColor
        let changed = view.cornerRadius != cornerRadius || view.lineWidth != lineWidth || view.low != low
            || view.high != high || view.duration != duration || view.animates != animates
        view.cornerRadius = cornerRadius; view.lineWidth = lineWidth; view.low = low; view.high = high
        view.duration = duration; view.animates = animates
        if changed { view.needsLayout = true }
    }
}

private struct PulsingSymbolRepresentable: NSViewRepresentable {
    var systemName: String, color: Color, animates: Bool, placement: SymbolPlacement, pointSize: CGFloat
    func makeNSView(context: Context) -> PulsingSymbolLayerView { PulsingSymbolLayerView(frame: .zero) }
    func updateNSView(_ view: PulsingSymbolLayerView, context: Context) {
        let nextColor = NSColor(color)
        if view.systemName != systemName || view.animates != animates || view.placement != placement
            || view.pointSize != pointSize || !view.symbolColor.isEqual(nextColor) {
            view.symbolColor = nextColor
            view.systemName = systemName; view.animates = animates; view.placement = placement; view.pointSize = pointSize
            view.needsLayout = true
        }
    }
}

private struct SpinnerRepresentable: NSViewRepresentable {
    var color: Color, animates: Bool
    func makeNSView(context: Context) -> SpinnerLayerView { SpinnerLayerView(frame: .zero) }
    func updateNSView(_ view: SpinnerLayerView, context: Context) {
        view.spoke.backgroundColor = NSColor(color).cgColor
        if view.animates != animates { view.animates = animates; view.needsLayout = true }
    }
}

/// The symbol drawn pre-tinted into a `canvas`-sized image at backing scale so no
/// `CALayer.mask` offscreen pass is needed.
private func rasterisedSymbol(_ name: String, pointSize: CGFloat, canvas: CGSize,
                              placement: SymbolPlacement, color: NSColor, scale: CGFloat) -> CGImage? {
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else { return nil }
    guard let bitmap = CGContext(data: nil, width: max(1, Int((canvas.width * scale).rounded(.up))),
                                 height: max(1, Int((canvas.height * scale).rounded(.up))), bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    bitmap.scaleBy(x: scale, y: scale)
    let rect = symbolRect(symbol, in: canvas, placement: placement)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
    let tinted = NSImage(size: symbol.size, flipped: false) { bounds in
        symbol.draw(in: bounds)
        color.set()
        bounds.fill(using: .sourceIn)
        return true
    }
    tinted.draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.makeImage()
}

private struct ShimmerBandRepresentable: NSViewRepresentable {
    var highlight: Color, duration: CFTimeInterval
    func makeNSView(context: Context) -> ShimmerBandLayerView { ShimmerBandLayerView(frame: .zero) }
    func updateNSView(_ view: ShimmerBandLayerView, context: Context) {
        let colour = NSColor(highlight)
        view.gradient.colors = [colour.withAlphaComponent(0).cgColor, colour.cgColor, colour.withAlphaComponent(0).cgColor]
        if view.duration != duration { view.duration = duration; view.needsLayout = true }
    }
}
#endif

#if os(iOS) && DEBUG
/// `ripul://perf?touchCensus=1`: where the window's running pulses and the system's flex pan
/// recognisers live, as `[TOUCHCENSUS]` lines. On the 17 Pro Max (18 November 2026) a session
/// row's pulse kept a still Settings at 30 renders a second with the Agents screen not drawn,
/// and each touch's second whole-window hit test came from a `_UIFlexInteractionPanGestureRecognizer`'s
/// `_shouldBegin`; this names their screens. Debug builds only.
public enum TouchCensus {
    @MainActor public static func log() {
        guard !DebugProbes.off else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var pulses = 0, flex = 0
        var recognisers: [String: Int] = [:]
        func controllers(_ view: UIView) -> String {
            var names: [String] = []
            var responder: UIResponder? = view
            while let next = responder, names.count < 4 {
                if let controller = next as? UIViewController {
                    names.append(String(String(describing: type(of: controller)).prefix(70)))
                }
                responder = next.next
            }
            return names.joined(separator: " < ")
        }
        func chain(_ view: UIView) -> String {
            var parts: [String] = []
            var current: UIView? = view
            var depth = 0
            while let each = current, depth < 60 {
                let kind = String(describing: type(of: each))
                if let id = each.accessibilityIdentifier, !id.isEmpty { parts.append("#\(id.prefix(50))") }
                else if kind.contains("Hosting") || kind.contains("Collection") || kind.contains("Scroll")
                            || kind.contains("Transition") || kind.contains("Tab") { parts.append(String(kind.prefix(50))) }
                if each.alpha < 0.01 || each.isHidden { parts.append("(hidden: \(each.isHidden) alpha \(each.alpha))") }
                current = each.superview
                depth += 1
            }
            return parts.prefix(12).joined(separator: " < ")
        }
        func visit(_ view: UIView, in window: UIWindow) {
            for recogniser in view.gestureRecognizers ?? [] {
                let name = String(describing: type(of: recogniser))
                recognisers[name, default: 0] += 1
                if name.contains("Flex") {
                    flex += 1
                    let frame = view.convert(view.bounds, to: window)
                    PerfJournal.append("[TOUCHCENSUS] flex \(name) enabled=\(recogniser.isEnabled) on \(type(of: view)) frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)) | \(chain(view)) | \(controllers(view))")
                }
            }
            if let pulse = view as? PulsingSymbolLayerView, pulse.tint.animation(forKey: "pulse") != nil {
                pulses += 1
                let frame = view.convert(view.bounds, to: window)
                PerfJournal.append("[TOUCHCENSUS] pulse \(pulse.systemName) at \(Int(frame.minX)),\(Int(frame.minY)) canBeDrawn=\(pulse.canBeDrawn) | \(chain(view)) | \(controllers(view))")
            }
            for sub in view.subviews { visit(sub, in: window) }
        }
        for window in windows { visit(window, in: window) }
        let top = recognisers.sorted { $0.value > $1.value }.prefix(14).map { "\($0.key)×\($0.value)" }.joined(separator: ", ")
        PerfJournal.append("[TOUCHCENSUS] windows=\(windows.count) runningPulses=\(pulses) flexRecognisers=\(flex) | \(top)")
    }
}
#endif
