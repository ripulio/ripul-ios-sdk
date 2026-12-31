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
    public let description = "Everything on a CMS site's pages and forms that a question means, drawn with the iPhone's own code and grouped by how it comes out. Use it to check that things are "
        + "styled alike, and to find the odd ones out. Ask one that is there already with kind (buttons, boxes), or make any other with same and compare. Each piece of a page has facts: "
        + "is (text, icon, badge, image, card, button, textBox, row, stack …), pressed (yes, no, inside), says (one, symbol, more), themed (no: a colour written out by hand), place (a page's id), "
        + "size, weight (400…900), ink (#373635), under (filled #6F2D80, lined #…, none), corners (15, full, square), height, symbol, and set.<setting> for each setting it has, such as set.color or "
        + "set.style. Headings are same {is: text, pressed: no, size: 17}, compare [ink, weight]. The answer has the looks with how many have each, and the names that look different from place "
        + "to place. Add look, name or place for the things themselves, with all their facts and where they are set, and pictures: true to see them. "
        + "What iOS draws itself (the bars, menus, swipes and alerts) isn't among them, and of a form only its buttons and text boxes. Ripul has to be open on the device."
    public let inputSchema: [String: Any] = {
        var schema = ToolSchema.object(
            .string("site", "The site's id (cms_…), or a branch's, to read that draft"),
            .string("kind", "A question that is there already: buttons or boxes (text boxes)"),
            .array("compare", "With same: the facts that they are put in groups by, what tells most first", items: ["type": "string"]),
            .string("look", "Only things of this look: its title as listed, or \"odd\" for the ones that one or two have"),
            .string("name", "Only things that say this, or are called it: a button's words, such as \"Add job\", or a box's name"),
            .string("place", "Only things on this page or form, by its title, its page id or its form's slug"),
            .bool("pictures", "Also one picture with the things listed, up to 24 of them"),
            .bool("dark", "Drawn in the dark")
        )
        var properties = schema["properties"] as? [String: Any] ?? [:]
        properties["same"] = ["type": "object", "description": "In place of kind: what has to be the same, by fact, each a value or a list of the ones that will do"]
        schema["properties"] = properties
        return schema
    }()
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
