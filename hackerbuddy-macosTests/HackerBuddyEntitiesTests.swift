//
//  HackerBuddyEntitiesTests.swift
//  hackerbuddy-macosTests
//

import BuddyAppKit
import CoreSpotlight
import Foundation
@testable import hackerbuddy_macos
import HackerRankKit
import Testing

/// Coverage for the App Entities / Spotlight routing (#24): the composite-id round-trip and
/// that opening an entity writes the same per-account selection key the lists restore from.
@MainActor
@Suite(.serialized)
struct HackerBuddyEntitiesTests {
    @Test func `candidate entity round trips its nested route without PII`() async throws {
        let accountID = UUID().uuidString
        let entity = HackerBuddyCandidateEntity(
            accountID: accountID,
            testID: "test-1",
            candidateID: "candidate-2",
            testTitle: "Backend"
        )
        let restored = try #require(
            try await HackerBuddyCandidateEntityQuery().entities(for: [entity.id]).first
        )

        #expect(restored.accountID == accountID)
        #expect(restored.testID == "test-1")
        #expect(restored.candidateID == "candidate-2")
        #expect(entity.attributeSet.domainIdentifier == accountID)
        #expect(entity.attributeSet.keywords == nil)
    }

    @Test func `candidate deep link keeps parent test and account`() {
        let accountID = UUID().uuidString
        CandidateDeepLinkRouter.shared.open(
            accountID: accountID,
            testID: "test-1",
            candidateID: "candidate-2"
        )

        #expect(CandidateDeepLinkRouter.shared.request?.accountID == accountID)
        #expect(CandidateDeepLinkRouter.shared.request?.testID == "test-1")
        #expect(CandidateDeepLinkRouter.shared.request?.candidateID == "candidate-2")
    }

    @Test func `spotlight replacement requires every collection snapshot`() {
        let complete = HackerBuddyObjectEntityQuery.AccountSnapshot(
            accountID: "a", enrichables: [], isComplete: true
        )
        let partial = HackerBuddyObjectEntityQuery.AccountSnapshot(
            accountID: "b", enrichables: [], isComplete: false
        )

        #expect(HackerBuddyObjectEntityQuery.shouldReplaceIndex(after: [complete]))
        #expect(!HackerBuddyObjectEntityQuery.shouldReplaceIndex(after: [complete, partial]))
    }

    @Test func `the composite id encodes collection, account, and item`() {
        let entity = HackerBuddyObjectEntity(collection: .questions, accountID: "acc1", itemID: "q42", title: "Two Sum")
        #expect(entity.id == "questions|acc1|q42")
        #expect(entity.title == "Two Sum")
    }

    @Test func `an entity round-trips through its id`() throws {
        let accountID = UUID().uuidString
        let entity = try #require(HackerBuddyObjectEntity(id: "interviews|\(accountID)|i7", title: "Pairing"))
        #expect(entity.collection == .interviews)
        #expect(entity.accountID == accountID)
        #expect(entity.itemID == "i7")
        #expect(entity.title == "Pairing")
    }

    @Test func `an item id containing a pipe is preserved`() throws {
        // maxSplits keeps any later pipes as part of the item id.
        let entity = try #require(HackerBuddyObjectEntity(id: "tests|\(UUID())|odd|id", title: "T"))
        #expect(entity.itemID == "odd|id")
    }

    @Test func `a malformed id does not produce an entity`() {
        #expect(HackerBuddyObjectEntity(id: "garbage", title: "x") == nil)
        #expect(HackerBuddyObjectEntity(id: "nope|acc1|i1", title: "x") == nil)
        #expect(HackerBuddyObjectEntity(id: "tests|not-a-uuid|i1", title: "x") == nil)
    }

    @Test func `entity query reconstructs routes without network data`() async throws {
        let accountID = UUID().uuidString
        let entities = try await HackerBuddyObjectEntityQuery().entities(for: [
            "questions|\(accountID)|q42",
            "invalid"
        ])

        #expect(entities.count == 1)
        #expect(entities.first?.collection == .questions)
        #expect(entities.first?.accountID == accountID)
        #expect(entities.first?.itemID == "q42")
    }

    @Test func `spotlight discovery follows cursors to its bound`() async throws {
        let items = try await HackerBuddyObjectEntityQuery.pagedItems(pageCap: 2, id: { $0 }, loadPage: { cursor in
            cursor == nil
                ? Page(items: [1], next: "page-2")
                : Page(items: [2], next: "page-3")
        })

        #expect(items == [1, 2])
    }

    @Test func `spotlight discovery stops cursor cycles and deduplicates items`() async throws {
        var requestedCursors: [String?] = []
        let items = try await HackerBuddyObjectEntityQuery.pagedItems(
            pageCap: 20,
            id: { (value: Int) in value },
            loadPage: { cursor in
                requestedCursors.append(cursor)
                switch cursor {
                case nil: return Page(items: [1, 2], next: "page-2")
                case "page-2": return Page(items: [2, 3], next: "page-3")
                default: return Page(items: [3, 4], next: "page-2")
                }
            }
        )

        #expect(items == [1, 2, 3, 4])
        #expect(requestedCursors.count == 3)
    }

    @Test func `opening an entity writes the section's restoration key`() {
        let account = Account(label: "Work", token: "t")
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [account])
        let key = "selection.tests.\(account.id.uuidString)"
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: "selectedSection")
        }

        HackerBuddyDeepLink.open(
            collection: .tests,
            accountID: account.id.uuidString.lowercased(),
            itemID: "t99",
            store: store
        )
        #expect(UserDefaults.standard.string(forKey: key) == "t99")
        #expect(UserDefaults.standard.string(forKey: "selectedSection") == "tests")
    }

    @Test func `opening an entity selects its encoded account`() {
        let first = Account(label: "First", token: "t1")
        let target = Account(label: "Target", token: "t2")
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [first, target])
        store.showAllAccounts = true

        HackerBuddyDeepLink.open(
            collection: .questions,
            accountID: target.id.uuidString,
            itemID: "q1",
            store: store
        )

        #expect(!store.showAllAccounts)
        #expect(store.currentAccountID == target.id)
    }

    @Test func `the selection key matches the deep-link router request`() {
        // The router lets an already-on-screen list reveal a same-section favourite without a
        // reload (#122). Its request key must equal the key the list restores from, or no list
        // would ever match it.
        let account = Account(label: "Work", token: "t")
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [account])
        HackerBuddyDeepLink.open(
            collection: .questions,
            accountID: account.id.uuidString,
            itemID: "q7",
            store: store
        )

        let key = HackerBuddyDeepLink.selectionKey(collection: .questions, accountID: account.id.uuidString)
        #expect(DeepLinkRouter.shared.request?.key == key)
        #expect(DeepLinkRouter.shared.request?.itemID == "q7")
    }

    @Test func `re-opening the same item posts a distinct request`() {
        // A fresh request identity per open means clicking the same favourite twice still
        // registers as a change the list reacts to (#122).
        let account = Account(label: "Work", token: "t")
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [account])
        HackerBuddyDeepLink.open(
            collection: .tests,
            accountID: account.id.uuidString,
            itemID: "t1",
            store: store
        )
        let first = DeepLinkRouter.shared.request
        HackerBuddyDeepLink.open(
            collection: .tests,
            accountID: account.id.uuidString,
            itemID: "t1",
            store: store
        )
        let second = DeepLinkRouter.shared.request

        #expect(first != second)
    }

    @Test func `opening rejects malformed or unconfigured account identifiers`() {
        let account = Account(label: "Work", token: "t")
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [account])
        let previousRequest = DeepLinkRouter.shared.request

        #expect(!HackerBuddyDeepLink.open(
            collection: .tests,
            accountID: "not-a-uuid",
            itemID: "t1",
            store: store
        ))
        #expect(!HackerBuddyDeepLink.open(
            collection: .tests,
            accountID: UUID().uuidString,
            itemID: "t1",
            store: store
        ))
        #expect(DeepLinkRouter.shared.request == previousRequest)
    }

    @Test func `the spotlight index name is shared by donation and clearing`() {
        // Donation (suggestedEntities) and deletion-on-removal must target the same index, or a
        // deleted account's items would linger (#24). Pin the name so the two can't drift apart.
        #expect(HackerBuddySpotlightIndex.name == "HackerBuddyObjects")
    }

    @Test func `spotlight entities carry an account deletion domain`() {
        let entity = HackerBuddyObjectEntity(
            collection: .tests,
            accountID: "account-id",
            itemID: "test-id",
            title: "Test"
        )
        #expect(entity.attributeSet.domainIdentifier == "account-id")
    }

    @Test func `clearing the spotlight index completes without throwing`() async {
        // Best-effort deletion: it must never throw into the account-removal path, even when
        // Spotlight is unavailable in the test environment.
        await HackerBuddySpotlightIndex.clear()
    }
}
