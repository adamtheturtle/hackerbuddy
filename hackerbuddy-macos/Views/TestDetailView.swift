//
//  TestDetailView.swift
//  hackerbuddy-macos
//

import HackerRankKit
import SwiftUI

nonisolated enum TestInviterPaging {
    struct NoProgress: LocalizedError {
        var errorDescription: String? {
            "Inviter loading stopped because HackerRank repeated or stalled a page. Retry to check again."
        }
    }

    static func next(_ cursor: String?, itemCount: Int, seen: inout Set<String>) throws -> String? {
        guard let cursor else { return nil }
        guard itemCount > 0, seen.insert(cursor).inserted else { throw NoProgress() }

        return cursor
    }
}

// swiftlint:disable file_length
// swiftlint:disable:next type_body_length
struct TestDetailView: View {
    let test: Test
    let account: Account
    /// Called after a successful edit or delete so the list can refresh.
    var onChanged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(AppCommandContext.self) private var commandContext
    @State private var titleEditRequest = 0
    @State private var editorPresented = false
    @State private var archivePresented = false
    @State private var archiveError: String?
    @State private var renameError: String?
    @State private var deletePresented = false
    @State private var deleteError: String?
    @State private var isDeleting = false
    @State private var detail: TestDetail?
    @State private var detailLoadError: String?
    @State private var detailTest: Test?
    @State private var inviters: [TestInviter] = []
    @State private var inviterLoadError: String?
    @State private var passwordRevealed = false
    @State private var commandOwner = UUID()

    private enum DetailLoadResult {
        case detail(TestDetail?, String?)
        case inviters([TestInviter], String?)
        case metadata(TestDetailMetadata?)
    }

    private var displayedTest: Test {
        detailTest ?? test
    }

    private var requestIdentity: TestDetailRequestIdentity {
        TestDetailRequestIdentity(accountID: account.id, testID: test.id)
    }

    private var reportData: TestReportData {
        TestReportData(
            test: displayedTest,
            detail: detail,
            inviters: inviters,
            includeAccessPassword: passwordRevealed
        )
    }

    private var detailURL: URL? {
        HackerBuddyUserActivity.webURL(base: account.baseURL, collection: .tests, itemID: displayedTest.id)
    }

    private var favoriteReference: FavoriteRef? {
        FavoriteRef(accountID: account.id.uuidString, collection: .tests,
                    itemID: displayedTest.id, title: displayedTest.name)
    }

    @ViewBuilder private var detailMenuContent: some View {
        DetailLinkMenuContent(url: detailURL, noun: "test", favorite: favoriteReference)
        Section {
            Button("Rename…") { titleEditRequest += 1 }
            Button("Edit Assessment…", systemImage: "pencil") { editorPresented = true }
        }
        Section {
            Button("Archive", systemImage: "archivebox") { archivePresented = true }
                .disabled(displayedTest.state?.localizedCaseInsensitiveCompare("archived") == .orderedSame)
            Button("Delete", systemImage: "trash", role: .destructive) { deletePresented = true }
                .disabled(isDeleting)
        }
    }

