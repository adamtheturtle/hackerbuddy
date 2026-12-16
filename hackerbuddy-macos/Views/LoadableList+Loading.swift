//
//  LoadableList+Loading.swift
//  hackerbuddy-macos
//

import Foundation
import HackerRankKit

extension LoadableList {
    enum FirstPageWork {
        case idle(UUID)
        case loading(UUID)
        case refreshing(UUID)
        case filtering(UUID)
        case searching(UUID)

        var generation: UUID {
            switch self {
            case let .idle(id), let .loading(id), let .refreshing(id), let .filtering(id), let .searching(id):
                id
            }
        }
    }

    enum NextPageWork: Equatable {
        case idle
        case loading(UUID, cursor: String)
        case failed(String)
    }

    var isLoadingMore: Bool {
        if case .loading = nextPageWork {
            return true
        }
        return false
    }

    var loadMoreError: String? {
        if case let .failed(message) = nextPageWork {
            return message
        }
        return nil
    }

    var isFilterLoading: Bool {
        get {
            if case .filtering = firstPageWork {
                return true
            }
            return isScanningFilter
        }
        nonmutating set { isScanningFilter = newValue }
    }

    var isBackgroundRefreshing: Bool {
        if case .refreshing = firstPageWork {
            return true
        }
        return false
    }

    func finishFirstPage(_ generation: UUID) {
        if generation == loadGeneration {
            firstPageWork = .idle(generation)
        }
    }

    // Resets and loads the first page. Cached rows show instantly while the fresh load refreshes
    // them in the background, so returning to a section does not flash a full-screen spinner.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func reload() async {
        guard !Task.isCancelled else { return }

        let generation = UUID()
        firstPageWork = .loading(generation)
        resetPaginationWork()
        defer { finishFirstPage(generation) }
        didRestore = false
        backgroundRefreshError = nil
        partialLoadWarning = nil
        query = ListQuery.restoredQuery(key: ListQuery.queryKey(restorationKey))
        if filterDate != nil {
            dateRange = ListQuery.restoredRange(key: ListQuery.filterKey(restorationKey))
        }
        if !facets.isEmpty {
            selectedFacets = ListQuery.restoredFacets(
                key: ListQuery.facetsKey(restorationKey),
                validIDs: Set(facets.map(\.id))
            )
        }
        let requestCacheKey = cacheKey

        let isServerFilterReload = serverDateFiltering && dateRange != nil
        let isLoadedPhase = if case .loaded = phase {
            true
        } else {
            false
        }
        let preservesVisibleState = isServerFilterReload && isLoadedPhase && !items.isEmpty
        if !preservesVisibleState {
            detailItem = nil
            selection = []
        }
        pagesLoaded = 1

        // swiftlint:disable:next large_tuple
        let cached: (items: [Item], cursor: String?, totalCount: Int?)? = if let requestCacheKey {
            await ListPageCache.cached([Item].self, for: requestCacheKey)
        } else {
            nil
        }
        guard generation == loadGeneration, !Task.isCancelled else { return }

        if let cached,
           !cached.items.isEmpty {
            items = cached.items
            nextCursor = cached.cursor
            totalCount = cached.totalCount
            phase = .loaded
            // Cached rows are shown immediately; the load below is a background refresh (#102).
            firstPageWork = .refreshing(generation)
            await restoreIfNeeded(items, isProvisional: true)
        } else if preservesVisibleState {
            // Keep the current rows/detail in place until the server returns the filtered page, so
            // changing an interviews date chip doesn't flash through an empty intermediate state.
            nextCursor = nil
            totalCount = nil
            firstPageWork = .refreshing(generation)
        } else {
            items = []
            nextCursor = nil
            totalCount = nil
            if isServerFilterReload {
                // Keep the loaded list shell in place while the server resolves the filter, so
                // restoring a filtered interviews list doesn't flash through the full-screen loader.
                phase = .loaded
                firstPageWork = .filtering(generation)
            } else {
                phase = .loading
            }
        }

