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
        #expect(throws: CredentialConflict.self) {
            try CredentialMerge(local: [changed], remote: [remote.id: .saved(remote)],
                                previous: baseline, removals: [])
        }
        #expect(throws: CredentialConflict.self) {
            try CredentialMerge(local: [changed], remote: [account.id: .removed], previous: baseline, removals: [])
        }
        #expect(throws: CredentialConflict.self) {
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

    @Test func `offline edits require a choice bound to both versions`() throws {
        var mine = account
        var theirs = account
        mine.token = "first"
        theirs.token = "second"
        let baseline = try [account.id: CredentialReceipt(account)]
        let issue = try CredentialConflict(key: account.id, current: mine, incoming: theirs)
        let remote = [account.id: CredentialRecord.saved(theirs)]
        let localWins = try CredentialMerge(local: [mine], remote: remote, previous: baseline,
                                            removals: [], choices: [issue: .device])
        #expect(localWins.writes == [account.id: .saved(mine)])
        let remoteWins = try CredentialMerge(local: [mine], remote: remote, previous: baseline,
                                             removals: [], choices: [issue: .cloud])
        #expect(remoteWins.accounts == [theirs])
        #expect(remoteWins.receipts == baseline)
        #expect(remoteWins.writes.isEmpty)
        var newer = theirs
        newer.token = "third"
        #expect(throws: CredentialConflict.self) {
            try CredentialMerge(local: [mine], remote: [account.id: .saved(newer)], previous: baseline,
                                removals: [], choices: [issue: .device])
        }
    }

    @Test func `deletion versus rotation can be resolved on either device`() throws {
        let baseline = try [account.id: CredentialReceipt(account)]
        var newer = account
        newer.token = "updated"
        let restore = try CredentialConflict(key: account.id, current: nil, incoming: newer)
        let restored = try CredentialMerge(local: [], remote: [account.id: .saved(newer)], previous: baseline,
                                           removals: [account.id], choices: [restore: .cloud])
        #expect(restored.accounts == [newer])
        #expect(restored.completedRemovals == [account.id])
        let remove = try CredentialConflict(key: account.id, current: newer, incoming: nil)
        let removed = try CredentialMerge(local: [newer], remote: [account.id: .removed], previous: baseline,
                                          removals: [], choices: [remove: .cloud])
        #expect(removed.accounts.isEmpty)
        let kept = try CredentialMerge(local: [newer], remote: [account.id: .removed], previous: baseline,
                                       removals: [], choices: [remove: .device])
        #expect(kept.writes == [account.id: .saved(newer)])
    }

    @Test func `interrupted uploads replay only missing records and interrupted downloads retry`() throws {
        let second = Account(label: "Personal", token: "another")
        let initial = try CredentialMerge(local: [account, second], remote: [:], previous: [:], removals: [])
        var cloud = try [account.id: #require(initial.writes[account.id])]
        let resumed = try CredentialMerge(local: [account, second], remote: cloud, previous: [:], removals: [])
        #expect(resumed.writes == [second.id: .saved(second)])
        cloud[second.id] = resumed.writes[second.id]
        let receiver = try CredentialMerge(local: [], remote: cloud, previous: [:], removals: [])
        #expect(receiver.receipts.isEmpty)
        let restarted = try CredentialMerge(local: [second], remote: cloud, previous: receiver.receipts, removals: [])
        #expect(restarted.accounts == [second, account])
        #expect(restarted.writes.isEmpty)
        #expect(restarted.receipts.count == 1)
    }

    @Test func `a second device must enroll and a missing marker blocks sync`() throws {
        var markers = [UUID: Data]()
        let first = UUID().uuidString
        let second = UUID().uuidString
        func verify(_ id: String, create: Bool) throws {
            try CredentialVault.verifyEnrollment(id, create: create) { key, enroll in
                if enroll {
                    markers[key] = Data([1])
                }
                return markers[key] ?? Data()
            }
        }
        try verify(first, create: true)
        try verify(first, create: false)
        #expect(throws: CredentialSyncError.unavailable) { try verify(second, create: false) }
        try verify(second, create: true)
        #expect(markers.count == 2)
        markers.removeAll()
        #expect(throws: CredentialSyncError.unavailable) { try verify(first, create: false) }
        #expect(throws: CredentialSyncError.invalid) { try verify("invalid", create: true) }
    }
}
