import SwiftUI

private struct CmsKeepsSectionsInPlaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// See `View.cmsKeepsSectionsInPlace(_:)`.
    package var cmsKeepsSectionsInPlace: Bool {
        get { self[CmsKeepsSectionsInPlaceKey.self] }
        set { self[CmsKeepsSectionsInPlaceKey.self] = newValue }
    }
}

extension View {
    /// For a CMS page that can be uncovered at any moment, with no frame to spare for it: an
    /// app's drawer, which the page over it slides off under a finger.
    ///
    /// A CMS page whose screen is not shown (`screenIsShown`) hides its sections, and lays out
    /// and catches up when it is shown. One kept in place stays laid out and up to date while
    /// it is not shown, and the host sees to it that it is not drawn (its opacity). Its rows
    /// are told the same as any page's, so nothing in them runs meanwhile, and VoiceOver
    /// passes over it.
    ///
    /// Without this the Ripul app's drawer came out from under the page with no rows until the
    /// swipe had landed. Told instead that it was shown as the page began to move, it cost that
    /// frame 10 to 20 ms on an iPhone 12, as every view in it that reads the environment looked
    /// again (22 December 2026).
    public func cmsKeepsSectionsInPlace(_ keeps: Bool = true) -> some View {
        environment(\.cmsKeepsSectionsInPlace, keeps)
    }
}
