import SwiftUI

/// Collect the same bindings rendered by the native blocks, without touching
/// actions, form definitions, hidden branches, or unrelated tabs.
@MainActor
struct CmsPagePreflight {
    private(set) var queries = Set<String>()
    private(set) var assets = Set<URL>()
    private var remaining = 200

    init(_ page: CmsPage, shell: CmsPage?, runtime: CmsRuntime) {
        if let shell, shell.id != page.id { visit(shell.blocks, runtime: runtime, chrome: true) }
        visit(page.blocks, runtime: runtime, chrome: false)
    }

    mutating private func append(_ slug: String?) {
        if let slug, !slug.isEmpty, !CmsRuntime.isHostQuery(slug), queries.count < 32 { queries.insert(slug) }
    }

    mutating private func images(_ value: CmsJSON, depth: Int = 0) {
        guard depth < 16, assets.count < 24 else { return }
        switch value {
        case .object(let values): for item in values.values { images(item, depth: depth+1) }
        case .array(let values): for item in values.prefix(64) { images(item, depth: depth+1) }
        case .string(let address) where address.hasPrefix("https://") && address.utf8.count < 384:
            if let url = URL(string: address), CmsImageCache.isPublicAsset(url) { assets.insert(url) }
        default: break
        }
    }

    mutating private func visit(_ blocks: CmsPageBlocks?, runtime: CmsRuntime, chrome: Bool) {
        guard let blocks, remaining > 0 else { return }
        switch blocks {
        case .template(_, let slots, _), .sidebar(_, let slots, _):
            for slot in slots.values { visit(slot, runtime: runtime, chrome: chrome) }
        case .list(let items, _), .canvas(let items, _, _, _), .carousel(let items, _):
            for block in items {
                guard remaining > 0 else { break }
                remaining -= 1
                guard block.hidden != true, !runtime.isTabHidden(block), !runtime.isSectionHidden(block),
                      block.visibleOn?.isEmpty != false || block.visibleOn?.contains("mobile") == true else { continue }
                let props = runtime.resolvedProps(for: block)
                if let condition = props.object("visibleWhen") {
                    append(condition.string("rows") ?? condition.string("querySlug"))
                    if !runtime.conditionHolds(condition) { continue }
                }
                if block.type == "tabBar" {
                    if let feature = CmsTabBarFeature(props["featureButton"]), feature.showsNatively {
                        for slug in feature.queries { append(slug) }
                        if let button = props["featureButton"] { images(button) }
                    }
                } else if !chrome {
                    switch block.type {
                    case "cards":
                        for name in CmsCardsProps(props).initialQueries { append(name) }
                    case "layout":
                        append(props.string("query"))
                        for name in CmsPrimitives.querySlugs(props["root"]) { append(name) }
                    case "richList":
                        let list = CmsRichListSpec(props: props)
                        append(list.querySlug)
                        append(list.stateQuery)
                    case "agGrid", "recordCards", "elapsedTimer": append(props.string("querySlug"))
                    case "modal", "sidebar", "recordForm": continue
                    default: break
                    }
                    images(.object(props))
                }
                if let children = block.children { visit(children, runtime: runtime, chrome: chrome) }
            }
        }
    }
}

extension CmsCardsProps {
    var initialQueries: Set<String> {
        var result = Set<String>()
        for item in items {
            switch item {
            case .card(let card):
                if let query = card.query { result.insert(query) }
                result.formUnion(CmsPrimitives.querySlugs(card.parts.layout))
                for test in [card.when] + card.variants.map(\.when) {
                    if case .rows(let name, _)? = test { result.insert(name) }
                }
            case .rows(let rows): result.insert(rows.query)
            }
        }
        return result
    }
}

/// Stage independent reads while the existing card geometry is on screen.
/// Release on the last answer or at most one short interval after the first
/// answer. An unusually slow member cannot hold back ready siblings forever.
@MainActor
final class CmsInitialPaint {
    private var pending = Set<String>()
    private var ready: [String: () -> Void] = [:]
    private var deadline: Task<Void, Never>?
    private var batch = UUID()

    func begin(_ slugs: Set<String>) {
        guard !slugs.isEmpty else { return }
        release()
        pending = slugs
        batch = UUID()
    }

    func submit(_ slug: String, apply: @escaping () -> Void) {
        guard pending.contains(slug) else { apply(); return }
        ready[slug] = apply
        if ready.count == pending.count { release(); return }
        guard deadline == nil else { return }
        let id = batch
        deadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 210_000_000) } catch { return }
            if self?.batch == id { self?.release() }
        }
    }

    func release() {
        deadline?.cancel()
        deadline = nil
        pending.removeAll()
        let staged = ready
        ready.removeAll()
        for publish in staged.values { publish() }
    }
}
