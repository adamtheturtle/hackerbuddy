//
//  ListQueryTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

/// Coverage for the list-shaping helpers extracted from LoadableList (#19/#44).
@MainActor
struct ListQueryTests {
    private struct Row { let name: String }

    @Test func `filtered matches the query case-insensitively`() {
        let rows = [Row(name: "Backend Screen"), Row(name: "Frontend"), Row(name: "SRE")]
        let result = ListQuery.filtered(rows, query: "end", searchableText: \.name, date: nil, dateRange: nil)
        #expect(result.map(\.name) == ["Backend Screen", "Frontend"])
    }

    @Test func `search accepts unaccented queries and pasted whitespace`() {
        let rows = [Row(name: "Résumé"), Row(name: "Interview")]
        let result = ListQuery.filtered(rows, query: " resume ", searchableText: \.name, date: nil, dateRange: nil)
        #expect(result.map(\.name) == ["Résumé"])
    }

    @Test func `an empty query keeps everything`() {
        let rows = [Row(name: "a"), Row(name: "b")]
        #expect(ListQuery.filtered(rows, query: "  ", searchableText: \.name, date: nil, dateRange: nil).count == 2)
    }

    @Test func `the filter key is scoped by restoration key, nil without one`() {
        #expect(ListQuery.filterKey("tests.acc") == "filter.tests.acc")
        #expect(ListQuery.filterKey(nil) == nil)
        #expect(ListQuery.queryKey("tests.acc") == "query.tests.acc")
        #expect(ListQuery.queryKey(nil) == nil)
    }

    @Test func `a free-text query round-trips and clears when blank`() {
        let defaults = UserDefaults(suiteName: "listquery.query.\(UUID().uuidString)") ?? .standard
        ListQuery.persistQuery(" backend | swift ", key: "q", defaults: defaults)
        #expect(ListQuery.restoredQuery(key: "q", defaults: defaults) == " backend | swift ")

        ListQuery.persistQuery("  ", key: "q", defaults: defaults)
        #expect(ListQuery.restoredQuery(key: "q", defaults: defaults).isEmpty)
    }

    @Test func `account cleanup removes live filters but preserves other accounts`() {
        let account = UUID()
        let other = UUID()
        let defaults = UserDefaults(suiteName: "listquery.cleanup.\(UUID().uuidString)") ?? .standard
        for prefix in ["query", "filter", "facets"] {
            defaults.set("private", forKey: "\(prefix).selection.tests.\(account)")
            defaults.set("keep", forKey: "\(prefix).selection.tests.\(other)")
        }

        ListQuery.clear(accountID: account, defaults: defaults)

        #expect(defaults.string(forKey: "query.selection.tests.\(account)") == nil)
        #expect(defaults.string(forKey: "filter.selection.tests.\(account)") == nil)
        #expect(defaults.string(forKey: "facets.selection.tests.\(account)") == nil)
        #expect(defaults.string(forKey: "query.selection.tests.\(other)") == "keep")
    }

    @Test func `a range round-trips and an unknown stored value is ignored`() {
        let defaults = UserDefaults(suiteName: "listquery.tests.\(UUID().uuidString)") ?? .standard
        ListQuery.persistRange("last 7 days", key: "k", defaults: defaults)
        #expect(ListQuery.restoredRange(key: "k", defaults: defaults) == "last 7 days")

        // Clearing removes it.
        ListQuery.persistRange(nil, key: "k", defaults: defaults)
        #expect(ListQuery.restoredRange(key: "k", defaults: defaults) == nil)

        // A stale/unknown value is treated as no filter.
        defaults.set("nonsense", forKey: "k")
        #expect(ListQuery.restoredRange(key: "k", defaults: defaults) == nil)
    }
}
