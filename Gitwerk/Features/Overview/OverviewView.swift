import SwiftUI

/// Startseite: Was ist zu tun, und wie steht es um alle Projekte?
struct OverviewView: View {
    /// Öffnet ein Projekt im angegebenen Bereich.
    let onOpen: (URL, RepositorySection?) -> Void
    /// Führt dorthin, wo man Projekte hinzufügt.
    let onAdd: () -> Void

    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @State private var filter: Filter = .all
    @State private var showBatch = false
    @State private var showConnect = false
    /// Abgehakte Einträge (Kennung enthält den Zustand).
    @State private var done = Set(UserDefaults.standard.stringArray(forKey: "overview.done") ?? [])

    private var feed: ProjectFeed { .shared }

    enum Filter: String, CaseIterable, Identifiable {
        case all, pulls, issues, builds
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: "Alles"
            case .pulls: "PRs"
            case .issues: "Issues"
            case .builds: "Builds"
            }
        }
    }

    /// Ziele, die ein Projekt im Hintergrund brauchen.
    enum Destination: Hashable {
        case pull(URL, remote: String, ForgePullRequest)
        case issue(URL, remote: String, ForgeIssue)
        case builds(URL)
        case incoming(URL)
    }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Übersicht")
                .toolbar { toolbar }
                .navigationDestination(for: Destination.self) { destination in
                    OverviewDestinationView(destination: destination, onOpen: onOpen)
                }
        }
        .sheet(isPresented: $showBatch) { BatchView() }
        .sheet(isPresented: $showConnect, onDismiss: { Task { await feed.refresh(store.repositories, maxAge: 0) } }) {
            OAuthLoginView(host: nil)
        }
        .task(id: store.repositories.map(\.url)) { await feed.refresh(store.repositories, maxAge: 120) }
        .task { await followRunningBuilds() }
    }

    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if feed.isLoading { ProgressView().controlSize(.small) }
            Button("Mehrere Projekte", systemImage: "square.stack.3d.up") { showBatch = true }
                .disabled(store.repositories.isEmpty)
        }
    }

    private var list: some View {
        List {
            if store.repositories.isEmpty {
                if !store.isLoading {
                    ContentUnavailableView {
                        Label("Noch keine Projekte", systemImage: "square.stack.3d.up")
                    } description: {
                        Text("Klone eins vom Server oder lege ein neues an.")
                    } actions: {
                        Button("Projekt hinzufügen", action: onAdd).buttonStyle(.bordered)
                    }
                }
            } else {
                Section {
                    Picker("Anzeigen", selection: $filter) {
                        ForEach(Filter.allCases) { Text(title($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                switch filter {
                case .all: everything
                case .pulls: pulls
                case .issues: issues
                case .builds: builds
                }
            }
        }
        .refreshable {
            await store.fetchAllRepositories()
            await feed.refresh(store.repositories, maxAge: 0)
        }
    }

    private func title(_ filter: Filter) -> String {
        let count: Int
        switch filter {
        case .all: return filter.label
        case .pulls: count = allPulls.count
        case .issues: count = allIssues.count
        case .builds: count = store.repositories.filter { feed.entry(for: $0)?.buildState == .failure }.count
        }
        return count > 0 ? "\(filter.label) \(count)" : filter.label
    }

    // MARK: Alles

    @ViewBuilder
    private var everything: some View {
        let items = AttentionItem.collect(store.repositories, feed: feed).filter { !done.contains($0.id) }
        Section("Zu erledigen") {
            if items.isEmpty {
                Label("Alles erledigt", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.added)
            }
            ForEach(items) { item in
                row(item)
                    .swipeActions(edge: .trailing) {
                        Button("Erledigt", systemImage: "checkmark") { markDone(item) }.tint(.green)
                    }
                    .contextMenu {
                        Button("Erledigt", systemImage: "checkmark") { markDone(item) }
                        Button("Projekt öffnen", systemImage: "folder") { onOpen(item.repository.url, nil) }
                    }
            }
        }
        Section {
            ForEach(store.repositories) { repository in
                Button { onOpen(repository.url, nil) } label: {
                    ProjectStatusRow(repository: repository, entry: feed.entry(for: repository), showsColor: settings.projectColors)
                }
            }
        } header: {
            Text("Projekte")
        } footer: {
            if feed.entries.isEmpty && !feed.isLoading {
                Text("Für Pull Requests, Issues und Builds verbinde ein Konto.")
            }
        }
        if feed.entries.isEmpty && !feed.isLoading {
            Section {
                Button("Konto verbinden", systemImage: "person.crop.circle.badge.plus") { showConnect = true }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: AttentionItem) -> some View {
        let url = item.repository.url, remote = item.repository.remoteURL ?? ""
        switch item.target {
        case .section(let section):
            Button { onOpen(url, section) } label: { AttentionRow(item: item) }
        case .pull(let pull):
            NavigationLink(value: Destination.pull(url, remote: remote, pull)) { AttentionRow(item: item) }
        case .issue(let issue):
            NavigationLink(value: Destination.issue(url, remote: remote, issue)) { AttentionRow(item: item) }
        case .builds:
            NavigationLink(value: Destination.builds(url)) { AttentionRow(item: item) }
        case .incoming:
            NavigationLink(value: Destination.incoming(url)) { AttentionRow(item: item) }
        }
    }

    private func markDone(_ item: AttentionItem) {
        withAnimation { _ = done.insert(item.id) }
        // Nur Kennungen behalten, die es noch gibt – sonst wächst die Liste ewig.
        let current = Set(AttentionItem.collect(store.repositories, feed: feed).map(\.id))
        UserDefaults.standard.set(Array(done.intersection(current)), forKey: "overview.done")
    }

    // MARK: Pull Requests und Issues

    private struct Located<Value: Identifiable>: Identifiable {
        let repository: RepositorySummary
        let kind: ForgeKind
        let me: String
        let value: Value
        var id: String { "\(repository.url.path)#\(value.id)" }
    }

    private func located<Value: Identifiable>(_ values: (ProjectFeed.Entry) -> [Value]) -> [Located<Value>] {
        store.repositories.flatMap { repository -> [Located<Value>] in
            guard let entry = feed.entry(for: repository) else { return [] }
            let kind = repository.remoteURL.flatMap { ForgeRepo.parse(remoteURL: $0)?.kind } ?? .github
            return values(entry).map { Located(repository: repository, kind: kind, me: entry.me.lowercased(), value: $0) }
        }
    }

    private var allPulls: [Located<ForgePullRequest>] {
        located(\.pulls).sorted { ($0.value.updatedAt ?? .distantPast) > ($1.value.updatedAt ?? .distantPast) }
    }

    private var allIssues: [Located<ForgeIssue>] {
        located(\.issues).sorted { ($0.value.createdAt ?? .distantPast) > ($1.value.createdAt ?? .distantPast) }
    }

    @ViewBuilder
    private var pulls: some View {
        let all = allPulls
        let waiting = all.filter { item in item.value.reviewers.contains { $0.lowercased() == item.me } }
        let mine = all.filter { !$0.me.isEmpty && $0.value.author.lowercased() == $0.me }
        let taken = Set((waiting + mine).map(\.id))
        pullSection("Dein Review ist gefragt", waiting)
        pullSection("Von dir", mine.filter { item in !waiting.contains { $0.id == item.id } })
        pullSection(taken.isEmpty ? "Offen" : "Weitere", all.filter { !taken.contains($0.id) })
        if all.isEmpty { emptyRow("Keine offenen Pull Requests") }
    }

    @ViewBuilder
    private func pullSection(_ title: String, _ items: [Located<ForgePullRequest>]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    NavigationLink(value: Destination.pull(item.repository.url, remote: item.repository.remoteURL ?? "", item.value)) {
                        VStack(alignment: .leading, spacing: 4) {
                            projectName(item.repository)
                            PullRequestRow(pull: item.value, kind: item.kind)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var issues: some View {
        let all = allIssues
        let mine = all.filter { item in item.value.assignees.contains { $0.lowercased() == item.me } }
        let taken = Set(mine.map(\.id))
        issueSection("Dir zugewiesen", mine)
        issueSection(mine.isEmpty ? "Offen" : "Weitere", all.filter { !taken.contains($0.id) })
        if all.isEmpty { emptyRow("Keine offenen Issues") }
    }

    @ViewBuilder
    private func issueSection(_ title: String, _ items: [Located<ForgeIssue>]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    NavigationLink(value: Destination.issue(item.repository.url, remote: item.repository.remoteURL ?? "", item.value)) {
                        VStack(alignment: .leading, spacing: 4) {
                            projectName(item.repository)
                            IssueRow(issue: item.value)
                        }
                    }
                }
            }
        }
    }

    private func projectName(_ repository: RepositorySummary) -> some View {
        Text(repository.name)
            .font(.badge)
            .foregroundStyle(settings.projectColors ? ProjectColor.color(for: repository.name) : Color.secondary)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary)
    }

    // MARK: Builds

    private struct BuildEntry: Identifiable {
        let repository: RepositorySummary
        let status: ForgeCIStatus
        var id: URL { repository.url }
    }

    private var allBuilds: [BuildEntry] {
        store.repositories.compactMap { repository -> BuildEntry? in
            guard let status = feed.entry(for: repository)?.builds, !status.checks.isEmpty else { return nil }
            return BuildEntry(repository: repository, status: status)
        }
    }

    @ViewBuilder
    private var builds: some View {
        let known = allBuilds
        if known.isEmpty {
            emptyRow("Keine Builds gefunden")
        } else {
            Section {
                ForEach(known) { item in
                    NavigationLink(value: Destination.builds(item.repository.url)) {
                        VStack(alignment: .leading, spacing: 4) {
                            projectName(item.repository)
                            CIOverviewRow(status: item.status)
                        }
                    }
                }
            }
        }
    }

    /// Solange irgendwo etwas baut, alle 20 Sekunden nachsehen.
    private func followRunningBuilds() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(20))
            let running = store.repositories.filter { feed.entry(for: $0)?.buildState?.isFinished == false }
            if !running.isEmpty { await feed.refreshBuilds(running) }
        }
    }
}

/// Ein Projekt mit allem, was man auf einen Blick wissen will.
struct ProjectStatusRow: View {
    let repository: RepositorySummary
    let entry: ProjectFeed.Entry?
    let showsColor: Bool

    var body: some View {
        HStack(spacing: 12) {
            if showsColor { ProjectMonogram(name: repository.name, size: 36) }
            VStack(alignment: .leading, spacing: 4) {
                Text(repository.name).lineLimit(1)
                HStack(spacing: 10) {
                    Label(repository.head.displayName, systemImage: "arrow.triangle.branch").lineLimit(1)
                    AheadBehindView(ahead: repository.head.ahead, behind: repository.head.behind)
                    count(entry?.pulls.count, "arrow.triangle.pull", "Pull Requests")
                    count(entry?.issues.count, "smallcircle.filled.circle", "Issues")
                }
                .labelStyle(CompactLabelStyle())
                .font(.rowDetail.monospacedDigit())
                .foregroundStyle(.secondary)
                if let error = entry?.error {
                    Text(error).font(.rowMeta).foregroundStyle(Theme.deleted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if repository.changeCount > 0 {
                Text("\(repository.changeCount)")
                    .font(.badge.monospacedDigit())
                    .foregroundStyle(Theme.modified)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.modified.opacity(0.15), in: .capsule)
                    .accessibilityLabel("\(repository.changeCount) Änderungen")
            }
            if let state = entry?.buildState {
                Image(systemName: state.systemImage)
                    .foregroundStyle(state.color)
                    .accessibilityLabel("Build: \(state.label)")
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder
    private func count(_ value: Int?, _ symbol: String, _ name: String) -> some View {
        if let value, value > 0 {
            Label("\(value)", systemImage: symbol).accessibilityLabel("\(value) \(name)")
        }
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// Lädt das Projekt zu einem Eintrag der Übersicht und zeigt die passende Ansicht.
private struct OverviewDestinationView: View {
    let destination: OverviewView.Destination
    let onOpen: (URL, RepositorySection?) -> Void
    @State private var model: RepositoryModel

    init(destination: OverviewView.Destination, onOpen: @escaping (URL, RepositorySection?) -> Void) {
        self.destination = destination
        self.onOpen = onOpen
        let model: RepositoryModel
        switch destination {
        case .pull(let url, let remote, _), .issue(let url, let remote, _):
            model = RepositoryModel(url: url)
            // Den Dienst sofort kennen, damit die Ansicht laden kann, bevor das Projekt eingelesen ist.
            model.team.configure(remotes: [RemoteInfo(name: "origin", url: remote, pushURL: nil)])
        case .builds(let url), .incoming(let url):
            model = RepositoryModel(url: url)
        }
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .banner(Binding(get: { model.banner }, set: { model.banner = $0 }))
            .task { await model.refresh() }
            .navigationDestination(for: RepositoryRoute.self) { RepositoryRouteView(model: model, route: $0) }
            .mergeWarning(model)
    }

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .pull(_, _, let pull): PullRequestDetailView(model: model, pull: pull)
        case .issue(_, _, let issue): IssueDetailView(model: model, issue: issue)
        case .builds(let url): BuildsView(repositoryURL: url)
        case .incoming: IncomingView(model: model)
        }
    }
}
