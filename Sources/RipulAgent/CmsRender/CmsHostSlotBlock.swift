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
                    .cmsInspectorID("Cms.hostSlot.\(slotKey)")
            } else {
                builder(params)
                    .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
                    .cmsInspectorID("Cms.hostSlot.\(slotKey)")
            }
        } else if let fallback = block.fallbackBlock {
            CmsBlockRegistry.render(fallback, axis: axis, depth: 1)
        } else {
            EmptyView()
        }
    }
}
