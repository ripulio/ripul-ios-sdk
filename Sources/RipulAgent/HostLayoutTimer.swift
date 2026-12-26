#if canImport(UIKit)
import QuartzCore
import SwiftUI
import UIKit

/// A hosting controller whose layouts `HostLayoutTimer` times under `timerName`, in Debug builds.
/// In a release build it is a plain `UIHostingController`.
///
/// The open's late frames on the 15 Pro Max were mostly SwiftUI updating its graph inside
/// `_UIHostingView.layoutSubviews` (43-47% of the main thread, fz2, 17 November 2026), and a
/// profile can't say which hosting view: the window's root, the Agents screen's own layer, or
/// the session list's. This one names itself.
open class TimedHostingController: UIHostingController<AnyView> {
    public var timerName = "host"

    #if DEBUG
    override open func viewWillLayoutSubviews() {
        HostLayoutTimer.enter(timerName)
        super.viewWillLayoutSubviews()
    }

    override open func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        HostLayoutTimer.exit(timerName)
    }
    #endif
}
#endif
