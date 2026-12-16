//
//  SettingsView+Browser.swift
//  hackerbuddy-macos
//

import AppKit
import SwiftUI

/// The Browser settings tab (#63), split out so `SettingsView.swift` stays under the
/// file-length limit. Chooses which browser HackerBuddy's web links open in, and whether they
/// open in the background.
extension SettingsView {
    var browserTab: some View {
        Form {
            Section {
                Picker("Open links in", selection: $defaultBrowserID) {
                    Text(systemDefaultLabel).tag("")
                    Divider()
                    ForEach(installedBrowsers) { browser in
                        Text(browser.name).tag(browser.bundleID)
                    }
                }

                Toggle("Open links in the background", isOn: $openLinksInBackground)
            } header: {
                Text("Links")
            } footer: {
                Text("HackerRank web links (reports, the site) open in this browser. " +
                    "“In the background” opens them without bringing the browser to the front.")
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshInstalledBrowsers() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshInstalledBrowsers()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
        ) { _ in
            refreshInstalledBrowsers()
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        ) { _ in
            refreshInstalledBrowsers()
        }
    }

    private func refreshInstalledBrowsers() {
        BrowserSettings.invalidateInstalledBrowsers()
        installedBrowsers = BrowserSettings.installedBrowsers()
        let validatedID = BrowserSettings.validatedBrowserBundleID() ?? ""
        if defaultBrowserID != validatedID {
            defaultBrowserID = validatedID
        }
    }

    /// The first picker row: "System Default (Safari)" when the default resolves, else just
    /// "System Default".
    private var systemDefaultLabel: String {
        if let name = BrowserSettings.systemDefaultBrowserName() {
            "System Default (\(name))"
        } else {
            "System Default"
        }
    }
}
