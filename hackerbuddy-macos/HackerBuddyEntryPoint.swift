//
//  HackerBuddyEntryPoint.swift
//  hackerbuddy-macos
//

import MCPKit
import SwiftUI

/// The process entry point (#9).
///
/// Launched with `--mcp`, the app binary serves the HackerBuddy MCP tool catalogue over a stdio
/// transport, so an MCP client (Claude Desktop, etc.) can spawn this same binary as a server
/// with keychain-loaded credentials — no separate executable target needed. Otherwise it
/// launches the normal SwiftUI GUI via `HackerBuddyApp.main()`. The stdio bootstrap (flag detection,
/// enabled gate, async-to-sync bridge) is MCPKit's shared `runOverStdioUntilExit` (#647).
@main
enum HackerBuddyEntryPoint {
    static func main() {
        if StdioBootstrap.wantsStdioMCP() {
            // Read the MainActor-isolated settings here (main runs on the MainActor) and capture
            // them, since MCPKit's gate closure is `@Sendable`/nonisolated.
            let enabled = MCPServerSettings.isEnabled()
            let provider = HackerBuddyToolProvider(allowWrites: MCPServerSettings.allowsWrites())
            StdioBootstrap.runOverStdioUntilExit(
                name: "HackerBuddy",
                isEnabled: { enabled },
                disabledMessage:
                "HackerBuddy MCP server is disabled. Enable it in HackerBuddy ▸ Settings ▸ MCP, then retry.",
                register: { server in await provider.registerTools(on: server) }
            )
        } else {
            HackerBuddyApp.main()
        }
    }
}
