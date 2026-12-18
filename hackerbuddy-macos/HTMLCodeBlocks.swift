//
//  HTMLCodeBlocks.swift
//  hackerbuddy-macos
//

import Foundation
import SwiftSoup

/// Splits an HTML fragment into prose and fenced code segments (#94).
///
/// HackerRank problem statements and test instructions arrive as HTML with code inside
/// `<pre><code class="language-x">…</code></pre>`. The existing `HTMLText` flattens those to
/// plain monospace; this separates the code out so it can be syntax-highlighted while the prose
/// keeps rendering through `HTMLText`. Pure string work, so it is unit-tested directly.
nonisolated enum HTMLCodeBlocks {
    /// One piece of a problem statement: prose HTML (rendered by `HTMLText`) or a code block
    /// (rendered by `CodeBlock`).
    enum Segment: Equatable {
        case prose(String)
        case code(languageHint: String?, code: String)
    }

    /// Splits `html` into ordered segments. When there are no `<pre>` blocks the whole input is
    /// a single `.prose` segment, so callers can use this in place of `HTMLText` everywhere.
    static func segments(_ html: String) -> [Segment] {
        var segments: [Segment] = []
        var rest = Substring(html)

        while let preStart = preTagStart(in: rest) {
            let prose = rest[rest.startIndex ..< preStart.lowerBound]
            if !prose.isEmpty {
                segments.append(.prose(String(prose)))
            }

            guard let openingBracket = closingBracket(in: rest, after: preStart.lowerBound),
                  let close = rest.range(
                      of: "</pre>",
                      options: .caseInsensitive,
                      range: rest.index(after: openingBracket) ..< rest.endIndex
                  )
            else {
                // Malformed (unterminated <pre>): keep the remainder as prose and stop.
                segments.append(.prose(String(rest[preStart.lowerBound...])))
                return segments
            }

            let contentStart = rest.index(after: openingBracket)
            let openTag = String(rest[preStart.lowerBound ..< contentStart])
            let inner = String(rest[contentStart ..< close.lowerBound])
            segments.append(.code(
                languageHint: languageHint(openTag: openTag, inner: inner),
                code: decodeEntities(stripTags(inner))
            ))
            rest = rest[close.upperBound...]
        }

        if !rest.isEmpty {
            segments.append(.prose(String(rest)))
        }
        return segments
    }

    private static func closingBracket(in html: Substring, after opening: String.Index) -> String.Index? {
        var quote: Character?
        var index = html.index(after: opening)
        while index < html.endIndex {
            let character = html[index]
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return index
            }
            html.formIndex(after: &index)
        }
        return nil
    }

    private static func preTagStart(in html: Substring) -> Range<String.Index>? {
        var searchStart = html.startIndex
        while let match = html.range(
            of: "<pre",
            options: .caseInsensitive,
            range: searchStart ..< html.endIndex
        ) {
            guard match.upperBound < html.endIndex else { return match }

            let boundary = html[match.upperBound]
            if boundary == ">" || boundary == "/" || boundary.isWhitespace {
                return match
            }
            searchStart = match.upperBound
        }
        return nil
    }

    /// A language hint pulled from a `language-xxx`/`lang-xxx` class or a `lang="xxx"` attribute
    /// on the `<pre>` tag or the inner `<code>` tag, or `nil` when none is present.
    static func languageHint(openTag: String, inner: String) -> String? {
        // Parse metadata only. Parsing the code as ordinary HTML would lose
        // generic type parameters and literal comparisons in unescaped examples.
        guard let document = try? SwiftSoup.parseBodyFragment(openTag + inner + "</pre>") else { return nil }

        for name in ["pre", "code"] {
            guard let element = try? document.select(name).first() else { continue }

            let classes = ((try? element.attr("class")) ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
            for token in classes {
                for prefix in ["language-", "lang-"] where token.lowercased().hasPrefix(prefix) {
                    return String(token.dropFirst(prefix.count))
                }
            }
            if let lang = try? element.attr("lang"), !lang.isEmpty {
                return lang
            }
            if let known = classes.first(where: { CodeLanguage.detect(hint: $0) != .plain }) {
                return known
            }
        }
        return nil
    }

    /// Removes HTML tags, turning `<br>` and `</…>` line breaks into newlines so the code keeps
    /// its line structure.
    static func stripTags(_ html: String) -> String {
        var result = ""
        var index = html.startIndex
        while index < html.endIndex {
            guard html[index] == "<" else {
                result.append(html[index])
                html.formIndex(after: &index)
                continue
            }

            let contentStart = html.index(after: index)
            guard contentStart < html.endIndex,
                  let close = html[contentStart...].firstIndex(of: ">"),
                  let tag = knownTagName(in: html[contentStart ..< close])
            else {
                result.append("<")
                index = contentStart
                continue
            }

            if tag.hasPrefix("br") || tag == "/div" || tag == "/p" {
                result.append("\n")
            }
            index = html.index(after: close)
        }
        return result
    }

    private static func knownTagName(in content: Substring) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let closing = trimmed.hasPrefix("/")
        let body = closing ? trimmed.dropFirst() : trimmed[...]
        let name = body.prefix(while: \.isLetter).lowercased()
        let known = [
            "a", "b", "blockquote", "br", "code", "div", "em", "h1", "h2", "h3", "h4", "h5", "h6",
            "i", "li", "ol", "p", "span", "strong", "table", "tbody", "td", "th", "thead", "tr", "ul"
        ]
        guard known.contains(name) else { return nil }

        let remainder = body.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
        if closing {
            guard remainder.isEmpty else { return nil }

            return "/\(name)"
        }
        guard remainder.isEmpty || remainder == "/" || (remainder.contains("=") && !remainder.contains("&"))
        else { return nil }

        return name
    }

    /// Decodes the HTML entities that appear in escaped source code.
    static func decodeEntities(_ string: String) -> String {
        let named = [
            "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "amp": "&"
        ]
        var result = ""
        var index = string.startIndex
        while index < string.endIndex {
            guard string[index] == "&",
                  let semicolon = string[index...].firstIndex(of: ";")
            else {
                result.append(string[index])
                string.formIndex(after: &index)
                continue
            }

            let bodyStart = string.index(after: index)
            let body = String(string[bodyStart ..< semicolon])
            if let decoded = named[body] ?? numericEntity(body) {
                result.append(contentsOf: decoded)
                index = string.index(after: semicolon)
            } else {
                result.append("&")
                index = bodyStart
            }
        }
        return result
    }

    private static func numericEntity(_ body: String) -> String? {
        guard body.first == "#" else { return nil }

        let digits = body.dropFirst()
        let isHex = digits.first == "x" || digits.first == "X"
        let number = isHex ? digits.dropFirst() : digits[...]
        guard !number.isEmpty,
              let value = UInt32(number, radix: isHex ? 16 : 10),
              let scalar = UnicodeScalar(value)
        else { return nil }

        return String(Character(scalar))
    }
}
