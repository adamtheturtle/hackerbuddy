//
//  HackerBuddyApp.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import SwiftUI

/// The HackerBuddy app (launched by `HackerBuddyEntryPoint` for the GUI path).
///
/// Uses a single, unique `Window` (rather than a `WindowGroup`) for the main
/// window so the app never opens duplicate main windows, plus a `Settings`
/// scene for preferences and account management.
struct HackerBuddyApp: App {
    static let isDemo = ProcessInfo.processInfo.environment["HACKERBUDDY_DEMO"] == "1"

    // periphery:ignore
    /// Provides the Dock right-click menu (#45).
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// The app's single multi-account store, shared with every scene via the environment.
    @State private var accountStore: AccountStore
    /// Command-palette presentation state, shared with the menu commands.
    @State private var palette = PaletteModel()
    /// Open-by-URL sheet presentation state, shared with the File command (#42).
    @State private var openLink = OpenLinkModel()
    /// The active view's menu-addressable actions (#101).
    @State private var commandContext = AppCommandContext()
    /// Account-aware favourites, shared with the lists and the palette (#25).
    @State private var favorites: FavoritesStore
    /// Keep the coordinators started at launch alive for the app's lifetime.
    private let syncServices: ApplicationSyncServices
    /// The user's chosen appearance (General settings), applied to the main window.
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system
    /// Where the app shows itself — Dock, Menu Bar, or both (#66). Drives the activation policy
    /// and whether the Menu Bar extra is inserted.
    @AppStorage(AppPresence.defaultsKey) private var presence: AppPresence = .both
    /// Explains a rejected activation-policy transition after restoring the prior safe presence.
    @State private var presenceError: String?
    /// Re-checks the current account's token so a mid-session revocation surfaces a banner (#40).
    @State private var health: AccountHealthMonitor

    init() {
        // Demo mode (HACKERBUDDY_DEMO=1) seeds the in-memory demo account; its `isMock` flag
        // routes its client to the bundled fixtures, so the app shows populated views
        // without a real token (#10). The mock is chosen per-account, not process-wide.
        let isDemo = Self.isDemo
        let store = isDemo
            ? AccountStore.hackerBuddy(isTesting: true, seed: [.demo])
            : AccountStore.hackerBuddy()
        _accountStore = State(initialValue: store)
        // Hand the single live store to the Focus-filter intent (#96), which runs in-process
        // and must drive the same selection the UI observes rather than a detached copy.
        SharedAccountStore.shared = store
        // Demo mode keeps favourites in-memory so it never reads or writes real favourites.
        let favorites = FavoritesStore(isTesting: isDemo)
        _favorites = State(initialValue: favorites)
        syncServices = Self.makeSyncServices(isDemo: isDemo, store: store, favorites: favorites)
        let health = AccountHealthMonitor()
        _health = State(initialValue: health)
        ApplicationStartup.start(
            syncServices: syncServices,
            health: health,
            store: store
        )
    }

    private static func makeSyncServices(
        isDemo: Bool,
        store: AccountStore,
        favorites: FavoritesStore
    ) -> ApplicationSyncServices {
        guard !isDemo else {
            return ApplicationSyncServices(favorites: nil, savedSearches: nil, preferences: nil, recentActivity: nil)
        }

        let localToCloud: (String) -> String? = { localID in
            store.accounts.first { $0.id.uuidString == localID }?.cloudIdentity
        }
        let cloudToLocal: (String) -> String? = { cloudID in
            store.accounts.first { $0.cloudIdentity == cloudID || $0.id.uuidString == cloudID }?.id.uuidString
        }
        return ApplicationSyncServices(
            favorites: FavoritesSyncCoordinator(
                favorites: favorites,
                store: CloudSyncKeyValueStore(key: FavoritesSyncCoordinator.key),
                validAccountIDs: { Set(store.accounts.map(\.id.uuidString)) },
                localToCloudAccountID: localToCloud,
                cloudToLocalAccountID: cloudToLocal
            ),
            savedSearches: SavedSearchSyncCoordinator(
                store: CloudSyncKeyValueStore(key: SavedSearchSyncCoordinator.key),
                localToCloudAccountID: localToCloud,
                cloudToLocalAccountID: cloudToLocal
            ),
            preferences: PreferenceSyncCoordinator(
                store: CloudSyncKeyValueStore(key: PreferenceSyncCoordinator.key)
            ),
            recentActivity: RecentActivitySyncCoordinator(
                store: CloudSyncKeyValueStore(key: RecentActivitySyncCoordinator.key),
                accountIDs: { Set(store.accounts.map(\.id)) },
                localToCloudAccountID: { localID in
                    store.accounts.first { $0.id == localID }?.cloudIdentity
                },
                cloudToLocalAccountID: { cloudID in
                    store.accounts.first { $0.cloudIdentity == cloudID || $0.id.uuidString == cloudID }?.id
                }
            )
        )
    }

