import Combine
import SwiftUI

/// What a dev build lays over the site its app is running (`RipulDevTools`): a draft drawn in the
/// live site's place while it is edited, and a card of its own on a page. None of it reaches the
/// site. An app without one, which is every app people use, draws its site as the server has it.
@MainActor
package final class CmsSiteOverlay {
    /// The site to draw, made from the one the server gave. Set, the app is drawn again at once,
    /// each page where it is. What it returns has a digest of its own whenever it differs.
    package var redraw: ((CmsSiteSnapshot) -> CmsSiteSnapshot)? { didSet { changed.send() } }
    /// Draw the app in this theme instead of the site's, to try it out. Nil gives it its own back.
    @Published package var theme: CmsPortalThemeConfig?
    /// Whose version of the theme the app is drawn in, to see another platform's.
    @Published package var platform = CmsThemePlatform.ios
    /// What the overlay's own cards do, by the name in their `open.host`.
    package var actions: [String: @MainActor () -> Void] = [:]
    /// Where each block is on screen, and the app's runtime.
    package let places = CmsBlockPlaces()
    /// Moves the app between its pages.
    package internal(set) weak var controller: CmsAppController?

    let changed = PassthroughSubject<Void, Never>()

    package init() {}

    /// Draw this in the live site's place. The Home Screen widgets stay the live site's.
    package func draw(_ site: CmsSiteSnapshot) {
        redraw = { live in
            var site = site
            site.widgets = live.widgets
            return site
        }
    }
}

private struct CmsSiteOverlayKey: EnvironmentKey { static let defaultValue: CmsSiteOverlay? = nil }

extension EnvironmentValues {
    /// Set around a `CmsAppView` before it first appears, and kept for as long as it is there.
    package var cmsSiteOverlay: CmsSiteOverlay? {
        get { self[CmsSiteOverlayKey.self] }
        set { self[CmsSiteOverlayKey.self] = newValue }
    }
}
