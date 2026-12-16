//
//  NativeListQuery.swift
//  hackerbuddy-macos
//

import Foundation
import HackerRankKit
import SwiftUI

enum NativeListQuery {
    static func page<Item: Decodable & Sendable & Identifiable>(
        _: Item.Type, client: HackerRankClient, operationID: String,
        path: [String: String] = [:], query: [URLQueryItem] = [], cursor: String? = nil
    ) async throws -> Page<Item> {
        let catalogue = try HackerRankClient.apiCatalogue()
        guard let operation = catalogue.operations.first(where: { $0.id == operationID }) else {
            throw NativeFormError.invalid("The requested collection is unavailable.")
        }

        var route = operation.path
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        for (key, value) in path {
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw NativeFormError.invalid("Invalid resource identifier.")
            }

            route = route.replacingOccurrences(of: "{\(key)}", with: encoded)
        }
        var query = query
        if !query.contains(where: { $0.name == "limit" }) {
            query.append(URLQueryItem(name: "limit", value: "100"))
        }
        let raw = try await client.resourceJSON(path: route, after: cursor, query: query)
        let envelope = try HackerRankClient.makeDecoder().decode(
            HackerRankPage<Item>.self, from: HackerRankClient.makeEncoder().encode(raw)
        )
        return Page(items: envelope.data, next: envelope.next, totalCount: envelope.totalCount)
    }
}

private struct NativeListFiltersModifier: ViewModifier {
    let operationID: String
    let title: String
    @Binding var query: [URLQueryItem]
    @State private var presented = false

    private var filterSymbol: String {
        query.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"
    }

    func body(content: Content) -> some View {
        content
            .id(query.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(
                        "Filters",
                        systemImage: filterSymbol
                    ) {
                        presented = true
                    }
                    .help("Filter this collection on HackerRank")
                }
            }
            .sheet(isPresented: $presented) {
                NativeListFiltersSheet(operationID: operationID, query: $query, collectionTitle: title)
            }
    }
}

struct NativeListFiltersSheet: View {
    let operationID: String
    @Binding var query: [URLQueryItem]
    let collectionTitle: String
    var excludedNames: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    @State private var model: NativeFeatureFormModel?
    @State private var error: String?

    private var preferredHeight: CGFloat {
        let fields = model?.parameters ?? []
        let controls = fields.reduce(0) { height, field in
            height + (!field.required && !field.included ? 44 : field.kind == "array" ? 140 : 84)
        }
        return min(560, max(180, CGFloat(92 + controls + (error == nil ? 0 : 54))))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let model {
                    ForEach(model.parameters.filter { parameter in
                        model.operation.parameters.contains { $0.name == parameter.name && $0.location == "query" }
                    }) { NativeFormControl(field: $0) }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("\(collectionTitle) Filters")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .automatic) {
                    Button("Reset") {
                        query = NativeListFilters.applying([], to: query, preserving: excludedNames)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        do {
                            query = try NativeListFilters.applying(model?.request().query ?? [], to: query,
                                                                   preserving: excludedNames)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .disabled(model == nil)
                }
            }
        }
        .frame(width: 600, height: preferredHeight)
        .task {
            do {
                model = try NativeListFilters.draft(operationID: operationID, query: query, excluding: excludedNames)
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension View {
    func nativeListFilters(_ operationID: String, title: String, query: Binding<[URLQueryItem]>) -> some View {
        modifier(NativeListFiltersModifier(operationID: operationID, title: title, query: query))
    }
}
