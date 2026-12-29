import SwiftUI

enum TeamTab: String, CaseIterable, Identifiable {
    case pulls, issues, ci
    var id: String { rawValue }
}

/// Bereich „Team“: Pull/Merge Requests, Issues und CI des Hosting-Dienstes.
struct TeamView: View {
    let model: RepositoryModel
    @State private var tab: TeamTab = .pulls
    @State private var showCreatePull = false
    @State private var showCreateIssue = false
    @State private var showConnect = false
    @State private var showStartBuild = false

    private var team: TeamModel { model.team }

    var body: some View {
        withSheets(withLoading(listContent))
    }

    private var listContent: some View {
        List {
            if model.remotes.isEmpty {
                ContentUnavailableView {
                    Label("Kein Server verbunden", systemImage: "person.2.slash")
                } description: {
                    Text("Pull Requests, Issues und CI gibt es, sobald das Repository mit GitHub, GitLab oder Codeberg verbunden ist (Remote hinzufügen oder klonen).")
                }
            } else if let host = team.unknownHost {
                unknownHostSection(host)
            } else if let forge = team.forge {
                forgeSections(forge)
            }
        }
    }

    private func unknownHostSection(_ host: String) -> some View {
        Section {
            ForEach(ForgeKind.allCases) { kind in
                Button(kind.label) { team.choose(kind: kind) }
            }
        } header: {
            Text("Welcher Dienst läuft auf \(host)?")
        } footer: {
            Text("Gitwerk merkt sich die Auswahl. Eigene GitLab-, Gitea- oder Forgejo-Server funktionieren genauso wie die großen Anbieter.")
        }
    }

