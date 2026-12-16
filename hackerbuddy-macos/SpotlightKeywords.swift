//
//  SpotlightKeywords.swift
//  hackerbuddy-macos
//
//  On-device keyword enrichment for the Spotlight index (#92). Rides entirely on top of the
//  existing #24 indexing: nothing new is indexed, the keywords just enrich the items already
//  donated (tests, questions, interviews) so Spotlight surfaces them for topical terms that
//  don't appear verbatim in the title. On-device only (FoundationModels), additive, and a
//  no-op when the model is unavailable. Mirrors PadBuddy's `SpotlightSummarizer`.
//

import AppIntents
import BuddyAppKit
import CoreSpotlight
import Foundation
import HackerRankKit
import os

/// A donated entity paired with the on-device text its keywords are generated from. The source
/// text is never indexed or returned to the system — only the short keywords derived from it
/// are — so report contents and PII never enter the index (the #24 privacy allowlist holds).
struct EnrichableEntity {
    let entity: HackerBuddyObjectEntity
    /// The brief fed to the on-device model, or empty when the item has nothing beyond its
    /// title worth summarising (so a bare item never burns a generation).
    let keywordSource: String
}

nonisolated struct SpotlightEnrichmentGeneration {
    private var values: [String: UInt] = [:]

    func token(for accountID: String) -> UInt {
        values[accountID, default: 0]
    }

    func isCurrent(_ token: UInt, for accountID: String) -> Bool {
        token == self.token(for: accountID)
    }

    mutating func invalidate(accountID: String) {
        values[accountID, default: 0] &+= 1
    }
}

nonisolated enum SpotlightEnrichmentRetry {
    static let maximumAttempts = 3

    static func nextEligibleDate(after attempts: Int, now: Date) -> Date {
        let exponent = max(0, min(attempts - 1, maximumAttempts - 1))
        return now.addingTimeInterval(30 * pow(2, Double(exponent)))
    }

    static func canAttempt(attempts: Int, nextEligibleDate: Date, now: Date) -> Bool {
        attempts < maximumAttempts && now >= nextEligibleDate
    }
}

nonisolated enum SpotlightEnrichmentCompletion {
    static func remaining(afterReindexing ids: Set<String>, completed: Set<String>) -> Set<String> {
        completed.subtracting(ids)
    }
}

/// Builds the on-device text a HackerBuddy object's Spotlight keywords are generated from (#92).
///
/// Pure and deterministic (unit-tested): it assembles the list fields HackerBuddy *already*
/// fetched — names, tags, skills, and languages — into a compact brief. Free-text problem,
/// instruction, and interview-note fields are deliberately excluded because they can contain
/// candidate PII. Returns `nil` when there isn't
/// enough beyond the title to be worth a model call.
enum SpotlightKeywordSource {
    static func text(for test: Test) -> String? {
        var parts = ["Name: \(visibleText(test.name))"]
        var hasSubstance = false
        if let tags = cleaned(test.tags), !tags.isEmpty {
            parts.append("Tags: \(tags.joined(separator: ", "))")
            hasSubstance = true
        }
        if let languages = cleaned(test.languages), !languages.isEmpty {
            parts.append("Languages: \(languages.joined(separator: ", "))")
            hasSubstance = true
        }
        return hasSubstance ? parts.joined(separator: "\n") : nil
    }

    static func text(for question: Question) -> String? {
        var parts = ["Title: \(visibleText(question.name))"]
        var hasSubstance = false
        if let tags = cleaned(question.tags), !tags.isEmpty {
            parts.append("Tags: \(tags.joined(separator: ", "))")
            hasSubstance = true
        }
        if let skills = cleaned(question.skills), !skills.isEmpty {
            parts.append("Skills: \(skills.joined(separator: ", "))")
            hasSubstance = true
        }
        if let languages = cleaned(question.languages), !languages.isEmpty {
            parts.append("Languages: \(languages.joined(separator: ", "))")
            hasSubstance = true
        }
        return hasSubstance ? parts.joined(separator: "\n") : nil
    }

    static func text(for _: Interview) -> String? {
        nil
    }

    private static func cleaned(_ values: [String]?) -> [String]? {
        values?.map(visibleText).filter { !$0.isEmpty }
    }

