import Foundation
#if os(iOS)
import LinkPresentation
import UIKit
#endif

/// `open: { share: { title, text, url } }`: the system's share sheet, with the site's words, a link, or both.
/// Twin of the web's `CardOpenShare`, which uses the browser's own.
package struct CmsShare: Equatable {
    /// What the sheet, and an email made from it, is called.
    var title: String?
    var text: String?
    /// Only a web address is one.
    var url: String?

    init(title: String? = nil, text: String? = nil, url: String? = nil) {
        self.title = title
        self.text = text
        self.url = url
    }

    /// Nil when there is nothing in it to share.
    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        self.init(title: o.string("title"), text: o.string("text"), url: o.string("url"))
        guard [title, text, url].contains(where: { $0?.isEmpty == false }) else { return nil }
    }

    /// Its `{column}` slots filled from a row, and what came out empty left out. Nil when that is all of it.
    func filled(_ fill: (String) -> String) -> CmsShare? {
        func part(_ template: String?) -> String? {
            template.map(fill)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        let link = part(url).flatMap { $0.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) == nil ? nil : $0 }
        let share = CmsShare(title: part(title), text: part(text), url: link)
        return share.message == nil ? nil : share
    }

    /// One message, the link under the words: an app that takes only the first of several things sent then keeps both.
    var message: String? {
        let lines = [text, url].compactMap { $0 }
        return lines.isEmpty ? title : lines.joined(separator: "\n")
    }

    @MainActor
    func present() {
        #if os(iOS)
        guard let message,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var top = (scene.keyWindow ?? scene.windows.first)?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        // A link alone goes as one, so the sheet and the message it makes show what it opens.
        let item: Any = text == nil ? url.flatMap(URL.init(string:)) ?? message : message
        let sheet = UIActivityViewController(activityItems: [CmsShareItem(item, title: title)], applicationActivities: nil)
        // Where there is room for a popover it needs somewhere to come from.
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
        #endif
    }
}

#if os(iOS)
/// What is shared, with its title at the top of the sheet and as an email's subject.
private final class CmsShareItem: NSObject, UIActivityItemSource {
    private let item: Any
    private let title: String?

    init(_ item: Any, title: String?) {
        self.item = item
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { item }
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { item }
    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String { title ?? "" }
    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        guard let title else { return nil }
        let about = LPLinkMetadata()
        about.title = title
        about.originalURL = item as? URL
        about.url = item as? URL
        about.iconProvider = CmsSiteApp.icon.map(NSItemProvider.init(object:))
        return about
    }
}
#endif

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
