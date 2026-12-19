//
//  CredentialVault.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import os
import Security

/// Only the GUI can start this work. A separate service prevents synchronizable
/// records from matching the login Keychain's local account and recovery queries.
nonisolated enum CredentialVault {
    private static let local = KeychainStore(
        service: "com.adamdangoor.hackerbuddy",
        logger: Logger(subsystem: "com.adamdangoor.hackerbuddy", category: "account-sync")
    )
    private static let receiptKey = "account-sync-receipts-v1"

    /// A per-install marker must still exist in the selected iCloud Keychain.
    /// A signed-out Mac or a switch to a different Apple Account must not seed that vault.
    static func verifyEnrollment(_ registration: String, create: Bool,
                                 marker: (UUID, Bool) throws -> Data = enrollmentMarker) throws {
        guard let id = UUID(uuidString: registration) else { throw CredentialSyncError.invalid }
        guard try marker(id, create) == Data([1]) else { throw CredentialSyncError.unavailable }
    }

    private static func enrollmentMarker(_ id: UUID, create: Bool) throws -> Data {
        var request = query(id)
        request[kSecAttrService as String] = "com.adamdangoor.hackerbuddy.account-sync.enrollment"
        if create {
            request[kSecValueData as String] = Data([1])
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            let status = SecItemAdd(request as CFDictionary, nil)
            if status == errSecSuccess {
                return Data([1])
            }
            guard status == errSecDuplicateItem else {
                throw CredentialSyncError.unavailable
            }

            return try enrollmentMarker(id, create: false)
        }
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { throw CredentialSyncError.unavailable }

        return data
    }

    static func reconcile(accounts: [Account], removals: Set<UUID>,
                          choices: [CredentialConflict: CredentialChoice]) throws -> CredentialMerge {
        let persisted: [Account] = try readLocal("accounts", fallback: [])
        guard persisted == accounts else { throw CredentialSyncError.pending }

        let previous: [UUID: CredentialReceipt] = try readLocal(receiptKey, fallback: [:])
        let records = try readRecords()
        let merge = try CredentialMerge(local: accounts, remote: records, previous: previous,
                                        removals: removals, choices: choices)
        for (id, record) in merge.writes {
            try Task.checkCancellation()
            try write(record, id: id, replacing: records[id])
        }
        if previous != merge.receipts {
            let data = try JSONEncoder().encode(merge.receipts)
            guard local.write(data, account: receiptKey) else { throw CredentialSyncError.unavailable }
        }
        return merge
    }

    private static func readLocal<Value: Decodable>(_ key: String, fallback: Value) throws -> Value {
        switch local.read(account: key) {
        case let .value(data):
            try JSONDecoder().decode(Value.self, from: data)
        case .notFound:
            fallback
        case .failure:
            throw CredentialSyncError.unavailable
        }
    }

    private static func query(_ id: UUID? = nil) -> [String: Any] {
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.adamdangoor.hackerbuddy.account-sync.v1",
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: true
        ]
        if let id {
            attributes[kSecAttrAccount as String] = id.uuidString
        }
        return attributes
    }

    private static func readRecords() throws -> [UUID: CredentialRecord] {
        var request = query()
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound {
            return [:]
        }
        guard status == errSecSuccess, let rows = result as? [[String: Any]], rows.count <= 1024 else {
            throw CredentialSyncError.unavailable
        }

        var records: [UUID: CredentialRecord] = [:]
        for row in rows {
            guard let name = row[kSecAttrAccount as String] as? String, let id = UUID(uuidString: name),
                  records[id] == nil else { throw CredentialSyncError.invalid }

            records[id] = try read(id)
        }
        return records
    }

    private static func read(_ id: UUID) throws -> CredentialRecord {
        var request = query(id)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count <= 65536 else { throw CredentialSyncError.unavailable }

        return try JSONDecoder().decode(CredentialRecord.self, from: data)
    }

    private static func write(_ record: CredentialRecord, id: UUID, replacing prior: CredentialRecord?) throws {
        let data = try JSONEncoder().encode(record)
        guard data.count <= 65536 else { throw CredentialSyncError.invalid }

        var attributes = query(id)
        let status: OSStatus
        if let prior {
            guard try read(id) == prior else { throw CredentialSyncError.pending }

            let update = [kSecValueData as String: data]
            status = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
        } else {
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialSyncError.unavailable }
    }
}