    @ViewBuilder
    private func forgeSections(_ forge: ForgeRepo) -> some View {
        tabPickerSection(forge)

        if !team.isAuthenticated {
            Section {
                Label("Ohne Anmeldung kannst du öffentliche Inhalte lesen. Zum Kommentieren, Genehmigen und Mergen verbinde dein Konto.",
                      systemImage: "info.circle")
                    .font(.note)
                Button {
                    showConnect = true
                } label: {
                    Label("Konto verbinden", systemImage: "person.crop.circle.badge.plus")
                }
            }
        }
        if let error = team.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.deleted)
                    .font(.note)
            }
        }

        switch tab {
        case .pulls: pullsSection(forge)
        case .issues: issuesSection
        case .ci: ciSection(forge)
        }
    }

    private func tabPickerSection(_ forge: ForgeRepo) -> some View {
        let pullsLabel = "\(forge.kind.pullRequestName)s"
        let authIcon = team.isAuthenticated ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.questionmark"
        return Section {
            Picker("Bereich", selection: $tab) {
                Text(pullsLabel).tag(TeamTab.pulls)
                Text("Issues").tag(TeamTab.issues)
                Text("CI").tag(TeamTab.ci)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            HStack(spacing: 4) {
                Image(systemName: authIcon)
                Text("\(forge.kind.label) · \(forge.fullName)")
                Spacer()
                Link(destination: forge.webURL) { Image(systemName: "safari") }
            }
        }
    }

    private var showsLoadingOverlay: Bool {
        team.isLoading && team.pulls.isEmpty && team.issues.isEmpty && team.ci == nil
    }

    private var taskKey: TaskKey {
        TaskKey(tab: tab, pullFilter: team.pullFilter, issueFilter: team.issueFilter,
                forge: team.forge?.fullName, head: model.commits.first?.id)
    }

    private func withLoading(_ content: some View) -> some View {
        content
            .overlay {
                if showsLoadingOverlay {
                    ProgressView()
                }
            }
            .onAppear {
                team.configure(remotes: model.remotes)
                showRequestedTab()
            }
            .onChange(of: team.requestedTab) { showRequestedTab() }
            .onChange(of: model.remotes) { _, remotes in team.configure(remotes: remotes) }
            .task(id: taskKey) {
                await reload()
                // CI regelmäßig aktualisieren, solange etwas läuft
                while tab == .ci, !Task.isCancelled, team.ci?.overall?.isFinished == false {
                    try? await Task.sleep(for: .seconds(10))
                    await team.loadCI(sha: model.commits.first?.id)
                }
            }
            .refreshable { await reload() }
    }

    private func showRequestedTab() {
        guard let requested = team.requestedTab else { return }
        team.requestedTab = nil
        tab = requested
    }

    private func withSheets(_ content: some View) -> some View {
        content
            .sheet(isPresented: $showCreatePull) {
                CreatePullRequestView(model: model)
            }
            .sheet(isPresented: $showConnect, onDismiss: { model.team.refreshAuthentication() }) {
                OAuthLoginView(host: model.team.forge?.host)
            }
            .sheet(isPresented: $showStartBuild) {
                if let client = team.client {
                    StartBuildView(client: client, projectName: model.name, preferredBranch: model.head.branchName) {
                        model.show(message: "Build gestartet")
                    }
                }
            }
            .sheet(isPresented: $showCreateIssue) {
                CreateIssueView(model: model)
            }
    }

    private struct TaskKey: Hashable {
        let tab: TeamTab
        let pullFilter: ForgeStateFilter
        let issueFilter: ForgeStateFilter
        let forge: String?
        let head: String?
    }

    private func reload() async {
        guard team.forge != nil else { return }
        switch tab {
        case .pulls: await team.loadPulls()
        case .issues: await team.loadIssues()
        case .ci: await team.loadCI(sha: model.commits.first?.id)
        }
    }

    // MARK: Pull Requests

    @ViewBuilder
    private func pullsSection(_ forge: ForgeRepo) -> some View {
        @Bindable var team = model.team
        Section {
            Picker("Status", selection: $team.pullFilter) {
                ForEach(ForgeStateFilter.allCases) { Text($0.label).tag($0) }
            }
            Button {
                showCreatePull = true
            } label: {
                Label("Neuer \(forge.kind.pullRequestName)", systemImage: "plus.circle.fill")
            }
            .disabled(!team.isAuthenticated || model.head.branchName == nil)
        }
        Section {
            if team.pulls.isEmpty && !team.isLoading {
                Text(emptyPullsText(forge))
                    .foregroundStyle(.secondary)
            }
            ForEach(team.pulls) { pull in
                NavigationLink(value: RepositoryRoute.pullRequest(pull)) {
                    PullRequestRow(pull: pull, kind: forge.kind)
                }
            }
        } footer: {
            Text("Ein \(forge.kind.pullRequestName) ist ein Vorschlag, Änderungen aus einem Branch in einen anderen zu übernehmen. Andere können ihn ansehen, kommentieren und freigeben.")
        }
    }

    private func emptyPullsText(_ forge: ForgeRepo) -> String {
        team.pullFilter == .open ? "Keine offenen \(forge.kind.pullRequestName)s." : "Nichts gefunden."
    }

    // MARK: Issues

    @ViewBuilder
    private var issuesSection: some View {
        @Bindable var team = model.team
        Section {
            Picker("Status", selection: $team.issueFilter) {
                ForEach(ForgeStateFilter.allCases) { Text($0.label).tag($0) }
            }
            Button {
                showCreateIssue = true
            } label: {
                Label("Neues Issue", systemImage: "plus.circle.fill")
            }
            .disabled(!team.isAuthenticated)
        }
        Section {
            if team.issues.isEmpty && !team.isLoading {
                Text("Keine Issues gefunden.").foregroundStyle(.secondary)
            }
            ForEach(team.issues) { issue in
                NavigationLink(value: RepositoryRoute.issue(issue)) {
                    IssueRow(issue: issue)
                }
            }
        } footer: {
            Text("Issues sind Aufgaben, Fehlerberichte oder Ideen rund um das Projekt.")
        }
    }

    // MARK: CI

    @ViewBuilder
    private func ciSection(_ forge: ForgeRepo) -> some View {
        if team.isAuthenticated {
            Section {
                Button("Build starten", systemImage: "play.circle") { showStartBuild = true }
                NavigationLink(value: RepositoryRoute.buildFiles) {
                    Label("Dateien laden", systemImage: "arrow.down.circle")
                }
            }
        }
        if let head = model.commits.first {
            Section {
                HStack {
                    SHAChip(sha: head.id)
                    Text(head.summary).lineLimit(1)
                }
                if let ci = team.ci {
                    if ci.checks.isEmpty {
                        Text("Für diesen Commit gibt es (noch) keine automatischen Prüfungen. Wurde er schon gepusht?")
                            .foregroundStyle(.secondary)
                            .font(.note)
                    } else {
                        CIOverviewRow(status: ci)
                        ForEach(ci.checks) { CheckLink(check: $0, client: ForgeClient(repo: forge)) }
                    }
                }
            } header: {
                Text("Letzter Commit")
            } footer: {
                Text("CI („Continuous Integration“) prüft jeden Commit automatisch auf dem Server – zum Beispiel, ob alles baut und die Tests durchlaufen.")
            }
            if let ci = team.ci, !ci.checks.isEmpty {
                Section {
                    CIWatchButton(forge: forge, sha: head.id, repositoryName: model.name, isFinished: ci.overall?.isFinished ?? true)
                    if ci.overall == .failure {
                        AIActionButton(title: "Mögliche Ursache erklären (KI)") {
                            let failed = ci.checks.filter { $0.status == .failure }.map(\.name)
                            let diffs = await model.diff(forCommit: head.id)
                            return try await AIAssistant.explainFailure(checkNames: failed, diffs: diffs)
                        }
                    }
                }
            }
        } else {
            Text("Noch keine Commits.").foregroundStyle(.secondary)
        }
    }
}

