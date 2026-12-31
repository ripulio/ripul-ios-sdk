#if os(iOS)
import RipulUI
import UIKit

/// Every text box of a CMS site, by how it looks, for an agent: what the Sites section's *Text Boxes* sheet shows a person.
///
/// Peter, 31 December 2026: "wouldn't this feature be useful for a tool for you to use, so you could pull that data quite quickly?"
///
/// The site is read as the person signed in here, and its forms are drawn out of sight. Nothing on the screen changes.
public struct RipulSiteTextBoxesTool: NativeTool {
    public let name = "site_text_boxes"
    public let access: NativeToolAccess = .reads
    public let description = "Every text box on a CMS site's forms, found by drawing the forms with the iPhone's own code and grouped by how each box comes out: "
        + "its ground (a grey box, a line under, none), where its name stands, and the size, weight and colour of its words. Use it to check that they are "
        + "styled alike, and to find the odd ones out. With only site: the looks with how many have each, and the names that look different from form to form. "
        + "Add look, name or form for the boxes themselves, each with its form's slug and the path of its settings there, and pictures: true to see them. "
        + "Ripul has to be open on the device."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("site", "The site's id (cms_…), or a branch's, to read that draft"),
        .string("look", "Only boxes of this look: its title as listed, or \"odd\" for the ones that one or two have"),
        .string("name", "Only boxes with this name on their form, such as \"Notes\""),
        .string("form", "Only boxes of this form, by its slug"),
        .bool("pictures", "Also one picture with the boxes listed, up to 24 of them"),
        .bool("dark", "Drawn in the dark")
    )
    public var timeout: TimeInterval { 120 }
    private let account: @MainActor () -> RipulSiteAccount

    public init(account: @escaping @MainActor () -> RipulSiteAccount) { self.account = account }

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        guard let answer = RipulSitesHooks.textBoxes.value else { return ["success": false, "error": "This app was built without the Sites section."] }
        // Nothing is drawn in an app that isn't on the screen.
        guard UIApplication.shared.applicationState != .background else { return ["success": false, "error": "Ripul is in the background on this device. Open it, or ask another."] }
        return try await answer(account(), args)
    }
}
#endif
