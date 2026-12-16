//
//  SpotlightKeywordSourceTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import HackerRankKit
import Testing

@MainActor
struct SpotlightKeywordSourceTests {
    @Test func `base reindex retires only overwritten keyword completions`() {
        let remaining = SpotlightEnrichmentCompletion.remaining(
            afterReindexing: ["tests|a|1", "questions|a|2"],
            completed: ["tests|a|1", "interviews|b|3"]
        )

        #expect(remaining == ["interviews|b|3"])
    }

    @Test func `account invalidation retires only its captured enrichment generation`() {
        var generations = SpotlightEnrichmentGeneration()
        let first = generations.token(for: "account-a")
        let other = generations.token(for: "account-b")

        generations.invalidate(accountID: "account-a")

        #expect(!generations.isCurrent(first, for: "account-a"))
        #expect(generations.isCurrent(other, for: "account-b"))
        #expect(generations.isCurrent(generations.token(for: "account-a"), for: "account-a"))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    @Test func `a question brief excludes private problem text`() throws {
        let question = try decode(Question.self, #"""
        {"id":"q1","type":"code","name":"Two Sum","tags":["arrays","hashing"],
         "skills":["Problem Solving"],"languages":["python","cpp"],
         "problem_statement":"Given an array, return indices of the two numbers that add up to a target."}
        """#)

        let source = try #require(SpotlightKeywordSource.text(for: question))
        #expect(source.contains("Title: Two Sum"))
        #expect(source.contains("Tags: arrays, hashing"))
        #expect(source.contains("Skills: Problem Solving"))
        #expect(source.contains("Languages: python, cpp"))
        #expect(!source.contains("add up to a target"))
    }

    @Test func `a question with only a title yields no brief`() throws {
        let question = try decode(Question.self, #"""
        {"id":"q2","type":"code","name":"Mystery"}
        """#)

        #expect(SpotlightKeywordSource.text(for: question) == nil)
    }

    @Test func `a brief contains only normalized visible metadata text`() throws {
        let question = try decode(Question.self, #"""
        {"id":"q3","type":"code","name":"<b>Two&nbsp; Sum</b>",
         "tags":["<i>arrays</i>","<script>ignore me</script>"],
         "skills":["Problem\n   Solving"]}
        """#)

        let source = try #require(SpotlightKeywordSource.text(for: question))
        #expect(source.contains("Title: Two Sum"))
        #expect(source.contains("Tags: arrays"))
        #expect(source.contains("Skills: Problem Solving"))
        #expect(!source.contains("<"))
        #expect(!source.contains("ignore me"))
    }

    @Test func `a test brief excludes private instructions`() throws {
        let test = try decode(HackerRankKit.Test.self, #"""
        {"id":"t1","name":"Backend Screen","tags":["sql","api"],"languages":["go"],
         "instructions":"Complete   all\n\nquestions   within the time limit."}
        """#)

        let source = try #require(SpotlightKeywordSource.text(for: test))
        #expect(source.contains("Name: Backend Screen"))
        #expect(source.contains("Tags: sql, api"))
        #expect(source.contains("Languages: go"))
        #expect(!source.contains("Complete all questions"))
    }

    @Test func `a test with only a name yields no brief`() throws {
        let test = try decode(HackerRankKit.Test.self, #"""
        {"id":"t2","name":"Untitled"}
        """#)

        #expect(SpotlightKeywordSource.text(for: test) == nil)
    }

    @Test func `interview notes never produce a keyword brief`() throws {
        let withNotes = try decode(Interview.self, #"""
        {"id":"i1","status":"active","url":"https://x","title":"Systems Round",
         "notes":"Assess distributed systems and caching."}
        """#)
        #expect(SpotlightKeywordSource.text(for: withNotes) == nil)

        let titleOnly = try decode(Interview.self, #"""
        {"id":"i2","status":"active","url":"https://x","title":"Quick Chat"}
        """#)
        #expect(SpotlightKeywordSource.text(for: titleOnly) == nil)
    }

    @Test func `enrichment retries use bounded exponential backoff`() {
        let now = Date(timeIntervalSince1970: 1000)
        let first = SpotlightEnrichmentRetry.nextEligibleDate(after: 1, now: now)
        let second = SpotlightEnrichmentRetry.nextEligibleDate(after: 2, now: now)

        #expect(first == now.addingTimeInterval(30))
        #expect(second == now.addingTimeInterval(60))
        #expect(!SpotlightEnrichmentRetry.canAttempt(attempts: 1, nextEligibleDate: first, now: now))
        #expect(SpotlightEnrichmentRetry.canAttempt(attempts: 1, nextEligibleDate: first, now: first))
        #expect(!SpotlightEnrichmentRetry.canAttempt(attempts: 3, nextEligibleDate: now, now: now))
    }
}
