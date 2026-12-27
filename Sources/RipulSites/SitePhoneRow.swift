import Foundation
import RipulCmsCore
import RipulUI

/// The phones a site was left with on this device, for the next time it is opened: which iPhones, how each looked, the
/// page it was on, and how they stood.
struct SitePhoneRow: Equatable {
    struct Phone: Equatable {
        var setup: RipulPhoneSetup
        /// Light, dark or as the device, when somebody said so.
        var look: CmsColorMode?
        var pageId: String
        /// Its place on a Mac's desk.
        var origin: CGPoint
    }

    var phones: [Phone]
    /// The one in hand, by its place among them.
    var inHand: Int
    var isSideBySide: Bool
    /// Side by side, they were driven together.
    var isTogether = false

    private static func place(of site: String) -> String { "ripul.sites.phones.\(site)" }
    static func left(at site: String) -> SitePhoneRow? { UserDefaults.standard.dictionary(forKey: place(of: site)).flatMap(SitePhoneRow.init(kept:)) }
    func keep(at site: String) { UserDefaults.standard.set(kept, forKey: Self.place(of: site)) }

    var kept: [String: Any] {
        ["inHand": inHand, "isSideBySide": isSideBySide, "isTogether": isTogether, "phones": phones.map { phone in
            var kept: [String: Any] = ["model": phone.setup.phone.id, "isTurned": phone.setup.isTurned, "page": phone.pageId, "x": phone.origin.x, "y": phone.origin.y]
            if let size = phone.setup.custom { (kept["width"], kept["height"]) = (size.width, size.height) }
            if let look = phone.look { kept["look"] = look.rawValue }
            return kept
        }]
    }

    init?(kept: [String: Any]) {
        guard let phones = kept["phones"] as? [[String: Any]], !phones.isEmpty else { return nil }
        self.phones = phones.compactMap { phone in
            guard let page = phone["page"] as? String else { return nil }
            var setup = RipulPhoneSetup(phone: RipulPhone.all.first { $0.id == phone["model"] as? String } ?? .standard, isTurned: phone["isTurned"] as? Bool ?? false)
            if let width = phone["width"] as? CGFloat, let height = phone["height"] as? CGFloat { setup = setup.resized(to: CGSize(width: width, height: height)) }
            return Phone(setup: setup, look: (phone["look"] as? String).flatMap(CmsColorMode.init), pageId: page, origin: CGPoint(x: phone["x"] as? CGFloat ?? 0, y: phone["y"] as? CGFloat ?? 0))
        }
        inHand = kept["inHand"] as? Int ?? 0
        isSideBySide = kept["isSideBySide"] as? Bool ?? false
        isTogether = kept["isTogether"] as? Bool ?? false
    }

    init(phones: [Phone], inHand: Int = 0, isSideBySide: Bool = false, isTogether: Bool = false) {
        (self.phones, self.inHand, self.isSideBySide, self.isTogether) = (phones, inHand, isSideBySide, isTogether)
    }
}

#if os(iOS)
extension SiteWorkspace {
    /// The phones the site was left with here, each on its page if the site still has it, or one on the home page.
    func openPhones() {
        let pages = pages
        guard phones.isEmpty, let home = pages.first(where: \.isHome) ?? pages.first else { return }
        guard let row = SitePhoneRow.left(at: editor.siteId), !row.phones.isEmpty else { open(home); return }
        for left in row.phones {
            let phone = open(pages.first { $0.id == left.pageId } ?? home, on: left.setup)
            (phone.look, phone.origin) = (left.look, left.origin)
        }
        activeID = phones[min(max(row.inHand, 0), phones.count - 1)].id
        isWide = row.isSideBySide
        #if targetEnvironment(macCatalyst)
        isTogether = row.isTogether && phones.count > 1
        #else
        isTogether = row.isTogether && row.isSideBySide && phones.count > 1
        #endif
    }

    /// The app this is running in is no phone of the desk's.
    func keepPhones() {
        guard app == nil, !phones.isEmpty else { return }
        SitePhoneRow(phones: phones.map { .init(setup: $0.setup, look: $0.look, pageId: $0.pageId, origin: $0.origin) },
                     inHand: phones.firstIndex { $0.id == active?.id } ?? 0, isSideBySide: isWide, isTogether: isTogether).keep(at: editor.siteId)
    }
}
#endif
