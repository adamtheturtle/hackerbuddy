//
//  SyntaxHighlightingTests.swift
//  hackerbuddy-macosTests
//

import BuddyDesignSystem
import Foundation
@testable import hackerbuddy_macos
import Testing

struct SyntaxHighlightingTests {
    /// The lexer must never alter the source: concatenating every span reproduces the input.
    @Test func `language detection maps common hints`() {
        #expect(CodeLanguage.detect(hint: "py") == .python)
        #expect(CodeLanguage.detect(hint: "JavaScript") == .javascript)
        #expect(CodeLanguage.detect(hint: "c++") == .cFamily)
        #expect(CodeLanguage.detect(hint: "golang") == .golang)
        #expect(CodeLanguage.detect(hint: "mysql") == .sql)
        #expect(CodeLanguage.detect(hint: "ts") == .typescript)
        #expect(CodeLanguage.detect(hint: "c#") == .csharp)
        #expect(CodeLanguage.detect(hint: nil) == .plain)
        #expect(CodeLanguage.detect(hint: "brainfuck") == .plain)
    }

    @Test func `keywords strings comments and exponents keep distinct runs`() async {
        let swift = "let before = 6.02e-23 /* outer /* inner */ return \"text\" */ let after = \"return now\""
        let result = await SyntaxHighlighter.highlight(swift, language: "swift", dark: false)
        let runs = result.runs.map { String(result.characters[$0.range]) }
        #expect(runs.filter { $0 == "let" }.count == 2)
        #expect(runs.contains("6.02e-23"))
        #expect(runs.contains("/* outer /* inner */ return \"text\" */"))
        #expect(runs.contains("\"return now\""))
    }

    @Test func `SQL highlighting recognizes mixed case`() async {
        let result = await SyntaxHighlighter.highlight("select a From b", language: "mysql", dark: false)
        let runs = result.runs.map { String(result.characters[$0.range]) }
        #expect(runs.contains("select"))
        #expect(runs.contains("From"))
    }

    @Test func `templates and escaped strings preserve the complete source`() async {
        let samples = [
            "swift": "let x = ##\"a quote \\\" and // text\"##\r\nlet value = \"\"\"first\nreturn // text\nlast\"\"\"",
            "py3": "def f():\n    return \"\"\"first\nreturn # text\nlast\"\"\"",
            "node.js": "const s = `first\n${value ? `nested ${other}` : \"// text\"}\nreturn /* text */`",
            "c#": #"var s = $@"{item} // text"; var t = @"quote "" and /* text */";"#,
            "c++": "int x; /* a\nb */ y",
            "ts": "const x: string = '👋 <>&';",
            "golang": "func main() { println(123) }"
        ]
        for (language, code) in samples {
            let result = await SyntaxHighlighter.highlight(code, language: language, dark: true)
            #expect(String(result.characters).utf8.elementsEqual(code.utf8))
            #expect(result.runs.count > 1, "Missing highlighting for \(language)")
        }
    }

    @Test func `plain blocks preserve source and use no styling`() async {
        let source = "x < y && y > z"
        let result = await SyntaxHighlighter.highlight(source, language: nil, dark: true)
        #expect(result == AttributedString(source))
    }
}
