//
//  HackerBuddyToolProvider.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import Foundation
import HackerRankKit
import HackerRankMCP
import MCP
import MCPKit

/// Adapts Keychain accounts and activity reporting to the shared HackerRank MCP tools.
nonisolated struct HackerBuddyToolProvider: Sendable {
    private let provider: HackerRankToolProvider

    init(
        allowWrites: Bool = false,
        makeStore: @escaping @Sendable @MainActor () -> AccountStore = { AccountStore.hackerBuddy() }
    ) {
        provider = HackerRankToolProvider(
            allowWrites: allowWrites,
            writeDisabledMessage: "Write tools are off. Turn on “Allow the MCP server to make changes” in " +
                "HackerBuddy ▸ Settings ▸ MCP, then restart your assistant.",
            context: {
                let store = makeStore()
                return HackerRankMCPContext(
                    accounts: store.accounts.map { account in
                        HackerRankMCPAccount(id: account.id, name: account.label, token: account.token,
                                             baseURL: account.baseURL,
                                             scimToken: account.scimToken ?? (account.isMock ? "demo-scim" : nil))
                    }, currentAccountID: store.currentAccount?.id, isMergedView: store.isMergedView
                )
            },
            makeClient: { snapshot in
                await MainActor.run {
                    let account = Account(label: snapshot.name, token: snapshot.token,
                                          baseURLOverride: snapshot.baseURL.absoluteString,
                                          scimToken: snapshot.scimToken, id: snapshot.id)
                    return HackerRankClient(account: account)
                }
            }
        )
    }

    func registerTools(on server: Server) async {
        for tool in provider.tools {
            await server.addTool(tool) { arguments, _ in
                await callTool(tool.name, arguments: arguments)
            }
        }
    }

    func callTool(_ name: String, arguments: [String: Value]?) async -> CallTool.Result {
        let startedAt = Date()
        let account = stringArgument(arguments, "account")
        let invalidAccount = arguments?["account"] != nil && account == nil
        let resolved = name == "list_accounts" || invalidAccount ? nil : await provider.resolveAccount(account)?.name
        let result = await provider.callTool(name, arguments: arguments)
        MCPActivityLog.record(tool: name, detail: Self.callDetail(tool: name, arguments: arguments),
                              outcome: result.isError ? .failed : .succeeded,
                              durationMilliseconds: max(0, Int(Date().timeIntervalSince(startedAt) * 1000)),
                              account: resolved)
        return result
    }

    /// A short, human-readable summary of a tool call's arguments, for the activity log (#52).
    static func callDetail(tool: String, arguments: [String: Value]?) -> String {
        let readFields = ["account", "test_id", "candidate_id", "query"]
        let keys = writeAuditFields[tool] ?? readFields
        let parts = keys.compactMap { key -> String? in
            guard let argument = arguments?[key] else { return nil }

            let value: String
            switch argument {
            case let .string(text):
                if key == "query" {
                    value = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "[redacted]"
                } else {
                    value = key.contains("email") ? redactedEmail(text) : text
                }

            case let .int(number):
                value = String(number)

            default:
                return nil
            }
            guard !value.isEmpty else { return nil }

            return "\(key): \(MCPActivityLog.normalizedSummary(value, maxCharacters: 160))"
        }
        return parts.joined(separator: ", ")
    }

    private static let writeAuditFields: [String: [String]] = [
        "create_test": ["account", "name"],
        "update_test": ["account", "test_id", "name"],
        "archive_test": ["account", "test_id"],
        "delete_test": ["account", "test_id"],
        "invite_candidate": ["account", "test_id", "email"],
        "update_candidate": ["account", "test_id", "candidate_id"],
        "cancel_candidate_invite": ["account", "test_id", "candidate_id"],
        "delete_candidate_report": ["account", "test_id", "candidate_id"],
        "create_user": ["account", "email", "team_id"],
        "update_user": ["account", "user_id"],
        "lock_user": ["account", "user_id"],
        "create_question": ["account", "name", "type"],
        "update_question": ["account", "question_id", "name"],
        "delete_question": ["account", "question_id"],
        "delete_testcase": ["account", "question_id", "testcase_id"],
        "delete_all_testcases": ["account", "question_id"],
        "create_team": ["account", "name"],
        "update_team": ["account", "team_id", "name"],
        "delete_team": ["account", "team_id"],
        "add_team_member": ["account", "team_id", "email"],
        "add_team_member_by_user_id": ["account", "team_id", "user_id"],
        "remove_team_member": ["account", "team_id", "user_id"],
        "create_pad": ["account", "title"],
        "schedule_interview": ["account", "title", "candidate_email"],
        "delete_interview": ["account", "interview_id"],
        "create_interview_template": ["account", "name"],
        "update_interview_template": ["account", "template_id", "name"],
        "delete_interview_template": ["account", "template_id"],
        "create_ats_codepair_invite": ["account", "candidate_id", "requisition_id", "title"],
        "create_ats_codescreen_invite": ["account", "test_id", "candidate_id", "requisition_id", "email"]
    ]

    private static func redactedEmail(_ value: String) -> String {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, let first = parts[0].first, !parts[1].isEmpty else {
            return "[redacted email]"
        }

        return "\(first)***@\(parts[1])"
    }
}
