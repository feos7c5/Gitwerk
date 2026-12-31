import SwiftUI

struct CommitComposerView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    let model: RepositoryModel

    @State private var summary = ""
    @State private var details = ""
    @State private var amend = false
    @State private var stageAll = false
    @State private var pushAfter = false
    @State private var isCommitting = false
    @State private var isSuggesting = false
    @State private var secretFindings: [SecretFinding] = []
    @State private var showSecretWarning = false
    @FocusState private var summaryFocused: Bool

    private var message: String {
        let body = details.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? summary : summary + "\n\n" + body
    }

    private var offersStageAll: Bool { model.staged.isEmpty && !amend }
    private var stagesAll: Bool { stageAll && offersStageAll }

    private var canCommit: Bool {
        !summary.trimmingCharacters(in: .whitespaces).isEmpty && settings.identity.isValid && !isCommitting
            && (amend || stagesAll || !model.staged.isEmpty || model.head.state == .merge)
    }

    var body: some View {
        NavigationStack {
            withLifecycle(withToolbar(formContent))
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isCommitting)
        .sheet(isPresented: $showSecretWarning) {
            SecretWarningView(findings: secretFindings, actionTitle: String(localized: "committen")) {
                performCommit(acknowledged: true)
            }
        }
    }

    private var counterColor: Color {
        if summary.count > 72 { return Theme.deleted }
        if summary.count > 50 { return Theme.modified }
        return .secondary
    }

    private var suggestTitle: String {
        isSuggesting ? String(localized: "Wird auf dem Gerät erstellt …") : String(localized: "Nachricht vorschlagen lassen")
    }

    /// Beim ersten Commit fehlen Name/E-Mail noch – direkt hier eintragen statt in die Einstellungen zu schicken.
    @State private var needsAuthor = false

    @ViewBuilder
    private var authorSection: some View {
        @Bindable var settings = settings
        Section {
            TextField("Dein Name", text: $settings.authorName)
                .textContentType(.name)
            TextField("Deine E-Mail", text: $settings.authorEmail)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Wer speichert diesen Stand?")
        }
    }

    private var identityText: String {
        "\(settings.identity.name) <\(settings.identity.email)>"
    }

    private var formContent: some View {
        Form {
            if needsAuthor { authorSection }
            messageSection
            contentSection
            stagedSection
        }
    }

    private var messageSection: some View {
        Section {
            TextField("Zusammenfassung", text: $summary, axis: .vertical)
                .focused($summaryFocused)
                .lineLimit(1...3)
            TextField("Beschreibung (optional)", text: $details, axis: .vertical)
                .lineLimit(4...12)
            Button {
                Task { await suggestMessage() }
            } label: {
                HStack {
                    Label(suggestTitle, systemImage: "sparkles")
                    if isSuggesting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isSuggesting || !AIAssistant.isAvailable)
            if let reason = AIAssistant.unavailableReason {
                Text(reason).font(.rowDetail).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("Was hast du geändert?")
                HelpButton(topic: .commit)
            }
        } footer: {
            messageFooter
        }
    }

    private var messageFooter: some View {
        HStack {
            Text("\(summary.count)/72")
                .monospacedDigit()
                .foregroundStyle(counterColor)
            Spacer()
            if settings.identity.isValid {
                Text(identityText)
                    .lineLimit(1)
            }
        }
    }

    private var contentSection: some View {
        Section("Inhalt") {
            if offersStageAll {
                Toggle("Alle Änderungen stagen", isOn: $stageAll)
            } else {
                LabeledContent("Gestagte Dateien", value: "\(model.staged.count)")
            }
            Toggle("Letzten Commit ändern (Amend)", isOn: $amend)
                .disabled(model.head.isUnborn)
            Toggle("Danach pushen", isOn: $pushAfter)
                .disabled(model.remotes.isEmpty)
        }
    }

    @ViewBuilder
    private var stagedSection: some View {
        if !model.staged.isEmpty {
            Section("Gestaged") {
                ForEach(model.staged) { entry in
                    HStack {
                        StatusBadge(kind: entry.indexStatus ?? .modified)
                        Text(entry.path)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle(amend ? String(localized: "Commit ändern") : "Commit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Commit", systemImage: "checkmark", role: .confirm) {
                        commit()
                    }
                    .disabled(!canCommit)
                }
            }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .onChange(of: amend) { _, isOn in
                if isOn && summary.isEmpty, let last = model.commits.first {
                    summary = last.summary
                    details = last.body
                }
            }
            .onAppear { prefill() }
    }

    private func prefill() {
        needsAuthor = !settings.identity.isValid
        pushAfter = settings.pushAfterCommit && !model.remotes.isEmpty
        if summary.isEmpty && !model.draftCommitMessage.isEmpty {
            let parts = model.draftCommitMessage.components(separatedBy: "\n\n")
            summary = parts.first ?? ""
            details = parts.dropFirst().joined(separator: "\n\n")
        } else if summary.isEmpty && model.head.state == .merge {
            summary = String(localized: "Merge-Konflikte gelöst")
        }
        summaryFocused = true
    }

    private func suggestMessage() async {
        isSuggesting = true
        defer { isSuggesting = false }
        let diffs = await model.diffsForCommit(includeUnstaged: stagesAll || model.staged.isEmpty)
        guard !diffs.isEmpty else {
            model.show(message: String(localized: "Keine Änderungen gefunden."))
            return
        }
        do {
            let text = try await AIAssistant.commitMessage(for: diffs)
            let parts = text.components(separatedBy: "\n")
            summary = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
            details = parts.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            model.show(error)
        }
    }

    private func commit() {
        guard settings.scanSecrets else {
            performCommit(acknowledged: false)
            return
        }
        isCommitting = true
        Task {
            let findings = await model.stagedSecrets(includeUnstaged: stagesAll)
            isCommitting = false
            if findings.isEmpty {
                performCommit(acknowledged: false)
            } else {
                secretFindings = findings
                showSecretWarning = true
            }
        }
    }

    private func performCommit(acknowledged: Bool) {
        isCommitting = true
        let message = self.message
        Task {
            let ok = await model.commit(message: message, amend: amend, stageAllFirst: stagesAll,
                                        identity: settings.identity, pushAfterwards: pushAfter,
                                        secretsAcknowledged: acknowledged)
            isCommitting = false
            if ok { dismiss() }
        }
    }
}
