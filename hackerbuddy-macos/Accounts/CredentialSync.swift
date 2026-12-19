//
//  CredentialSync.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import SwiftUI

/// One controller attached to the GUI store. MCP, previews and demo stores never attach.
@MainActor
@Observable
final class CredentialSync {
    static let shared = CredentialSync()
    private static let enrollmentKey = "accountSync.enrollment"
    private static let removalKey = "accountSync.pendingRemovalIDs"

    private weak var store: AccountStore?
    private var enrollment = UserDefaults.standard.string(forKey: enrollmentKey)
    private var task: Task<CredentialMerge, Error>?
    private var retry = false
    private var applying = false
    private(set) var message = ""
    private var removals: Set<UUID> {
        get {
            Set((UserDefaults.standard.stringArray(forKey: Self.removalKey) ?? []).compactMap(UUID.init(uuidString:)))
        }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: Self.removalKey) }
    }

    var enabled: Bool {
        enrollment != nil
    }

    var busy: Bool {
        task != nil
    }

    var attached: Bool {
        store != nil
    }

    func start(_ store: AccountStore) {
        self.store = store
        sync()
    }

    func removed(_ account: Account) {
        guard enabled, !applying, !account.isMock else { return }

        removals.insert(account.id)
    }

    func setEnabled(_ value: Bool) {
        guard !busy, attached else { return }

        if value {
            sync(enrolling: true)
        } else {
            enrollment = nil
            UserDefaults.standard.removeObject(forKey: Self.enrollmentKey)
            removals = []
            message = ""
        }
    }

    func sync(enrolling: Bool = false) {
        guard let store, enrolling || enabled else { return }
        guard !busy else { retry = true; return }
        guard store.readFailureStatus == nil, !store.persistenceFailed, AccountDataRecovery.shared.issue == nil else {
            message = "Resolve the local account storage error before syncing."
            return
        }
        guard FileManager.default.ubiquityIdentityToken != nil else {
            message = "Sign in to iCloud and enable Passwords & Keychain, then try again."
            return
        }

        let registration = enrollment ?? UUID().uuidString
        let snapshot = store.accounts
        let pending = removals
        message = "Checking iCloud Keychain…"
        let work = Task.detached(priority: .userInitiated) {
            try CredentialVault.verifyEnrollment(registration, create: enrolling)
            return try CredentialVault.reconcile(accounts: snapshot, removals: pending)
        }
        task = work
        Task {
            defer {
                task = nil
                if retry {
                    retry = false
                    sync()
                }
            }
            do {
                let result = try await work.value
                if enrolling {
                    enrollment = registration
                    UserDefaults.standard.set(registration, forKey: Self.enrollmentKey)
                }
                guard store.accounts == snapshot else { retry = true; return }

                removals.subtract(result.completedRemovals)
                apply(result.accounts, to: store)
                message = "Checked this Mac’s iCloud Keychain. Changes may take time to reach other Macs."
            } catch CredentialSyncError.conflict {
                message = "Conflicting accounts. Check labels and credentials on both Macs before retrying."
            } catch CredentialSyncError.invalid {
                message = "An account could not be verified. Check its name, server and credentials."
            } catch {
                message = "Couldn’t sync accounts. Check iCloud Keychain and local account storage, then retry."
            }
        }
    }

    private func apply(_ accounts: [Account], to store: AccountStore) {
        applying = true
        defer { applying = false }
        for old in store.accounts where !accounts.contains(where: { $0.id == old.id }) {
            store.remove(id: old.id)
        }
        for account in accounts {
            if let existing = store.accounts.first(where: { $0.id == account.id }) {
                if existing != account {
                    store.update(account)
                }
            } else {
                store.add(account)
            }
        }
    }
}

struct CredentialSyncSettings: View {
    private let sync = CredentialSync.shared
    @State private var confirming = false

    var body: some View {
        if sync.attached {
            Section {
                Toggle("Sync accounts with iCloud Keychain", isOn: Binding(
                    get: { sync.enabled },
                    set: {
                        if $0 {
                            confirming = true
                        } else {
                            sync.setEnabled(false)
                        }
                    }
                ))
                .confirmationDialog("Sync HackerBuddy accounts?", isPresented: $confirming) {
                    Button("Enable Account Sync") { sync.setEnabled(true) }
                } message: {
                    Text("Share all saved accounts, personal access tokens and SCIM tokens through iCloud Keychain. " +
                        "Only enable this if your organization allows it. Deletions sync too.")
                }
                if sync.enabled {
                    Button("Sync Now") { sync.sync() }
                }
                if !sync.message.isEmpty {
                    Text(sync.message).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Enable on each Mac to sync accounts and tokens on launch and after account changes. " +
                    "Turning this off keeps existing copies on this Mac and in iCloud Keychain.")
            }
            .disabled(sync.busy)
        }
    }
}
