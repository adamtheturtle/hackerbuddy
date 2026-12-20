//
//  NoAccountView.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import SwiftUI

/// Guides new users to account setup and existing users to account selection.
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
            } actions: {
                AccountSettingsButton(title: "Add Account…")
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)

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
