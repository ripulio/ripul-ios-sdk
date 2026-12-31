#if os(iOS)
import RipulUI
import UIKit

/// Every button of a CMS site by how it looks, or every text box, for an agent: what the Sites section's *Compare* sheet shows a
/// person.
///
/// Peter, 31 December 2026: "wouldn't this feature be useful for a tool for you to use, so you could pull that data quite quickly?"
///
/// The site is read as the person signed in here, and its pages and forms are drawn out of sight. Nothing on the screen changes.
public struct RipulSiteCompareTool: NativeTool {
    public let name = "site_compare"
    public let access: NativeToolAccess = .reads
    public let description = "Every button on a CMS site's pages and forms, or every text box, found by drawing them with the iPhone's own code and grouped by how each "
        + "comes out: a button's ground, corners, height and words; a text box's ground, where its name stands and its words. Use it to check that they are styled "
        + "alike, and to find the odd ones out. With only site and kind: the looks with how many have each, and the names that look different from place to place. "
        + "Add look, name or place for the things themselves, each with its block or form and the path of its settings there, and pictures: true to see them. "
        + "What iOS draws itself (the bars, menus, swipes and alerts) isn't among them. Ripul has to be open on the device."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("site", "The site's id (cms_…), or a branch's, to read that draft"),
        .string("kind", "buttons or boxes (text boxes)"),
        .string("look", "Only things of this look: its title as listed, or \"odd\" for the ones that one or two have"),
        .string("name", "Only things that say this, or are called it: a button's words, such as \"Add job\", or a box's name"),
        .string("place", "Only things on this page or form, by its title, its page id or its form's slug"),
        .bool("pictures", "Also one picture with the things listed, up to 24 of them"),
        .bool("dark", "Drawn in the dark")
    )
    public var timeout: TimeInterval { 120 }
    private let account: @MainActor () -> RipulSiteAccount

    public init(account: @escaping @MainActor () -> RipulSiteAccount) { self.account = account }

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        guard let answer = RipulSitesHooks.compare.value else { return ["success": false, "error": "This app was built without the Sites section."] }
        // Nothing is drawn in an app that isn't on the screen.
        guard UIApplication.shared.applicationState != .background else { return ["success": false, "error": "Ripul is in the background on this device. Open it, or ask another."] }
        return try await answer(account(), args)
    }
}
#endif
