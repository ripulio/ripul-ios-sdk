#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// The one place every phone hears from about what is around it.
///
/// SwiftUI makes a screen again from the start when the SwiftUI around it is another's: a phone taken from its desk to the
/// window over the app was back on its first page, with nothing typed and nothing chosen. It hears whose it is from the
/// traits that come down from the view it stands in. So each phone is given those of this view instead, which stays where
/// it is for as long as the app does.
struct SitePhoneGround: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Ground { Ground() }
    func updateUIViewController(_ ground: Ground, context: Context) {}

    final class Ground: UIViewController {
        private(set) static weak var current: Ground?
        private let stands = NSHashTable<UIViewController>.weakObjects()

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            Ground.current = self
        }

        /// What is in `stand` stands here, wherever it is shown.
        func holds(_ stand: UIViewController) {
            stands.add(stand)
            give(to: stand)
        }

        /// Light or dark, the size of the text: what changes for the app changes for every phone.
        override func traitCollectionDidChange(_ previous: UITraitCollection?) {
            super.traitCollectionDidChange(previous)
            stands.allObjects.forEach(give)
        }

        /// All of them, and by the older way: the one that matters is SwiftUI's own, which can't be asked for by name.
        private func give(to stand: UIViewController) { stand.parent?.setOverrideTraitCollection(traitCollection, forChild: stand) }
    }
}
#endif
