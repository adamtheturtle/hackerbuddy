//
//  DetailSelectionPlaceholder.swift
//  hackerbuddy-macos
//

import BuddyDesignSystem
import SwiftUI

/// A useful resting state, adapted from PadBuddy without implying that selection is an error.
struct DetailSelectionPlaceholder: View {
    let collectionTitle: String

    private var prompt: SelectionPrompt {
        let hint = Text("Use the arrow keys to choose from the list")
        switch collectionTitle {
        case "Tests":
            return SelectionPrompt(title: Text("Select a test"), symbol: "checklist", hint: hint)

        case "Questions":
            return SelectionPrompt(title: Text("Select a question"), symbol: "questionmark.bubble", hint: hint)

        case "Interviews":
            return SelectionPrompt(title: Text("Select an interview"),
                                   symbol: "person.crop.rectangle.stack", hint: hint)

        case "People", "Members":
            return SelectionPrompt(title: Text("Select a person"), symbol: "person.crop.circle", hint: hint)

        case "Teams":
            return SelectionPrompt(title: Text("Select a team"), symbol: "person.3", hint: hint)

        case "Interview Templates":
            return SelectionPrompt(title: Text("Select a template"), symbol: "doc.on.doc", hint: hint)

        case "Invitation Templates":
            return SelectionPrompt(title: Text("Select a template"), symbol: "envelope", hint: hint)

        case "Candidates":
            return SelectionPrompt(title: Text("Select a candidate"), symbol: "person.crop.circle", hint: hint)

        default:
            return SelectionPrompt(title: Text("Select an item"), symbol: "sidebar.right", hint: hint)
        }
    }

    var body: some View {
        prompt.accessibilityIdentifier("detail-selection-placeholder")
    }
}
