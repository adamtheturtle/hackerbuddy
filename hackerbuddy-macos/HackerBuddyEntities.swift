//
//  HackerBuddyEntities.swift
//  hackerbuddy-macos
//

import AppIntents
import BuddyAppKit
import CoreSpotlight
import Foundation
import HackerRankKit
import os

/// A findable HackerBuddy object — a test, question, or interview — exposed to Spotlight and
/// Shortcuts (#24). One entity type covers the three top-level collections (each carries its
/// `collection` so the open intent can route correctly); per-type entities could be split out
/// later if the Shortcuts phrasing needs it.
///
/// Conforms to `IndexedEntity` so the system can add it to Spotlight; the default attribute
/// set indexes the `displayRepresentation` (title + subtitle). Only non-sensitive metadata
/// (the object's display name and collection) is exposed — no tokens, candidate PII, or
/// report contents (the privacy allowlist in #24).
struct HackerBuddyObjectEntity: IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "HackerBuddy Item")
    static let defaultQuery = HackerBuddyObjectEntityQuery()

    /// A stable composite id: `collection|accountID|itemID`. Encodes everything the open
    /// intent needs to route without a second lookup.
    let id: String
    /// The object's display name.
    let title: String
    /// Which collection the object belongs to.
    let collection: FavoriteCollection
    /// The account the object belongs to (for account-aware routing).
    let accountID: String
    /// The object's own API identifier within its collection.
    let itemID: String
    /// On-device-generated topical keywords (#92) attached to the Spotlight attribute set so the
    /// item is found by topic, not just by words in its title. Not part of the identity, so the
    /// composite `id` and routing are unchanged; empty until enrichment runs (and stays empty
    /// when the on-device model is unavailable).
    var keywords: [String] = []

    init(collection: FavoriteCollection, accountID: String, itemID: String, title: String) {
        self.collection = collection
        self.accountID = accountID
        self.itemID = itemID
        self.title = title
        id = "\(collection.rawValue)|\(accountID)|\(itemID)"
    }

    /// Reconstructs the routing fields from a composite id, or `nil` if it doesn't parse.
    init?(id: String, title: String) {
        let parts = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              let collection = FavoriteCollection(rawValue: String(parts[0])),
              UUID(uuidString: String(parts[1])) != nil,
              !parts[2].isEmpty
        else {
            return nil
        }

        self.init(collection: collection, accountID: String(parts[1]), itemID: String(parts[2]), title: title)
    }

    /// Reconstructs an offline-capable route when Spotlight supplies only the persistent id.
    init?(id: String) {
        let parts = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3,
              let collection = FavoriteCollection(rawValue: String(parts[0])),
              UUID(uuidString: String(parts[1])) != nil,
              !parts[2].isEmpty
        else { return nil }

        let itemID = String(parts[2])
        let noun = String(collection.rawValue.dropLast()).capitalized
        self.init(collection: collection, accountID: String(parts[1]), itemID: itemID, title: "\(noun) \(itemID)")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(collection.section.title)",
            image: .init(systemName: collection.systemImage)
        )
    }

    /// Augments the default title/subtitle attributes with the on-device-generated keywords
    /// (#92). The default set must be added explicitly — the system does not merge it in.
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.domainIdentifier = accountID
        if !keywords.isEmpty {
            set.keywords = keywords
        }
        return set
    }
}

/// Locates `HackerBuddyObjectEntity` instances for Spotlight/Shortcuts.
struct HackerBuddyObjectEntityQuery: EntityQuery {
    static let pageCap = 20

    private static let logger = Logger(
        subsystem: "com.adamdangoor.hackerbuddy",
        category: "spotlight"
    )

    func entities(for identifiers: [String]) async throws -> [HackerBuddyObjectEntity] {
        identifiers.compactMap(HackerBuddyObjectEntity.init(id:))
    }

    func suggestedEntities() async throws -> [HackerBuddyObjectEntity] {
        let snapshots = try await Self.allAccountSnapshots()
        let enrichables = snapshots.flatMap(\.enrichables)
        let entities = enrichables.map(\.entity)
        // Replace the complete configured-account snapshot so switching accounts and backend
        // deletions cannot leave stale results.
        if Self.shouldReplaceIndex(after: snapshots),
           await (try? HackerBuddySpotlightIndex.replaceAll(with: entities)) != nil {
            await SpotlightKeywordEnricher.baseEntitiesReindexed(entities)
        }
        // On-device keyword enrichment (#92): additive, gated on model availability, re-indexing
        // the same ids with topical keywords. The source text is already in hand from the fetch
        // above (no extra network). Detached so a slow generation never delays the suggestions
        // the system asked for.
        Task { await SpotlightKeywordEnricher.enrich(enrichables) }
        return entities
    }