// MARK: - Zeilen

struct PullRequestRow: View {
    let pull: ForgePullRequest
    let kind: ForgeKind

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: pull.state.systemImage)
                .foregroundStyle(pull.state.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(pull.title)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("\(kind.numberPrefix)\(pull.number)")
                    Text("·")
                    Text(pull.author)
                    if pull.isDraft {
                        Text("Entwurf")
                            .font(.badge)
                            .padding(.horizontal, 6)
                            .background(.gray.opacity(0.2), in: .capsule)
                    }
                    Spacer()
                    if pull.commentCount > 0 {
                        Label("\(pull.commentCount)", systemImage: "bubble.left")
                    }
                    if let updated = pull.updatedAt {
                        Text(updated, format: .relative(presentation: .named))
                    }
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
                Text("\(pull.sourceBranch) → \(pull.targetBranch)")
                    .font(.code)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

struct IssueRow: View {
    let issue: ForgeIssue

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: issue.state == .open ? "smallcircle.filled.circle" : "checkmark.circle")
                .foregroundStyle(issue.state == .open ? Theme.added : Color.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("#\(issue.number) · \(issue.author)")
                    ForEach(issue.labels.prefix(3), id: \.self) { label in
                        Text(label)
                            .font(.badge)
                            .padding(.horizontal, 6)
                            .background(Theme.accent.opacity(0.15), in: .capsule)
                    }
                    Spacer()
                    if issue.commentCount > 0 {
                        Label("\(issue.commentCount)", systemImage: "bubble.left")
                    }
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
            }
        }
    }
}

struct CIOverviewRow: View {
    let status: ForgeCIStatus

    var body: some View {
        if let overall = status.overall {
            HStack {
                Image(systemName: overall.systemImage)
                    .foregroundStyle(overall.color)
                    .symbolEffect(.rotate, isActive: overall == .running)
                VStack(alignment: .leading, spacing: 2) {
                    Text(overall.label)
                    Text("\(status.finishedCount) von \(status.checks.count) Prüfungen fertig")
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !overall.isFinished {
                    ProgressView(value: Double(status.finishedCount), total: Double(max(status.checks.count, 1)))
                        .frame(width: 70)
                }
            }
        }
    }
}

struct CheckRow: View {
    let check: ForgeCheck
    var showsLink = true

    static func format(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .narrow))
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: check.status.systemImage)
                .foregroundStyle(check.status.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.name).lineLimit(2)
                HStack(spacing: 4) {
                    Text(check.status.label)
                    if let duration = check.duration, duration > 0 {
                        Text("· \(Self.format(duration))")
                    }
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if showsLink, let url = check.url {
                Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// Startet bzw. beendet die Live-Aktivität für eine Pipeline.
struct CIWatchButton: View {
    let forge: ForgeRepo
    let sha: String
    let repositoryName: String
    let isFinished: Bool
    @State private var watching = false

    var body: some View {
        Button {
            if watching {
                CIWatcher.stop(sha: sha)
                watching = false
            } else {
                Task { _ = await Notifier.requestAuthorization() }
                CIWatcher.watch(repo: forge, sha: sha, repositoryName: repositoryName)
                watching = true
            }
        } label: {
            Label(watching ? "Live-Verfolgung beenden" : "Live verfolgen (Sperrbildschirm & Dynamic Island)",
                  systemImage: watching ? "stop.circle" : "platter.filled.top.iphone")
        }
        .disabled(isFinished && !watching)
        .onAppear { watching = CIWatcher.isWatching(sha: sha) }
    }
}

extension CheckStatus {
    var color: Color {
        switch self {
        case .success: Theme.added
        case .failure: Theme.deleted
        case .running, .pending: Theme.modified
        case .cancelled, .skipped, .neutral: .gray
        }
    }
}

extension ForgeItemState {
    var color: Color {
        switch self {
        case .open: Theme.added
        case .closed: Theme.deleted
        case .merged: .purple
        }
    }
}
