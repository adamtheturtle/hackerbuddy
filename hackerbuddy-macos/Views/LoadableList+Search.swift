//
//  LoadableList+Search.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import SwiftUI

/// The auto-load policy for client-side filtering (#86), factored out of the (generic) list so
/// it's unit-testable.
///
/// Search, facets, and (for most lists) the date chip filter loaded rows client-side, and the
/// HackerRank API has no free-text *name* search param, so on a large collection (3,615 users,
/// 87k interviews) a filter would only ever match the first page. While a filter is active this
/// pages in more rows so the match runs over far more of the collection — bounded, so a vague
/// filter can't drain an 87k list: it stops once there are enough matches to fill the view, the
/// list is exhausted, or a page cap is hit (after which the list's `+` count still signals there
/// are more unmatched rows to scroll).
enum ListSearchPaging {
    /// Stop auto-loading once this many matches are visible — enough to fill the view; the user
    /// can scroll for more, which pages in further rows as usual.
    static let matchTarget = 30
    /// The default cap on pages auto-loaded for a single active filter, so a low-signal filter
    /// over a huge collection stays bounded (≈ this × page size rows scanned). A list can raise it
    /// (via `LoadableList.searchPageCap`) when the collection is small enough to scan fully.
    static let pageCap = 20

    /// Whether to keep paging for the active filter: something is filtering, more pages are
    /// available, fewer than `matchTarget` matches so far, and under `pageCap`.
    static func shouldKeepLoading(
        isFiltering: Bool,
        visibleMatches: Int,
        hasMorePages: Bool,
        pagesLoadedThisFilter: Int,
        pageCap: Int = pageCap
    ) -> Bool {
        isFiltering
            && hasMorePages
            && visibleMatches < matchTarget
            && pagesLoadedThisFilter < pageCap
    }
}

/// Collision-safe identity for the task that scans additional pages for client-side filters.
nonisolated struct ClientFilterToken: Hashable {
    struct Facet: Hashable {
        let id: String
        let values: [String]
    }

    let query: String
    let facets: [Facet]
    let dateRange: String?

    init(query: String, selectedFacets: [String: Set<String>], dateRange: String?) {
        self.query = query
        facets = selectedFacets
            .map { Facet(id: $0.key, values: $0.value.sorted()) }
            .sorted { $0.id < $1.id }
        self.dateRange = dateRange
    }
}

extension LoadableList {
    /// A change token over every client-side filter, so `.task(id:)` restarts the auto-load when
    /// the search text, facet selection, or (client-side) date range changes.
    var clientFilterToken: ClientFilterToken {
        // Search requests cannot carry the interviews date range, so it becomes a local filter
        // while server search is active.
        ClientFilterToken(
            query: query,
            selectedFacets: selectedFacets,
            dateRange: appliesDateFilterLocally ? dateRange : nil
        )
    }

    /// Whether any client-side narrowing filter is currently active.
    var isClientFiltering: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || selectedFacets.contains { !$0.value.isEmpty }
            || (appliesDateFilterLocally && filterDate != nil && dateRange != nil)
    }

    /// The empty state shown when a filter matches nothing in the loaded rows: a "Searching…"
    /// spinner while more pages are still being paged in (#86), so a slow scan over a large
    /// collection (e.g. finding one person among thousands) doesn't read as a premature "No
    /// results"; the real "No results" shows only once the scan has settled.
    @ViewBuilder var filterEmptyState: some View {
        if isFilterLoading {
            CompactStateView(
                title: "Searching \(title)",
                systemImage: "magnifyingglass",
                message: "Scanning more loaded rows before showing results.",
                isLoading: true
            )
        } else if canContinueFilterScan {
            CompactStateView(
                title: "No Matches Yet",
                systemImage: "magnifyingglass",
                message: "More \(title.lowercased()) remain on the server. Continue scanning them for matches.",
                actionTitle: "Search More",
                actionSystemImage: "arrow.down.circle",
                action: { Task { await continueFilterScan() } }
            )
        } else {
            CompactStateView(
                title: "No Results",
                systemImage: "line.3.horizontal.decrease.circle",
                message: "Clear filters or try a broader search.",
                actionTitle: "Clear Filters",
                actionSystemImage: "xmark.circle",
                action: clearAllFilters
            )
        }
    }

    private var noResultsMessage: String {
        if !trimmedQuery.isEmpty {
            return "No \(title.lowercased()) match \"\(trimmedQuery)\"."
        }

        return "No \(title.lowercased()) match the current filters."
    }

    /// The bounded automatic scan stopped before exhausting a client-filtered collection.
    var canContinueFilterScan: Bool {
        !isServerSearching && isClientFiltering && nextCursor != nil
    }

    /// Pages in more rows while a client-side filter is active so the match isn't limited to the
    /// first page (#86). Driven by `.task(id: clientFilterToken)`, so SwiftUI cancels and restarts
    /// it as the filter changes — which also debounces typing via the initial sleep.
    func autoLoadWhileFiltering() async {
        // A server-side search (#104) already returns matches from the server, so don't also page
        // in more rows to widen a client-side match.
        guard !isServerSearching, isClientFiltering, nextCursor != nil else { return }

        // Debounce: a rapid keystroke/toggle cancels this task (and this sleep) before any load.
        let filterToken = clientFilterToken
        do {
            try await Task.sleep(for: .milliseconds(350))
        } catch {
            return
        }
        guard !Task.isCancelled, filterToken == clientFilterToken else { return }

        isFilterLoading = true
        defer {
            if filterToken == clientFilterToken {
                isFilterLoading = false
            }
        }
        var pagesLoadedThisFilter = 0
        while !Task.isCancelled,
              ListSearchPaging.shouldKeepLoading(
                  isFiltering: isClientFiltering,
                  visibleMatches: visibleItems.count,
                  hasMorePages: nextCursor != nil,
                  pagesLoadedThisFilter: pagesLoadedThisFilter,
                  pageCap: searchPageCap
              ) {
            let cursorBeforeLoad = nextCursor
            await loadMore()
            pagesLoadedThisFilter += 1
            // A duplicate-only page can advance the cursor without increasing the merged row
            // count. Cursor advancement is therefore the authoritative progress signal.
            if nextCursor == cursorBeforeLoad {
                break
            }
        }
    }

    /// Scans another bounded batch after the user explicitly asks to continue. Repeated presses
    /// can traverse an arbitrarily large collection without one vague query automatically
    /// draining every page.
    func continueFilterScan() async {
        guard canContinueFilterScan, !isFilterLoading else { return }

        isFilterLoading = true
        defer { isFilterLoading = false }
        var pagesLoadedThisScan = 0
        while !Task.isCancelled,
              ListSearchPaging.shouldKeepLoading(
                  isFiltering: isClientFiltering,
                  visibleMatches: visibleItems.count,
                  hasMorePages: nextCursor != nil,
                  pagesLoadedThisFilter: pagesLoadedThisScan,
                  pageCap: searchPageCap
              ) {
            let cursorBeforeLoad = nextCursor
            await loadMore()
            pagesLoadedThisScan += 1
            if nextCursor == cursorBeforeLoad {
                break
            }
        }
    }
}