    struct AccountSnapshot {
        let accountID: String
        let enrichables: [EnrichableEntity]
        let isComplete: Bool
    }

    static func shouldReplaceIndex(after snapshots: [AccountSnapshot]) -> Bool {
        snapshots.allSatisfy(\.isComplete)
    }

    private struct CollectionSnapshot {
        let enrichables: [EnrichableEntity]
        let succeeded: Bool
    }

    @MainActor
    private static func collect(
        _ collection: String,
        operation: @MainActor () async throws -> [EnrichableEntity]
    ) async -> CollectionSnapshot {
        do {
            return try await CollectionSnapshot(enrichables: operation(), succeeded: true)
        } catch {
            logger.error("Failed to refresh \(collection, privacy: .public): \(error, privacy: .public)")
            return CollectionSnapshot(enrichables: [], succeeded: false)
        }
    }

    static func pagedItems<Item: Sendable, ID: Hashable & Sendable>(
        pageCap: Int = Self.pageCap,
        id: @Sendable (Item) -> ID,
        loadPage: (String?) async throws -> Page<Item>
    ) async throws -> [Item] {
        var items: [Item] = []
        var itemIDs = Set<ID>()
        var cursors = Set<String>()
        var cursor: String?
        var pagesLoaded = 0

        repeat {
            let page = try await loadPage(cursor)
            items.append(contentsOf: page.items.filter { itemIDs.insert(id($0)).inserted })
            pagesLoaded += 1
            guard let next = page.next else { break }
            guard cursors.insert(next).inserted else {
                logger.warning("Stopped Spotlight paging at a repeated cursor after \(pagesLoaded) pages")
                break
            }

            cursor = next
        } while cursor != nil && pagesLoaded < pageCap

        return items
    }

    @MainActor
    static func allAccountSnapshots() async throws -> [AccountSnapshot] {
        var snapshots: [AccountSnapshot] = []
        for account in SharedAccountStore.resolve().accounts {
            await snapshots.append(snapshot(for: account))
        }
        return snapshots
    }

    @MainActor
    private static func snapshot(for account: Account) async -> AccountSnapshot {
        let client = HackerRankClient(account: account)
        let accountID = account.id.uuidString
        async let tests = collect("tests") {
            try await pagedItems(id: \.id, loadPage: { try await client.testsPage(after: $0) }).map { test in
                EnrichableEntity(
                    entity: HackerBuddyObjectEntity(
                        collection: .tests, accountID: accountID, itemID: test.id, title: test.name
                    ),
                    keywordSource: SpotlightKeywordSource.text(for: test) ?? ""
                )
            }
        }
        async let questions = collect("questions") {
            try await pagedItems(id: \.id, loadPage: { try await client.questionsPage(after: $0) }).map { question in
                EnrichableEntity(
                    entity: HackerBuddyObjectEntity(
                        collection: .questions, accountID: accountID, itemID: question.id, title: question.name
                    ),
                    keywordSource: SpotlightKeywordSource.text(for: question) ?? ""
                )
            }
        }
        async let interviews = collect("interviews") {
            try await pagedItems(id: \.id, loadPage: { try await client.interviewsPage(after: $0) }).map { interview in
                EnrichableEntity(
                    entity: HackerBuddyObjectEntity(
                        collection: .interviews,
                        accountID: accountID,
                        itemID: interview.id,
                        title: interview.title ?? "Interview \(interview.id)"
                    ),
                    keywordSource: SpotlightKeywordSource.text(for: interview) ?? ""
                )
            }
        }

        let snapshots = await [tests, questions, interviews]
        return AccountSnapshot(
            accountID: accountID,
            enrichables: snapshots.flatMap(\.enrichables),
            isComplete: snapshots.allSatisfy(\.succeeded)
        )
    }
}

/// The shared Spotlight index HackerBuddy donates findable items to (#24). Centralised so the
/// donation (`suggestedEntities`) and the deletion-on-account-removal use the same index name.
enum HackerBuddySpotlightIndex {
    /// The `CSSearchableIndex` name holding HackerBuddy's donated items.
    static let name = "HackerBuddyObjects"

