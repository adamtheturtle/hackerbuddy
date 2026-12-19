//
//  AccountEditor.swift
//  hackerbuddy-macos
//

import BuddyAppKit
import BuddyDesignSystem
import HackerRankKit
import SwiftUI

nonisolated enum AccountScopeProbeResult {
    case authorized
    case refused
    case unavailable
}

nonisolated enum AccountScopeAssessment {
    private static let allRefusedWarning = "This token reached HackerRank but was refused for tests, " +
        "questions, interviews, people, and teams. It may be expired or scoped too narrowly to be useful."

    static func warning(_ results: [(name: String, result: AccountScopeProbeResult)]) -> String? {
        let refused = results.filter { $0.result == .refused }.map(\.name)
        let unavailable = results.filter { $0.result == .unavailable }.map(\.name)
        guard !refused.isEmpty || !unavailable.isEmpty else { return nil }

        if refused.count == results.count {
            return allRefusedWarning
        }

        var messages: [String] = []
        if !refused.isEmpty {
            messages.append("This token works, but isn't authorized for: \(refused.joined(separator: ", ")).")
        }
        if !unavailable.isEmpty {
            messages.append(
                "Access couldn't be verified for: \(unavailable.joined(separator: ", ")). " +
                    "Check your connection and validate again."
            )
        }
        return messages.joined(separator: " ")
    }

    static func identityWarning(_ result: AccountScopeProbeResult) -> String? {
        switch result {
        case .authorized:
            nil
        case .refused:
            "This token works, but isn't authorized to read current-user details."
        case .unavailable:
            "Current-user details couldn't be verified. You can still save this validated token."
        }
    }
}

// A flat, Mail-style editor for adding or editing a HackerRank account.
// swiftlint:disable:next type_body_length
struct AccountEditor: View {
    @Environment(AccountStore.self) private var store
    @Environment(AccountHealthMonitor.self) private var health
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let existing: Account?
    let embedded: Bool
    let onFinish: ((Account.ID?) -> Void)?
    let onDirtyChange: ((Bool) -> Void)?

    @State private var label: String
    @State private var token: String
    @State private var scimToken: String
    @State private var baseURLOverride: String
    @State private var userEmail: String
    @State private var selectedIcon: String
    @State private var selectedTintHex: String?
    @State private var validation: CredentialValidationState = .idle
    @State private var connectionExpanded: Bool
    @State private var isTokenRevealed = false
    @State private var scopeWarning: String?
    @State private var validationTask: Task<Void, Never>?
    @State private var validationGeneration = 0
    @State private var savedDraft: DraftFingerprint

    private let initialToken: String
    private let initialBaseURLOverride: String

    init(
        existing: Account? = nil,
        embedded: Bool = false,
        onFinish: ((Account.ID?) -> Void)? = nil,
        onDirtyChange: ((Bool) -> Void)? = nil
    ) {
        let initialDraft = DraftFingerprint(account: existing)
        self.existing = existing
        self.embedded = embedded
        self.onFinish = onFinish
        self.onDirtyChange = onDirtyChange
        _label = State(initialValue: existing?.label ?? "")
        _token = State(initialValue: existing?.token ?? "")
        _connectionExpanded = State(initialValue: existing?.scimToken?.isEmpty == false
            || existing?.baseURLOverride?.isEmpty == false)
        _scimToken = State(initialValue: existing?.scimToken ?? "")
        _baseURLOverride = State(initialValue: existing?.baseURLOverride ?? "")
        _userEmail = State(initialValue: existing?.userEmail ?? "")
        _selectedIcon = State(initialValue: existing?.displayIcon ?? Account.defaultIconSymbol)
        _selectedTintHex = State(initialValue: existing?.tintHex)
        _savedDraft = State(initialValue: initialDraft)
        initialToken = Self.normalizedCredential(existing?.token)
        initialBaseURLOverride = Self.normalizedCredential(existing?.baseURLOverride)
    }

