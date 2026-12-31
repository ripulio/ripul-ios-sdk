import SwiftUI

/// Twin of `navShared.tsx`'s NavItem — ONE recursive item model shared by
/// the Top Nav and Sidebar Nav twins, decoded from raw persisted props.
struct CmsNavItem: Identifiable {
    let id = UUID()
    var label: String
    var icon: String?
    /// A tab's, while it is the one that is open. With it `icon` is drawn as it is named, an outline; with none iOS fills them all.
    var activeIcon: String? = nil
    /// A line under the label (the link list's subtitle).
    var description: String? = nil
    var targetPageSlug: String?
    /// Native host screen route id (interleaved with CMS pages in `CmsAppView` v2).
    var hostRoute: String? = nil
    /// Optional logical group name for overflow sheets and sidebars (e.g. `"machine"`).
    var group: String? = nil
    /// Optional hint that the native host should hide this item when no account is signed in.
    var requiresAccount: Bool = false
    /// `<gridSlug>:<viewId>` — carried with the navigation; the target
    /// page's gridViewSwitcher pre-selects that view on arrival.
    var targetViewRef: String?
    var url: String?
    /// 'link' (default) navigates; 'switchGridView' runs natively;
    /// 'mutation'/'exportSheet'/'exportAllSheets' need machinery that has
    /// no native twin yet — those items render disabled.
    var actionType: String
    var targetGridId: String?
    var targetViewId: String?
    var children: [CmsNavItem]
    var align: String?
    var divider: Bool
    /// Group heading — a non-tappable label over a group (its children, or
    /// the entries after it up to the next heading). A bar shows a separator.
    var heading: Bool = false
    /// Small pill text ("New", "Due Fri", a count). May hold `@query.column`
    /// tokens — resolve with `badgeText(runtime:)`.
    var badge: String? = nil
    /// neutral | primary | warning | error | success (nil = per-context default).
    var badgeTone: String? = nil
    /// Top bar: icon-only entry (the label becomes the accessibility label).
    var iconOnly: Bool = false
    /// A block shown in the item's place (`item.block`: a bell, an account
    /// avatar), rendered through the block registry.
    var embed: CmsBlock? = nil
    /// everyone | members | roles (navVisibility.ts).
    var visibility: String? = nil
    var requiredRoles: [String] = []
    /// `platforms: ('web' | 'native')[]`: where the item shows; nil is both.
    var platforms: [String]? = nil
    /// A picture from an image chain (`image.chain`, as a grid column's): the
    /// link list draws it in the style's picture slot instead of the icon.
    /// Each entry's `column` names one of the item's own fields (an item has
    /// no data row), so `{ source, column: "label" }` asks the site's image
    /// source by the label.
    var imageChain: [CmsCalendarDecorations.ImageEntry] = []
    /// The item's raw fields, the "row" its image chain reads.
    var fields: [String: CmsJSON] = [:]

    static func decode(_ json: CmsJSON) -> CmsNavItem? {
        guard let obj = json.objectValue else { return nil }
        // Authoring slot placeholders resolve via portal-shell contributions
        // on the web — no native twin, so they render as nothing.
        if obj.string("slotId") != nil { return nil }
        return CmsNavItem(
            label: obj.string("label") ?? "",
            icon: obj.string("icon"),
            activeIcon: obj.string("activeIcon").flatMap { $0.isEmpty ? nil : $0 },
            description: obj.string("description").flatMap { $0.isEmpty ? nil : $0 },
            targetPageSlug: obj.string("targetPageSlug").flatMap { $0.isEmpty ? nil : $0 },
            hostRoute: obj.string("hostRoute").flatMap { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t },
            group: obj.string("group").flatMap { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t },
            requiresAccount: obj.bool("requiresAccount") ?? false,
            targetViewRef: obj.string("targetViewRef").flatMap { $0.isEmpty ? nil : $0 },
            url: obj.string("url").flatMap { $0.isEmpty ? nil : $0 },
            actionType: obj.string("actionType") ?? "link",
            targetGridId: obj.string("targetGridId"),
            targetViewId: obj.string("targetViewId"),
            children: decodeList(obj["children"]),
            align: obj.string("align"),
            divider: obj.bool("divider") ?? false,
            heading: obj.bool("heading") ?? false,
            badge: obj.string("badge"),
            badgeTone: obj.string("badgeTone"),
            iconOnly: obj.bool("iconOnly") ?? false,
            embed: embedBlock(obj["block"], id: nil),
            visibility: obj.string("visibility"),
            requiredRoles: obj["requiredRoles"]?.arrayValue?.compactMap(\.stringValue) ?? [],
            platforms: obj["platforms"]?.arrayValue?.compactMap(\.stringValue),
            imageChain: CmsCalendarDecorations.imageChain(obj["image"]?.objectValue?["chain"]),
            fields: obj
        )
    }