    /// Reconciles the complete configured-account index after a refresh.
    static func replaceAll(with entities: [HackerBuddyObjectEntity]) async throws {
        let index = CSSearchableIndex(name: name)
        try await index.deleteAllSearchableItems()
        try await index.indexAppEntities(entities)
    }

    /// Removes every donated item from Spotlight. Called when an account is deleted so that a
    /// removed account's items can't linger in system search (#24: indexed content is removed
    /// when an account is deleted). The index repopulates with the current account the next time
    /// the system requests suggestions.
    static func clear() async {
        try? await CSSearchableIndex(name: name).deleteAllSearchableItems()
        await HackerBuddyCandidateSpotlightIndex.clear()
    }

    /// Removes one account's donated items after deletion or re-keying, preserving every other
    /// tenant in the named index.
    static func remove(accountID: UUID) async {
        try? await CSSearchableIndex(name: name)
            .deleteSearchableItems(withDomainIdentifiers: [accountID.uuidString])
        await HackerBuddyCandidateSpotlightIndex.remove(accountID: accountID)
    }
}

/// Opens a HackerBuddy object from a Spotlight result or a shortcut, routing to the right
/// account and section via the same per-account selection key the lists restore from (#19/#24).
struct OpenHackerBuddyObjectIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open HackerBuddy Item"
    // periphery:ignore
    static let description = IntentDescription("Opens a test, question, or interview in HackerBuddy.")

    @Parameter(title: "Item")
    var target: HackerBuddyObjectEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        HackerBuddyDeepLink.open(collection: target.collection, accountID: target.accountID, itemID: target.itemID)
        return .result()
    }
}

/// The deep-link writes the main window observes: the per-account selection key the list
/// restores from, plus the selected section. Shared by the open intent and tested directly.
enum HackerBuddyDeepLink {
    /// The restoration key a list persists its selected detail under, for the given collection and
    /// account. Matches each screen's `restorationKey`, so a deep link can target the right list.
    static func selectionKey(collection: FavoriteCollection, accountID: String) -> String {
        "selection.\(collection.rawValue).\(accountID)"
    }

    @MainActor
    @discardableResult
    static func open(
        collection: FavoriteCollection,
        accountID: String,
        itemID: String,
        store: AccountStore = SharedAccountStore.resolve(),
        defaults: UserDefaults = .standard,
        router: DeepLinkRouter = .shared
    ) -> Bool {
        guard !itemID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let encodedID = UUID(uuidString: accountID),
              store.accounts.contains(where: { $0.id == encodedID })
        else { return false }

        store.showAllAccounts = false
        store.currentAccountID = encodedID
        defaults.set(itemID, forKey: selectionKey(collection: collection, accountID: encodedID.uuidString))
        defaults.set(collection.section.rawValue, forKey: "selectedSection")
        // Poke the router so a list that is *already on screen* (e.g. clicking a favourite for the
        // section you're already viewing) jumps to the item immediately (#122). A cold launch or a
        // cross-section switch is still served by the UserDefaults restore above, which runs when
        // the target list mounts and loads.
        router.open(
            key: selectionKey(collection: collection, accountID: encodedID.uuidString),
            itemID: itemID
        )
        return true
    }
}

/// A live deep-link target that already-mounted lists observe (#122). `HackerBuddyDeepLink.open`
/// persists the selection for cold-launch/section-switch restore *and* posts here, so a list
/// showing the targeted collection reveals the item without waiting for a reload that a same-
/// section click never triggers.
@MainActor
@Observable
final class DeepLinkRouter {
    static let shared = DeepLinkRouter()

    /// A request to reveal one item in the list whose `restorationKey` equals `key`.
    struct Request: Identifiable, Equatable {
        /// A fresh identity per request, so re-opening the *same* item still registers as a change
        /// the observing list reacts to (otherwise clicking a favourite twice would be a no-op).
        let id = UUID()
        /// The `restorationKey` of the list to target.
        let key: String
        /// The id of the item to select and scroll to.
        let itemID: String
    }

    /// The most recent open request, cleared once the matching list consumes it.
    var request: Request?

    /// Posts a request for the list keyed by `key` to reveal `itemID`.
    func open(key: String, itemID: String) {
        request = Request(key: key, itemID: itemID)
    }
}
