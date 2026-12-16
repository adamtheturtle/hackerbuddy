//
//  FavoritesSync.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import os

nonisolated struct FavoritesSyncPayload: Codable {
    let favorites: [FavoriteRef]
    let modifiedAt: Date
}

/// A minimal key-value sync backend, abstracted so the favourites sync logic is testable
/// without iCloud (#22). The app implementation adapts buddy-kit's `CloudSyncStore`.
@MainActor
protocol KeyValueSyncStore: AnyObject {
    /// Whether the synchronized store is actually usable — gated on the real iCloud KVS
    /// capability, not merely on an Apple ID being signed in.
    var isAvailable: Bool { get }
    /// Invoked when the store's value changes externally (another device wrote it).
    var onExternalChange: (() -> Void)? { get set }
    var onAvailabilityChange: (() -> Void)? { get set }
    func data(forKey key: String) -> Data?
    func setData(_ data: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

/// Adapts buddy-kit's shared `CloudSyncStore` to `KeyValueSyncStore` (#22).
///
/// `CloudSyncStore.isAvailable` gates on the actual `ubiquity-kvstore-identifier` entitlement
/// (via `SecTask`), so a build without it reports unavailable and the coordinator stays inert.
/// External changes arrive as `CloudSyncStore.didChangeExternally` notifications; this bridges
/// the one for our key onto the protocol's `onExternalChange` closure.
@MainActor
final class CloudSyncKeyValueStore: KeyValueSyncStore {
    var onExternalChange: (() -> Void)?
    var onAvailabilityChange: (() -> Void)?

    private let cloud = CloudSyncStore.shared
    private let key: String
    private var observer: Task<Void, Never>?
    private var availabilityObserver: Task<Void, Never>?

    init(key: String) {
        self.key = key
        cloud.start()
        observer = Task { @MainActor [weak self] in
            for await note in NotificationCenter.default.notifications(named: CloudSyncStore.didChangeExternally) {
                guard let self, (note.userInfo?["key"] as? String) == key else { continue }

                onExternalChange?()
            }
        }
        availabilityObserver = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .NSUbiquityIdentityDidChange) {
                guard let self else { continue }

                cloud.start()
                onAvailabilityChange?()
            }
        }
    }

    deinit {
        observer?.cancel()
        availabilityObserver?.cancel()
    }

    var isAvailable: Bool {
        cloud.isAvailable
    }

    func data(forKey key: String) -> Data? {
        cloud.data(forKey: key)
    }

    func setData(_ data: Data?, forKey key: String) {
        // Favourites are always written as a full (possibly empty) array, never nil.
        guard let data else { return }

        cloud.mirror(data, forKey: key)
    }

    @discardableResult func synchronize() -> Bool {
        // CloudSyncStore synchronizes internally on start and write; nothing extra to do.
        true
    }
}

/// Mirrors the local `FavoritesStore` to/from a key-value sync store (#22).
///
/// Favourites are non-secret user state (no tokens or API payloads), synced as the whole
/// `[FavoriteRef]` JSON blob under one key. The merge rule is **whole-set last-writer-wins**:
/// every local change is pushed immediately, and an incoming external change is adopted
/// wholesale — which propagates additions *and* deletions deterministically (buddy-kit's
/// `CloudSyncMerge` is union-only and wouldn't propagate deletions). An `isAdopting` guard
/// stops an adopted change from echoing straight back. When the store is unavailable (no iCloud
/// entitlement/account) the coordinator does nothing, so the app works unchanged locally.
@MainActor
final class FavoritesSyncCoordinator {
    /// The shared key, identical to the local `FavoritesStore` storage key so a future
    /// migration stays trivial.
    static let key = "hackerbuddy.favorites"
    private static let maximumFutureSkew: TimeInterval = 5 * 60
    private static let logger = Logger(
        subsystem: "com.adamdangoor.hackerbuddy",
        category: "favorites-sync"
    )

    private let favorites: FavoritesStore
    private let store: KeyValueSyncStore
    private let validAccountIDs: () -> Set<String>
    private let localToCloudAccountID: (String) -> String?
    private let cloudToLocalAccountID: (String) -> String?
    private enum Activation {
        case notStarted
        case awaitingAvailability
        case active
    }

    private enum LocalWrites {
        case allowed
        case applyingRemote
    }

    private var activation = Activation.notStarted
    private var localWrites = LocalWrites.allowed

