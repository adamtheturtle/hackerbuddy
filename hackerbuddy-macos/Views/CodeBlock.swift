//
//  CodeBlock.swift
//  hackerbuddy-macos
//

import BuddyDesignSystem
import Foundation
import LRUCache
import SwiftUI

private struct SyntaxHighlightKey: Equatable {
    let code: String
    let languageHint: String?
    let dark: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.dark == rhs.dark && lhs.languageHint == rhs.languageHint && lhs.code.utf8.elementsEqual(rhs.code.utf8)
    }
}

struct CodeBlock: View {
    let code: String
    let languageHint: String?
    @Environment(\.colorScheme) private var colorScheme
    @State private var highlightedKey: SyntaxHighlightKey?
    @State private var highlightedCode: AttributedString?

    private var key: SyntaxHighlightKey {
        SyntaxHighlightKey(code: code, languageHint: languageHint, dark: colorScheme == .dark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = languageLabel {
                HStack {
                    Spacer()
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                Group {
                    if highlightedKey == key, let highlightedCode {
                        Text(highlightedCode)
                    } else {
                        Text(code)
                    }
                }
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityHint("Scroll horizontally to read overflowing code.")
        }
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .task(id: key) {
            let request = key
            let result = await SyntaxHighlighter.highlight(code, language: languageHint, dark: request.dark)
            guard !Task.isCancelled else { return }

            highlightedCode = result
            highlightedKey = request
        }
    }

    /// A short uppercased language tag shown in the corner, or `nil` for unrecognised code.
    private var languageLabel: String? {
        let language = CodeLanguage.detect(hint: languageHint)
        return language == .plain ? nil : language.rawValue
    }
}

/// Renders an HTML problem statement or instructions, syntax-highlighting any `<pre>` code
/// blocks while keeping the surrounding prose on the existing `HTMLText` path (#94/#35). Drop-in
/// replacement for `HTMLText` for the rich text fields.
struct HighlightedHTMLText: View {
    private static let cache = LRUCache<String, [HTMLCodeBlocks.Segment]>(countLimit: 80)
    let html: String
    var showsPlaceholder = true
    @State private var segmentedHTML: String?
    @State private var segments: [HTMLCodeBlocks.Segment]?

    private var displayedSegments: [HTMLCodeBlocks.Segment]? {
        if segmentedHTML == html, let segments {
            return segments
        }
        return Self.cache.value(forKey: html)
    }

    var body: some View {
        Group {
            if let displayedSegments {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(displayedSegments.enumerated()), id: \.offset) { _, segment in
                        switch segment {
                        case let .prose(prose):
                            HTMLFragmentText(html: prose, showsPlaceholder: false)
                        case let .code(hint, code):
                            CodeBlock(code: code, languageHint: hint)
                        }
                    }
                }
            } else if showsPlaceholder, !html.isEmpty {
                Text("Loading…")
                    .foregroundStyle(.secondary)
            } else {
                // A real (zero-size) view, not EmptyView, so `.task` below always fires.
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task(id: html) { await prepareSegments() }
    }

    @MainActor
    private func prepareSegments() async {
        if let cached = Self.cache.value(forKey: html) {
            segmentedHTML = html
            segments = cached
            return
        }

        segmentedHTML = nil
        segments = nil
        await Task.yield()
        guard !Task.isCancelled else { return }

        let prepared = await Task.detached(priority: .userInitiated) {
            HTMLCodeBlocks.segments(html)
        }.value
        guard !Task.isCancelled else { return }

        Self.cache.setValue(prepared, forKey: html)
        segmentedHTML = html
        segments = prepared
    }
}

#Preview("Highlighted statement") {
    Form {
        Section("Problem statement") {
            HighlightedHTMLText(html: #"""
            <p>Write a function that returns the <b>sum</b> of a list.</p>
            <pre><code class="language-python">def total(values):
                # add them up
                result = 0
                for v in values:
                    result += v
                return result  # done
            </code></pre>
            <p>Constraints: <code>1 &lt;= n &lt;= 100</code>.</p>
            """#)
        }
    }
    .formStyle(.grouped)
    .frame(width: 460, height: 420)
}

#Preview("Code block (Swift)") {
    CodeBlock(code: """
    func greet(_ name: String) -> String {
        // build a greeting
        let count = 42
        return "Hello, \\(name)!"
    }
    """, languageHint: "swift")
        .padding()
        .frame(width: 420)
}
