//
//  AccountStore.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import Observation
import os

/// The concrete multi-account store for HackerBuddy.
typealias AccountStore = KeychainAccountStore<Account>

/// Records a persisted-account decoding failure without discarding the source payload.
///
/// `KeychainAccountStore` deliberately accepts a nonthrowing decoder, so HackerBuddy performs
/// recovery in its adapter: the corrupt snapshot is copied to another Keychain item before the
/// store is allowed to replace `accounts`. The last backup key is retained in defaults solely so
/// the same payload can reuse its backup on the next launch.
@Observable
@MainActor
final class AccountDataRecovery {
    struct Issue {
        let backupKey: String?
        let decodingError: String

        var replacementAllowed: Bool {
            backupKey != nil
        }
    }

    static let shared = AccountDataRecovery()
    static let backupDefaultsKey = "hackerbuddy.accountsRecoveryBackupKey"

    private(set) var issue: Issue?

    func decode(_ data: Data, keychain: KeychainStore) -> [Account] {
        do {
            let accounts = try JSONDecoder().decode([Account].self, from: data)
            issue = nil
            return accounts
        } catch {
            issue = Issue(
                backupKey: backup(data, keychain: keychain),
                decodingError: error.localizedDescription
            )
            return []
        }
    }

    func encode(_ accounts: [Account]) -> Data? {
        guard issue?.replacementAllowed != false else { return nil }
        guard let data = try? JSONEncoder().encode(accounts) else { return nil }

        return data
    }

    func persistenceCompleted(_ succeeded: Bool, keychain: KeychainStore) {
        guard succeeded, let backupKey = issue?.backupKey else { return }
        guard keychain.delete(account: backupKey) else { return }

        UserDefaults.standard.removeObject(forKey: Self.backupDefaultsKey)
        issue = nil
    }

    private func backup(_ data: Data, keychain: KeychainStore) -> String? {
        let defaults = UserDefaults.standard
        let existingKey = defaults.string(forKey: Self.backupDefaultsKey)
        if let existingKey,
           keychain.readData(account: existingKey) == data {
            return existingKey
        }

        let key = Self.backupKey(existingKey: existingKey)
        guard keychain.write(data, account: key) else { return nil }

        defaults.set(key, forKey: Self.backupDefaultsKey)
        return key
    }

    nonisolated static func backupKey(existingKey: String?) -> String {
        existingKey ?? "accounts-recovery"
    }
}

extension AccountStore {
    /// Select one saved account and leave the combined scope, even if its id was remembered.
    func selectAccount(_ id: UUID) {
        guard accounts.contains(where: { $0.id == id }) else { return }

        showAllAccounts = false
        currentAccountID = id
    }

    /// Where the current account's id is persisted. Shared so out-of-store callers (the macOS
    /// Service, #46) can resolve "the current account" without a store reference.
    static let currentIDDefaultsKey = "hackerbuddy.currentAccountID"

    /// Repairs a missing or stale selection when there is only one possible account.
    ///
    /// This can happen when an older persisted current-account identifier outlives the
    /// account it referenced. Single-account surfaces have no account switcher, so recover
    /// the only useful selection automatically.
    func selectSoleAccountIfNeeded() {
        guard accounts.count == 1, let account = accounts.first,
              currentAccountID != account.id
        else { return }

        currentAccountID = account.id
    }

    /// Adds the mock-data demo account if needed, selects it, and returns its id.
    func addDemoIfMissing() -> UUID? {
        if !accounts.contains(where: { $0.isMock && !$0.isBadKeyDemo }) {
            add(.demo)
        }
        guard let demo = accounts.first(where: { $0.isMock && !$0.isBadKeyDemo }) else { return nil }

        currentAccountID = demo.id
        return demo.id
    }

    /// Adds the rejected-token demo account if needed, selects it, and returns its id.
    func addBadKeyDemoIfMissing() -> UUID? {
        if !accounts.contains(where: \.isBadKeyDemo) {
            add(.badKeyDemo)
        }
        guard let demo = accounts.first(where: \.isBadKeyDemo) else { return nil }

        currentAccountID = demo.id
        return demo.id
    }

    /// Builds the HackerBuddy account store.
    ///
    /// The Keychain service string is a permanent compatibility contract: it must never
    /// change or existing users would lose their saved accounts. Accounts are serialised
    /// as JSON; there is no legacy store to migrate from and no widget/cache side effects
    /// yet, so those `Config` hooks are no-ops.
    ///
    /// - Parameters:
    ///   - isTesting: when true the store seeds from `seed` and skips all persistence, so
    ///     UI tests and demo mode never touch the real login Keychain.
    ///   - seed: the accounts to seed when `isTesting` is true (e.g. a demo account).
    static func hackerBuddy(isTesting: Bool = false, seed: [Account] = []) -> AccountStore {
        let logger = Logger(subsystem: "com.adamdangoor.hackerbuddy", category: "accounts")
        let keychain = KeychainStore(service: "com.adamdangoor.hackerbuddy", logger: logger)
        let config = Config(
            keychain: keychain,
            accountsKey: "accounts",
            currentIDDefaultsKey: currentIDDefaultsKey,
            showAllAccountsDefaultsKey: "hackerbuddy.showAllAccounts",
            encode: { accounts in AccountDataRecovery.shared.encode(accounts) },
            decode: { data in AccountDataRecovery.shared.decode(data, keychain: keychain) },
            isTestingMode: isTesting,
            seedForTesting: { seed },
            migrateIfEmpty: { nil },
            onAccountsChanged: { _ in },
            onCurrentChanged: { _ in },
            // Purge only the deleted account's cached artifacts, preserving other tenants.
            onRemoved: { account in
                RecentActivityStore.shared.clear(account: account.id)
                LivenessSettings.clearSeen(accountID: account.id)
                SavedSearchStore.clear(accountID: account.id)
                ListQuery.clear(accountID: account.id)
                Task {
                    SpotlightKeywordEnricher.invalidate(accountID: account.id)
                    await ListPageCache.clear(accountID: account.id)
                    await HackerBuddySpotlightIndex.remove(accountID: account.id)
                }
            },
            // A changed token/base URL may point at a different backend, so drop every
            // account-scoped artifact that could otherwise show the previous org's data.
            onRekeyed: { account in
                RecentActivityStore.shared.clear(account: account.id)
                LivenessSettings.clearSeen(accountID: account.id)
                SavedSearchStore.clear(accountID: account.id)
                ListQuery.clear(accountID: account.id)
                Task {
                    SpotlightKeywordEnricher.invalidate(accountID: account.id)
                    await ListPageCache.clear(accountID: account.id)
                    await HackerBuddySpotlightIndex.remove(accountID: account.id)
                }
            },
            logger: logger,
            onPersistenceResult: { succeeded in
                AccountDataRecovery.shared.persistenceCompleted(succeeded, keychain: keychain)
            }
        )
        return AccountStore(config: config)
    }
}
