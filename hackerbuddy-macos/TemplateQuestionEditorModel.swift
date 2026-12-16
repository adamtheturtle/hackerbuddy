//
//  TemplateQuestionEditorModel.swift
//  hackerbuddy-macos
//

import Foundation
import HackerRankKit
import Observation

@Observable
final class TemplateQuestionEditorModel {
    private enum Membership {
        case needsRefresh
        case refreshing
        case current
        case saving
        case verifyingSave
    }

    private enum PagePosition {
        case first
        case after(String)
        case exhausted

        var cursor: String? {
            if case let .after(cursor) = self {
                return cursor
            }
            return nil
        }
    }

    private enum QuestionPages {
        case ready(PagePosition)
        case loading(PagePosition)

        var position: PagePosition {
            switch self {
            case let .ready(position), let .loading(position): position
            }
        }
    }

    private(set) var record: TemplateRecord
    private(set) var availableQuestions: [Question] = []
    private(set) var totalCount: Int?
    private var membership = Membership.needsRefresh
    private var questionPages = QuestionPages.ready(.first)

    var nextCursor: String? {
        questionPages.position.cursor
    }

    var didLoadQuestions: Bool {
        if case .first = questionPages.position {
            return false
        }
        return true
    }

    var isLoading: Bool {
        if case .loading = questionPages {
            return true
        }
        return false
    }

    var isSaving: Bool {
        membership == .saving || membership == .verifyingSave
    }

    var needsRefresh: Bool {
        membership != .current
    }

    var errorMessage: String?
    var query = ""
    private let client: HackerRankClient

    init(record: TemplateRecord, client: HackerRankClient) {
        self.record = record
        self.client = client
    }

    var canEdit: Bool {
        record.kind == .interview && record.editorAccess == true
            && record.apiID.flatMap(Int.init) != nil && record.questionIDs != nil
            && !isSaving && !needsRefresh
    }

    var candidates: [Question] {
        let existing = Set(record.questionIDs ?? [])
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return availableQuestions.filter {
            !existing.contains($0.id) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
    }

    @discardableResult
    func refresh() async -> Bool {
        guard !isSaving, membership != .refreshing else { return false }

        membership = .refreshing
        return await refreshMembership()
    }

    private func refreshMembership() async -> Bool {
        defer {
            if membership != .current {
                membership = .needsRefresh
            }
        }
        do {
            let fresh = try await TemplateLibrary.detail(record, client: client)
            try Task.checkCancellation()
            guard fresh.apiID == record.apiID, fresh.questionIDs != nil else {
                errorMessage = "The template response did not include the expected question membership."
                return false
            }

            record = fresh
            membership = .current
            errorMessage = nil
            return true
        } catch {
            guard !Task.isCancelled else { return false }

            errorMessage = rankCoverageError(error)
            return false
        }
    }

    func loadMore() async {
        guard case let .ready(position) = questionPages else { return }

        if case .exhausted = position {
            return
        }

        questionPages = .loading(position)
        defer {
            if case .loading = questionPages {
                questionPages = .ready(position)
            }
        }
        do {
            let cursor = position.cursor
            guard let page = try await ListPageLoading.load({ try await client.questionsPage(after: cursor) })
            else { return }

            if page.next != nil, page.next == cursor {
                errorMessage = "The question library repeated a page. Try again."
                return
            }
            availableQuestions = ListPageMerge.merge(availableQuestions, with: page.items)
            questionPages = .ready(page.next.map(PagePosition.after) ?? .exhausted)
            totalCount = page.totalCount
        } catch {
            errorMessage = rankCoverageError(error)
        }
    }

    func searchMore() async {
        var pages = 0
        while !Task.isCancelled, candidates.isEmpty, !didLoadQuestions || nextCursor != nil, pages < 32 {
            let before = nextCursor
            await loadMore()
            pages += 1
            if nextCursor == before {
                break
            }
        }
    }

    func add(_ question: Question) async {
        guard canEdit, let templateID = record.apiID.flatMap(Int.init),
              let questionID = Int(question.id), !(record.questionIDs ?? []).contains(question.id) else { return }

        await change {
            _ = try await client.addQuestionsToInterviewTemplate(id: templateID, questionIDs: [questionID])
        }
    }

    func remove(_ questionID: String) async {
        guard canEdit, let templateID = record.apiID.flatMap(Int.init),
              let numericID = Int(questionID), (record.questionIDs ?? []).contains(questionID) else { return }

        await change {
            _ = try await client.removeQuestionFromInterviewTemplate(id: templateID, questionID: numericID)
        }
    }

    private func change(_ operation: () async throws -> Void) async {
        membership = .saving
        errorMessage = nil
        do {
            try await operation()
        } catch {
            membership = .needsRefresh
            errorMessage = rankCoverageError(error)
            return
        }
        membership = .verifyingSave
        if await !refreshMembership() {
            errorMessage = "The change was saved, but the template could not be refreshed. "
                + "Refresh before making another change."
        }
    }
}
