//
//  SavedSearchSync.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import os

nonisolated struct SavedSearchSyncPayload: Codable {
    let searches: [String: [SavedSearch]]
    let modifiedAt: Date
}

/// Mirrors account-scoped saved searches through the same entitlement-gated iCloud KVS boundary
/// as favourites. The payload contains filter configuration only; credentials and API rows never
/// enter iCloud. Whole-snapshot last-writer-wins makes deletion deterministic across Macs.
@MainActor
final class SavedSearchSyncCoordinator {
    static let key = "hackerbuddy.savedSearches"
    private static let maximumFutureSkew: TimeInterval = 5 * 60
    private static let logger = Logger(subsystem: "com.adamdangoor.hackerbuddy", category: "saved-search-sync")

    private let store: KeyValueSyncStore
    private let defaults: UserDefaults
    private let identities: () -> SyncAccounts
    private var observer: Task<Void, Never>?
    private var isAdopting = false
    private var isActive = false

    init(
        store: KeyValueSyncStore,
        defaults: UserDefaults = .standard,
        identities: @escaping () -> SyncAccounts
    ) {
        self.store = store
        self.defaults = defaults
        self.identities = identities
    }

    deinit { observer?.cancel() }

    func start() {
        store.onAvailabilityChange = { [weak self] in self?.availabilityChanged() }
        store.onExternalChange = { [weak self] in self?.adoptRemote() }
        observer = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: SavedSearchStore.didChange) {
                self?.pushLocal()
            }
        }
        availabilityChanged()
    }

    private func availabilityChanged() {
        guard store.isAvailable else { isActive = false; return }
        guard !isActive else { return }

        isActive = true
        adoptRemote()
        store.synchronize()
    }

    func adoptRemote() {
        guard store.isAvailable else { return }
        guard let data = store.data(forKey: Self.key) else { pushLocal(); return }
        guard let payload = try? JSONDecoder().decode(SavedSearchSyncPayload.self, from: data) else {
            Self.logger.error("Replacing malformed remote saved searches with local state")
            pushLocal()
            return
        }
        guard payload.modifiedAt.timeIntervalSinceNow <= Self.maximumFutureSkew else {
            Self.logger.error("Rejecting saved-search payload with an implausible future timestamp")
            pushLocal()
            return
        }
        guard SavedSearchStore.modifiedAt(defaults: defaults) <= payload.modifiedAt else {
            pushLocal()
            return
        }

        let accounts = identities()
        let localOnly = SavedSearchStore.snapshot(defaults: defaults).filter { key, _ in
            guard let suffix = key.split(separator: ".").last else { return false }

            return accounts.localOnlyAccountIDs.contains(String(suffix))
        }
        let incoming = Self.translated(payload.searches, accountID: accounts.localID)
        isAdopting = true
        SavedSearchStore.adopt(
            incoming.merging(localOnly) { _, local in local },
            modifiedAt: payload.modifiedAt,
            defaults: defaults
        )
        isAdopting = false
    }

    func pushLocal() {
        guard !isAdopting, store.isAvailable else { return }

        let accounts = identities()
        let payload = SavedSearchSyncPayload(
            searches: Self.translated(
                SavedSearchStore.snapshot(defaults: defaults),
                accountID: { accounts.syncIDsByAccountID[$0] }
            ),
            modifiedAt: SavedSearchStore.modifiedAt(defaults: defaults)
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }

        store.setData(data, forKey: Self.key)
        store.synchronize()
    }

    static func translated(
        _ snapshot: [String: [SavedSearch]],
        accountID transform: (String) -> String?
    ) -> [String: [SavedSearch]] {
        var result: [String: [SavedSearch]] = [:]
        for (key, searches) in snapshot {
            guard let dot = key.lastIndex(of: ".") else { continue }

            let source = String(key[key.index(after: dot)...])
            guard let target = transform(source) else { continue }

            // A stable cloud key supersedes its legacy local alias, even for an empty list.
            let destination = String(key[...dot]) + target
            if source != target || result[destination] == nil {
                result[destination] = searches
            }
        }
        return result
    }
}
