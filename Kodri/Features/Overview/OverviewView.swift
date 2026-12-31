import SwiftUI

/// Startseite: Kennzahlen aller Projekte. Jede Kachel führt Stufe für Stufe bis ins Projekt.
struct OverviewView: View {
    /// Öffnet ein Projekt im angegebenen Bereich.
    let onOpen: (URL, RepositorySection?) -> Void
    /// Führt dorthin, wo man Projekte hinzufügt.
    let onAdd: () -> Void

    @Environment(\.repositoryStore) private var store
    @State private var path = NavigationPath()
    @State private var showBatch = false
    @State private var showConnect = false
    /// Abgehakte Einträge (Kennung enthält den Zustand).
    @State private var done = Set(UserDefaults.standard.stringArray(forKey: "overview.done") ?? [])

    private var feed: ProjectFeed { .shared }
    private var repositories: [RepositorySummary] { store.repositories }

    enum Destination: Hashable {
        case metric(Metric)
        case account(String)
        case issues(URL?, label: String?)
        case pulls(URL?, group: PullGroup?)
        case commits(URL, day: Int?)
        case pull(URL, remote: String, ForgePullRequest)
        case issue(URL, remote: String, ForgeIssue)
        case commit(URL, CommitInfo)
        case builds(URL)
        case incoming(URL)
    }

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle("Übersicht")
                .toolbar { toolbar }
                .navigationDestination(for: Destination.self) { view(for: $0) }
        }
        .sheet(isPresented: $showBatch) { BatchView() }
        .sheet(isPresented: $showConnect, onDismiss: { Task { await feed.refresh(repositories, maxAge: 0) } }) {
            OAuthLoginView(host: nil)
        }
        .task(id: repositories.map(\.url)) { await feed.refresh(repositories, maxAge: 120) }
        .onReturnToApp { await feed.refresh(repositories, maxAge: 60) }
        .task { await followRunningBuilds() }
    }

    @ViewBuilder
    private func view(for destination: Destination) -> some View {
        switch destination {
        case .metric(let metric): MetricView(metric: metric, onOpen: onOpen)
        case .account(let id): AccountActivityView(accountID: id, onOpen: onOpen)
        case .issues(let url, let label): IssueListView(repositoryURL: url, label: label, onOpen: onOpen)
        case .pulls(let url, let group): PullListView(repositoryURL: url, group: group, onOpen: onOpen)
        case .commits(let url, let day): CommitListView(repositoryURL: url, day: day, onOpen: onOpen)
        case .builds(let url): BuildsView(repositoryURL: url).openProjectButton(url, section: .team, onOpen: onOpen)
        case .pull(let url, _, _), .issue(let url, _, _): ProjectDestinationView(url: url, destination: destination)
        case .commit(let url, _), .incoming(let url):
            ProjectDestinationView(url: url, destination: destination)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if feed.isLoading {
            ToolbarItem(placement: .topBarTrailing) { ProgressView().controlSize(.small) }
        }
        if repositories.count > 1 {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Mehrere Projekte", systemImage: "square.stack.3d.up") { showBatch = true }
            }
        }
    }

    private var list: some View {
        List {
            if !repositories.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(Metric.allCases) { tile($0) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                attention
                if !feed.accounts.isEmpty {
                    Section("Aktivität") {
                        ForEach(feed.accounts) { account in
                            NavigationLink(value: Destination.account(account.id)) { AccountHeatmapRow(account: account) }
                        }
                    }
                }
                if feed.entries.isEmpty && !feed.isLoading {
                    Section {
                        Button("Konto verbinden", systemImage: "person.crop.circle.badge.plus") { showConnect = true }
                    }
                }
                errors
            }
        }
        .overlay {
            if repositories.isEmpty && !store.isLoading {
                ContentUnavailableView {
                    Label("Noch keine Projekte", systemImage: "square.stack.3d.up")
                } actions: {
                    Button("Projekt hinzufügen", action: onAdd).buttonStyle(.bordered)
                }
            }
        }
        .refreshable {
            await store.fetchAllRepositories()
            await feed.refresh(store.repositories, maxAge: 0)
        }
    }

    // MARK: Kacheln

    private struct Figure {
        var value: String
        var detail: String
        var color: Color = .primary
        /// Nichts los: Die Kachel tritt in den Hintergrund.
        var isQuiet = false
    }

    private func tile(_ metric: Metric) -> some View {
        let isMissing = metric.needsAccount && feed.entries.isEmpty
        let figure = isMissing ? Figure(value: "–", detail: String(localized: "Kein Konto"), isQuiet: true) : self.figure(metric)
        return Button {
            if isMissing { showConnect = true } else { path.append(Destination.metric(metric)) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: metric.systemImage)
                    Text(metric.title).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .font(.note)
                .foregroundStyle(.secondary)
                Text(figure.value)
                    .font(.title.weight(.semibold).monospacedDigit())
                    .foregroundStyle(figure.isQuiet ? Color.secondary : figure.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(figure.detail)
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(metric.title): \(figure.value), \(figure.detail)")
    }

    private func projects(_ count: Int) -> String { count == 1 ? String(localized: "in 1 Projekt") : String(localized: "in \(count) Projekten") }

    private func figure(_ metric: Metric) -> Figure {
        switch metric {
        case .issues:
            let all = feed.issues(in: repositories)
            if all.isEmpty { return Figure(value: "0", detail: String(localized: "Nichts offen"), isQuiet: true) }
            return Figure(value: "\(all.count)", detail: projects(Set(all.map(\.repository.url)).count))
        case .pulls:
            let all = feed.pulls(in: repositories)
            if all.isEmpty { return Figure(value: "0", detail: String(localized: "Nichts offen"), isQuiet: true) }
            let waiting = all.filter { PullGroup($0) == .waiting }.count
            return Figure(value: "\(all.count)", detail: waiting == 0 ? projects(Set(all.map(\.repository.url)).count)
                          : waiting == 1 ? String(localized: "1 wartet auf dich") : String(localized: "\(waiting) warten auf dich"))
        case .builds:
            let states = repositories.compactMap { feed.entry(for: $0)?.buildState }
            let failed = states.filter { $0 == .failure }.count
            let running = states.filter { !$0.isFinished }.count
            if states.isEmpty { return Figure(value: "0", detail: String(localized: "Keine gefunden"), isQuiet: true) }
            if failed > 0 { return Figure(value: String(localized: "\(failed) rot"), detail: String(localized: "von \(states.count)"), color: Theme.deleted) }
            if running > 0 { return Figure(value: "\(running)", detail: running == 1 ? String(localized: "läuft gerade") : String(localized: "laufen gerade"), color: Theme.modified) }
            return Figure(value: "\(states.count)", detail: String(localized: "Alles in Ordnung"), color: Theme.added)
        case .commits:
            let week = ProjectFeed.week
            let count = repositories.reduce(0) { sum, repository in sum + week.reduce(0) { $0 + feed.commitCount(repository, on: $1) } }
            return Figure(value: "\(count)", detail: String(localized: "in 7 Tagen"), isQuiet: count == 0)
        case .changes:
            let changed = repositories.filter { $0.changeCount > 0 }
            if changed.isEmpty { return Figure(value: "0", detail: String(localized: "Alles committet"), isQuiet: true) }
            return Figure(value: "\(changed.reduce(0) { $0 + $1.changeCount })", detail: projects(changed.count))
        case .sync:
            let ahead = repositories.reduce(0) { $0 + $1.head.ahead }
            let behind = repositories.reduce(0) { $0 + $1.head.behind }
            if ahead == 0 && behind == 0 { return Figure(value: "0", detail: String(localized: "Alles synchron"), isQuiet: true) }
            let value = [ahead > 0 ? "↑\(ahead)" : nil, behind > 0 ? "↓\(behind)" : nil].compactMap { $0 }.joined(separator: " ")
            return Figure(value: value, detail: projects(repositories.filter { $0.head.ahead > 0 || $0.head.behind > 0 }.count))
        }
    }

    // MARK: Braucht dich

    @ViewBuilder
    private var attention: some View {
        let items = AttentionItem.collect(repositories, feed: feed).filter { !done.contains($0.id) }
        if !items.isEmpty {
            Section("Braucht dich") {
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
        }
    }

    private func markDone(_ item: AttentionItem) {
        withAnimation { _ = done.insert(item.id) }
        // Nur Kennungen behalten, die es noch gibt – sonst wächst die Liste ewig.
        let current = Set(AttentionItem.collect(repositories, feed: feed).map(\.id))
        UserDefaults.standard.set(Array(done.intersection(current)), forKey: "overview.done")
    }

    /// Projekte, deren Zahlen gerade nicht geladen werden konnten.
    @ViewBuilder
    private var errors: some View {
        let failed = repositories.filter { feed.entry(for: $0)?.error != nil }
        if !failed.isEmpty {
            Section("Nicht aktuell") {
                ForEach(failed) { repository in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(repository.name)
                        Text(feed.entry(for: repository)?.error ?? "").font(.rowDetail).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Solange irgendwo etwas baut, alle 20 Sekunden nachsehen.
    private func followRunningBuilds() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(20))
            let running = repositories.filter { feed.entry(for: $0)?.buildState?.isFinished == false }
            if !running.isEmpty { await feed.refreshBuilds(running) }
        }
    }
}

/// Lädt das Projekt zu einem Eintrag der Übersicht und zeigt die passende Ansicht.
private struct ProjectDestinationView: View {
    let destination: OverviewView.Destination
    @State private var model: RepositoryModel

    init(url: URL, destination: OverviewView.Destination) {
        self.destination = destination
        let model = RepositoryModel(url: url)
        switch destination {
        case .pull(_, let remote, _), .issue(_, let remote, _):
            // Den Dienst sofort kennen, damit die Ansicht laden kann, bevor das Projekt eingelesen ist.
            model.team.configure(remotes: [RemoteInfo(name: "origin", url: remote, pushURL: nil)])
        default: break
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
        case .commit(_, let commit): CommitDetailView(model: model, commit: commit)
        case .incoming: IncomingView(model: model)
        default: EmptyView()
        }
    }
}