    /// An embedded block definition (`{ type, props }`) as a renderable block.
    static func embedBlock(_ json: CmsJSON?, id: String? = nil) -> CmsBlock? {
        guard let obj = json?.objectValue, let type = obj.string("type") else { return nil }
        return CmsBlock(
            id: id ?? "embed:\(type)", slug: nil, name: nil, hidden: nil, visibleOn: nil, type: type,
            props: obj.object("props") ?? [:], frame: nil, position: nil, children: nil, bindings: nil
        )
    }

    /// `canViewNavItem` (navVisibility.ts): designers see everything; an
    /// empty role list never falls back to "all members".
    /// Shown in the native apps: `platforms` unset, or listing `native`
    /// (WAC's web-only Account tab is skipped where the host has its own).
    var showsNatively: Bool { platforms?.contains("native") ?? true }

    func canView(membership: CmsPortalMembership?, canDesign: Bool) -> Bool {
        guard let visibility, visibility != "everyone", !canDesign else { return true }
        if let role = membership?.role, CmsPageVisibility.bypassRoles.contains(role) { return true }
        if visibility == "members" { return membership?.isMember == true }
        guard !requiredRoles.isEmpty else { return false }
        if requiredRoles.contains(CmsPageVisibility.publicRole) { return true }
        guard let role = membership?.role else { return false }
        return requiredRoles.contains(role)
    }

    /// `resolveVisibleNavItems`: hidden items take their submenu with them.
    static func visible(_ items: [CmsNavItem], membership: CmsPortalMembership?, canDesign: Bool) -> [CmsNavItem] {
        items.compactMap { item in
            guard item.canView(membership: membership, canDesign: canDesign) else { return nil }
            var copy = item
            copy.children = visible(item.children, membership: membership, canDesign: canDesign)
            return copy
        }
    }

    static func decodeList(_ json: CmsJSON?) -> [CmsNavItem] {
        guard case .array(let raw)? = json else { return [] }
        return tidy(raw.compactMap(decode))
    }

    /// Mirror of the web's `tidyNavItems` heading rule: a heading with no
    /// children of its own whose following run (same placement zone, up to
    /// the next heading) is empty is dropped, so no label sits over nothing.
    static func tidy(_ items: [CmsNavItem]) -> [CmsNavItem] {
        items.enumerated().filter { index, item in
            guard item.heading, item.children.isEmpty else { return true }
            for sibling in items[(index + 1)...] where sibling.align == item.align {
                return !sibling.heading
            }
            return false
        }.map(\.element)
    }

    /// Menus group by `Section`, so give each flat heading (one without
    /// children) the run of entries after it, up to the next heading — the
    /// web's group rule made structural.
    static func foldHeadings(_ items: [CmsNavItem]) -> [CmsNavItem] {
        var out: [CmsNavItem] = []
        var open: CmsNavItem?
        for item in items {
            if item.heading {
                if let group = open { out.append(group) }
                if item.children.isEmpty {
                    open = item
                } else {
                    open = nil
                    out.append(item)
                }
            } else if open != nil {
                open?.children.append(item)
            } else {
                out.append(item)
            }
        }
        if let group = open { out.append(group) }
        return out
    }

