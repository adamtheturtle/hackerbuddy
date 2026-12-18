//
//  HTMLText.swift
//  hackerbuddy-macos
//

import AppKit
import LRUCache
import SwiftSoup
import SwiftUI

/// Renders an HTML fragment as formatted, selectable text.
///
/// HackerRank returns some text fields — a test's `instructions`, a question's
/// `problem_statement` — as HTML (#35). Shown verbatim they leak raw `<p>`/`<b>`/`<ul>`
/// markup, so this converts the HTML to an `AttributedString`, normalising the importer's
/// hard-coded fonts and colours so the text adopts the app's body font and adapts to
/// light/dark mode, while preserving bold/italic/monospace emphasis from the source.
struct HTMLText: View {
    let html: String
    var showsPlaceholder = true
    @State private var renderedHTML: String?
    @State private var attributed: AttributedString?

    private var displayedAttributed: AttributedString? {
        if renderedHTML == html, let attributed {
            return attributed
        }
        return HTMLCache.rendered.value(forKey: html)
    }

    var body: some View {
        Group {
            if let displayedAttributed {
                Text(displayedAttributed)
            } else if showsPlaceholder, !html.isEmpty {
                Text("Loading…")
                    .foregroundStyle(.secondary)
            } else {
                // A real (zero-size) view, not EmptyView: `.task` never fires on a view that
                // renders nothing, which would leave the render permanently pending.
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .textSelection(.enabled)
        .task(id: html) { await renderHTML() }
    }

    @MainActor
    private func renderHTML() async {
        if let cached = HTMLCache.rendered.value(forKey: html) {
            renderedHTML = html
            attributed = cached
            return
        }

        renderedHTML = nil
        attributed = nil
        await Task.yield()
        guard !Task.isCancelled else { return }

        let rendered = await Task.detached(priority: .userInitiated) {
            AttributedString.fromHTML(html)
        }.value
        guard !Task.isCancelled else { return }

        HTMLCache.rendered.setValue(rendered, forKey: html)
        renderedHTML = html
        attributed = rendered
    }
}

/// Renders HTML fragments with first-class layout for ordered lists.
struct HTMLFragmentText: View {
    let html: String
    var showsPlaceholder = true
    @State private var segmentedHTML: String?
    @State private var segments: [HTMLFragmentSegment]?

    private var displayedSegments: [HTMLFragmentSegment]? {
        if segmentedHTML == html, let segments {
            return segments
        }
        return HTMLCache.fragments.value(forKey: html)
    }

    var body: some View {
        Group {
            if let displayedSegments {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(displayedSegments.enumerated()), id: \.offset) { _, segment in
                        switch segment {
                        case let .prose(prose):
                            if !prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                HTMLText(html: prose, showsPlaceholder: showsPlaceholder)
                            }

                        case let .orderedList(items, start, step, markerStyle):
                            let markers = HTMLFragmentSegment.markerValues(
                                for: items, start: start, step: step
                            )
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text("\(markerStyle.marker(for: markers[index])).")
                                            .font(.body.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .frame(minWidth: 24, alignment: .trailing)

                                        HTMLText(html: item.html, showsPlaceholder: showsPlaceholder)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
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
        if let cached = HTMLCache.fragments.value(forKey: html) {
            segmentedHTML = html
            segments = cached
            return
        }

        segmentedHTML = nil
        segments = nil
        await Task.yield()
        guard !Task.isCancelled else { return }

        let prepared = await Task.detached(priority: .userInitiated) {
            HTMLFragmentSegment.segments(from: html)
        }.value
        guard !Task.isCancelled else { return }

        HTMLCache.fragments.setValue(prepared, forKey: html)
        segmentedHTML = html
        segments = prepared
    }
}

nonisolated enum HTMLFragmentSegment: Equatable {
    struct OrderedItem: Equatable {
        let html: String
        let explicitValue: Int?
    }

    case prose(String)
    case orderedList(items: [OrderedItem], start: Int, step: Int, markerStyle: OrderedListMarkerStyle)

    static func segments(from html: String) -> [Self] {
        guard html.localizedCaseInsensitiveContains("<ol") else { return [.prose(html)] }

        do {
            let document = try SwiftSoup.parseBodyFragment(html)
            document.outputSettings().prettyPrint(pretty: false)
            guard let body = document.body() else { return [.prose(html)] }

            // Replace outer lists only. Nested lists stay inside the parent item's HTML.
            let lists = try body.select("ol").filter { element in
                !element.parents().contains { $0.tagName() == "ol" }
            }
            let separator = UUID().uuidString
            var ordered: [Self] = []
            for list in lists {
                let items = try list.children().filter { $0.tagName() == "li" }.map { item in
                    try OrderedItem(html: item.html(), explicitValue: Int(item.attr("value")))
                }
                guard !items.isEmpty else { continue }

                let reversed = list.hasAttr("reversed")
                let start = try Int(list.attr("start")) ?? (reversed ? items.count : 1)
                let style = try OrderedListMarkerStyle(htmlType: list.attr("type"))
                ordered.append(.orderedList(items: items, start: start, step: reversed ? -1 : 1, markerStyle: style))
                try list.replaceWith(TextNode(Array(separator.utf8), nil))
            }
            guard !ordered.isEmpty else { return [.prose(html)] }

            let fragments = try body.html().components(separatedBy: separator)
            guard fragments.count == ordered.count + 1 else { return [.prose(html)] }

            var result: [Self] = []
            for (index, fragment) in fragments.enumerated() {
                if !fragment.isEmpty {
                    result.append(.prose(fragment))
                }
                if index < ordered.count {
                    result.append(ordered[index])
                }
            }
            return result
        } catch {
            return [.prose(html)]
        }
    }

    static func markerValues(for items: [OrderedItem], start: Int, step: Int) -> [Int] {
        var next = start
        return items.map { item in
            let marker = item.explicitValue ?? next
            let increment = marker.addingReportingOverflow(step)
            next = increment.overflow ? marker : increment.partialValue
            return marker
        }
    }
}

@MainActor
private enum HTMLCache {
    static let fragments = LRUCache<String, [HTMLFragmentSegment]>(countLimit: 80)
    static let rendered = LRUCache<String, AttributedString>(countLimit: 80)
}

extension AttributedString {
    /// Builds an `AttributedString` from an HTML fragment, normalised for in-app display.
    ///
    /// Falls back to a plain-text attributed string of `html` if it cannot be parsed as
    /// HTML, so the user always sees the content (just without formatting).
    ///
    nonisolated static func fromHTML(_ html: String) -> AttributedString {
        let safeHTML = resourceSafeHTML(html)
        guard !safeHTML.isEmpty, let data = safeHTML.data(using: .utf8),
              let parsed = try? NSAttributedString(
                  data: data,
                  options: [
                      .documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue
                  ],
                  documentAttributes: nil
              )
        else {
            return AttributedString(html)
        }

        var result = AttributedString(normalised(parsed))
        // The HTML importer appends a trailing newline after block elements; drop it so the
        // text doesn't render with a dangling blank line inside its Form section.
        while result.characters.last == "\n" {
            let last = result.index(result.endIndex, offsetByCharacters: -1)
            result.removeSubrange(last ..< result.endIndex)
        }
        return result
    }

    /// Removes constructs that can cause AppKit's HTML importer to load a remote resource.
    nonisolated static func resourceSafeHTML(_ html: String) -> String {
        do {
            let formatting = try Whitelist.none().addTags(
                "p", "div", "span", "br", "hr", "blockquote", "pre", "code", "kbd", "samp",
                "b", "strong", "i", "em", "u", "s", "del", "sub", "sup", "small", "a",
                "h1", "h2", "h3", "h4", "h5", "h6", "ol", "ul", "li", "dl", "dt", "dd",
                "table", "thead", "tbody", "tfoot", "tr", "th", "td"
            ).addAttributes("ol", "start", "reversed", "type").addAttributes("li", "value")
            let settings = OutputSettings().prettyPrint(pretty: false)
            return try SwiftSoup.clean(html, "", formatting, settings) ?? ""
        } catch {
            return ""
        }
    }

    /// Replaces the importer's hard-coded fonts with the system body font (preserving
    /// bold/italic/monospace traits) and removes explicit colours, so the text inherits the
    /// app's appearance and adapts to light/dark mode.
    nonisolated static func normalised(_ attributed: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: result.length)
        let body = NSFont.preferredFont(forTextStyle: .body)

        var fontRuns: [(range: NSRange, traits: NSFontDescriptor.SymbolicTraits)] = []
        result.enumerateAttribute(.font, in: full) { value, range, _ in
            let traits = (value as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            fontRuns.append((range, traits.intersection([.bold, .italic, .monoSpace])))
        }
        result.addAttribute(.font, value: body, range: full)
        for run in fontRuns {
            let descriptor = body.fontDescriptor.withSymbolicTraits(run.traits)
            let font = NSFont(descriptor: descriptor, size: body.pointSize) ?? body
            result.addAttribute(.font, value: font, range: run.range)
        }
        result.removeAttribute(.foregroundColor, range: full)
        result.removeAttribute(.backgroundColor, range: full)
        return result
    }
}

#Preview {
    Form {
        Section("Instructions") {
            HTMLText(html: """
            <p>Solve <b>all</b> questions within the <i>time limit</i>. You may use:</p>
            <ul><li>The standard library</li><li>One scratch file</li></ul>
            <p>Inputs &amp; outputs are validated. See <code>main()</code> for the entry point.</p>
            """)
        }
    }
    .formStyle(.grouped)
    .frame(width: 420, height: 320)
}
