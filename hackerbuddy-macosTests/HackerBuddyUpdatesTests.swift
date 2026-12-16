//
//  HackerBuddyUpdatesTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

/// Coverage for the Sparkle feed gate (#11): the updater (and its menu item) only activates
/// when a non-empty appcast feed URL is configured.
@MainActor
struct HackerBuddyUpdatesTests {
    @Test func `a configured feed url enables updates`() {
        #expect(HackerBuddyUpdates.feedConfigured("https://example.com/appcast.xml"))
    }

    @Test func `a missing or blank feed url keeps updates off`() {
        #expect(!HackerBuddyUpdates.feedConfigured(nil))
        #expect(!HackerBuddyUpdates.feedConfigured(""))
        #expect(!HackerBuddyUpdates.feedConfigured("   "))
        #expect(!HackerBuddyUpdates.feedConfigured("\n\r\n"))
        #expect(!HackerBuddyUpdates.feedConfigured(42))
    }

    @Test func `only a valid HTTPS feed with a host enables updates`() {
        #expect(HackerBuddyUpdates.feedConfigured("  HTTPS://updates.example.com/appcast.xml\n"))
        #expect(!HackerBuddyUpdates.feedConfigured("http://example.com/appcast.xml"))
        #expect(!HackerBuddyUpdates.feedConfigured("file:///tmp/appcast.xml"))
        #expect(!HackerBuddyUpdates.feedConfigured("/relative/appcast.xml"))
        #expect(!HackerBuddyUpdates.feedConfigured("https:///appcast.xml"))
        #expect(!HackerBuddyUpdates.feedConfigured("not a url"))
    }

    @Test func `only a base64 encoded Ed25519 public key enables update verification`() {
        let validKey = Data(repeating: 0xA5, count: 32).base64EncodedString()

        #expect(HackerBuddyUpdates.signingKeyConfigured(" \n\(validKey)\n"))
        #expect(!HackerBuddyUpdates.signingKeyConfigured(nil))
        #expect(!HackerBuddyUpdates.signingKeyConfigured(""))
        #expect(!HackerBuddyUpdates.signingKeyConfigured("not-base64"))
        #expect(!HackerBuddyUpdates.signingKeyConfigured(Data(repeating: 1, count: 31).base64EncodedString()))
        #expect(!HackerBuddyUpdates.signingKeyConfigured(42))
    }
}
