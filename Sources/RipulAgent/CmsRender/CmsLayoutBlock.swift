import SwiftUI

extension CmsBlock {
    /// A layout with things in it that say what they are called (`testId`), or an app's own view, which names its parts itself.
    var keepsItsOwnName: Bool { type == "hostSlot" || type == "layout" && Self.names(props["root"]) }

    private static func names(_ json: CmsJSON?) -> Bool {
        guard let node = json?.objectValue else { return false }
        return node.string("testId")?.isEmpty == false || names(node["child"]) || node["children"]?.arrayValue?.contains(where: names) == true
    }
}

/// The next name given is a container's. Given to a view that is none, it replaces the names of everything in it.
struct CmsNameAround: ViewModifier {
    let isKept: Bool

    func body(content: Content) -> some View {
        if isKept { content.accessibilityElement(children: .contain) } else { content }
    }
}

/// The `layout` block: a primitives tree (CmsPrimitives) as a page block, for
/// a screen's own composition. `query`'s first row fills its slots; a tap runs
/// through the cards' action rules (CmsItemActionRunner), on the row its node reads.
struct CmsLayoutBlockView: View {
    let block: CmsBlock
    var axis: Axis = .vertical
    var suppliedRow: [String: CmsJSON]? = nil
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL
    @StateObject private var runner = CmsItemActionRunner()

    var body: some View {
        let props = runtime.resolvedProps(for: block)
        let query = props.string("query").flatMap { $0.isEmpty ? nil : $0 }
        let fallbackQuery = props.string("fallbackQuery").flatMap { $0.isEmpty ? nil : $0 }
        let resolvedRow = suppliedRow ?? query.flatMap(resolvedRow(for:)) ?? fallbackQuery.flatMap { runtime.selectedRow($0) }
        let fillsWidth = axis == .vertical || block.frame?.size == "fill"
        Group {
            if let root = props["root"], root.objectValue != nil {
                CmsPrimitiveTree(
                    tree: root,
                    row: resolvedRow,
                    blockId: block.id,
                    rowHostQuery: query.flatMap { CmsRuntime.isHostQuery($0) ? $0 : nil }
                ) { action, row in
                    runner.perform(action, label: "OK", row: row, query: query ?? fallbackQuery, runtime: runtime) { openURL($0) }
                }
                .environment(\.cmsPrimitiveWorking, runner.working)
                .environment(\.cmsPrimitiveDispatch, CmsPrimitiveDispatch { action, values, label, held in
                    // One change at a time: a second press while the first is being saved is not another change.
                    guard runner.working == nil || action.mutation == nil else { return }
                    runner.perform(action, label: label, held: held, row: values,
                                   query: query ?? fallbackQuery, runtime: runtime) { openURL($0) }
                })
            }
        }
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .task(id: query) { if let query { runtime.ensureLoaded(query) } }
        .modifier(CmsItemActionRunnerPresenter(runner: runner, runtime: runtime))
        .modifier(CmsNameAround(isKept: block.keepsItsOwnName))
        .cmsInspectorID("Cms.layout")
    }

    private func resolvedRow(for query: String) -> [String: CmsJSON]? {
        if case .ok(let result) = runtime.state(for: query), let first = result.rows.first { return first }
        return runtime.selectedRow(query)
    }
}
