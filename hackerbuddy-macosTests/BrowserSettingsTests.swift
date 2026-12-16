//
//  BrowserSettingsTests.swift
//  hackerbuddy-macosTests
//

import AppKit
@testable import hackerbuddy_macos
import Testing

/// Coverage for the link-opening preferences (#63). Only the read-only LaunchServices queries
/// are exercised — `open(_:)` is a side effect (it would launch a browser) and isn't called.
@MainActor
struct BrowserSettingsTests {
    @Test func `remote web URLs reject local and custom schemes`() {
        #expect(URL.remoteWebURL(from: "https://example.com/report")?.absoluteString == "https://example.com/report")
        #expect(URL.remoteWebURL(from: "HTTP://example.com/report") != nil)
        #expect(URL.remoteWebURL(from: "file:///etc/passwd") == nil)
        #expect(URL.remoteWebURL(from: "hackerbuddy://tests/123") == nil)
        #expect(URL.remoteWebURL(from: "javascript:alert(1)") == nil)
        #expect(URL.remoteWebURL(from: "https:///missing-host") == nil)
    }

    @Test func `at least one browser is installed and resolves a bundle id`() {
        let browsers = BrowserSettings.installedBrowsers()
        // Every macOS has Safari registered for http(s).
        #expect(!browsers.isEmpty)
        #expect(browsers.allSatisfy { !$0.bundleID.isEmpty && !$0.name.isEmpty })
    }

    @Test func `the browser list is de-duplicated by bundle id`() {
        let ids = BrowserSettings.installedBrowsers().map(\.bundleID)
        #expect(Set(ids).count == ids.count)
    }

    @Test func `the system default browser name resolves`() {
        #expect(BrowserSettings.systemDefaultBrowserName() != nil)
    }

    @Test func `web URLs are openable`() throws {
        #expect(try BrowserSettings.isOpenableWebURL(#require(URL(string: "https://www.hackerrank.com/work/tests"))))
        #expect(try BrowserSettings.isOpenableWebURL(#require(URL(string: "http://localhost:8080/report"))))
    }

    @Test func `non-web URLs are refused`() throws {
        #expect(try !BrowserSettings.isOpenableWebURL(#require(URL(string: "file:///etc/passwd"))))
        #expect(try !BrowserSettings.isOpenableWebURL(#require(URL(string: "hackerbuddy://tests/123"))))
        #expect(try !BrowserSettings.isOpenableWebURL(#require(URL(string: "ftp://example.com/report"))))
        #expect(try !BrowserSettings.isOpenableWebURL(#require(URL(string: "mailto:feedback@example.com"))))
    }

    @Test func `hostless web URLs are refused`() throws {
        #expect(try !BrowserSettings.isOpenableWebURL(#require(URL(string: "https:///report"))))
    }

    @Test func `a removed browser preference is cleared`() throws {
        let suite = "browser-settings.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("com.example.browser-that-is-not-installed", forKey: BrowserSettings.defaultBrowserKey)

        BrowserSettings.invalidateInstalledBrowsers()
        #expect(BrowserSettings.validatedBrowserBundleID(defaults: defaults) == nil)
        #expect(defaults.string(forKey: BrowserSettings.defaultBrowserKey) == nil)
    }
}
