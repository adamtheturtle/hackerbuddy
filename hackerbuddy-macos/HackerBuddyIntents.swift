//
//  HackerBuddyIntents.swift
//  hackerbuddy-macos
//

import AppIntents
import Foundation

/// The persisted-selection key the main window observes (`ContentView`'s
/// `@AppStorage("selectedSection")`). Writing it deep-links the app to a section.
private let selectedSectionDefaultsKey = "selectedSection"

/// The top-level sections that can be opened from Shortcuts and Spotlight (#24).
///
/// Mirrors `SidebarSection`, but kept as a dedicated `AppEnum` so the automation surface
/// has its own localized, user-facing titles and stays decoupled from the internal
/// navigation enum. The raw values match `SidebarSection`'s so they can drive the shared
/// persisted selection directly.
enum HackerBuddySectionOption: String, AppEnum {
    case tests
    case questions
    case interviews
    case people = "users"
    case teams
    case templates
    case candidates
    case auditLogs
    case atsInvitations
    case provisioning

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "HackerBuddy Section")
    }

    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .tests: "Tests",
            .questions: "Questions",
            .interviews: "Interviews",
            .templates: "Templates",
            .people: "People",
            .teams: "Teams",
            .candidates: "Candidates",
            .auditLogs: "Audit Logs",
            .atsInvitations: "ATS Invitations",
            .provisioning: "Provisioning"
        ]
    }
}

/// Opens HackerBuddy to a chosen section.
///
/// `openAppWhenRun` cold-launches the app or brings the existing single main window
/// forward; the deep-link itself is the shared persisted selection, which the main window
/// observes live, so an already-frontmost app switches sections immediately.
struct OpenHackerBuddySectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Section"
    // periphery:ignore
    static let description = IntentDescription("Opens HackerBuddy to a specific section.")
    static let openAppWhenRun = true

    @Parameter(title: "Section", default: .tests)
    var section: HackerBuddySectionOption

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(section.rawValue, forKey: selectedSectionDefaultsKey)
        return .result()
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open HackerBuddy to \(\.$section)")
    }
}

/// Brings HackerBuddy's main window to the front (or launches it).
struct OpenHackerBuddyIntent: AppIntent {
    static let title: LocalizedStringResource = "Open HackerBuddy"
    // periphery:ignore
    static let description = IntentDescription("Opens the HackerBuddy main window.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Clears stale list snapshots and refreshes the privacy-filtered Spotlight/App Entity index.
/// This gives Shortcuts a useful read-oriented refresh action without exposing credentials or
/// write access to HackerRank (#24).
struct RefreshHackerBuddyDataIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh HackerBuddy Data"
    // periphery:ignore
    static let description = IntentDescription("Refreshes HackerBuddy's cached lists and searchable items.")

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await HackerBuddyDataRefresh.refresh {
            try await HackerBuddyObjectEntityQuery().suggestedEntities()
        }
        _ = try await HackerBuddyCandidateEntityQuery().suggestedEntities()
        return .result()
    }
}

@MainActor
enum HackerBuddyDataRefresh {
    /// Invalidates local list snapshots before refetching. The operation is injectable so the
    /// cache contract and error propagation can be tested without live HackerRank credentials.
    @discardableResult
    static func refresh(
        clearCache: @MainActor () async -> Void = { await ListPageCache.clear() },
        fetchEntities: @MainActor () async throws -> [HackerBuddyObjectEntity]
    ) async throws -> Int {
        await clearCache()
        let entities = try await fetchEntities()
        return entities.count
    }
}

/// Exposes the intents to Spotlight and the Shortcuts app with spoken phrases. The phrases
/// reference the `HackerBuddySectionOption` parameter, which is a finite `AppEnum`, so the
/// system can enumerate a phrase per section.
struct HackerBuddyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenHackerBuddySectionIntent(),
            phrases: [
                "Open \(.applicationName) \(\.$section)",
                "Show \(.applicationName) \(\.$section)"
            ],
            shortTitle: "Open Section",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: OpenHackerBuddyIntent(),
            phrases: [
                "Open \(.applicationName)"
            ],
            shortTitle: "Open HackerBuddy",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: RefreshHackerBuddyDataIntent(),
            phrases: [
                "Refresh \(.applicationName)"
            ],
            shortTitle: "Refresh HackerBuddy",
            systemImageName: "arrow.clockwise"
        )
    }
}
