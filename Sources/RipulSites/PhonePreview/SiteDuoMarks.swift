#if os(iOS)
import UIKit
import RipulUI

/// What a Duo's screen has in the corner iOS keeps clear: its camera, and the time under it or beside it. Without them a
/// pretend Duo has an empty strip there, and looks like a page that doesn't fit. Nothing for any other phone.
final class SiteDuoMarks: UIView {
    private let camera = CAShapeLayer(), time = UILabel()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        camera.fillColor = UIColor.black.cgColor // theme-exempt: a hole in a phone's screen
        layer.addSublayer(camera)
        time.text = "9:41"
        time.font = .systemFont(ofSize: 17, weight: .semibold) // theme-exempt: iOS's own clock
        time.textColor = .label // theme-exempt: iOS's own clock
        time.textAlignment = .center
        addSubview(time)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    /// As the page in front asks for it: light over a header in the brand's colour, which runs on under it.
    var isLight = false {
        didSet { if isLight != oldValue { time.textColor = isLight ? .white : .label } } // theme-exempt: iOS's own clock
    }

    /// The corner of each, as its simulator gives it. Open on its side the camera is not on the screen that shows.
    func show(_ setup: RipulPhoneSetup) {
        let size = setup.size, isOpen = setup.phone.id == "iphone-duo-open"
        isHidden = setup.phone.family != "iPhone Duo" || setup.custom != nil
        guard !isHidden else { return }
        frame = CGRect(origin: .zero, size: size)
        let clock: CGRect, hole: CGRect?
        switch (isOpen, setup.isTurned) {
        case (false, false): (clock, hole) = (CGRect(x: size.width - 84, y: 84, width: 84, height: 24), CGRect(x: size.width - 66, y: 29, width: 37, height: 37))
        case (false, true): (clock, hole) = (CGRect(x: 0, y: 84, width: 84, height: 24), CGRect(x: 29, y: 29, width: 37, height: 37))
        case (true, false): (clock, hole) = (CGRect(x: size.width - 134, y: 36, width: 70, height: 24), CGRect(x: size.width - 60, y: 29, width: 37, height: 37))
        case (true, true): (clock, hole) = (CGRect(x: size.width - 84, y: 46, width: 84, height: 24), nil)
        }
        time.frame = clock
        camera.path = hole.map { UIBezierPath(ovalIn: $0).cgPath }
    }
}
#endif
