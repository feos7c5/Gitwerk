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
    @State private var reviews: [ForgeReview] = []
    @State private var showReviewers = false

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
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.deleted).font(.note) }
            }

            reviewSection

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
            ForEach(ci.checks) { check in
                if let client = model.team.client { CheckLink(check: check, client: client) } else { CheckRow(check: check) }
            }
            if let forge, let sha = pull.headSHA, ci.overall?.isFinished == false {
                CIWatchButton(forge: forge, sha: sha, repositoryName: model.name, isFinished: false)
            }
        }
    }

    private var filesHeader: String {
        let adds = files.reduce(0) { $0 + $1.additions }
        let dels = files.reduce(0) { $0 + $1.deletions }
        return String(localized: "\(files.count) Dateien · +\(adds) −\(dels)")
    }

    private var filesSection: some View {
        Section {
            if isLoading && files.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(files) { file in
                NavigationLink(value: RepositoryRoute.review(pull, focus: file.newPath)) {
                    HStack(spacing: 10) {
                        StatusBadge(kind: file.kind)
                        Text(file.displayPath).lineLimit(1).truncationMode(.head)
                        Spacer()
                        DiffCount(file: file)
                    }
                }
            }
        } header: {
            Text(filesHeader)
        }
    }

    private var reviewSection: some View {
        Section("Review") {
            NavigationLink(value: RepositoryRoute.review(pull, focus: nil)) {
                Label("Code ansehen und kommentieren", systemImage: "text.bubble")
            }
            ForEach(reviews) { review in
                HStack(spacing: 10) {
                    Image(systemName: review.verdict.systemImage)
                        .foregroundStyle(review.verdict == .approve ? Theme.added : review.verdict == .requestChanges ? Theme.deleted : Color.secondary)
                    Text(review.author)
                    Spacer()
                    Text(review.verdict == .approve ? String(localized: "Genehmigt") : review.verdict == .requestChanges ? String(localized: "Änderungen nötig") : String(localized: "Kommentiert"))
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
            }
            if pull.state == .open, model.team.client?.isAuthenticated ?? false {
                ForgeOptionRow(title: "Reviewer", systemImage: "person.badge.plus", values: pull.reviewers) { showReviewers = true }
            }
            let waiting = pull.reviewers.filter { name in !reviews.contains { $0.author == name } }
            if !waiting.isEmpty {
                Label("Wartet auf \(waiting.joined(separator: ", "))", systemImage: "clock")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var canSendComment: Bool {
        !newComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking
    }

    private var conversationSection: some View {
        Section("Unterhaltung (\(comments.count))") {
            ForEach(comments) { CommentRow(comment: $0) }
            HStack(alignment: .bottom) {
                TextField("Kommentar schreiben", text: $newComment, axis: .vertical)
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
                    AIActionButton(title: String(localized: "Zusammenfassen"), compact: true) {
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
            .sheet(isPresented: $showReviewers) {
                if let client = model.team.client {
                    let author = pull.author.lowercased()
                    ForgeOptionPicker(title: "Reviewer", current: pull.reviewers) {
                        try await client.members().filter { $0.name.lowercased() != author }
                    } save: {
                        try await client.setReviewers($0, pull: pull)
                        await load()
                    }
                }
            }
            .alert("\(kind.pullRequestName) mergen?", isPresented: mergeDialogShown) {
                Button("Abbrechen", role: .cancel) {}
                if let method = pendingMerge {
                    Button(method.label) { Task { await merge(method) } }
                }
            } message: {
                Text("Die Änderungen aus „\(pull.sourceBranch)“ werden in „\(pull.targetBranch)“ übernommen.")
            }
    }

    // MARK: Abschnitte

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label(pull.state.label, systemImage: pull.state.systemImage)
                        .font(.badge)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(pull.state.color, in: .capsule)
                    if pull.isDraft {
                        Text("Entwurf").font(.badge)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.gray.opacity(0.2), in: .capsule)
                    }
                    Spacer()
                }
                Text(pull.title).font(.detailTitle)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(pull.sourceBranch).bold()
                    Image(systemName: "arrow.right")
                    Text(pull.targetBranch).bold()
                }
                .font(.code)
                .foregroundStyle(.secondary)
                HStack {
                    Text(pull.author)
                    if let created = pull.createdAt {
                        Text("· \(created, format: .relative(presentation: .named))")
                    }
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
                if !pull.body.isEmpty {
                    Divider()
                    MarkdownText(pull.body)
                        .font(.note)
                }
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Menu {
                ForEach(MergeMethod.allCases) { method in
                    Button(method.label) { pendingMerge = method }
                }
            } label: {
                Label("Mergen", systemImage: "arrow.triangle.merge")
            }
            if pull.isFromFork {
                Label("Stammt aus einem Fork – zum Auschecken bitte im Browser öffnen.", systemImage: "tuningfork")
                    .font(.note)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await checkoutLocally() }
                } label: {
                    Label("Lokal auschecken", systemImage: "arrow.down.to.line")
                }
            }
            Button(role: .destructive) {
                Task { await setOpen(false) }
            } label: {
                Label("Schließen, ohne zu mergen", systemImage: "xmark.circle")
            }
        } header: {
            Text("Aktionen")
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
            reviews = (try? await client.reviews(number)) ?? reviews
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
        await perform(String(localized: "Kommentar gesendet.")) { try await $0.comment(onPullRequest: pull.number, body: text) }
        if error == nil { newComment = "" }
    }

    private func merge(_ method: MergeMethod) async {
        if settings.confirmPush {
            guard await DeviceAuth.authenticate(reason: String(localized: "Mergen bestätigen")) else { return }
        }
        await perform(String(localized: "Gemergt")) {
            try await $0.merge(pull.number, method: method)
        }
    }

    private func setOpen(_ open: Bool) async {
        await perform(open ? String(localized: "Wieder geöffnet.") : String(localized: "Geschlossen.")) { try await $0.setPullRequest(pull.number, open: open) }
    }

    private func checkoutLocally() async {
        let remote = model.remotes.first { $0.name == "origin" }?.name ?? model.remotes.first?.name ?? "origin"
        await model.fetch()
        if let branch = model.localBranches.first(where: { $0.name == pull.sourceBranch }) {
            await model.checkout(branch)
        } else if let branch = model.remoteBranches.first(where: { $0.name == "\(remote)/\(pull.sourceBranch)" }) {
            await model.checkout(branch)
        } else {
            error = String(localized: "Branch „\(pull.sourceBranch)“ wurde auf dem Server nicht gefunden.")
        }
    }
}

struct CommentRow: View {
    let comment: ForgeComment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "person.circle.fill").foregroundStyle(.secondary)
                Text(comment.author)
                Spacer()
                if let date = comment.createdAt {
                    Text(date, format: .relative(presentation: .named))
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
            }
            MarkdownText(comment.body).font(.note)
        }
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