    var body: some View {
        editorForm
            .frame(minWidth: embedded ? nil : 460, minHeight: embedded ? nil : 280, alignment: .top)
            .navigationTitle(existing == nil ? "Add Account" : "Edit Account")
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .disabled(!canSave)
                    }
                }
            }
            .onChange(of: token) { _, _ in credentialsChanged() }
            .onChange(of: baseURLOverride) { _, _ in credentialsChanged() }
            .onChange(of: currentDraft) { _, draft in
                onDirtyChange?(draft != savedDraft)
            }
            .onAppear {
                onDirtyChange?(currentDraft != savedDraft)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    isTokenRevealed = false
                }
            }
            .onDisappear { cancelOutstandingWork() }
    }

    private var editorForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            formFields
            validationBanner
            scopeWarningBanner
            actionRow
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var connectionFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldRow("Provisioning token") {
                SecureField("Optional SCIM token", text: $scimToken)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .accessibilityLabel("Provisioning token")
                    .help("A separate SCIM credential for user and group provisioning. Stored in Keychain.")
            }

            fieldRow("Base URL") {
                TextField("", text: $baseURLOverride, prompt: Text(Account.defaultBaseURL.absoluteString))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Base URL")
                    .help("Override only for regional HackerRank deployments. Leave blank to use the default.")
            }
        }
        .padding(.top, 8)
    }

    private var formFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            fieldRow("Personal access token") {
                HStack(spacing: 6) {
                    Group {
                        if isTokenRevealed {
                            TextField("", text: $token, prompt: Text("Paste your token"))
                        } else {
                            SecureField("", text: $token, prompt: Text("Paste your token"))
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .accessibilityLabel("Personal access token")

                    Button {
                        toggleReveal()
                    } label: {
                        Image(systemName: isTokenRevealed ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(isTokenRevealed ? "Hide the token" : "Show the token")
                    .accessibilityLabel(isTokenRevealed ? "Hide token" : "Show token")
                }
            }

            fieldRow("") {
                GetTokenLink().font(.callout)
            }

            DisclosureGroup(isExpanded: Binding(
                get: { connectionExpanded },
                set: { connectionExpanded = $0 }
            )) {
                connectionFields
            } label: {
                Label("Provisioning and regional server", systemImage: "network")
            }

            if isEditing || isValidated {
                fieldRow("Description") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("", text: $label, prompt: Text(defaultLabel))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Description")
                            .onChange(of: label) { _, value in
                                label = Account.limitedLabel(value)
                            }
                        if duplicateLabelMessage() != nil {
                            Text("Choose a different description for this account.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                fieldRow("Icon", alignment: .center) {
                    AccountIconPicker(
                        selectedIcon: $selectedIcon,
                        tint: selectedTintHex.flatMap(Color.init(accountHex:)) ?? .accentColor
                    )
                }

                fieldRow("Color", alignment: .center) {
                    HStack(spacing: 10) {
                        ForEach(AccountAppearance.tints) { option in
                            let color = option.hex.flatMap(Color.init(accountHex:)) ?? Color.accentColor
                            Button {
                                selectedTintHex = option.hex
                            } label: {
                                Circle()
                                    .fill(color)
                                    .frame(width: 22, height: 22)
                                    .overlay {
                                        if selectedTintHex == option.hex {
                                            Circle().strokeBorder(.primary, lineWidth: 2)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(option.name)
                            .accessibilityLabel(option.name)
                            .accessibilityAddTraits(
                                selectedTintHex == option.hex ? [.isButton, .isSelected] : .isButton
                            )
                        }
                    }
                }

                fieldRow("") {
                    Button("Reset") {
                        selectedIcon = Account.defaultIconSymbol
                        selectedTintHex = nil
                    }
                    .buttonStyle(.borderless)
                    .help("Use the default icon and color.")
                    .opacity(hasCustomAppearance ? 1 : 0)
                    .disabled(!hasCustomAppearance)
                    .accessibilityHidden(!hasCustomAppearance)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionRow: some View {
        HStack {
            Spacer()
            if !(embedded && isEditing) {
                Button("Cancel", role: .cancel) { cancel() }
                    .keyboardShortcut(.cancelAction)
            }
            validateButton
            if embedded {
                Button(isEditing ? "Save Changes" : "Add Account") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
    }

    @ViewBuilder private var validateButton: some View {
        // Style off "do the credentials still need validating" rather than `canSave`,
        // which flips false *while* validating and made the button flash prominent
        // mid-validation on an already-saveable account.
        if isValidated || credentialsUnchanged {
            Button("Validate") { startValidation() }
                .buttonStyle(.bordered)
                .disabled(validateDisabled)
        } else {
            Button("Validate") { startValidation() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(validateDisabled)
        }
    }

    private func fieldRow(
        _ title: LocalizedStringKey,
        alignment: VerticalAlignment = .firstTextBaseline,
        @ViewBuilder content: () -> some View
    ) -> some View {
        HStack(alignment: alignment, spacing: 10) {
            Text(title)
                .lineLimit(1)
                .frame(width: 150, alignment: .trailing)
                .foregroundStyle(.secondary)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var validationBanner: some View {
        // ValidationStatusBanner resolves to EmptyView when idle (and after a
        // success), and SwiftUI drops layout modifiers around an empty view — so a
        // bare `.frame(minHeight:)` reserved nothing and the action row jumped down
        // when validation started and back up when it finished. Anchor the banner
        // over an always-present clear placeholder to genuinely hold the space.
        ZStack(alignment: .leading) {
            Color.clear.frame(height: 20)
            ValidationStatusBanner(validation, validating: "Validating token...")
        }
    }

    @ViewBuilder private var scopeWarningBanner: some View {
        if let scopeWarning {
            Label(scopeWarning, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
        }
    }

    private var trimmedLabel: String {
        label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedToken: String {
        Self.normalizedCredential(token)
    }

    private var trimmedOverride: String {
        Self.normalizedCredential(baseURLOverride)
    }

    private var trimmedEmail: String {
        userEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isEditing: Bool {
        existing != nil
    }

    private var isValidated: Bool {
        if case .valid = validation {
            return true
        }
        return false
    }

    private var validateDisabled: Bool {
        trimmedToken.isEmpty || validation == .validating
    }

    private var credentialsUnchanged: Bool {
        isEditing && trimmedToken == initialToken && trimmedOverride == initialBaseURLOverride
    }

    private var canSave: Bool {
        validation != .validating && duplicateLabelMessage() == nil && (isValidated || credentialsUnchanged)
    }

    private var defaultLabel: String {
        if !trimmedEmail.isEmpty {
            return trimmedEmail
        }
        let baseURL = URL(string: trimmedOverride) ?? Account.defaultBaseURL
        return baseURL.host() ?? "HackerRank"
    }

    private var hasCustomAppearance: Bool {
        selectedIcon != Account.defaultIconSymbol || selectedTintHex != nil
    }

    private var currentDraft: DraftFingerprint {
        DraftFingerprint(
            label: label,
            token: token,
            scimToken: scimToken,
            baseURLOverride: baseURLOverride,
            userEmail: userEmail,
            selectedIcon: selectedIcon,
            selectedTintHex: selectedTintHex
        )
    }

    private var draft: Account {
        Account(
            label: trimmedLabel.isEmpty ? defaultLabel : trimmedLabel,
            token: trimmedToken,
            baseURLOverride: trimmedOverride.isEmpty ? nil : trimmedOverride,
            userEmail: trimmedEmail.isEmpty ? nil : trimmedEmail,
            iconSymbol: selectedIcon == Account.defaultIconSymbol ? nil : selectedIcon,
            tintHex: selectedTintHex,
            scimToken: Self.normalizedCredential(scimToken).isEmpty ? nil : Self.normalizedCredential(scimToken),
            id: existing?.id ?? UUID()
        )
    }

    private func credentialsChanged() {
        guard !credentialsUnchanged else { return }

        validationTask?.cancel()
        validationTask = nil
        validation = .idle
        scopeWarning = nil
    }

    private func toggleReveal() {
        if isTokenRevealed {
            isTokenRevealed = false
        } else {
            Task {
                let authenticated = await BiometricGate.authenticateForReveal(
                    settingEnabled: UserDefaults.standard.bool(forKey: BiometricAuth.revealSettingKey),
                    reason: "reveal your token"
                )
                isTokenRevealed = authenticated && scenePhase == .active
            }
        }
    }

    private func cancel() {
        cancelOutstandingWork()
        if let onFinish {
            onFinish(nil)
        } else {
            dismiss()
        }
    }

    private func save() {
        cancelOutstandingWork()
        let account = draft
        if existing == nil {
            store.add(account)
        } else {
            store.update(account)
        }
        health.clearUnauthorized(account.id)
        savedDraft = currentDraft
        onDirtyChange?(false)
        if let onFinish {
            onFinish(account.id)
        } else {
            dismiss()
        }
    }

    private func startValidation() {
        validationTask?.cancel()
        validationGeneration &+= 1
        let generation = validationGeneration
        validationTask = Task {
            await validate()
            if validationGeneration == generation {
                validationTask = nil
            }
        }
    }

    private func cancelOutstandingWork() {
        validationTask?.cancel()
        validationTask = nil
        validationGeneration &+= 1
        isTokenRevealed = false
    }

    nonisolated static func normalizedCredential(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

// MARK: - Credential validation

/// Same-file extension so the struct body stays within the lint length budget; `private`
/// state remains accessible from here.
private extension AccountEditor {
    struct DraftFingerprint: Equatable {
        let label: String
        let token: String
        let scimToken: String
        let baseURLOverride: String
        let userEmail: String
        let selectedIcon: String
        let selectedTintHex: String?

        init(account: Account?) {
            label = account?.label ?? ""
            token = account?.token ?? ""
            scimToken = account?.scimToken ?? ""
            baseURLOverride = account?.baseURLOverride ?? ""
            userEmail = account?.userEmail ?? ""
            selectedIcon = account?.displayIcon ?? Account.defaultIconSymbol
            selectedTintHex = account?.tintHex
        }

        init(
            label: String,
            token: String,
            scimToken: String,
            baseURLOverride: String,
            userEmail: String,
            selectedIcon: String,
            selectedTintHex: String?
        ) {
            self.label = label
            self.token = token
            self.scimToken = scimToken
            self.baseURLOverride = baseURLOverride
            self.userEmail = userEmail
            self.selectedIcon = selectedIcon
            self.selectedTintHex = selectedTintHex
        }
    }

    struct ValidationFingerprint: Equatable {
        let token: String
        let baseURL: URL
    }

    var currentValidationFingerprint: ValidationFingerprint {
        ValidationFingerprint(token: trimmedToken, baseURL: draft.baseURL)
    }

    func validationStillMatches(_ fingerprint: ValidationFingerprint) -> Bool {
        currentValidationFingerprint == fingerprint
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func validate() async {
        if existing == nil, let demo = Account.DemoMagicKey(typedToken: token) {
            let demoID: Account.ID? = switch demo {
            case .mockData:
                store.addDemoIfMissing()
            case .badKey:
                store.addBadKeyDemoIfMissing()
            }
            if let onFinish {
                onFinish(demoID)
            } else {
                dismiss()
            }
            return
        }

        if draft.hasMalformedBaseURLOverride {
            validation = .invalid(
                "The Base URL isn't a valid web address. Enter a full URL starting with https://, " +
                    "or leave it blank to use the standard HackerRank server."
            )
            return
        }
        if let message = duplicateAccountMessage() {
            validation = .invalid(message)
            return
        }
        if let message = duplicateLabelMessage() {
            validation = .invalid(message)
            return
        }

        let fingerprint = currentValidationFingerprint
        let account = draft
        validation = .validating
        scopeWarning = nil

        do {
            let client = HackerRankClient(account: account)
            try await client.validateToken()
            guard validationStillMatches(fingerprint), !Task.isCancelled else { return }

            let identityResult: AccountScopeProbeResult
            do {
                let signedInUser = try await currentUser(client: client)
                userEmail = signedInUser.email
                identityResult = .authorized
            } catch {
                identityResult = isUnauthorized(error) ? .refused : .unavailable
            }
            guard validationStillMatches(fingerprint), !Task.isCancelled else { return }

            if trimmedLabel.isEmpty {
                label = defaultLabel
            }

            let endpointWarning = await missingScopesWarning(client: client)
            let scopeWarnings = [
                AccountScopeAssessment.identityWarning(identityResult),
                endpointWarning
            ]
            guard validationStillMatches(fingerprint), !Task.isCancelled else { return }

            let warning = scopeWarnings.compactMap(\.self).joined(separator: " ")
            scopeWarning = warning.isEmpty ? nil : warning
            validation = .valid
        } catch {
            guard validationStillMatches(fingerprint), !Task.isCancelled else { return }

            validation = .invalid(friendlyValidationMessage(for: error))
        }
    }

    func currentUser(client: HackerRankClient) async throws -> User {
        try await client.currentUser()
    }

    func duplicateAccountMessage() -> String? {
        let candidate = draft
        let clashes = store.accounts.contains { account in
            account.id != candidate.id
                && account.token.trimmingCharacters(in: .whitespacesAndNewlines) == candidate.token
                && account.serverIdentity == candidate.serverIdentity
        }
        guard clashes else { return nil }

        return "This token is already added as another account. Each account must use a unique token."
    }

    func duplicateLabelMessage() -> String? {
        let candidateLabel = draft.label
        let clashes = store.accounts.contains { account in
            account.id != draft.id && Account.labelsConflict(account.label, candidateLabel)
        }
        guard clashes else { return nil }

        return "Another account already uses this description. Choose a unique description."
    }

    func missingScopesWarning(client: HackerRankClient) async -> String? {
        var results: [(String, AccountScopeProbeResult)] = []
        await results.append(("Tests", endpointAuthorized { _ = try await client.testsPage() }))
        guard !Task.isCancelled else { return nil }

        await results.append(("Questions", endpointAuthorized { _ = try await client.questionsPage() }))
        guard !Task.isCancelled else { return nil }

        await results.append(("Interviews", endpointAuthorized { _ = try await client.interviewsPage() }))
        guard !Task.isCancelled else { return nil }

        await results.append(("People", endpointAuthorized { _ = try await client.usersPage() }))
        guard !Task.isCancelled else { return nil }

        await results.append(("Teams", endpointAuthorized { _ = try await client.teamsPage() }))
        return AccountScopeAssessment.warning(results)
    }

    func endpointAuthorized(_ probe: () async throws -> Void) async -> AccountScopeProbeResult {
        do {
            try await probe()
            return .authorized
        } catch {
            return isUnauthorized(error) ? .refused : .unavailable
        }
    }

    func isUnauthorized(_ error: any Error) -> Bool {
        hackerRankHTTPStatus(error).map { [401, 403].contains($0) } ?? false
    }

    func friendlyValidationMessage(for error: any Error) -> String {
        if isUnauthorized(error) {
            return "HackerRank rejected this token. Check that it is a valid HackerRank for Work personal access token."
        }
        if let localized = (error as? LocalizedError)?.errorDescription {
            return localized
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return "Couldn't reach HackerRank. Check your internet connection and try again."
        }
        return "Couldn't validate this token. Try again."
    }
}

#Preview {
    NavigationStack {
        AccountEditor()
            .environment(AccountStore.hackerBuddy(isTesting: true))
            .environment(AccountHealthMonitor())
    }
} // swiftlint:disable:this file_length
