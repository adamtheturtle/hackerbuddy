//
//  FavoritesSyncTests.swift
//  hackerbuddy-macosTests
//

import BuddyAppKit
import Foundation
@testable import hackerbuddy_macos
import Testing

/// Coverage for the favourites iCloud sync coordinator (#22), using a fake key-value store so
/// the merge/deletion/availability rules are exercised without iCloud.
@MainActor
struct FavoritesSyncTests {
    /// An in-memory `KeyValueSyncStore` whose availability and external-change delivery are
    /// driven by the test.
    private final class FakeStore: KeyValueSyncStore {
        var isAvailable: Bool
        var onExternalChange: (() -> Void)?
        var onAvailabilityChange: (() -> Void)?
        private var storage: [String: Data] = [:]
        private(set) var writes = 0

        init(isAvailable: Bool = true) {
            self.isAvailable = isAvailable
        }

        func data(forKey key: String) -> Data? {
            storage[key]
        }

        func setData(_ data: Data?, forKey key: String) {
            storage[key] = data
            writes += 1
        }

        @discardableResult func synchronize() -> Bool {
            true
        }

        /// Simulates another device writing the value, then delivering the external change.
        func remoteWrite(_ refs: [FavoriteRef]) {
            storage[FavoritesSyncCoordinator.key] = try? JSONEncoder().encode(FavoritesSyncPayload(
                favorites: refs,
                modifiedAt: Date()
            ))
            onExternalChange?()
        }

        func remoteDelete() {
            storage[FavoritesSyncCoordinator.key] = nil
            onExternalChange?()
        }

        func remoteWriteMalformed() {
            storage[FavoritesSyncCoordinator.key] = Data("not json".utf8)
            onExternalChange?()
        }

        func becomeAvailable(with refs: [FavoriteRef]) {
            storage[FavoritesSyncCoordinator.key] = try? JSONEncoder().encode(FavoritesSyncPayload(
                favorites: refs,
                modifiedAt: Date()
            ))
            isAvailable = true
            onAvailabilityChange?()
        }
    }

    private func ref(_ item: String, _ collection: FavoriteCollection = .tests) -> FavoriteRef {
        FavoriteRef(accountID: "acc1", collection: collection, itemID: item, title: item.uppercased())
    }

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "favsync.tests.\(name)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Starts a coordinator and keeps it alive for the duration of `body` (its change hooks
    /// capture `self` weakly, mirroring the app where `@State` retains it).
    private func withCoordinator(
        _ favorites: FavoritesStore,
        _ store: FakeStore,
        _ body: (FavoritesSyncCoordinator) -> Void
    ) {
        let coordinator = FavoritesSyncCoordinator(
            favorites: favorites,
            store: store,
            identities: { SyncAccounts(accounts: ["acc1"], id: { $0 }, syncID: { $0 }) }
        )
        coordinator.start()
        withExtendedLifetime(coordinator) { body(coordinator) }
    }