    init(
        favorites: FavoritesStore,
        store: KeyValueSyncStore,
        validAccountIDs: @escaping () -> Set<String>,
        localToCloudAccountID: @escaping (String) -> String? = { Optional($0) },
        cloudToLocalAccountID: @escaping (String) -> String? = { Optional($0) }
    ) {
        self.favorites = favorites
        self.store = store
        self.validAccountIDs = validAccountIDs
        self.localToCloudAccountID = localToCloudAccountID
        self.cloudToLocalAccountID = cloudToLocalAccountID
    }

    /// Whether sync is active (the backing store is usable).
    var isEnabled: Bool {
        activation == .active
    }

    /// Begins observing immediately and activates now or when iCloud later becomes available.
    func start() {
        guard activation == .notStarted else { return }

        activation = .awaitingAvailability
        store.onAvailabilityChange = { [weak self] in self?.availabilityChanged() }
        store.onExternalChange = { [weak self] in self?.externalChange() }
        favorites.onChange = { [weak self] in self?.pushLocal() }
        availabilityChanged()
    }

    private func availabilityChanged() {
        guard store.isAvailable else {
            activation = .awaitingAvailability
            return
        }
        guard activation != .active else { return }

        activation = .active
        adoptRemote()
        store.synchronize()
    }

    private func externalChange() {
        availabilityChanged()
        if activation == .active {
            adoptRemote(isExternalChange: true)
        }
    }

    /// Adopts the remote favourites wholesale (last-writer-wins), guarded so it doesn't echo
    /// back out as a local change.
    func adoptRemote(isExternalChange: Bool = false) {
        let remote: [FavoriteRef]
        let remoteModifiedAt: Date
        var needsRemoteRepair = false
        if let data = store.data(forKey: Self.key) {
            let payload = try? JSONDecoder().decode(FavoritesSyncPayload.self, from: data)
            let legacy = try? JSONDecoder().decode([FavoriteRef].self, from: data)
            guard let decoded = payload?.favorites ?? legacy else {
                Self.logger.error("Replacing malformed remote favourites with local state")
                pushLocal()
                return
            }

            let validIDs = validAccountIDs()
            remote = decoded.compactMap { favorite in
                guard let localID = cloudToLocalAccountID(favorite.accountID), validIDs.contains(localID) else {
                    return nil
                }

                return FavoriteRef(
                    accountID: localID,
                    collection: favorite.collection,
                    itemID: favorite.itemID,
                    title: favorite.title
                )
            }
            remoteModifiedAt = payload?.modifiedAt ?? .distantPast
            needsRemoteRepair = remote != decoded
        } else {
            remote = []
            remoteModifiedAt = isExternalChange ? Date() : .distantPast
        }

        if remoteModifiedAt.timeIntervalSinceNow > Self.maximumFutureSkew {
            Self.logger.error("Rejecting favourites payload with an implausible future timestamp")
            pushLocal()
            return
        }
        if favorites.modifiedAt > remoteModifiedAt {
            pushLocal()
            return
        }
        let previousWrites = localWrites
        localWrites = .applyingRemote
        defer { localWrites = previousWrites }
        favorites.adopt(remote, modifiedAt: remoteModifiedAt)
        if needsRemoteRepair,
           let data = try? JSONEncoder().encode(FavoritesSyncPayload(
               favorites: cloudFavorites(from: remote),
               modifiedAt: remoteModifiedAt
           )) {
            store.setData(data, forKey: Self.key)
            store.synchronize()
        }
    }

    /// Pushes the current local favourites to the store, unless this change came from adopting
    /// a remote one or the store is unavailable.
    func pushLocal() {
        let cloudFavorites = cloudFavorites(from: favorites.favorites)
        guard localWrites == .allowed, store.isAvailable,
              let data = try? JSONEncoder().encode(FavoritesSyncPayload(
                  favorites: cloudFavorites,
                  modifiedAt: favorites.modifiedAt
              ))
        else { return }

        store.setData(data, forKey: Self.key)
        store.synchronize()
    }

    private func cloudFavorites(from localFavorites: [FavoriteRef]) -> [FavoriteRef] {
        localFavorites.compactMap { favorite -> FavoriteRef? in
            guard let cloudID = localToCloudAccountID(favorite.accountID) else { return nil }

            return FavoriteRef(
                accountID: cloudID,
                collection: favorite.collection,
                itemID: favorite.itemID,
                title: favorite.title
            )
        }
    }
}
