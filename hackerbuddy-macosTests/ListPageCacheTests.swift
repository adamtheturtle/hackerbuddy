//
//  ListPageCacheTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

extension PageCacheTests {
    @Test func `stores and returns a first page by key`() async {
        await ListPageCache.remove(for: "tests.store")
        await ListPageCache.store(items: ["a", "b"], cursor: "next", totalCount: nil, for: "tests.store")

        let cached = await ListPageCache.cached([String].self, for: "tests.store")
        #expect(cached?.items == ["a", "b"])
        #expect(cached?.cursor == "next")
    }

    @Test func `an unknown key is a miss`() async {
        await ListPageCache.remove(for: "missing")
        #expect(await ListPageCache.cached([String].self, for: "missing") == nil)
    }

    @Test func `storing again replaces the entry`() async {
        await ListPageCache.remove(for: "k.replace")
        await ListPageCache.store(items: [1, 2], cursor: nil, totalCount: nil, for: "k.replace")
        await ListPageCache.store(items: [3], cursor: "c", totalCount: nil, for: "k.replace")

        let cached = await ListPageCache.cached([Int].self, for: "k.replace")
        #expect(cached?.items == [3])
        #expect(cached?.cursor == "c")
    }

    @Test func `key removal empties the cache`() async {
        await ListPageCache.store(items: ["x"], cursor: nil, totalCount: nil, for: "k.remove")
        await ListPageCache.remove(for: "k.remove")
        #expect(await ListPageCache.cached([String].self, for: "k.remove") == nil)
    }

    @Test func `account clear preserves unrelated cache entries`() async {
        let changedID = UUID()
        let otherID = UUID()
        let changedKey = "selection.tests.\(changedID)"
        let otherKey = "selection.tests.\(otherID)"
        await ListPageCache.store(items: ["changed"], cursor: nil, totalCount: nil, for: changedKey)
        await ListPageCache.store(items: ["other"], cursor: nil, totalCount: nil, for: otherKey)

        await ListPageCache.clear(accountID: changedID)

        #expect(await ListPageCache.cached([String].self, for: changedKey) == nil)
        #expect(await ListPageCache.cached([String].self, for: otherKey)?.items == ["other"])
    }

    @Test func `keys are independent`() async {
        await ListPageCache.remove(for: "tests.independent")
        await ListPageCache.remove(for: "questions.independent")
        await ListPageCache.store(items: ["tests"], cursor: nil, totalCount: nil, for: "tests.independent")
        await ListPageCache.store(items: ["questions"], cursor: nil, totalCount: nil, for: "questions.independent")

        #expect(await ListPageCache.cached([String].self, for: "tests.independent")?.items == ["tests"])
        #expect(await ListPageCache.cached([String].self, for: "questions.independent")?.items == ["questions"])
    }
}

extension PageCacheTests {
    @Test func `page memory evicts old snapshots and rejects late disk reads`() {
        var memory = PageMemory(capacity: 2)
        for index in 0 ..< 1000 {
            memory.store(index, for: String(index))
        }
        #expect(memory["997"] == nil)
        #expect(memory["998"] as? Int == 998)
        #expect(memory["999"] as? Int == 999)

        let old = memory.beginRead(for: "old")
        let other = memory.beginRead(for: "other")
        memory.remove { $0 == "old" }
        let fresh = memory.beginRead(for: "old")
        let oldAccepted = memory.finishRead(old, for: "old")
        #expect(!oldAccepted)
        let freshAccepted = memory.finishRead(fresh, for: "old")
        #expect(freshAccepted)
        memory.store(1, for: "other")
        let otherAccepted = memory.finishRead(other, for: "other")
        #expect(!otherAccepted)
    }
}