    @Test func `a local change is pushed to the store`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        withCoordinator(favorites, FakeStore()) { _ in
            favorites.toggle(ref("t1"))
            #expect(favorites.favorites.count == 1)
        }
    }

    @Test func `an external change is adopted locally`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            store.remoteWrite([ref("t1"), ref("q1", .questions)])
            #expect(favorites.favorites.map(\.itemID) == ["t1", "q1"])
        }
    }

    @Test func `external changes prune and repair removed accounts`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            let writesBefore = store.writes
            let removed = FavoriteRef(
                accountID: "deleted",
                collection: .tests,
                itemID: "stale",
                title: "Stale"
            )
            store.remoteWrite([ref("keep"), removed])

            #expect(favorites.favorites.map(\.itemID) == ["keep"])
            let repaired = store.data(forKey: FavoritesSyncCoordinator.key)
                .flatMap { try? JSONDecoder().decode(FavoritesSyncPayload.self, from: $0) }
            #expect(repaired?.favorites.map(\.itemID) == ["keep"])
            #expect(store.writes == writesBefore + 1)
        }
    }

    @Test func `adopting a remote change does not echo back out`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            let writesBefore = store.writes
            store.remoteWrite([ref("t1")])
            // The adopt must not trigger a push back to the store (no re-entrant write).
            #expect(store.writes == writesBefore)
        }
    }

    @Test func `a remote deletion propagates by adopting the smaller set`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            store.remoteWrite([ref("t1"), ref("t2")])
            #expect(favorites.favorites.count == 2)
            store.remoteWrite([ref("t1")]) // t2 removed elsewhere
            #expect(favorites.favorites.map(\.itemID) == ["t1"])
        }
    }

    @Test func `deleting the remote key clears local favourites`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            store.remoteWrite([ref("t1")])
            #expect(favorites.favorites.count == 1)

            store.remoteDelete()

            #expect(favorites.favorites.isEmpty)
        }
    }

    @Test func `malformed remote data is replaced with normalized local state`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            favorites.toggle(ref("local"))
            let writesBefore = store.writes

            store.remoteWriteMalformed()

            let repaired = store.data(forKey: FavoritesSyncCoordinator.key)
                .flatMap { try? JSONDecoder().decode(FavoritesSyncPayload.self, from: $0) }
            #expect(repaired?.favorites.map(\.itemID) == ["local"])
            #expect(store.writes == writesBefore + 1)
        }
    }

    @Test func `a local toggle writes the encoded set to the store`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        withCoordinator(favorites, store) { _ in
            favorites.toggle(ref("t1"))
            let data = store.data(forKey: FavoritesSyncCoordinator.key)
            let decoded = try? JSONDecoder().decode(FavoritesSyncPayload.self, from: data ?? Data())
            #expect(decoded?.favorites.map(\.itemID) == ["t1"])
        }
    }

    @Test func `an unavailable store leaves everything local and inert`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore(isAvailable: false)
        withCoordinator(favorites, store) { coordinator in
            #expect(!coordinator.isEnabled)
            favorites.toggle(ref("t1"))
            // No push when unavailable; local favourites still work.
            #expect(store.data(forKey: FavoritesSyncCoordinator.key) == nil)
            #expect(favorites.isFavorite(collection: .tests, accountID: "acc1", itemID: "t1"))
        }
    }

    @Test func `sync activates when the store becomes available later`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore(isAvailable: false)
        withCoordinator(favorites, store) { coordinator in
            #expect(!coordinator.isEnabled)

            store.becomeAvailable(with: [ref("remote")])

            #expect(coordinator.isEnabled)
            #expect(favorites.favorites.map(\.itemID) == ["remote"])
        }
    }

    @Test func `start adopts an existing remote value`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let store = FakeStore()
        store.setData(try? JSONEncoder().encode(FavoritesSyncPayload(
            favorites: [ref("seed")],
            modifiedAt: Date()
        )), forKey: FavoritesSyncCoordinator.key)
        withCoordinator(favorites, store) { _ in
            #expect(favorites.favorites.map(\.itemID) == ["seed"])
        }
    }

    @Test func `startup preserves a newer local snapshot`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        favorites.toggle(ref("local"))
        let store = FakeStore()
        store.setData(try? JSONEncoder().encode(FavoritesSyncPayload(
            favorites: [ref("remote")],
            modifiedAt: .distantPast
        )), forKey: FavoritesSyncCoordinator.key)

        withCoordinator(favorites, store) { _ in
            #expect(favorites.favorites.map(\.itemID) == ["local"])
            let pushed = store.data(forKey: FavoritesSyncCoordinator.key)
                .flatMap { try? JSONDecoder().decode(FavoritesSyncPayload.self, from: $0) }
            #expect(pushed?.favorites.map(\.itemID) == ["local"])
        }
    }

    @Test func `a far future remote timestamp cannot replace offline local edits`() {
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        favorites.toggle(ref("local"))
        let store = FakeStore()
        store.setData(try? JSONEncoder().encode(FavoritesSyncPayload(
            favorites: [ref("remote")],
            modifiedAt: Date().addingTimeInterval(24 * 60 * 60)
        )), forKey: FavoritesSyncCoordinator.key)

        withCoordinator(favorites, store) { _ in
            #expect(favorites.favorites.map(\.itemID) == ["local"])
            let pushed = store.data(forKey: FavoritesSyncCoordinator.key)
                .flatMap { try? JSONDecoder().decode(FavoritesSyncPayload.self, from: $0) }
            #expect(pushed?.favorites.map(\.itemID) == ["local"])
            #expect((pushed?.modifiedAt ?? .distantFuture) < Date().addingTimeInterval(5 * 60))
        }
    }
}

