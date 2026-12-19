//
//  NoAccountView.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import SwiftUI

/// Shown when a section needs an account but none is configured. On first run (no accounts
/// at all) it's a small onboarding surface explaining what HackerBuddy needs, with a one-click
/// demo so the app can be explored before connecting a real token.
struct NoAccountView: View {
    @Environment(AccountStore.self) private var store
    @State private var recovery = AccountDataRecovery.shared

    var body: some View {
        if let issue = recovery.issue {
            ContentUnavailableView {
                Label("Saved Accounts Need Recovery", systemImage: "key.viewfinder")
            } description: {
                if issue.replacementAllowed {
                    Text("HackerBuddy couldn't read the saved account data. The original Keychain " +
                        "payload has been backed up, so you can safely add accounts again. " +
                        "The saved tokens have not been discarded.")
                } else {
                    Text("HackerBuddy couldn't read the saved account data or create a Keychain " +
                        "backup. Account changes are blocked to protect the original payload.")
                }
            } actions: {
                AccountSettingsButton(title: "Open Account Settings")
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        } else if store.accounts.isEmpty {
            ContentUnavailableView {
                Label("Welcome to HackerBuddy", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text("Connect with a HackerRank for Work token or explore the demo.")
            } actions: {
                AccountSettingsButton(title: "Add Account…")
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)

                Button("Add Demo Account") { store.add(.demo) }

                GetTokenLink()
            }
        } else {
            ContentUnavailableView {
                Label("No account selected", systemImage: "person.crop.circle.badge.questionmark")
            } description: {
                Text("Choose one of your saved accounts in Settings.")
            } actions: {
                AccountSettingsButton(title: "Open Settings")
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct AccountSettingsButton: View {
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsTab.defaultsKey) private var selectedTab: SettingsTab = .general
    let title: LocalizedStringKey

    var body: some View {
        Button(title) {
            selectedTab = .accounts
            openSettings()
        }
    }
}
