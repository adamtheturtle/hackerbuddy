//
//  RowTransferTests.swift
//  hackerbuddy-macosTests
//

import AppKit
import Foundation
@testable import hackerbuddy_macos
import Testing
import UniformTypeIdentifiers

struct RowTransferTests {
    @Test func `single row exposes readable plain text and tabular text`() {
        let row = RowTransfer(
            title: "Ada Lovelace",
            subtitle: "ada@example.com",
            fields: [("Name", "Ada Lovelace"), ("Email", "ada@example.com")]
        )

        #expect(row.plainText == "Ada Lovelace\nada@example.com")
        #expect(row.tabularText == "Ada Lovelace\tada@example.com")
    }

    @Test func `multi row tabular text is newline separated`() {
        let rows = [
            RowTransfer(title: "One", fields: [("Name", "One"), ("Status", "Active")]),
            RowTransfer(title: "Two", fields: [("Name", "Two"), ("Status", "Archived")])
        ]

        #expect(RowTransfer.tabularText(rows) == "One\tActive\nTwo\tArchived")
    }

    @Test func `multi row plain text keeps rows readable`() {
        let rows = [
            RowTransfer(title: "Ada Lovelace", subtitle: "ada@example.com"),
            RowTransfer(title: "Grace Hopper", url: URL(string: "https://example.com/grace"))
        ]

        #expect(
            RowTransfer.plainText(rows) ==
                "Ada Lovelace\nada@example.com\n\nGrace Hopper\nhttps://example.com/grace"
        )
    }

    @Test func `tabular fields strip tabs and newlines`() {
        let row = RowTransfer(title: "Name", fields: [("Name", "Ada\tLovelace\nEngineer")])

        #expect(row.tabularText == "Ada Lovelace Engineer")
    }

    @Test func `tabular fields neutralize spreadsheet formula sigils`() {
        let row = RowTransfer(
            title: "Formulae",
            fields: [
                ("Equals", "=1+1"),
                ("Plus", "+cmd"),
                ("Minus", "-2"),
                ("At", " @SUM(A1:A2)")
            ]
        )

        #expect(row.tabularText == "'=1+1\t'+cmd\t'-2\t' @SUM(A1:A2)")
    }

    @Test func `pasteboard item carries public text URL and private favourite payload`() throws {
        let favorite = FavoriteRef(accountID: "a", collection: .interviews, itemID: "i1", title: "Pairing")
        let row = RowTransfer(title: "Pairing", url: URL(string: "https://example.com/i1"))
        let item = row.pasteboardItem(favoriteRef: favorite)

        #expect(item.string(forType: .string) == "Pairing\nhttps://example.com/i1")
        #expect(item.string(forType: .URL) == "https://example.com/i1")
        let data = try #require(item.data(forType: NSPasteboard.PasteboardType(UTType.hackerBuddyFavorite.identifier)))
        #expect(FavoritePasteboard.decode(from: data) == favorite)
    }

    @Test func `empty multi row selection has no pasteboard item`() {
        #expect(RowTransfer.pasteboardItem(for: []) == nil)
    }

    @Test func `multi row pasteboard item carries text TSV and first URL`() throws {
        let rows = [
            RowTransfer(
                title: "Ada Lovelace",
                subtitle: "ada@example.com",
                url: URL(string: "https://example.com/ada"),
                fields: [("Name", "Ada Lovelace"), ("Email", "ada@example.com")]
            ),
            RowTransfer(
                title: "Grace Hopper",
                url: URL(string: "https://example.com/grace"),
                fields: [("Name", "Grace\tHopper"), ("Email", "grace@example.com")]
            )
        ]

        let item = try #require(RowTransfer.pasteboardItem(for: rows))

        #expect(item.string(forType: .string) == RowTransfer.plainText(rows))
        #expect(
            item.string(forType: NSPasteboard.PasteboardType(UTType.tabSeparatedText.identifier)) ==
                "Ada Lovelace\tada@example.com\nGrace Hopper\tgrace@example.com"
        )
        #expect(item.string(forType: .URL) == "https://example.com/ada")
    }

    @Test func `multi row pasteboard omits a later rows URL`() throws {
        let rows = [
            RowTransfer(title: "No link"),
            RowTransfer(title: "Later", url: URL(string: "https://example.com/later"))
        ]

        let item = try #require(RowTransfer.pasteboardItem(for: rows))
        #expect(item.string(forType: .URL) == nil)
    }

    @Test func `copy formats are alternatives on one provider`() throws {
        let row = RowTransfer(
            title: "Ada",
            url: URL(string: "https://example.com/ada"),
            fields: [("Name", "Ada")]
        )
        let providers = RowTransfer.itemProviders(for: [row])
        let provider = try #require(providers.first)

        #expect(providers.count == 1)
        #expect(provider.registeredTypeIdentifiers.contains(UTType.plainText.identifier))
        #expect(provider.registeredTypeIdentifiers.contains(UTType.tabSeparatedText.identifier))
        #expect(provider.registeredTypeIdentifiers.contains(UTType.url.identifier))
    }
}
