//
//  MCPClientInstallTOMLTests.swift
//  hackerbuddy-macosTests
//

import Foundation
@testable import hackerbuddy_macos
import Testing

@MainActor
struct MCPClientInstallTOMLTests {
    @Test func `codex install removes the complete hackerbuddy table subtree`() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-install-toml-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.toml")
        try """
        [mcp_servers.hackerbuddy]
        command = "old"

        [mcp_servers.hackerbuddy.env]
        SECRET = "stale"

        [mcp_servers.other]
        command = "other"

        [mcp_servers.hackerbuddy.headers]
        authorization = "stale"
        """.write(to: url, atomically: true, encoding: .utf8)

        try MCPClientInstall.upsertCodexServer(
            into: url,
            client: .codex,
            command: "new",
            shouldReplace: { _ in true }
        )

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("[mcp_servers.hackerbuddy]\ncommand = \"new\""))
        #expect(text.contains("[mcp_servers.other]\ncommand = \"other\""))
        #expect(!text.contains("hackerbuddy.env"))
        #expect(!text.contains("hackerbuddy.headers"))
        #expect(!text.contains("stale"))
    }
}
