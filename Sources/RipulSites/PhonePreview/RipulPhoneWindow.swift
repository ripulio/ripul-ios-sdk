#if targetEnvironment(macCatalyst)
import UIKit
import RipulAgentCore

/// The phone in a preview: a window of its own, the phone's size, over the app's window and in
/// the same scene. It has to be a window: popovers, sheets and the tab bar measure the window
/// they are in, so a view in a frame gets the Mac window's answers.
final class RipulPhoneWindow: UIWindow, RipulPreviewWindow {
    /// Off while its blocks are being edited: a click on the phone picks a block, and the keys stay
    /// with the app around it (Delete, the arrows, Undo).
    var takesKeyboard = true
    /// The part of the phone the app shows, in the phone's own points; nil for all of it. The rest is
    /// neither drawn nor clicked: it is under the app's own bars, which a window stands in front of.
    var visible: CGRect? {
        didSet {
            guard visible != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let visible {
                let shape = layer.mask ?? CALayer()
                shape.backgroundColor = UIColor.black.cgColor // theme-exempt: a mask's alpha
                shape.frame = visible
                if layer.mask == nil { layer.mask = shape }
            } else {
                layer.mask = nil
            }
            CATransaction.commit()
        }
    }

    private let cutout = CALayer()
    private let duo = SiteDuoMarks()
    private(set) var setup = RipulPhoneSetup()

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        RipulPhoneSystemParts.install()
        clipsToBounds = true
        layer.cornerCurve = .continuous
        backgroundColor = .systemBackground // theme-exempt: an app of its own, not Ripul's theme
        traitOverrides[RipulPhoneTrait.self] = setup
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        // iOS's switches, buttons and pickers. `.phone` overflows the stack in a SwiftUI form
        // (macOS 26.6), and `.pad` at a compact width draws the same controls. It relies on
        // `RipulPhoneSystemParts` to keep what opens inside, or the first sheet stops the app.
        traitOverrides.userInterfaceIdiom = .pad
        #endif
        cutout.backgroundColor = UIColor.black.cgColor // theme-exempt: a hole in the screen
        cutout.cornerCurve = .continuous
        // Above everything the site draws, pop-ups included, and never in the way of a click.
        cutout.zPosition = 100_000
        layer.addSublayer(cutout)
        duo.layer.zPosition = 100_000
        addSubview(duo)
        isHidden = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made with a scene") }

    override var canBecomeKey: Bool { takesKeyboard }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && visible?.contains(point) ?? true
    }

    /// What every view in it is told: the phone's, not the Mac window's title bar.
    override var safeAreaInsets: UIEdgeInsets {
        let insets = setup.insets
        return UIEdgeInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
    }

    /// An iPhone's tab bar floats 21 points off the bottom, over part of the 34 kept clear for its
    /// home bar (read from each model's simulator). UIKit learns that overlap from the device, and a
    /// Mac has none, so its tab bar keeps clear of all 34 and is moved down the rest. The room it
    /// keeps for itself at the foot of a page is still 13 points more than an iPhone's.
    func seat(_ tabs: UITabBarController) {
        guard let layer = tabs.tabBar.superview?.layer else { return }
        let drop = CATransform3DMakeTranslation(0, max(0, setup.insets.bottom - 21), 0)
        if !CATransform3DEqualToTransform(layer.sublayerTransform, drop) { layer.sublayerTransform = drop }
    }

    /// Lays the phone out at its own size, drawn smaller where the app's window has less room.
    func show(_ next: RipulPhoneSetup, centredAt centre: CGPoint, scale: CGFloat) {
        let insetsChanged = next.insets != setup.insets
        let resized = next.size != bounds.size
        if next != setup { traitOverrides[RipulPhoneTrait.self] = next }
        setup = next
        UIView.performWithoutAnimation {
            transform = .identity
            if resized { bounds = CGRect(origin: .zero, size: next.size) }
            center = centre
            transform = CGAffineTransform(scaleX: scale, y: scale)
            traitOverrides.horizontalSizeClass = next.isCompactWidth ? .compact : .regular
            traitOverrides.verticalSizeClass = next.isCompactHeight ? .compact : .regular
            layer.cornerRadius = next.phone.corner
            placeCutout()
            if insetsChanged { rootViewController?.view.setNeedsLayout(); setNeedsLayout() }
        }
    }

    override var isHidden: Bool {
        didSet { if oldValue, !isHidden { settleTabBars() } }
    }

    /// Taken off the screen for good: nothing of it is left to draw, or to hold the keyboard.
    func close() {
        guard windowScene != nil else { return }
        if isKeyWindow { windowScene?.windows.first { $0 !== self && !$0.isHidden }?.makeKey() }
        rootViewController?.dismiss(animated: false)
        rootViewController = nil
        isHidden = true
        windowScene = nil
    }

    private func placeCutout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let size = bounds.size
        duo.show(setup)
        switch setup.phone.cutout {
        case .none:
            cutout.isHidden = true
        case .island:
            let long: CGFloat = 126, short: CGFloat = 37, gap: CGFloat = 14
            cutout.isHidden = false
            cutout.cornerRadius = short / 2
            cutout.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            cutout.frame = setup.isTurned ? CGRect(x: gap, y: (size.height - long) / 2, width: short, height: long)
                                          : CGRect(x: (size.width - long) / 2, y: gap, width: long, height: short)
        case .notch:
            let long: CGFloat = 162, short: CGFloat = 33
            cutout.isHidden = false
            cutout.cornerRadius = 20
            cutout.maskedCorners = setup.isTurned ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner] : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            cutout.frame = setup.isTurned ? CGRect(x: 0, y: (size.height - long) / 2, width: short, height: long)
                                          : CGRect(x: (size.width - long) / 2, y: 0, width: long, height: short)
        }
    }
}
#endif
