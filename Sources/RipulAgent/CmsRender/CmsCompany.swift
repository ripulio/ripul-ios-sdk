import Combine
import Foundation

/// What somebody has chosen in a site's app: rows, dates, filters, the view a grid is in, the sections folded.
package struct CmsChoices: Equatable {
    var selections: [String: [[String: CmsJSON]]]
    var parameters: [String: CmsJSON]
    var lists: [String: CmsRuntime.ChoiceState]
    var views: [String: CmsJSON]
    var activeViews: [String: String]
    var queries: [String: String]
    var folded: Set<String>
}

/// Several phones showing one site and driven together: what one has had chosen on it is chosen on the others.
extension CmsRuntime {
    package var choices: CmsChoices {
        CmsChoices(selections: selections, parameters: parameters, lists: listChoices, views: gridViewStates, activeViews: gridViewActiveIds,
                   queries: gridQueryOverrides, folded: foldedSections)
    }

    /// Told a moment after something was chosen: what was chosen is asked for then.
    package var chosen: AnyPublisher<Void, Never> {
        Publishers.MergeMany(
            $selections.dropFirst().map { _ in }.eraseToAnyPublisher(), $parameters.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $listChoices.dropFirst().map { _ in }.eraseToAnyPublisher(), $gridViewStates.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $gridViewActiveIds.dropFirst().map { _ in }.eraseToAnyPublisher(), $gridQueryOverrides.dropFirst().map { _ in }.eraseToAnyPublisher(),
            $foldedSections.dropFirst().map { _ in }.eraseToAnyPublisher()
        ).eraseToAnyPublisher()
    }

    /// Choose the same. Only what differs is touched: each asks its queries again.
    package func choose(_ next: CmsChoices) {
        for (id, value) in next.parameters where parameters[id] != value { setParameter(id, value: value) }
        for slug in Set(next.selections.keys).union(selections.keys) where (selections[slug] ?? []) != (next.selections[slug] ?? []) { setSelectedRows(slug, rows: next.selections[slug] ?? []) }
        if listChoices != next.lists { listChoices = next.lists }
        for slug in Set(next.views.keys).union(gridViewStates.keys) where gridViewStates[slug] != next.views[slug] { setGridViewState(slug, state: next.views[slug]) }
        for (slug, id) in next.activeViews where gridViewActiveIds[slug] != id { setGridViewActiveId(slug, id: id) }
        for slug in Set(next.queries.keys).union(gridQueryOverrides.keys) where gridQueryOverrides[slug] != next.queries[slug] { setGridQueryOverride(slug, querySlug: next.queries[slug]) }
        applyFoldedSections(next.folded)
    }

    /// The rows it is told are out of date, by name.
    package var outOfDate: AnyPublisher<String, Never> { queryInvalidated.eraseToAnyPublisher() }
    package func readAgain(_ query: String) { invalidate(query, announce: false) }

    /// Makes a change as it would by itself, whatever `mutationExecutor` stands in for that.
    package func change(_ slug: String, _ params: [String: CmsJSON]?) async throws -> CmsClient.MutationRunResult {
        try await client.runSavedMutationResult(cmsId: cmsId, mutationSlug: slug, params: params)
    }
}
