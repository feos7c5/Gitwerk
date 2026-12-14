import SwiftUI

/// Details eines Pull/Merge Requests: Beschreibung, KI-Zusammenfassung, CI, Dateien, Kommentare und Aktionen.
struct PullRequestDetailView: View {
    let model: RepositoryModel
    @State var pull: ForgePullRequest

    @Environment(\.appSettings) private var settings
    @State private var files: [FileDiff] = []
    @State private var comments: [ForgeComment] = []
    @State private var ci: ForgeCIStatus?
    @State private var newComment = ""
    @State private var isWorking = false
    @State private var isLoading = true
    @State private var error: String?
    @State private var pendingMerge: MergeMethod?
    @State private var showRequestChanges = false
    @State private var reviewText = ""

    private var forge: ForgeRepo? { model.team.forge }
    private var kind: ForgeKind { forge?.kind ?? .github }

    var body: some View {
        withDialogs(withToolbar(listContent))
            .disabled(isWorking)
    }

    private var listContent: some View {
        List {
            headerSection

            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote) }
            }

            if pull.state == .open {
                actionsSection
            }

            if let ci, !ci.checks.isEmpty {
                ciSection(ci)
            }

            filesSection
            conversationSection
        }
    }

    private func ciSection(_ ci: ForgeCIStatus) -> some View {
        Section("Automatische Prüfungen") {
            CIOverviewRow(status: ci)
            ForEach(ci.checks) { CheckRow(check: $0) }
            if let forge, let sha = pull.headSHA, ci.overall?.isFinished == false {
                CIWatchButton(forge: forge, sha: sha, repositoryName: model.name, isFinished: false)
            }
        }
    }

    private var filesHeader: String {
        let adds = files.reduce(0) { $0 + $1.additions }
        let dels = files.reduce(0) { $0 + $1.deletions }
        return "\(files.count) Dateien · +\(adds) −\(dels)"
    }

    private var filesSection: some View {
        Section {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(files) { file in
                fileRow(file)
            }
        } header: {
            Text(filesHeader)
        }
    }

    private func fileRow(_ file: FileDiff) -> some View {
        let title = (file.newPath as NSString).lastPathComponent
        return NavigationLink(value: RepositoryRoute.fileDiff(file, title: title)) {
            HStack(spacing: 10) {
                StatusBadge(kind: file.kind)
                Text(file.displayPath)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
                Text("+\(file.additions)").foregroundStyle(Theme.added)
                Text("−\(file.deletions)").foregroundStyle(Theme.deleted)
            }
            .font(.subheadline.monospacedDigit())
        }
    }

    private var canSendComment: Bool {
        !newComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking
    }

    private var conversationSection: some View {
        Section("Unterhaltung (\(comments.count))") {
            ForEach(comments) { CommentRow(comment: $0) }
            HStack(alignment: .bottom) {
                TextField("Kommentar schreiben …", text: $newComment, axis: .vertical)
                    .lineLimit(1...6)
                Button {
                    Task { await sendComment() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(!canSendComment)
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("\(kind.numberPrefix)\(pull.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AIActionButton(title: "Zusammenfassen", compact: true) {
                        try await AIAssistant.summarizePullRequest(title: pull.title, body: pull.body, diffs: files)
                    }
                    .disabled(files.isEmpty)
                }
                if let url = pull.webURL {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url)
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
    }

    private var mergeDialogShown: Binding<Bool> {
        Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } })
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .alert("\(kind.pullRequestName) mergen?", isPresented: mergeDialogShown) {
                Button("Abbrechen", role: .cancel) {}
                if let method = pendingMerge {
                    Button(method.label) { Task { await merge(method) } }
                }
            } message: {
                Text("Die Änderungen aus „\(pull.sourceBranch)“ werden in „\(pull.targetBranch)“ übernommen.")
            }
            .alert("Änderungen anfordern", isPresented: $showRequestChanges) {
                TextField("Was soll geändert werden?", text: $reviewText)
                Button("Senden") { Task { await review(.requestChanges, body: reviewText) } }
                Button("Abbrechen", role: .cancel) {}
            }
    }

    // MARK: Abschnitte

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label(pull.state.label, systemImage: pull.state.systemImage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(pull.state.color, in: .capsule)
                    if pull.isDraft {
                        Text("Entwurf").font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.gray.opacity(0.2), in: .capsule)
                    }
                    Spacer()
                }
                Text(pull.title).font(.title3.weight(.semibold))
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(pull.sourceBranch).bold()
                    Image(systemName: "arrow.right")
                    Text(pull.targetBranch).bold()
                }
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                HStack {
                    Text(pull.author)
                    if let created = pull.createdAt {
                        Text("· \(created, format: .relative(presentation: .named))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if !pull.body.isEmpty {
                    Divider()
                    MarkdownText(pull.body)
                        .font(.subheadline)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var actionsSection: some View {
        Section {
            HStack(spacing: 10) {
                Button {
                    Task { await review(.approve, body: "") }
                } label: {
                    Label("Genehmigen", systemImage: "hand.thumbsup.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                Menu {
                    ForEach(MergeMethod.allCases) { method in
                        Button(method.label) { pendingMerge = method }
                    }
                } label: {
                    Label("Mergen", systemImage: "arrow.triangle.merge").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.purple)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            Button {
                reviewText = ""
                showRequestChanges = true
            } label: {
                Label("Änderungen anfordern …", systemImage: "exclamationmark.bubble")
            }
            if pull.isFromFork {
                Label("Stammt aus einem Fork – zum Auschecken bitte im Browser öffnen.", systemImage: "tuningfork")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await checkoutLocally() }
                } label: {
                    Label("Lokal auschecken und ausprobieren", systemImage: "arrow.down.to.line")
                }
            }
            Button(role: .destructive) {
                Task { await setOpen(false) }
            } label: {
                Label("Schließen, ohne zu mergen", systemImage: "xmark.circle")
            }
        } header: {
            Text("Aktionen")
        } footer: {
            Text("„Genehmigen“ heißt: Ich habe es angesehen und finde es gut. „Mergen“ übernimmt die Änderungen in „\(pull.targetBranch)“.")
        }
    }

    // MARK: Aktionen

    private func load() async {
        guard let client = model.team.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let number = pull.number
            async let detail = client.pullRequest(number)
            async let diff = client.pullRequestDiff(number)
            async let notes = client.pullRequestComments(number)
            pull = try await detail
            files = (try? await diff) ?? files
            comments = (try? await notes) ?? comments
            if let sha = pull.headSHA {
                ci = try? await client.ciStatus(sha: sha)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func perform(_ success: String, _ work: (ForgeClient) async throws -> Void) async {
        guard let client = model.team.client else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(client)
            model.show(message: success)
            error = nil
            await load()
            await model.team.loadPulls()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func sendComment() async {
        let text = newComment.trimmingCharacters(in: .whitespacesAndNewlines)
        await perform("Kommentar gesendet.") { try await $0.comment(onPullRequest: pull.number, body: text) }
        if error == nil { newComment = "" }
    }

    private func review(_ verdict: ReviewVerdict, body: String) async {
        let message = verdict == .approve ? "Genehmigt." : "Änderungen angefordert."
        await perform(message) { try await $0.review(pull.number, verdict: verdict, body: body) }
    }

    private func merge(_ method: MergeMethod) async {
        if settings.confirmPush {
            guard await DeviceAuth.authenticate(reason: "Mergen bestätigen") else { return }
        }
        await perform("Gemergt! Tipp: Mit „Pull“ holst du das Ergebnis aufs Gerät.") {
            try await $0.merge(pull.number, method: method)
        }
    }

    private func setOpen(_ open: Bool) async {
        await perform(open ? "Wieder geöffnet." : "Geschlossen.") { try await $0.setPullRequest(pull.number, open: open) }
    }

    private func checkoutLocally() async {
        let remote = model.remotes.first { $0.name == "origin" }?.name ?? model.remotes.first?.name ?? "origin"
        await model.fetch()
        if let branch = model.localBranches.first(where: { $0.name == pull.sourceBranch }) {
            await model.checkout(branch)
        } else if let branch = model.remoteBranches.first(where: { $0.name == "\(remote)/\(pull.sourceBranch)" }) {
            await model.checkout(branch)
        } else {
            error = "Branch „\(pull.sourceBranch)“ wurde auf dem Server nicht gefunden."
        }
    }
}

struct CommentRow: View {
    let comment: ForgeComment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "person.circle.fill").foregroundStyle(.secondary)
                Text(comment.author).font(.subheadline.weight(.semibold))
                Spacer()
                if let date = comment.createdAt {
                    Text(date, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            MarkdownText(comment.body).font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

/// Zeigt Markdown (Fett, Kursiv, Links, Code) direkt als Text an.
struct MarkdownText: View {
    let source: String
    init(_ source: String) { self.source = source }

    var body: some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: source, options: options) {
            Text(attributed).textSelection(.enabled)
        } else {
            Text(source).textSelection(.enabled)
        }
    }
}