        do {
            let response = try await loadCurrentPage(nil)
            guard let page = response, generation == loadGeneration, !Task.isCancelled else { return }

            resetPaginationWork()
            items = page.items
            if !isServerSearching {
                onItemsLoaded(page.items)
            }
            nextCursor = page.next
            totalCount = page.totalCount
            phase = .loaded
            backgroundRefreshError = nil
            await cacheFirstPage(page, for: isServerSearching ? nil : requestCacheKey)
            guard generation == loadGeneration else { return }

            refreshDetailIfPresent(in: items)
            if preservesVisibleState {
                reconcilePreservedSelection(in: items)
            } else {
                await restoreIfNeeded(items)
            }
        } catch {
            guard generation == loadGeneration else { return }

            if let partial = error as? PartialMergedPage<Item> {
                let page = partial.page
                resetPaginationWork()
                items = page.items
                if !isServerSearching {
                    onItemsLoaded(page.items)
                }
                nextCursor = page.next
                totalCount = page.totalCount
                phase = .loaded
                partialLoadWarning = partial.warning
                await restoreIfNeeded(items)
                return
            }

            // Keep cached rows usable, but make their failed refresh and retry path explicit.
            if items.isEmpty {
                phase = .failed(message(for: error))
            } else {
                backgroundRefreshError = message(for: error)
            }
        }
    }

    /// The cache key for this section's first page, or `nil` when caching would be wrong: no
    /// restoration scope, or a server-side date range is narrowing the "first page" (#102).
    var cacheKey: String? {
        guard let restorationKey, !isServerSearching else { return nil }

        if serverDateFiltering, dateRange != nil {
            return nil
        }

        return restorationKey
    }

    /// Appends the next page when the user nears the end. A failed load-more keeps both the
    /// items and cursor, then waits for an explicit retry. Internal so the search auto-load
    /// extension (`LoadableList+Search`) can drive it too.
    func clearPageFailure() {
        if case .failed = nextPageWork {
            nextPageWork = .idle
        }
    }

    func resetPaginationWork() {
        nextPageWork = .idle
        loadedCursors = []
    }

    func loadMore() async {
        guard let cursor = nextCursor, nextPageWork == .idle else { return }

        let work = NextPageWork.loading(UUID(), cursor: cursor)
        nextPageWork = work
        defer {
            if nextPageWork == work {
                nextPageWork = .idle
            }
        }
        do {
            guard let page = try await loadCurrentPage(cursor),
                  nextPageWork == work, !Task.isCancelled else { return }

            if await applyNextPage(page, after: cursor, partialWarning: nil), nextPageWork == work {
                resolvePendingDeepLinkIfLoaded()
            }
        } catch {
            guard nextPageWork == work, !Task.isCancelled else { return }

            if let partial = error as? PartialMergedPage<Item> {
                _ = await applyNextPage(partial.page, after: cursor, partialWarning: partial.warning)
            } else {
                nextPageWork = .failed(message(for: error))
            }
        }
    }

    private func applyNextPage(_ page: Page<Item>, after cursor: String, partialWarning: String?) async -> Bool {
        if page.next == cursor || page.next.map(loadedCursors.contains) == true {
            nextPageWork = .failed("The server repeated an earlier page. Retry to check again.")
            return false
        }
        if page.items.isEmpty, page.next != nil {
            nextPageWork = .failed("The server returned an empty page before the end. Retry to check again.")
            return false
        }

        loadedCursors.insert(cursor)
        items = ListPageMerge.merge(items, with: page.items)
        onItemsLoaded(page.items)
        nextCursor = page.next
        totalCount = page.totalCount ?? totalCount
        pagesLoaded += 1
        partialLoadWarning = partialWarning
        await restoreIfNeeded(items)
        return true
    }

    func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    func cacheFirstPage(_ page: Page<Item>, for key: String?) async {
        guard let key else { return }

        await ListPageCache.store(
            items: page.items, cursor: page.next, totalCount: page.totalCount, for: key
        )
    }

    /// Reconciles a preserved selection after a background server-filter reload. If the selected
    /// item is still present, refresh the detail with the new row instance; if not, clear once the
    /// replacement data is ready so the pane doesn't blank during the request.
    func reconcilePreservedSelection(in loadedItems: [Item]) {
        guard let selectedID = detailItem?.id ?? selection.first else { return }

        if let selectedItem = loadedItems.first(where: { $0.id == selectedID }) {
            selection = [selectedItem.id]
            detailItem = selectedItem
        } else {
            selection = []
            detailItem = nil
        }
    }

    /// Rebinds a detail restored from cached data when the fresh page contains the same row.
    func refreshDetailIfPresent(in loadedItems: [Item]) {
        guard let selectedID = detailItem?.id,
              let refreshed = ListRestoration.refreshedItem(id: selectedID, in: loadedItems)
        else { return }

        selection = [refreshed.id]
        detailItem = refreshed
    }

    /// Once per load: re-opens the last-viewed item's detail and scrolls to it, or — when no
    /// detail was open — scrolls to the saved free-scroll anchor. A missing item (deleted, a
    /// different account, or only on a not-yet-loaded page) simply leaves the list at the top
    /// — no loops, no blank pane (#19).
    func restoreIfNeeded(_ items: [Item], isProvisional: Bool = false) async {
        guard !didRestore, detailItem == nil else { return }

        let storedDetail = restorationKey.flatMap { UserDefaults.standard.string(forKey: $0) }
        let storedAnchor = scrollDefaultsKey.flatMap { UserDefaults.standard.string(forKey: $0) }
        guard !ListRestoration.isPending(
            storedDetailID: storedDetail,
            storedAnchorID: storedAnchor,
            items: items,
            hasMorePages: nextCursor != nil,
            isProvisional: isProvisional
        ) else { return }

        didRestore = true
        switch ListRestoration.action(storedDetailID: storedDetail, storedAnchorID: storedAnchor, items: items) {
        case let .restoreDetail(item):
            // Reselect the row and show its detail in the persistent pane (#53/#19).
            selection = [item.id]
            detailItem = item
            scrollTarget = item.id

        case let .restoreScroll(item):
            scrollTarget = item.id

        case .startAtTop:
            break
        }
    }

    /// Handles a live deep-link request (#122) when it targets this list. The request is consumed
    /// only after resolution, so ordinary pagination can keep looking beyond the eager scan cap.
    func consumeDeepLinkIfMatching() async {
        guard let request = deepLinkRouter.request, request.key == restorationKey else { return }

        if await revealItem(id: request.itemID) {
            deepLinkRouter.request = nil
        }
    }

    /// Selects and scrolls to the item with the given persisted id. If it isn't among the loaded
    /// rows, pages in more (bounded by `searchPageCap`, mirroring the filter auto-load) until it
    /// appears or the list is exhausted; a still-missing item leaves the list untouched.
    private func revealItem(id: String) async -> Bool {
        if select(id: id) {
            return true
        }

        var pagesLoadedThisReveal = 0
        while nextCursor != nil, pagesLoadedThisReveal < searchPageCap {
            let countBeforeLoad = items.count
            await loadMore()
            pagesLoadedThisReveal += 1
            if select(id: id) {
                return true
            }
            // Stop if a load made no progress (e.g. it failed and exposed a retry).
            if items.count == countBeforeLoad {
                return false
            }
        }
        return false
    }

    /// Resolves a request left pending by the eager paging cap when normal scrolling later
    /// appends the target row.
    private func resolvePendingDeepLinkIfLoaded() {
        guard let request = deepLinkRouter.request,
              request.key == restorationKey,
              select(id: request.itemID)
        else { return }

        deepLinkRouter.request = nil
    }

    /// Selects the loaded item matching the persisted id and drives the detail pane, returning
    /// whether it was found among the current rows.
    @discardableResult
    private func select(id: String) -> Bool {
        guard let item = items.first(where: { String(describing: $0.id) == id }) else { return false }

        selection = [item.id]
        detailItem = item
        scrollTarget = item.id
        return true
    }
}