    /// The badge to show: tokens resolved; nil when blank, "0", or a token
    /// still unresolved (never leak `@query.column` into a pill).
    @MainActor
    func badgeText(runtime: CmsRuntime) -> String? {
        guard let raw = badge else { return nil }
        let text = runtime.resolveTemplate(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == "0" { return nil }
        if text.contains(#/@[A-Za-z_]\w*\.[A-Za-z_]\w*/#) { return nil }
        return text
    }

    /// What the item's picture loads, in order; empty without an image chain.
    var pictureCandidates: [CmsCalendarDecorations.ImageCandidate] {
        CmsCalendarDecorations.imageCandidates(fields, imageChain)
    }

    var isActive: Bool { false } // active = current page; computed at render

    /// Can the native renderer act on this item today?
    var isActionable: Bool {
        switch actionType {
        case "link": return targetPageSlug != nil || hostRoute != nil || url != nil || !children.isEmpty
        case "switchGridView": return targetGridId != nil && targetViewId != nil
        default: return false // mutation / exports await the mutations client
        }
    }

    /// Perform the item's action. Returns false when nothing ran.
    @MainActor
    @discardableResult
    func perform(runtime: CmsRuntime, openURL: OpenURLAction) -> Bool {
        switch actionType {
        case "switchGridView":
            guard let grid = targetGridId, let view = targetViewId else { return false }
            runtime.gridViewRequest = CmsRuntime.GridViewRequest(gridId: grid, viewId: view)
            return true
        case "link":
            if let slug = targetPageSlug {
                runtime.navigate(toPage: slug, viewRef: targetViewRef)
                return true
            }
            if let hostRoute {
                runtime.navigate(toHost: hostRoute)
                return true
            }
            if let url = url.flatMap(URL.init(string:)) {
                openURL(url)
                return true
            }
            return false
        default:
            return false
        }
    }
}

/// A nav entry's badge (navShared.tsx `NavBadge`): a soft-tint pill with
/// tone-coloured text, or — `bubble` — a solid count for an icon's corner.
struct CmsNavBadge: View {
    let text: String
    let tone: String?
    var bubble: Bool = false
    @EnvironmentObject var runtime: CmsRuntime

    private var colors: (bg: Color, fg: Color) {
        let theme = runtime.theme
        let resolved = tone ?? (bubble ? "primary" : "neutral")
        let toneColor: Color? = {
            switch resolved {
            case "primary": return theme.primary
            case "warning": return theme.warning
            case "error": return theme.error
            case "success": return theme.success
            default: return nil
            }
        }()
        guard let toneColor else {
            return bubble
                ? (theme.textSecondary, theme.paper)
                : (theme.textPrimary.opacity(theme.isDark ? 0.12 : 0.07), theme.textSecondary)
        }
        if bubble {
            return (toneColor, resolved == "primary" ? theme.primaryContrast : .white)
        }
        return (toneColor.opacity(theme.isDark ? 0.22 : 0.13), toneColor)
    }

    var body: some View {
        let c = colors
        Text(text)
            .font(runtime.theme.font(exactly: bubble ? 10 : 11, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(c.fg)
            .padding(.horizontal, bubble ? 4 : 7)
            .frame(minWidth: bubble ? 16 : nil, minHeight: bubble ? 16 : 20)
            .background(Capsule().fill(c.bg))
            .cmsInspectorID(bubble ? "Cms.nav.badgeBubble" : "Cms.nav.badge")
    }
}

/// The nav icon registry (`iconRegistry.tsx` NAV_ICONS keys) mapped to SF
/// Symbols — semantic equivalents, not glyph clones. Unknown keys render
/// no icon, like an unset one.
package enum CmsNavIcon {
    static var symbols: [String: String] { CmsIconSymbols.table }

    /// The SF Symbol for a nav icon key; a key the table lacks that is itself an
    /// SF Symbol's name (`hammer`) is used as it is, so a site's icon never draws blank
    /// when iOS has one by that name.
    package static func symbol(for key: String?) -> String? {
        guard let key, !key.isEmpty else { return nil }
        if let mapped = symbols[key] { return mapped }
        #if canImport(UIKit)
        return UIImage(systemName: key) != nil ? key : nil
        #else
        return nil
        #endif
    }
}
