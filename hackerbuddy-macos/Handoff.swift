//
//  Handoff.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import HackerRankKit
import SafeURLKit
import SwiftUI

/// Handoff / Continuity (#98): advertises the test, question, or interview currently on screen
/// as an `NSUserActivity`, so the system can Hand Off the live item to another device, surface
/// it in Spotlight, and offer it as a Siri Suggestion. Restoration routes back through the
/// app's normal deep-link open path (`HackerBuddyDeepLink`); when the app isn't installed the
/// system falls back to the activity's `webpageURL` in the browser.
///
/// Mirrors PadBuddy's `PadHandoff`, mapped onto HackerBuddy's existing deep-link infrastructure
/// (#42/#24) — the same per-account routing the Spotlight open intent and favourites use.
enum HackerBuddyUserActivity {
    /// The activity type, also declared in `NSUserActivityTypes` (Info.plist) so the system
    /// will advertise and continue it.
    nonisolated static let activityType = "com.adamdangoor.rankbuddy.viewingItem"

    /// `userInfo` keys carrying just enough to re-open the item in-app — no token or PII.
    nonisolated enum Key {
        static let collection = "collection"
        static let accountID = "accountID"
        static let itemID = "itemID"
    }

    /// Generous upper bound for API item identifiers carried in system activities.
    nonisolated static let maxItemIDLength = 256

    /// Browser fallbacks may target HackerRank itself (including regional subdomains), never
    /// credentials, custom schemes, IP literals, special-use hosts, or deceptive suffixes.
    nonisolated static let fallbackURLPolicy = URLPolicy(
        allowedSchemes: ["https", "http"],
        allowedOrigins: [.hostSuffix("hackerrank.com")],
        portRule: .any,
        allowsFragment: true
    )

    /// The account-scoped identity of a viewable item — everything the deep-link open path
    /// needs, and exactly what travels in the activity's `userInfo`.
    nonisolated struct ItemRef: Hashable {
        let collection: FavoriteCollection
        let accountID: String
        let itemID: String
    }

    /// The HackerRank web URL for an item, built from the account's base host and the same
    /// `/x/<collection>/<id>` shape the live interview URLs use. Used as the activity's
    /// `webpageURL` so Handoff to a device without the app falls back to the browser.
    nonisolated static func webURL(
        base: URL,
        collection: FavoriteCollection,
        itemID: String
    ) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: true),
              let encodedItemID = itemID.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }

        components.percentEncodedPath = "/x/\(collection.rawValue)/\(encodedItemID)"
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// Populates an activity to advertise the given item. The activity is eligible for Handoff
    /// and Spotlight search; `webpageURL` (when provided) drives the browser fallback and a
    /// stable Spotlight identity. (`isEligibleForPrediction` is iOS-only, so it is omitted here.)
    nonisolated static func configure(
        _ activity: NSUserActivity,
        ref: ItemRef,
        title: String,
        webURL: URL?
    ) {
        activity.title = title
        // Handoff + Spotlight eligibility via buddy-kit's shared `applyBuddyHandoffFlags` (#645),
        // now `nonisolated` (buddy-kit 0.11.0 / #5) so this `nonisolated` builder can call it.
        activity.applyBuddyHandoffFlags()
        activity.webpageURL = webURL.flatMap { isTrustedFallbackURL($0) ? $0 : nil }
        activity.userInfo = [
            Key.collection: ref.collection.rawValue,
            Key.accountID: ref.accountID,
            Key.itemID: ref.itemID
        ]
        activity.requiredUserInfoKeys = [Key.collection, Key.accountID, Key.itemID]
    }

    /// The routing target carried by a continued activity's `userInfo`, or `nil` when it does
    /// not parse (a foreign or malformed activity). Pure, so it is unit-tested directly.
    nonisolated static func target(userInfo: [AnyHashable: Any]?) -> ItemRef? {
        guard let userInfo,
              let raw = userInfo[Key.collection] as? String,
              let collection = FavoriteCollection(rawValue: raw),
              let rawAccountID = userInfo[Key.accountID] as? String,
              let accountID = UUID(uuidString: rawAccountID),
              let itemID = userInfo[Key.itemID] as? String,
              !itemID.isEmpty,
              itemID.utf8.count <= maxItemIDLength,
              itemID.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }

        return ItemRef(collection: collection, accountID: accountID.uuidString, itemID: itemID)
    }

    /// Resolves a syntactically valid target only when its account still exists on this device.
    /// Activities can outlive account removal or arrive from another Mac with different accounts.
    nonisolated static func configuredTarget(
        userInfo: [AnyHashable: Any]?,
        accounts: [Account]
    ) -> ItemRef? {
        guard let target = target(userInfo: userInfo),
              let accountID = UUID(uuidString: target.accountID),
              accounts.contains(where: { $0.id == accountID })
        else { return nil }

        return target
    }

    /// Restricts browser fallback to HackerRank's web origin. Merely being an http(s) URL is not
    /// enough: a malformed or foreign activity must not invoke local/custom handlers or navigate
    /// to an attacker-controlled host while claiming to be HackerBuddy Handoff.
    nonisolated static func isTrustedFallbackURL(_ url: URL) -> Bool {
        fallbackURLPolicy.allows(url)
    }

    /// Continues an activity: deep-links to the item in-app when the `userInfo` resolves,
    /// otherwise opens its `webpageURL` through the browser preference (#63). Returns whether
    /// it handled the activity.
    @MainActor @discardableResult
    static func restore(_ activity: NSUserActivity, store: AccountStore) -> Bool {
        if let target = configuredTarget(userInfo: activity.userInfo, accounts: store.accounts) {
            HackerBuddyDeepLink.open(
                collection: target.collection, accountID: target.accountID, itemID: target.itemID
            )
            AppActivator.bringToFront()
            return true
        }
        if let url = activity.webpageURL, isTrustedFallbackURL(url) {
            BrowserSettings.open(url)
            return true
        }
        return false
    }
}

/// Advertises the item a detail view is showing as an `NSUserActivity` while the view is on
/// screen (#98). Reads the current account from the environment so each detail view only has to
/// declare its own item.
private struct ItemUserActivityModifier: ViewModifier {
    @Environment(AccountStore.self) private var store
    let account: Account?
    let collection: FavoriteCollection
    let itemID: String
    let title: String
    /// A model-provided web URL (e.g. `Interview.url`) preferred over the derived one.
    let webURL: URL?

    func body(content: Content) -> some View {
        content.userActivity(HackerBuddyUserActivity.activityType) { activity in
            let resolvedAccount = account ?? (store.isMergedView ? nil : store.currentAccount)
            guard let resolvedAccount else { return }

            HackerBuddyUserActivity.configure(
                activity,
                ref: HackerBuddyUserActivity.ItemRef(
                    collection: collection, accountID: resolvedAccount.id.uuidString, itemID: itemID
                ),
                title: title,
                webURL: webURL ?? HackerBuddyUserActivity.webURL(
                    base: resolvedAccount.baseURL, collection: collection, itemID: itemID
                )
            )
        }
    }
}

extension View {
    /// Advertises the shown item for Handoff / Spotlight / Siri while this view is visible (#98).
    func advertisesItemActivity(
        collection: FavoriteCollection,
        itemID: String,
        title: String,
        account: Account? = nil,
        webURL: URL? = nil
    ) -> some View {
        modifier(ItemUserActivityModifier(
            account: account, collection: collection, itemID: itemID, title: title, webURL: webURL
        ))
    }
}
