//
//  HandoffTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

struct HandoffTests {
    private let base = URL(string: "https://www.hackerrank.com") ?? URL(fileURLWithPath: "/")
    private let accountID = "00000000-0000-0000-0000-0000000000AA"

    @Test func `web url uses the x-collection-id shape`() {
        let url = HackerBuddyUserActivity.webURL(base: base, collection: .interviews, itemID: "i1")
        #expect(url?.absoluteString == "https://www.hackerrank.com/x/interviews/i1")
    }

    @Test func `web url honours a regional base host`() {
        let regional = URL(string: "https://example.hackerrank.com") ?? base
        let url = HackerBuddyUserActivity.webURL(base: regional, collection: .tests, itemID: "t9")
        #expect(url?.absoluteString == "https://example.hackerrank.com/x/tests/t9")
    }

    @Test func `web url encodes an item id as one path component`() {
        let url = HackerBuddyUserActivity.webURL(
            base: base,
            collection: .questions,
            itemID: "folder/id?draft#part%done"
        )

        #expect(
            url?.absoluteString
                == "https://www.hackerrank.com/x/questions/folder%2Fid%3Fdraft%23part%25done"
        )
        // macOS 15 decodes %2F before splitting URL.pathComponents.
        // Split the wire path first to check what a recipient actually receives.
        let segments = url?.path(percentEncoded: true).split(separator: "/")
        #expect(segments?.map { String($0).removingPercentEncoding } == ["x", "questions", "folder/id?draft#part%done"])
        #expect(url?.query == nil)
        #expect(url?.fragment == nil)
    }

    @Test func `configure marks the activity eligible and carries the routing info`() {
        let activity = NSUserActivity(activityType: HackerBuddyUserActivity.activityType)
        let webURL = HackerBuddyUserActivity.webURL(base: base, collection: .tests, itemID: "t1")
        HackerBuddyUserActivity.configure(
            activity,
            ref: .init(collection: .tests, accountID: "acc", itemID: "t1"),
            title: "Backend Screen",
            webURL: webURL
        )

        #expect(activity.title == "Backend Screen")
        #expect(activity.isEligibleForHandoff)
        #expect(activity.isEligibleForSearch)
        #expect(activity.webpageURL == webURL)
        #expect(activity.userInfo?[HackerBuddyUserActivity.Key.collection] as? String == "tests")
        #expect(activity.userInfo?[HackerBuddyUserActivity.Key.accountID] as? String == "acc")
        #expect(activity.userInfo?[HackerBuddyUserActivity.Key.itemID] as? String == "t1")
    }

    @Test func `target round-trips through the userInfo a configure writes`() {
        let activity = NSUserActivity(activityType: HackerBuddyUserActivity.activityType)
        HackerBuddyUserActivity.configure(
            activity,
            ref: .init(collection: .questions, accountID: accountID, itemID: "q7"),
            title: "Two Sum",
            webURL: nil
        )

        let target = HackerBuddyUserActivity.target(userInfo: activity.userInfo)
        #expect(target?.collection == .questions)
        #expect(target?.accountID == accountID)
        #expect(target?.itemID == "q7")
    }

    @Test func `configure does not advertise an untrusted browser fallback`() {
        let activity = NSUserActivity(activityType: HackerBuddyUserActivity.activityType)
        let foreignURL = URL(string: "https://attacker.example/interview/i1")

        HackerBuddyUserActivity.configure(
            activity,
            ref: .init(collection: .interviews, accountID: accountID, itemID: "i1"),
            title: "Interview",
            webURL: foreignURL
        )

        #expect(activity.webpageURL == nil)
    }

    @Test func `target requires a bounded UUID account and control-free item id`() {
        func info(accountID: String, itemID: String) -> [AnyHashable: Any] {
            [
                HackerBuddyUserActivity.Key.collection: "tests",
                HackerBuddyUserActivity.Key.accountID: accountID,
                HackerBuddyUserActivity.Key.itemID: itemID
            ]
        }

        let oversizedAccountID = String(repeating: "a", count: 10000)
        #expect(HackerBuddyUserActivity.target(userInfo: info(accountID: accountID, itemID: "t1")) != nil)
        #expect(HackerBuddyUserActivity.target(userInfo: info(accountID: "not-a-uuid", itemID: "t1")) == nil)
        #expect(HackerBuddyUserActivity.target(userInfo: info(accountID: oversizedAccountID, itemID: "t1")) == nil)
        #expect(HackerBuddyUserActivity.target(userInfo: info(accountID: accountID, itemID: "t1\npoison")) == nil)
        #expect(
            HackerBuddyUserActivity.target(
                userInfo: info(
                    accountID: accountID,
                    itemID: String(repeating: "x", count: HackerBuddyUserActivity.maxItemIDLength + 1)
                )
            ) == nil
        )
    }

    @Test func `configured target rejects an account absent from this device`() {
        let knownID = UUID(uuidString: accountID) ?? UUID()
        let account = Account(label: "Known", token: "token", id: knownID)
        let info: [AnyHashable: Any] = [
            HackerBuddyUserActivity.Key.collection: "tests",
            HackerBuddyUserActivity.Key.accountID: accountID,
            HackerBuddyUserActivity.Key.itemID: "t1"
        ]

        #expect(HackerBuddyUserActivity.configuredTarget(userInfo: info, accounts: [account]) != nil)
        #expect(HackerBuddyUserActivity.configuredTarget(userInfo: info, accounts: []) == nil)
    }

    @Test func `target rejects a missing, foreign, or empty activity`() {
        #expect(HackerBuddyUserActivity.target(userInfo: nil) == nil)
        #expect(HackerBuddyUserActivity.target(userInfo: ["unrelated": "value"]) == nil)
        #expect(HackerBuddyUserActivity.target(userInfo: [
            HackerBuddyUserActivity.Key.collection: "tests",
            HackerBuddyUserActivity.Key.accountID: "",
            HackerBuddyUserActivity.Key.itemID: "t1"
        ]) == nil)
        #expect(HackerBuddyUserActivity.target(userInfo: [
            HackerBuddyUserActivity.Key.collection: "not-a-collection",
            HackerBuddyUserActivity.Key.accountID: "acc",
            HackerBuddyUserActivity.Key.itemID: "t1"
        ]) == nil)
    }

    @Test func `browser fallback accepts only HTTP HackerRank origins`() {
        let trustedHTTPS = URL(string: "https://www.hackerrank.com/x/tests/t1") ?? base
        let trustedHTTP = URL(string: "http://eu.hackerrank.com/x/tests/t1") ?? base
        let localFile = URL(string: "file:///tmp/item") ?? base
        let customScheme = URL(string: "hackerbuddy://tests/t1") ?? base
        let deceptiveHost = URL(string: "https://hackerrank.com.evil.example/x") ?? base
        let foreignHost = URL(string: "https://example.com/x/tests/t1") ?? base
        let credentials = URL(string: "https://user:secret@hackerrank.com/x/tests/t1") ?? base

        #expect(HackerBuddyUserActivity.isTrustedFallbackURL(trustedHTTPS))
        #expect(HackerBuddyUserActivity.isTrustedFallbackURL(trustedHTTP))
        #expect(!HackerBuddyUserActivity.isTrustedFallbackURL(localFile))
        #expect(!HackerBuddyUserActivity.isTrustedFallbackURL(customScheme))
        #expect(!HackerBuddyUserActivity.isTrustedFallbackURL(deceptiveHost))
        #expect(!HackerBuddyUserActivity.isTrustedFallbackURL(foreignHost))
        #expect(!HackerBuddyUserActivity.isTrustedFallbackURL(credentials))
    }
}
