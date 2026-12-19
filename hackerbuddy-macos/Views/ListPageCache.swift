//
//  ListPageCache.swift
//  hackerbuddy-macos
//

import Foundation

/// A cache of each list's first page, keyed by its per-account restoration key (#102).
///
/// `LoadableList` is rebuilt from scratch every time the user switches sidebar sections, which
/// resets its `@State` and shows a full-screen "Loading…" spinner on every visit — even for a
/// section viewed seconds ago. This caches the most recent first page so re-entering a section
/// shows its rows instantly while a fresh load refreshes them in the background.
///
/// Two tiers: a fast in-memory store for repeat visits within a launch, backed by `DiskPageCache`
/// so the **first** visit after relaunch is instant too rather than spinning. A memory miss
/// hydrates from disk on demand, and every store writes through to both.
///
/// MainActor-isolated (it only ever runs from the list's MainActor body) and generic over the
/// list's `Item`: each key always maps to the same concrete type, so the stored value casts back
/// cleanly. Lightweight by design — a single first page per section.
@MainActor
enum ListPageCache {
    /// A cached first page: the items, the cursor to the page after them, and the last known total.
    private struct Entry<Item> {
        let items: [Item]
        let cursor: String?
        let totalCount: Int?
    }

    private static var memory = PageMemory()

    /// Stores a freshly loaded first page for `key`, replacing any previous entry, and persists
    /// it so the section survives a relaunch.
    static func store(
        items: [some Codable & Sendable],
        cursor: String?,
        totalCount: Int?,
        for key: String
    ) async {
        memory.store(Entry(items: items, cursor: cursor, totalCount: totalCount), for: key)
        await DiskPageCache.store(items: items, cursor: cursor, totalCount: totalCount, for: key)
    }

    // The cached first page for `key`, or `nil` when nothing is cached. On an in-memory miss it
    // hydrates from the on-disk cache (the first visit after relaunch), populating memory so the
    // next visit is a fast hit.
    // swiftlint:disable:next large_tuple
    static func cached<Item: Codable & Sendable>(_: [Item].Type, for key: String) async -> (
        items: [Item], cursor: String?, totalCount: Int?
    )? {
        if let entry = memory[key] as? Entry<Item> {
            return (entry.items, entry.cursor, entry.totalCount)
        }

        let ticket = memory.beginRead(for: key)
        let disk = await DiskPageCache.load([Item].self, for: key)
        guard memory.finishRead(ticket, for: key) else {
            guard let newer = memory[key] as? Entry<Item> else { return nil }

            return (newer.items, newer.cursor, newer.totalCount)
        }
        guard let disk else { return nil }

        memory.store(Entry(items: disk.items, cursor: disk.cursor, totalCount: disk.totalCount), for: key)
        return (disk.items, disk.cursor, disk.totalCount)
    }

    /// Drops every cached page, in memory and on disk. Used when an account is re-keyed (#102)
    /// and by tests to stay isolated.
    static func clear() async {
        memory = PageMemory()
        await DiskPageCache.clear()
    }

    /// Drops one cached page in both tiers.
    static func remove(for key: String) async {
        memory.remove { $0 == key }
        await DiskPageCache.remove(for: key)
    }

    /// Drops cached pages for one account while preserving every other tenant's snapshots.
    static func clear(accountID: UUID) async {
        memory.remove { cacheKey($0, belongsTo: accountID) }
        await DiskPageCache.clear(accountID: accountID)
    }

    nonisolated static func cacheKey(_ key: String, belongsTo accountID: UUID) -> Bool {
        key.split(separator: ".").last == Substring(accountID.uuidString)
    }
}

/// First pages stay on disk when evicted. A clear or write invalidates any
/// outstanding disk reads so they cannot repopulate a retired account.
struct PageMemory {
    private var entries: [String: Any] = [:]
    private var order: [String] = []
    private var reads: [String: UUID] = [:]
    private let capacity: Int

    init(capacity: Int = 64) {
        self.capacity = max(1, capacity)
    }

    subscript(key: String) -> Any? {
        entries[key]
    }

    mutating func store(_ entry: Any, for key: String) {
        reads[key] = nil
        order.removeAll { $0 == key }
        if order.count == capacity {
            entries[order.removeFirst()] = nil
        }
        order.append(key)
        entries[key] = entry
    }

    mutating func remove(where matches: (String) -> Bool) {
        entries = entries.filter { !matches($0.key) }
        order.removeAll(where: matches)
        reads = reads.filter { !matches($0.key) }
    }

    mutating func beginRead(for key: String) -> UUID {
        if let existing = reads[key] {
            return existing
        }

        let ticket = UUID()
        reads[key] = ticket
        return ticket
    }

    mutating func finishRead(_ ticket: UUID, for key: String) -> Bool {
        guard reads[key] == ticket else { return false }

        reads[key] = nil
        return true
    }
}