    private static func visibleText(_ value: String) -> String {
        MarkdownExport.plainText(fromHTML: value)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// The on-device enricher (#92). Generates a few topical keywords per item from its brief and
/// re-indexes the same entity ids with them attached. Strictly on-device, additive, bounded per
/// pass, and a graceful no-op when Apple's on-device model is unavailable.
@MainActor
enum SpotlightKeywordEnricher {
    private struct Pending {
        let enrichable: EnrichableEntity
        let generation: UInt
    }

    /// Whether the on-device model is ready, so the pass is skipped entirely otherwise.
    static var isAvailable: Bool {
        SpotlightKeywordGenerator.isAvailable
    }

    /// How many items one pass will enrich. Each enrichment runs the language model, so a big
    /// org's full list would be far too costly in one go; the cap keeps it bounded and the
    /// dropped remainder is logged rather than silently skipped.
    private static let maxEnrichmentsPerPass = 50

    /// Entity ids successfully indexed this process, so repeated suggestion requests don't
    /// re-run the model over items already covered.
    private static var enrichedIDs: Set<String> = []
    private static var inFlightIDs: Set<String> = []
    private static var failures: [String: (attempts: Int, nextEligibleDate: Date)] = [:]
    /// New requests coalesce here while a model generation is in flight. Keying by entity id
    /// keeps repeated suggestion batches from duplicating expensive work.
    private static var pendingByID: [String: Pending] = [:]
    private static var generations = SpotlightEnrichmentGeneration()
    /// Guards the single queue consumer when the system asks for suggestions in quick succession.
    private static var isEnriching = false

    private static let logger = Logger(subsystem: "com.adamdangoor.hackerbuddy", category: "spotlight")

    /// Enriches a bounded set of the donated entities with on-device keywords and re-indexes
    /// them. Re-indexing reuses each entity's id, so it updates the existing Spotlight item in
    /// place rather than adding a duplicate.
    static func enrich(_ enrichables: [EnrichableEntity]) async {
        guard isAvailable else { return }

        let now = Date()
        let pending = enrichables.filter { shouldQueue($0, now: now) }
        guard !pending.isEmpty else { return }

        let bounded = Array(pending.prefix(maxEnrichmentsPerPass))
        if pending.count > bounded.count {
            logger.info(
                """
                Spotlight keyword enrichment limited to \
                \(maxEnrichmentsPerPass, privacy: .public) of \
                \(pending.count, privacy: .public) items this pass
                """
            )
        }
        for enrichable in bounded {
            pendingByID[enrichable.entity.id] = Pending(
                enrichable: enrichable,
                generation: generations.token(for: enrichable.entity.accountID)
            )
        }
        guard !isEnriching else { return }

        isEnriching = true
        defer { isEnriching = false }

        let index = CSSearchableIndex(name: HackerBuddySpotlightIndex.name)
        while let (id, pending) = pendingByID.first {
            pendingByID[id] = nil
            inFlightIDs.insert(id)
            let enrichable = pending.enrichable
            let keywords = await SpotlightKeywordGenerator.keywords(from: enrichable.keywordSource)
            guard generations.isCurrent(pending.generation, for: enrichable.entity.accountID) else {
                inFlightIDs.remove(id)
                continue
            }
            guard !keywords.isEmpty else {
                inFlightIDs.remove(id)
                recordFailure(for: id)
                continue
            }

            var entity = enrichable.entity
            entity.keywords = keywords
            do {
                try await index.indexAppEntities([entity])
                enrichedIDs.insert(id)
                failures[id] = nil
            } catch {
                recordFailure(for: id)
            }
            inFlightIDs.remove(id)
        }
    }

    /// Invalidates queued and suspended generations before account-scoped index deletion. A
    /// suspended model response observes the bumped token and cannot re-index the stale entity.
    static func invalidate(accountID: UUID) {
        let accountID = accountID.uuidString
        generations.invalidate(accountID: accountID)
        pendingByID = pendingByID.filter { $0.value.enrichable.entity.accountID != accountID }
        enrichedIDs = enrichedIDs.filter { HackerBuddyObjectEntity(id: $0)?.accountID != accountID }
    }

    /// A base refresh writes empty keyword attributes over these ids, so they are no longer
    /// complete even if this process generated keywords for them earlier.
    static func baseEntitiesReindexed(_ entities: [HackerBuddyObjectEntity]) {
        enrichedIDs = SpotlightEnrichmentCompletion.remaining(
            afterReindexing: Set(entities.map(\.id)),
            completed: enrichedIDs
        )
    }

    private static func shouldQueue(_ enrichable: EnrichableEntity, now: Date) -> Bool {
        let id = enrichable.entity.id
        guard !enrichable.keywordSource.isEmpty, !enrichedIDs.contains(id), !inFlightIDs.contains(id) else {
            return false
        }
        guard let failure = failures[id] else { return true }

        return SpotlightEnrichmentRetry.canAttempt(
            attempts: failure.attempts,
            nextEligibleDate: failure.nextEligibleDate,
            now: now
        )
    }

    private static func recordFailure(for id: String) {
        let attempts = (failures[id]?.attempts ?? 0) + 1
        failures[id] = (
            attempts,
            SpotlightEnrichmentRetry.nextEligibleDate(after: attempts, now: Date())
        )
    }
}