extension FavoritesSyncTests {
    @Test func `cloud changes leave the second account with the same identity local`() throws {
        let accounts = SyncAccounts(accounts: ["acc1", "other"], id: { $0 }, syncID: { _ in "shared" })
        let favorites = FavoritesStore(defaults: defaults(#function), isTesting: true)
        let local = FavoriteRef(accountID: "other", collection: .tests, itemID: "private", title: "Local")
        favorites.toggle(local)
        let store = FakeStore()
        let coordinator = FavoritesSyncCoordinator(favorites: favorites, store: store, identities: { accounts })
        coordinator.start()
        coordinator.pushLocal()
        let data = try #require(store.data(forKey: FavoritesSyncCoordinator.key))
        #expect(try JSONDecoder().decode(FavoritesSyncPayload.self, from: data).favorites.isEmpty)
        let writes = store.writes
        store.remoteWrite([FavoriteRef(accountID: "shared", collection: .tests, itemID: "t1", title: "T1")])
        #expect(favorites.favorites.contains(local))
        #expect(favorites.favorites.contains(ref("t1")))
        #expect(store.writes == writes)
        store.remoteDelete()
        #expect(favorites.favorites == [local])
        withExtendedLifetime(coordinator) {}
    }

    @Test func `stable searches win over legacy keys and local duplicates survive`() throws {
        let accounts = SyncAccounts(accounts: ["acc1", "other"], id: { $0 }, syncID: { _ in "shared" })
        let store = FakeStore()
        let suite = "search-sync-\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let local = SavedSearch(name: "Local", query: "private", dateRange: nil)
        let remote = SavedSearch(name: "New", query: "cloud", dateRange: nil)
        SavedSearchStore.save([local], restorationKey: "selection.tests.other", defaults: prefs)
        let payload = SavedSearchSyncPayload(searches: [
            "selection.tests.acc1": [local],
            "selection.tests.shared": [remote],
            "selection.tests.other": [remote]
        ], modifiedAt: Date().addingTimeInterval(1))
        try store.setData(JSONEncoder().encode(payload), forKey: SavedSearchSyncCoordinator.key)
        let coordinator = SavedSearchSyncCoordinator(store: store, defaults: prefs, identities: { accounts })
        coordinator.adoptRemote()
        #expect(SavedSearchStore.snapshot(defaults: prefs) == [
            "selection.tests.acc1": [remote], "selection.tests.other": [local]
        ])
        coordinator.pushLocal()
        let data = try #require(store.data(forKey: SavedSearchSyncCoordinator.key))
        let pushed = try JSONDecoder().decode(SavedSearchSyncPayload.self, from: data)
        #expect(pushed.searches == ["selection.tests.shared": [remote]])
    }

    @Test func `an empty stable history overrides a stale alias without touching duplicate accounts`() {
        let owner = UUID()
        let duplicate = UUID()
        let accounts = SyncAccounts(accounts: [owner, duplicate], id: { $0.uuidString }, syncID: { _ in "shared" })
        let old = RecentItem(collection: .tests, id: "1", title: "Old", subtitle: nil)
        let snapshot = [owner.uuidString: [old], duplicate.uuidString: [old]]
        #expect(RecentActivitySyncCoordinator.translated(snapshot, accounts: accounts) == [owner: [old]])
        let updated = snapshot.merging(["shared": []]) { _, new in new }
        #expect(RecentActivitySyncCoordinator.translated(updated, accounts: accounts) == [owner: []])
    }
}