    var body: some Scene {
        Window("HackerBuddy", id: WindowID.main) {
            ContentView()
                .environment(accountStore)
                .environment(palette)
                .environment(openLink)
                .environment(commandContext)
                .environment(favorites)
                .environment(health)
                .environment(\.openURL, browserOpenURLAction)
                .background(MainWindowRegistration())
                .task {
                    applyPresence(presence)
                }
                .onChange(of: presence) { old, new in applyPresence(new, rollback: old) }
                .alert("Couldn’t Change App Visibility", isPresented: presenceErrorPresented) {
                    Button("OK") { presenceError = nil }
                } message: {
                    Text(presenceError ?? "")
                }
                .preferredColorScheme(appearance.colorScheme)
        }
        .commands {
            AppCommands(palette: palette, openLink: openLink, commandContext: commandContext)
            #if canImport(Sparkle)
                UpdateCommands()
            #endif
        }

        // Opens a single item in its own window (#49). Keyed by a Codable detail value passed
        // through openWindow(value:).
        WindowGroup(id: WindowID.detail, for: DetailWindowValue.self) { $value in
            DetailWindowContent(value: value)
                .environment(accountStore)
                .environment(favorites)
                .environment(commandContext)
                .environment(\.openURL, browserOpenURLAction)
                .preferredColorScheme(appearance.colorScheme)
        }

        // The account activity feed (audit log) lives in its own window rather than a Settings
        // tab (#115), opened from the Window menu. A single unique window, like the main one.
        Window("Account Activity", id: WindowID.activity) {
            AccountActivityView()
                .environment(accountStore)
                .environment(\.openURL, browserOpenURLAction)
                .preferredColorScheme(appearance.colorScheme)
        }

        // The MCP tool-call activity log in its own window (mirroring PadBuddy), opened from
        // Settings ▸ MCP. A single unique window, like the others.
        Window("MCP Activity", id: WindowID.mcpActivity) {
            MCPActivityView()
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 480, height: 460)

        Settings {
            SettingsView()
                .environment(accountStore)
                .environment(health)
                .environment(\.openURL, browserOpenURLAction)
                .preferredColorScheme(appearance.colorScheme)
        }
        .commands {
            // Adds the standard View > Show/Hide Toolbar and Customize Toolbar... items (#107),
            // which drive the customizable list toolbar (#101).
            ToolbarCommands()
        }

        MenuBarExtra("HackerBuddy", systemImage: "checklist", isInserted: menuBarInserted) {
            MenuBarContent()
                .environment(accountStore)
                .environment(commandContext)
                .environment(\.openURL, browserOpenURLAction)
        }
    }

    /// Whether the Menu Bar extra is inserted, derived from and writing back to the same persisted
    /// presence preference. This keeps system/user removal in sync with Settings.
    private var menuBarInserted: Binding<Bool> {
        Binding(
            get: { presence.showsMenuBarIcon },
            set: {
                let updatedPresence = presence.settingMenuBarInserted($0)
                if updatedPresence != presence {
                    presence = updatedPresence
                }
            }
        )
    }

    private var presenceErrorPresented: Binding<Bool> {
        Binding(
            get: { presenceError != nil },
            set: {
                if !$0 {
                    presenceError = nil
                }
            }
        )
    }

    /// Applies a preference only when AppKit accepts it. A rejection restores the previous
    /// preference (or derives one from the actual startup policy) and keeps at least one surface.
    private func applyPresence(_ requested: AppPresence, rollback: AppPresence? = nil) {
        guard !requested.applyDockVisibility() else { return }

        let restored = rollback ?? requested.matchingActualPolicy(NSApp.activationPolicy())
        presence = restored
        presenceError = """
        macOS couldn’t switch HackerBuddy to “\(requested.label)”. The setting was restored to \
        “\(restored.label)”. Try again after closing any system dialogs or restarting HackerBuddy.
        """
    }

    /// Routes every SwiftUI `Link` / `openURL` through the browser preferences (#63), so web
    /// links honour the chosen browser and background-open setting. Deep links use their own
    /// routing and are unaffected.
    private var browserOpenURLAction: OpenURLAction {
        OpenURLAction { url in
            BrowserSettings.open(url)
            return .handled
        }
    }
}

/// Stable identifiers for the app's windows.
enum WindowID {
    static let main = "main"
    /// The standalone item-detail window (#49).
    static let detail = "detail"
    /// The account activity (audit log) window (#115).
    static let activity = "activity"
    /// The MCP tool-call activity log window, opened from Settings ▸ MCP.
    static let mcpActivity = "mcp-activity"
}