    private var hasAdditionalProperties: Bool {
        displayedTest.uniqueID?.isEmpty == false || displayedTest.shuffleQuestions != nil
            || displayedTest.starred != nil || displayedTest.locked != nil || displayedTest.draft != nil
            || detail?.mcqCorrectScore != nil || detail?.mcqIncorrectScore != nil
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Form {
                InspectorHeader(
                    title: displayedTest.name,
                    badges: displayedTest.inspectorBadges(now: context.date),
                    onRename: { newName in await rename(to: newName) },
                    editRequest: titleEditRequest
                )

                Section("Properties") {
                    OptionalRow("Duration", displayedTest.duration.map { "\($0) min" })
                    OptionalRow("Cutoff score", displayedTest.cutoffScore.map(String.init))
                    OptionalRow("Questions", displayedTest.questions.map { "\($0.count)" })
                    OptionalRow("Library", DisplayFormat.list(displayedTest.libraryFilterValues))
                    OptionalRow("Role", DisplayFormat.list(displayedTest.roleFilterValues))
                    OptionalRow("Skills", DisplayFormat.list(displayedTest.skillFilterValues))
                    OptionalRow("Type", DisplayFormat.list(displayedTest.presentationTypes))
                    OptionalRow("Languages", DisplayFormat.languages(displayedTest.languages))
                    OptionalRow(
                        "Proctoring",
                        DisplayFormat.boolean(
                            displayedTest.enableProctoring,
                            trueLabel: "Enabled",
                            falseLabel: "Disabled"
                        )
                    )
                    if hasAdditionalProperties {
                        DisclosureGroup("More properties") {
                            OptionalRow("Unique ID", displayedTest.uniqueID)
                            OptionalRow("Shuffle questions", DisplayFormat.boolean(displayedTest.shuffleQuestions))
                            OptionalRow("Starred", DisplayFormat.boolean(displayedTest.starred))
                            OptionalRow("Locked", DisplayFormat.boolean(displayedTest.locked))
                            OptionalRow("Draft", DisplayFormat.boolean(displayedTest.draft))
                            OptionalRow("MCQ correct score", detail?.mcqCorrectScore.map { $0.formatted() })
                            OptionalRow("MCQ incorrect score", detail?.mcqIncorrectScore.map { $0.formatted() })
                        }
                    }
                }

                if let detailLoadError {
                    Section("Additional details") {
                        Text("Additional test details couldn’t be loaded.")
                            .foregroundStyle(.secondary)
                        Text(detailLoadError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Retry") {
                            Task { await retryDetail(for: requestIdentity) }
                        }
                    }
                }

                Section("Schedule") {
                    OptionalRow("Starts", DisplayFormat.date(displayedTest.startTime))
                    OptionalRow("Ends", DisplayFormat.date(displayedTest.endTime))
                    OptionalRow("Created", DisplayFormat.date(displayedTest.createdAt))
                }

                if let detail, detail.hasAccess {
                    accessSection(detail: detail)
                }

                if let sections = displayedTest.sections, !sections.isEmpty {
                    Section("Sections") {
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            LabeledContent(section.presentationTitle(index: index)) {
                                if let count = section.questionCount {
                                    Text("\(count) question\(count == 1 ? "" : "s")")
                                }
                            }
                        }
                    }
                }

                if let tags = displayedTest.tags, !tags.isEmpty {
                    Section("Tags") {
                        TagList(tags: tags)
                    }
                }

                Section("Participants") {
                    WindowLinkRow(
                        title: "Candidates",
                        systemImage: "person.2",
                        value: .testCandidates(
                            testID: displayedTest.id,
                            testName: displayedTest.name,
                            accountID: account.id
                        )
                    )

                    if !inviters.isEmpty {
                        ForEach(inviters) { inviter in
                            LabeledContent(inviter.displayName) {
                                VStack(alignment: .trailing, spacing: 2) {
                                    if !inviter.email.isEmpty {
                                        Text(inviter.email)
                                    }
                                    if let role = inviter.role, !role.isEmpty {
                                        Text(role)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .textSelection(.enabled)
                            }
                        }
                    }

                    if let inviterLoadError {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Inviters couldn’t be loaded.")
                                .foregroundStyle(.secondary)
                            Text(inviterLoadError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Retry") {
                                Task { await retryInviters(for: requestIdentity) }
                            }
                        }
                    }
                }

                if let instructions = displayedTest.instructions, !instructions.isEmpty {
                    Section("Instructions") {
                        HighlightedHTMLText(html: instructions)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(displayedTest.name)
        .nativeResourceActions(.test, account: account, path: ["id": test.id, "test_id": test.id], menuContent: {
            detailMenuContent
        }, onSaved: {
            onChanged()
            Task { await loadDetail(for: requestIdentity) }
        })
        .task(id: requestIdentity) { await loadDetail(for: requestIdentity) }
        .onAppear { registerDetailCommands() }
        .activatesDetailCommands(in: commandContext, owner: commandOwner)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                passwordRevealed = false
            }
        }
        .onChange(of: controlActiveState) { _, state in
            if state != .key {
                passwordRevealed = false
            }
        }
        .onDisappear {
            passwordRevealed = false
            commandContext.clearDetailActions(owner: commandOwner)
        }
        .advertisesItemActivity(
            collection: .tests,
            itemID: displayedTest.id,
            title: displayedTest.name,
            account: account
        )
        .windowToolbar(id: "testDetail") {
            DetailLinkToolbarContent(url: detailURL, noun: "test", favorite: favoriteReference)
            ToolbarItem(id: "edit") {
                Menu {
                    Button("Rename…") { titleEditRequest += 1 }
                    Button("Edit Assessment…") { editorPresented = true }
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .help("Rename or edit this test")
            }
            .defaultCustomization(.hidden)
            ToolbarItem(id: "archive") {
                Button {
                    archivePresented = true
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                .help("Archive this test")
                .disabled(displayedTest.state?.localizedCaseInsensitiveCompare("archived") == .orderedSame)
            }
            .defaultCustomization(.hidden)
            ToolbarItem(id: "delete") {
                Button(role: .destructive) {
                    deletePresented = true
                } label: {
                    if isDeleting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .help("Delete this test")
                .disabled(isDeleting)
            }
            .defaultCustomization(.hidden)
            ToolbarItem(id: "print") {
                PrintReportButton(jobTitle: "Test: \(displayedTest.name)") {
                    TestReport(data: reportData)
                }
            }
            .defaultCustomization(.hidden)
            ToolbarItem(id: "exportMarkdown") {
                let snapshot = reportData
                MarkdownExportButton(suggestedName: snapshot.test.name) {
                    MarkdownExport.test(snapshot)
                }
            }
            .defaultCustomization(.hidden)
        }
        .sheet(isPresented: $editorPresented) {
            TestEditorSheet(account: account, mode: .edit(displayedTest)) {
                onChanged()
                Task { await loadDetail(for: requestIdentity) }
            }
        }
        .confirmationDialog(
            "Archive “\(displayedTest.name)”?",
            isPresented: $archivePresented,
            titleVisibility: .visible
        ) {
            Button("Archive Test") {
                Task { await archive() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This archives the test on HackerRank.")
        }
        .alert("Couldn’t archive test", isPresented: archiveErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(archiveError ?? "")
        }
        .alert("Couldn’t rename test", isPresented: renameErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameError ?? "")
        }
        .confirmationDialog(
            "Delete “\(displayedTest.name)”?",
            isPresented: $deletePresented,
            titleVisibility: .visible
        ) {
            Button("Delete Test", role: .destructive) {
                beginDelete()
            }
            .disabled(isDeleting)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the test on HackerRank. This can’t be undone.")
        }
        .alert("Couldn’t delete test", isPresented: deleteErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func accessSection(detail: TestDetail) -> some View {
        Section("Access") {
            if let short = detail.shortLoginURL, let url = URL.remoteWebURL(from: short) {
                Link(destination: url) {
                    Label("Short login link", systemImage: "link")
                }
            }
            if let publicURL = detail.publicLoginURL, let url = URL.remoteWebURL(from: publicURL) {
                Link(destination: url) {
                    Label("Public login link", systemImage: "globe")
                }
            }
            if let password = detail.accessPassword, !password.isEmpty {
                if passwordRevealed {
                    LabeledContent("Access password") {
                        Text(password).textSelection(.enabled)
                    }
                } else {
                    Button {
                        passwordRevealed = true
                    } label: {
                        Label("Reveal access password", systemImage: "eye")
                    }
                    .help("Show the test's shared access password")
                }
            }
        }
    }

    private var deleteErrorPresented: Binding<Bool> {
        Binding(get: { deleteError != nil }, set: {
            if !$0 {
                deleteError = nil
            }
        })
    }

    private var archiveErrorPresented: Binding<Bool> {
        Binding(get: { archiveError != nil }, set: {
            if !$0 {
                archiveError = nil
            }
        })
    }

    private var renameErrorPresented: Binding<Bool> {
        Binding(get: { renameError != nil }, set: {
            if !$0 {
                renameError = nil
            }
        })
    }

    private func registerDetailCommands() {
        commandContext.registerDetailActions(
            owner: commandOwner,
            print: AppCommandContext.Action(title: "Print Test…") {
                printReport(TestReport(data: reportData), jobTitle: "Test: \(displayedTest.name)")
            },
            exportMarkdown: AppCommandContext.Action(title: "Export Test as Markdown…") {
                let snapshot = reportData
                MarkdownExport.save({ MarkdownExport.test(snapshot) }, suggestedName: snapshot.test.name)
            }
        )
    }

    /// Fetches the richer test detail on selection (#105). Best-effort, and re-hides the master
    /// password for each test.
    private func loadDetail(for identity: TestDetailRequestIdentity) async {
        detail = nil
        detailLoadError = nil
        detailTest = nil
        inviters = []
        inviterLoadError = nil
        passwordRevealed = false
        let metadataClient = HackerRankDetailMetadataClient(account: account)
        await withTaskGroup(of: DetailLoadResult.self) { group in
            group.addTask {
                let loaded = await fetchDetail(account: account, testID: test.id)
                return .detail(loaded.detail, loaded.error)
            }
            group.addTask {
                let loaded = await fetchInviters(account: account, testID: test.id)
                return .inviters(loaded.items, loaded.error)
            }
            group.addTask {
                await .metadata(try? metadataClient.test(id: test.id))
            }

            for await result in group {
                guard !Task.isCancelled, identity == requestIdentity else {
                    group.cancelAll()
                    return
                }

                switch result {
                case let .detail(loaded, error):
                    detail = loaded
                    detailLoadError = error

                case let .inviters(loaded, error):
                    inviters = loaded
                    inviterLoadError = error

                case let .metadata(loaded):
                    detailTest = loaded?.applying(to: test)
                }
            }
        }
    }

    private func retryDetail(for identity: TestDetailRequestIdentity) async {
        detailLoadError = nil
        let loaded = await fetchDetail(account: account, testID: test.id)
        guard !Task.isCancelled, identity == requestIdentity else { return }

        detail = loaded.detail
        detailLoadError = loaded.error
    }

    private func fetchDetail(account: Account, testID: String) async -> (detail: TestDetail?, error: String?) {
        do {
            let detail = try await HackerRankClient(account: account).test(id: testID)
            return (detail, nil)
        } catch {
            return (nil, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func retryInviters(for identity: TestDetailRequestIdentity) async {
        inviterLoadError = nil
        let loaded = await fetchInviters(account: account, testID: test.id)
        guard !Task.isCancelled, identity == requestIdentity else { return }

        inviters = loaded.items
        inviterLoadError = loaded.error
    }

    private func fetchInviters(account: Account, testID: String) async -> (items: [TestInviter], error: String?) {
        var loaded: [TestInviter] = []
        var seenIDs: Set<TestInviter.ID> = []
        var seenCursors: Set<String> = []
        var cursor: String?
        do {
            repeat {
                let page = try await HackerRankClient(account: account).testInviters(testID: testID, after: cursor)
                for inviter in page.items where seenIDs.insert(inviter.id).inserted {
                    loaded.append(inviter)
                }
                cursor = try TestInviterPaging.next(
                    page.next,
                    itemCount: page.items.count,
                    seen: &seenCursors
                )
            } while cursor != nil
            return (loaded, nil)
        } catch {
            return (loaded, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func beginDelete() {
        guard !isDeleting else { return }

        isDeleting = true
        Task { await delete() }
    }

    private func delete() async {
        defer { isDeleting = false }
        do {
            try await HackerRankClient(account: account).deleteTest(testID: displayedTest.id)
            onChanged()
            dismiss()
        } catch {
            deleteError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func archive() async {
        do {
            try await HackerRankClient(account: account).archiveTest(testID: displayedTest.id)
            onChanged()
            dismiss()
        } catch {
            archiveError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Commits an inline rename of the test (#95), reusing the same write the editor sheet uses.
    /// Returns whether it succeeded so the inline title can revert on failure; on success the
    /// list refreshes (which re-pushes the renamed detail).
    private func rename(to newName: String) async -> Bool {
        let normalizedName = TestNameValidation.normalized(newName)
        guard TestNameValidation.isValid(normalizedName) else { return false }
        guard TestNameValidation.canSubmit(normalizedName, currentName: displayedTest.name) else { return true }

        renameError = nil
        do {
            try await HackerRankClient(account: account).updateTest(testID: displayedTest.id, name: normalizedName)
            var renamed = TestDetailMetadata()
            renamed.name = normalizedName
            detailTest = renamed.applying(to: displayedTest)
            onChanged()
            return true
        } catch {
            renameError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}

#Preview("Detail") {
    let json = #"""
    {"id":"t1","unique_id":"backend-screen","name":"Backend Engineer Screen","state":"active",
     "duration":90,"cutoff_score":70,"enable_proctoring":true,"languages":["python","go"],
     "shuffle_questions":true,"starred":true,
     "start_time":"2026-01-01T09:00:00Z","end_time":"2026-12-31T09:00:00Z","questions":["q1","q2"],
     "tags":["backend"],
     "sections":[{"uuid":"s1","name":"Coding","questions":2,"duration":60},
                 {"uuid":"s2","name":"Multiple Choice","questions":5,"duration":30}]}
    """#
    let test = try? JSONDecoder().decode(Test.self, from: Data(json.utf8))
    return NavigationStack {
        if let test {
            TestDetailView(test: test, account: Account(label: "Demo", token: "demo"))
        }
    }
}
