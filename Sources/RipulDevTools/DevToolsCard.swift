import Foundation
import RipulCmsUI
import RipulAgentCore

/// The card at the foot of a site's Settings page. It is put on the page as the app draws it, in the
/// look of the page's own cards, and never into the site.
enum DevToolsCard {
    /// What its tap opens, among the app's own actions.
    static let action = "ripul.developerTools"
    static let blockId = "ripul_developer_tools"

    static func added(to site: CmsSiteSnapshot, page slug: String) -> CmsSiteSnapshot {
        guard let index = site.pages.firstIndex(where: { $0.slug == slug }), let blocks = site.pages[index].blocks,
              let with = adding(card(like: blocks.allBlocks().first { $0.type == "cards" }), to: blocks) else { return site }
        var site = site
        site.pages[index].blocks = with
        site.digest += "+tools"
        return site
    }

    /// At the end of the page: of its main region, when it has regions.
    private static func adding(_ card: CmsBlock, to blocks: CmsPageBlocks) -> CmsPageBlocks? {
        switch blocks {
        case .list(let items, let frame):
            return .list(items: items + [card], frame: frame)
        case .template(let id, var slots, let frame):
            guard let name = main(of: slots), let region = slots[name].flatMap({ adding(card, to: $0) }) else { return nil }
            slots[name] = region
            return .template(templateId: id, slots: slots, frame: frame)
        case .sidebar(let variant, var slots, let frame):
            guard let name = main(of: slots), let region = slots[name].flatMap({ adding(card, to: $0) }) else { return nil }
            slots[name] = region
            return .sidebar(variant: variant, slots: slots, frame: frame)
        case .canvas, .carousel:
            return nil
        }
    }

    private static func main(of slots: [String: CmsPageBlocks]) -> String? { slots["main"] == nil ? slots.keys.sorted().first : "main" }

    private static func card(like other: CmsBlock?) -> CmsBlock {
        var props: [String: CmsJSON] = ["display": .string("stack"), "items": .array([.object(["card": .object([
            "id": .string("tools"),
            "title": .string("Developer tools"),
            "body": .string("Edit this app’s pages, and see which build this is"),
            "tap": .object(["open": .object(["host": .string(action)])]),
            "layout": layout,
        ])])])]
        if let style = other?.props["cardStyle"] { props["cardStyle"] = style }
        return CmsBlock(id: blockId, slug: blockId, name: "Developer tools", type: "cards", props: props, frame: other?.frame)
    }

    /// An icon, then the words, in the site's own type and colours.
    private static let layout: CmsJSON = .object([
        "kind": .string("row"), "gap": .string("lg"), "align": .string("center"), "minHeight": .number(44), "stackAtLargeText": .bool(true),
        "children": .array([
            .object(["kind": .string("icon"), "id": .string("mark"), "sf": .string("hammer"), "size": .number(23), "width": .number(23), "height": .number(23), "color": .string("text")]),
            .object(["kind": .string("stack"), "id": .string("words"), "gap": .string("xs"), "padding": .object(["leading": .string("xs")]), "children": .array([
                .object(["kind": .string("text"), "id": .string("title"), "text": .string("Developer tools"), "style": .string("headline"), "weight": .string("semibold"), "color": .string("text")]),
                .object(["kind": .string("text"), "id": .string("body"), "text": .string("Edit this app’s pages, and see which build this is"), "style": .string("footnote"), "color": .string("mutedText")]),
            ])]),
        ]),
    ])
}
