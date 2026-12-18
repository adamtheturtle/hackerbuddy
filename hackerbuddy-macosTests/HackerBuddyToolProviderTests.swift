//
//  HackerBuddyToolProviderTests.swift
//  hackerbuddy-macosTests
//

import BuddyAppKit
import Foundation
@testable import hackerbuddy_macos
import MCP
import Testing

/// Coverage for the HackerBuddy MCP tool catalogue (#9). Uses a seeded **demo** account so the
/// tools dispatch through the in-process mock — no live credentials, deterministic results.
@MainActor
struct HackerBuddyToolProviderTests {
    private func provider() -> HackerBuddyToolProvider {
        HackerBuddyToolProvider(makeStore: {
            AccountStore.hackerBuddy(isTesting: true, seed: [Account(label: "Demo", token: Account.demoToken)])
        })
    }

    /// The first text block of a tool result.
    private func text(_ result: CallTool.Result) -> String {
        for content in result.content {
            if case let .text(value, _, _) = content {
                return value
            }
        }
        return ""
    }

    @Test func `shared tools retain the app write setting and demo backend`() async {
        let readOnly = provider()
        let refused = await readOnly.callTool("create_test", arguments: ["name": .string("Example")])
        #expect(refused.isError == true)
        #expect(text(refused).contains("Allow the MCP server to make changes"))
        let canonical = await readOnly.callTool("api_create_user", arguments: ["body": .object([:])])
        #expect(canonical.isError == true)
        let result = await readOnly.callTool("list_tests", arguments: nil)
        #expect(result.isError != true)
        #expect(text(result).contains("Backend Engineer Screen"))
    }

    @Test func `the adapter follows the current account and fails closed in merged scope`() async {
        let one = Account(label: "One", token: Account.demoToken)
        let two = Account(label: "Two", token: Account.demoToken)
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [one, two])
        let provider = HackerBuddyToolProvider(makeStore: { store })
        store.currentAccountID = two.id
        let result = await provider.callTool("list_tests", arguments: nil)
        #expect(result.isError != true)
        #expect(text(result).contains("Two"))
        store.showAllAccounts = true
        #expect(await provider.callTool("list_tests", arguments: nil).isError == true)
        let explicit = await provider.callTool("list_tests", arguments: ["account": .string(one.id.uuidString)])
        #expect(explicit.isError != true)
        #expect(text(explicit).contains("One"))
    }

    @Test func `the adapter preserves the account store fallback selection`() async {
        let account = Account(label: "Fallback", token: Account.demoToken)
        let store = AccountStore.hackerBuddy(isTesting: true, seed: [account])
        let provider = HackerBuddyToolProvider(makeStore: { store })
        for selection in [nil, UUID()] {
            store.currentAccountID = selection
            let result = await provider.callTool("list_tests", arguments: nil)
            #expect(result.isError != true)
            #expect(text(result).contains("Fallback"))
        }
        let explicit = await provider.callTool("list_tests", arguments: ["account": .string(UUID().uuidString)])
        #expect(explicit.isError == true)
    }

    @Test func `write audit summaries identify targets and redact email addresses`() {
        let detail = HackerBuddyToolProvider.callDetail(
            tool: "remove_team_member",
            arguments: [
                "account": .string("Work"),
                "team_id": .string("team-1"),
                "user_id": .string("user-2")
            ]
        )
        #expect(detail.contains("team_id: team-1"))
        #expect(detail.contains("user_id: user-2"))

        let template = HackerBuddyToolProvider.callDetail(
            tool: "update_interview_template",
            arguments: ["template_id": .int(42), "name": .string("Pairing")]
        )
        #expect(template.contains("template_id: 42"))
        #expect(template.contains("name: Pairing"))

        let invite = HackerBuddyToolProvider.callDetail(
            tool: "invite_candidate",
            arguments: [
                "test_id": .string("test-1"),
                "email": .string("candidate@example.com")
            ]
        )
        #expect(invite.contains("email: c***@example.com"))
        #expect(!invite.contains("candidate@example.com"))
    }

    @Test func `the embedded server exposes tools only`() async {
        let server = Server(name: "Test", version: "1")
        await provider().registerTools(on: server)
        #expect(await server.registeredTools.contains { $0.name == "list_accounts" })
        #expect(await server.registeredResources.isEmpty)
        #expect(await server.registeredPrompts.isEmpty)
    }
}
