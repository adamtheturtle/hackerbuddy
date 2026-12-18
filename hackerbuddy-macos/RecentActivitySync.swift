//
//  RecentActivitySync.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import os

nonisolated struct RecentActivitySyncPayload: Codable {
    let itemsByAccount: [String: [RecentItem]]
    let modifiedAt: Date
}

/// Synchronizes the bounded, credential-free recent-open history used by HackerBuddy's menu bar.
/// The payload carries display names, stable object ids, collection, owner account id, and dates;
/// it never contains tokens, report contents, source code, or candidate records.
@MainActor
final class RecentActivitySyncCoordinator {
    static let key = "hackerbuddy.recentActivity"
    private static let maximumFutureSkew: TimeInterval = 5 * 60
    private static let logger = Logger(subsystem: "com.adamdangoor.hackerbuddy", category: "recent-sync")

    private let store: KeyValueSyncStore
    private let recents: RecentActivityStore
    private let identities: () -> SyncAccounts
    private var observer: Task<Void, Never>?
    private var isAdopting = false
    private var isActive = false

    init(
        store: KeyValueSyncStore,
        recents: RecentActivityStore = .shared,
        identities: @escaping () -> SyncAccounts
    ) {
        self.store = store
        self.recents = recents
        self.identities = identities
    }

    deinit { observer?.cancel() }

    func start() {
        store.onAvailabilityChange = { [weak self] in self?.availabilityChanged() }
        store.onExternalChange = { [weak self] in self?.adoptRemote() }
        observer = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: RecentActivityStore.didChange) {
                self?.pushLocal()
            }
        }
        availabilityChanged()
    }

    private func snapshot() -> [String: [RecentItem]] {
        let accounts = identities()
        var local: [String: [RecentItem]] = [:]
        for key in accounts.syncIDsByAccountID.keys {
            guard let account = UUID(uuidString: key) else { continue }

            let items = recents.recentAll(account: account)
            if !items.isEmpty {
                local[key] = items
            }
        }
        return accounts.toCloud(local)
    }

    static func translated(_ snapshot: [String: [RecentItem]], accounts: SyncAccounts) -> [UUID: [RecentItem]] {
        var result: [UUID: [RecentItem]] = [:]
        for (local, cloud) in accounts.syncIDsByAccountID {
            guard let id = UUID(uuidString: local) else { continue }

            result[id] = snapshot[cloud] ?? snapshot[local]
        }
        return result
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
        guard let payload = try? JSONDecoder().decode(RecentActivitySyncPayload.self, from: data) else {
            Self.logger.error("Replacing malformed remote recent history with local state")
            pushLocal()
            return
        }
        guard payload.modifiedAt.timeIntervalSinceNow <= Self.maximumFutureSkew else {
            Self.logger.error("Rejecting recent history with an implausible future timestamp")
            pushLocal()
            return
        }

        let localDate = UserDefaults.standard.object(forKey: RecentActivityStore.modifiedAtKey) as? Date ?? .distantPast
        guard localDate <= payload.modifiedAt else { pushLocal(); return }

        let accounts = identities()
        let validIDs = Set(accounts.syncIDsByAccountID.keys.compactMap(UUID.init(uuidString:)))
        let filtered = Self.translated(payload.itemsByAccount, accounts: accounts)
        isAdopting = true
        recents.adopt(filtered, accountIDs: validIDs)
        UserDefaults.standard.set(payload.modifiedAt, forKey: RecentActivityStore.modifiedAtKey)
        isAdopting = false
        if filtered.count != payload.itemsByAccount.count {
            pushLocal()
        }
    }

    func pushLocal() {
        guard !isAdopting, store.isAvailable else { return }

        let modifiedAt = UserDefaults.standard.object(forKey: RecentActivityStore.modifiedAtKey)
            as? Date ?? .distantPast
        let payload = RecentActivitySyncPayload(itemsByAccount: snapshot(), modifiedAt: modifiedAt)
        guard let data = try? JSONEncoder().encode(payload) else { return }

        store.setData(data, forKey: Self.key)
        store.synchronize()
    }
}
