//
//  MCPActivityLog.swift
//  hackerbuddy-macos
//

import ActivityHistory
import Foundation

/// One recorded MCP tool call (#52).
nonisolated struct MCPActivityEntry: Codable, Identifiable, Hashable {
    enum Outcome: String, Codable, Hashable {
        case succeeded
        case failed
    }

    let eventID: UUID
    let timestamp: String
    let tool: String
    let detail: String
    let outcome: Outcome?
    let durationMilliseconds: Int?
    let account: String?

    var id: UUID {
        eventID
    }

    init(
        timestamp: String,
        tool: String,
        detail: String,
        outcome: Outcome? = nil,
        durationMilliseconds: Int? = nil,
        account: String? = nil,
        eventID: UUID = UUID()
    ) {
        self.eventID = eventID
        self.timestamp = timestamp
        self.tool = tool
        self.detail = detail
        self.outcome = outcome
        self.durationMilliseconds = durationMilliseconds
        self.account = account
    }

    private enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case timestamp
        case tool
        case detail
        case outcome
        case durationMilliseconds = "duration_ms"
        case account
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        eventID = try container.decodeIfPresent(UUID.self, forKey: .eventID) ?? UUID()
        timestamp = try container.decode(String.self, forKey: .timestamp)
        tool = try container.decode(String.self, forKey: .tool)
        detail = try container.decode(String.self, forKey: .detail)
        outcome = try container.decodeIfPresent(Outcome.self, forKey: .outcome)
        durationMilliseconds = try container.decodeIfPresent(Int.self, forKey: .durationMilliseconds)
        account = try container.decodeIfPresent(String.self, forKey: .account)
    }

    /// Removes query text written by older app versions while retaining other audit fields.
    func redactingSensitiveDetail() -> Self {
        guard tool.hasPrefix("search_") else { return self }

        let fields = detail.split(separator: ",", omittingEmptySubsequences: false).map { field in
            let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("query:")
                ? "query: [redacted]"
                : trimmed
        }
        return Self(
            timestamp: timestamp,
            tool: tool,
            detail: fields.joined(separator: ", "),
            outcome: outcome,
            durationMilliseconds: durationMilliseconds,
            account: account,
            eventID: eventID
        )
    }
}

/// The GUI and the headless MCP process share a bounded history of tool calls.
nonisolated enum MCPActivityLog {
    /// Keep the on-disk log bounded so it can't grow without limit.
    static let maxEntries = 200
    static let maxEncodedEntryBytes = 4096
    private static let maxToolCharacters = 128
    private static let maxDetailCharacters = 512

    /// The log file in the app's Application Support container, shared by the GUI and the
    /// `--mcp` subprocess (same sandbox container).
    static var fileURL: URL {
        let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.adamdangoor.hackerbuddy", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("mcp-activity.jsonl")
    }

    private static func store(for url: URL) -> ActivityHistory<MCPActivityEntry> {
        ActivityHistory(url: url, limit: maxEntries) { $0.redactingSensitiveDetail() }
    }

    /// Appends a tool call to the log. Called from the `--mcp` subprocess.
    static func record(
        tool: String,
        detail: String,
        outcome: MCPActivityEntry.Outcome? = nil,
        durationMilliseconds: Int? = nil,
        account: String? = nil,
        to url: URL = fileURL
    ) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = boundedEntry(
            timestamp: stamp,
            tool: tool,
            detail: detail,
            outcome: outcome,
            durationMilliseconds: durationMilliseconds,
            account: account
        )
        try? store(for: url).append(entry)
    }

    /// Removes line-breaking/control input and caps a human-readable activity field.
    static func normalizedSummary(_ value: String, maxCharacters: Int) -> String {
        let bounded = value.prefix(maxCharacters + 1)
        let wasTruncated = bounded.count > maxCharacters
        let prefix = String(bounded.prefix(maxCharacters))
        let normalized = prefix
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init)
            .joined()
        return wasTruncated ? "\(normalized)…" : normalized
    }

    static func boundedEntry(
        timestamp: String,
        tool: String,
        detail: String,
        outcome: MCPActivityEntry.Outcome? = nil,
        durationMilliseconds: Int? = nil,
        account: String? = nil
    ) -> MCPActivityEntry {
        let eventID = UUID()
        var tool = normalizedSummary(tool, maxCharacters: maxToolCharacters)
        var detail = normalizedSummary(detail, maxCharacters: maxDetailCharacters)
        let account = account.map { normalizedSummary($0, maxCharacters: 160) }
        func makeEntry() -> MCPActivityEntry {
            MCPActivityEntry(
                timestamp: timestamp,
                tool: tool,
                detail: detail,
                outcome: outcome,
                durationMilliseconds: durationMilliseconds,
                account: account,
                eventID: eventID
            )
        }
        var entry = makeEntry()

        while encodedSize(of: entry) > maxEncodedEntryBytes, !detail.isEmpty {
            detail = String(detail.prefix(detail.count / 2))
            entry = makeEntry()
        }
        while encodedSize(of: entry) > maxEncodedEntryBytes, !tool.isEmpty {
            tool = String(tool.prefix(tool.count / 2))
            entry = makeEntry()
        }
        return entry
    }

    private static func encodedSize(of entry: MCPActivityEntry) -> Int {
        (try? JSONEncoder().encode(entry).count) ?? .max
    }

    /// The most recent entries, newest first, capped at `limit`.
    static func entries(limit: Int = maxEntries, from url: URL = fileURL) -> [MCPActivityEntry] {
        guard let snapshot = try? store(for: url).load() else { return [] }

        return Array(snapshot.entries.suffix(max(0, limit)).reversed())
    }

    static func clear(_ url: URL = fileURL) {
        try? store(for: url).clear()
    }
}
