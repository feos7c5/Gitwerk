import SwiftUI

/// Neuen Pull/Merge Request für den aktuellen Branch anlegen.
struct CreatePullRequestView: View {
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var target = ""
    @State private var draft = false
    @State private var pushFirst = true
    @State private var isWorking = false
    @State private var isSuggesting = false
    @State private var error: String?
    @State private var commits: [CommitInfo] = []

    private var kind: ForgeKind { model.team.forge?.kind ?? .github }
    private var source: String { model.head.branchName ?? "" }
    private var remoteName: String {
        model.remotes.first { $0.name == "origin" }?.name ?? model.remotes.first?.name ?? "origin"
    }
    private var targetCandidates: [String] {
        model.remoteBranches
            .filter { $0.name.hasPrefix(remoteName + "/") && $0.shortName != "HEAD" && $0.shortName != source }
            .map(\.shortName)
    }
    private var needsPush: Bool { model.head.upstream == nil || model.head.ahead > 0 }

    var body: some View {
        NavigationStack {
            withToolbar(formContent)
                .disabled(isWorking)
                .task { await prepare() }
                .onChange(of: target) { _, _ in Task { await loadCommits() } }
        }
    }

    private var formContent: some View {
        Form {
            branchesSection
            textSection
            optionsSection
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
        }
    }

    private var branchesSection: some View {
        Section {
            LabeledContent("Von", value: source)
            Picker("Nach", selection: $target) {
                ForEach(targetCandidates, id: \.self) { Text($0).tag($0) }
            }
        } header: {
            Text("Branches")
        } footer: {
            Text("Die Änderungen aus „\(source)“ sollen in „\(target)“ übernommen werden.")
        }
    }

    private var textSection: some View {
        Section {
            TextField("Titel", text: $title, axis: .vertical)
                .font(.headline)
                .lineLimit(1...3)
            TextField("Beschreibung (Markdown)", text: $details, axis: .vertical)
                .lineLimit(5...14)
            Button {
                Task { await suggest() }
            } label: {
                HStack {
                    Label(isSuggesting ? "Wird auf dem Gerät erstellt …" : "Text vorschlagen lassen", systemImage: "sparkles")
                    if isSuggesting { Spacer(); ProgressView() }
                }
            }
            .disabled(isSuggesting || !AIAssistant.isAvailable || commits.isEmpty)
        } header: {
            Text("Worum geht es?")
        }
    }

    private var optionsSection: some View {
        Section {
            Toggle("Als Entwurf anlegen", isOn: $draft)
            if needsPush {
                Toggle("Branch vorher pushen", isOn: $pushFirst)
            }
        } footer: {
            Text("\(commits.count) Commits werden vorgeschlagen. Ein Entwurf zeigt: Das ist noch nicht fertig.")
        }
    }

    private var canCreate: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !target.isEmpty && !isWorking
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Neuer \(kind.pullRequestShort)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Erstellen", systemImage: "checkmark", role: .confirm) {
                        Task { await create() }
                    }
                    .disabled(!canCreate)
                }
            }
    }

    private func prepare() async {
        await model.team.loadDefaultBranch()
        if target.isEmpty {
            let preferred = model.team.defaultBranch ?? "main"
            let candidates = targetCandidates
            target = candidates.contains(preferred) ? preferred : (candidates.first ?? preferred)
        }
        await loadCommits()
        if title.isEmpty, commits.count == 1 { title = commits[0].summary; details = commits[0].body }
    }

    private func loadCommits() async {
        guard !target.isEmpty else { return }
        commits = await model.commitsAhead(of: "refs/remotes/\(remoteName)/\(target)")
    }

    private func suggest() async {
        isSuggesting = true
        defer { isSuggesting = false }
        let diffs = await model.diffs(forCommits: commits.map(\.id))
        do {
            let text = try await AIAssistant.describePullRequest(commits: commits, diffs: diffs)
            let lines = text.components(separatedBy: "\n")
            title = lines.first?.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces)) ?? title
            details = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func create() async {
        guard let client = model.team.client else { return }
        isWorking = true
        defer { isWorking = false }
        if needsPush && pushFirst {
            await model.push()
            if model.head.upstream == nil {
                error = "Der Branch konnte nicht gepusht werden."
                return
            }
        }
        do {
            let pull = try await client.createPullRequest(title: title.trimmingCharacters(in: .whitespaces), body: details,
                                                         source: source, target: target, draft: draft)
            model.show(message: "\(kind.pullRequestName) \(kind.numberPrefix)\(pull.number) erstellt.")
            await model.team.loadPulls()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Neues Issue anlegen.
struct CreateIssueView: View {
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Titel", text: $title, axis: .vertical)
                        .font(.headline)
                        .lineLimit(1...3)
                    TextField("Beschreibung (Markdown)", text: $details, axis: .vertical)
                        .lineLimit(6...16)
                } footer: {
                    Text("Tipp: Beschreibe, was passiert, was du erwartet hättest und wie man es nachstellen kann.")
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Neues Issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Erstellen", systemImage: "checkmark", role: .confirm) {
                        Task { await create() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                }
            }
            .disabled(isWorking)
        }
        .presentationDetents([.medium, .large])
    }

    private func create() async {
        guard let client = model.team.client else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let issue = try await client.createIssue(title: title.trimmingCharacters(in: .whitespaces), body: details)
            model.show(message: "Issue #\(issue.number) erstellt.")
            await model.team.loadIssues()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
