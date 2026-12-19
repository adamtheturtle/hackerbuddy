//
//  CredentialMergeTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

struct CredentialMergeTests {
    private let account = Account(label: "Work", token: "mock", userEmail: "a@example.org", scimToken: "test-scim")

    @Test func `initial sync unions accounts and excludes demo credentials`() throws {
        let second = Account(label: "Second", token: "another-test")
        let merge = try CredentialMerge(local: [account, .demo], remote: [second.id: .saved(second)],
                                        previous: [:], removals: [])
        #expect(merge.accounts == [account, .demo, second])
        #expect(merge.writes == [account.id: .saved(account)])
        let data = try JSONEncoder().encode(merge.writes)
        #expect(try JSONDecoder().decode([UUID: CredentialRecord].self, from: data) == merge.writes)
        #expect(merge.receipts[second.id] == nil)
    }

    @Test func `token rotation propagates in either direction without changing device IDs`() throws {
        let deviceID = UUID()
        let local = Account(label: account.label, token: account.token, userEmail: account.userEmail,
                            scimToken: account.scimToken, id: deviceID)
        let linked = try CredentialMerge(local: [local], remote: [account.id: .saved(account)],
                                         previous: [:], removals: [])
        #expect(linked.accounts == [local])
        #expect(linked.writes.isEmpty)
        var newer = account
        newer.token = "rotated"
        let incoming = try CredentialMerge(local: [local], remote: [newer.id: .saved(newer)],
                                           previous: linked.receipts, removals: [])
        #expect(incoming.accounts.first?.id == deviceID)
        #expect(incoming.accounts.first?.token == newer.token)
        let outgoing = try CredentialMerge(local: incoming.accounts, remote: [account.id: .saved(account)],
                                           previous: linked.receipts, removals: [])
        #expect(outgoing.writes == [account.id: .saved(newer)])
    }

    @Test func `a missing snapshot cannot delete credentials but an explicit removal can`() throws {
        let baseline = try [account.id: CredentialReceipt(account)]
        #expect(throws: CredentialSyncError.pending) {
            try CredentialMerge(local: [account], remote: [:], previous: baseline, removals: [])
        }
        let missing = try CredentialMerge(local: [], remote: [account.id: .saved(account)],
                                          previous: baseline, removals: [])
        #expect(missing.accounts == [account])
        let removed = try CredentialMerge(local: [], remote: [account.id: .saved(account)],
                                          previous: baseline, removals: [account.id])
        #expect(removed.writes == [account.id: .removed])
        let peer = try CredentialMerge(local: [account], remote: removed.writes, previous: baseline, removals: [])
        #expect(peer.accounts.isEmpty)
        #expect(peer.writes.isEmpty)
    }

    @Test func `concurrent edits and stale deletes fail closed`() throws {
        let baseline = try [account.id: CredentialReceipt(account)]
        var changed = account
        changed.token = "local"
        var remote = account
        remote.token = "remote"
        #expect(throws: CredentialSyncError.conflict) {
            try CredentialMerge(local: [changed], remote: [remote.id: .saved(remote)],
                                previous: baseline, removals: [])
        }
        #expect(throws: CredentialSyncError.conflict) {
            try CredentialMerge(local: [changed], remote: [account.id: .removed], previous: baseline, removals: [])
        }
        #expect(throws: CredentialSyncError.conflict) {
            try CredentialMerge(local: [], remote: [remote.id: .saved(remote)],
                                previous: baseline, removals: [remote.id])
        }
    }

    @Test func `malformed remote accounts are never imported`() {
        let unsafe = Account(label: "Test", token: "test", baseURLOverride: "http://example.org")
        for bad in [unsafe, Account.demo, Account(label: "Empty", token: "")] {
            #expect(throws: CredentialSyncError.invalid) {
                try CredentialMerge(local: [], remote: [bad.id: .saved(bad)], previous: [:], removals: [])
            }
        }
    }

    @Test func `a server change cannot redirect an existing access or provisioning token`() throws {
        let baseline = try [account.id: CredentialReceipt(account)]
        var altered = account
        altered.baseURLOverride = "https://elsewhere.example"
        #expect(throws: CredentialSyncError.conflict) {
            try CredentialMerge(local: [account], remote: [altered.id: .saved(altered)],
                                previous: baseline, removals: [])
        }
        altered.token = "different"
        #expect(throws: CredentialSyncError.conflict) {
            try CredentialMerge(local: [account], remote: [altered.id: .saved(altered)],
                                previous: baseline, removals: [])
        }
    }
}
