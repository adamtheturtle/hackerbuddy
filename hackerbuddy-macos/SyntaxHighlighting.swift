//
//  SyntaxHighlighting.swift
//  hackerbuddy-macos
//

import Foundation

/// Known HTML language classes and their short display labels.
/// Pass the original hint to the renderer to retain dialect information.
nonisolated enum CodeLanguage: String {
    case swift = "SWIFT"
    case python = "PYTHON"
    case javascript = "JS"
    case typescript = "TS"
    case csharp = "C#"
    case java = "JAVA"
    case cFamily = "C/C++"
    case ruby = "RUBY"
    case golang = "GO"
    case sql = "SQL"
    case plain = ""

    private static let aliases: [String: Self] = [
        "swift": .swift, "java": .java,
        "python": .python, "python3": .python, "py": .python, "py3": .python,
        "javascript": .javascript, "js": .javascript, "node": .javascript,
        "nodejs": .javascript, "node.js": .javascript, "typescript": .typescript, "ts": .typescript,
        "c": .cFamily, "cpp": .cFamily, "c++": .cFamily, "cplusplus": .cFamily,
        "objc": .cFamily, "objective-c": .cFamily, "objective_c": .cFamily,
        "csharp": .csharp, "c#": .csharp, "cs": .csharp,
        "ruby": .ruby, "rb": .ruby, "go": .golang, "golang": .golang,
        "sql": .sql, "mysql": .sql, "postgres": .sql, "postgresql": .sql, "tsql": .sql, "plsql": .sql
    ]

    static func detect(hint: String?) -> Self {
        guard let hint else { return .plain }

        return aliases[hint.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)] ?? .plain
    }
}
