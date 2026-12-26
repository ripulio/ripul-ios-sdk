import SwiftUI

/// Native twin of `hostSlot` (`HostSlotBlock.tsx`): mounts a host-app-registered
/// SwiftUI view for `slotKey` (with optional static `params`), falling back
/// cleanly to `fallback` (or `EmptyView()`) if the host does not supply that slot.
struct CmsHostSlotBlockView: View {
    let block: CmsBlock
    var axis: Axis = .vertical
    @EnvironmentObject private var runtime: CmsRuntime

    var body: some View {
        let props = runtime.resolvedProps(for: block)
        let slotKey = props.string("slotKey") ?? ""
        let params = props.object("params") ?? [:]
        let fillHeight = props.bool("fillHeight") == true
        let fillsWidth = axis == .vertical || block.frame?.size == "fill"
        if !slotKey.isEmpty, let builder = runtime.hostSlots[slotKey] {
            if fillHeight {
                builder(params)
                    .frame(maxWidth: fillsWidth ? .infinity : nil, maxHeight: .infinity)
                    .modifier(CmsNameAround(isKept: true))
                    .cmsInspectorID("Cms.hostSlot.\(slotKey)")
            } else {
                builder(params)
                    .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
                    .modifier(CmsNameAround(isKept: true))
                    .cmsInspectorID("Cms.hostSlot.\(slotKey)")
            }
        } else if let fallback = block.fallbackBlock {
            CmsBlockRegistry.render(fallback, axis: axis, depth: 1)
        } else {
            EmptyView()
        }
    }
}

/// A part of the page that an app's own view draws, in the place it has for it: the buttons over each of its phones, say.
/// The page writes it as a layout among the slot's `params`, and the app gives it the row it is for. It is drawn, and does
/// what it does, as any layout of that page.
package struct CmsSlotPart: View {
    private let block: CmsBlock?
    private let row: [String: CmsJSON]

    package init(_ name: String, of params: [String: CmsJSON], row: [String: CmsJSON]) {
        block = params[name].flatMap { $0.objectValue == nil ? nil : CmsBlock(id: "slot.\(name)", type: "layout", props: ["root": $0]) }
        self.row = row
    }

    package var body: some View {
        if let block { CmsLayoutBlockView(block: block, suppliedRow: row) }
    }
}
