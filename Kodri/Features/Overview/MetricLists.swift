import SwiftUI

/// Issues, gefiltert nach Projekt oder Label. Leeres Label: Issues ohne Label.
struct IssueListView: View {
    let repositoryURL: URL?
    let label: String?
    let onOpen: (URL, RepositorySection?) -> Void
    @Environment(\.repositoryStore) private var store

    var body: some View {
        let items = ProjectFeed.shared.issues(in: store.repositories.filter { repositoryURL == nil || $0.url == repositoryURL })
            .filter { item in label.map { $0.isEmpty ? item.value.labels.isEmpty : item.value.labels.contains($0) } ?? true }
        List(items) { IssueLink(item: $0, showsProject: repositoryURL == nil) }
            .overlay { if items.isEmpty { ContentUnavailableView("Keine offenen Issues", systemImage: Metric.issues.systemImage) } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .openProjectButton(repositoryURL, section: .team, onOpen: onOpen)
    }

    private var title: String {
        if let label { return label.isEmpty ? String(localized: "Ohne Label") : label }
        return repositoryURL?.lastPathComponent ?? "Issues"
    }
}

/// Pull Requests, gefiltert nach Projekt oder Review-Stand.
struct PullListView: View {
    let repositoryURL: URL?
    let group: PullGroup?
    let onOpen: (URL, RepositorySection?) -> Void
    @Environment(\.repositoryStore) private var store

    var body: some View {
        let items = ProjectFeed.shared.pulls(in: store.repositories.filter { repositoryURL == nil || $0.url == repositoryURL })
            .filter { group == nil || PullGroup($0) == group }
        List(items) { PullLink(item: $0, showsProject: repositoryURL == nil) }
            .overlay { if items.isEmpty { ContentUnavailableView("Keine offenen Pull Requests", systemImage: Metric.pulls.systemImage) } }
            .navigationTitle(group?.title ?? repositoryURL?.lastPathComponent ?? "Pull Requests")
            .navigationBarTitleDisplayMode(.inline)
            .openProjectButton(repositoryURL, section: .team, onOpen: onOpen)
    }
}

/// Commits eines Projekts an einem Tag oder in den letzten sieben Tagen.
struct CommitListView: View {
    let repositoryURL: URL
    let day: Int?
    let onOpen: (URL, RepositorySection?) -> Void
    @State private var commits: [CommitInfo] = []
    @State private var isLoading = true

    var body: some View {
        List {
            ForEach(commits) { commit in
                NavigationLink(value: OverviewView.Destination.commit(repositoryURL, commit)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commit.summary).lineLimit(2)
                        Text("\(commit.authorName) · \(commit.date.relativeDescription)")
                            .font(.rowDetail).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if commits.isEmpty {
                ContentUnavailableView("Keine Commits", systemImage: Metric.commits.systemImage)
            }
        }
        .navigationTitle(day.map(WeekBars.title) ?? String(localized: "Letzte 7 Tage"))
        .navigationBarTitleDisplayMode(.inline)
        .openProjectButton(repositoryURL, section: .history, onOpen: onOpen)
        .task { await load() }
    }

    /// Zählt wie die Balken: ohne Merge-Commits, nach Autorendatum.
    private func load() async {
        let url = repositoryURL
        let days = Set(day.map { [$0] } ?? ProjectFeed.week)
        commits = (try? await GitWorker(label: "commits").run {
            try GitRepository(at: url).log(limit: 1000).filter { !$0.isMerge && days.contains(WidgetSnapshot.day($0.date)) }
        }) ?? []
        isLoading = false
    }
}

// MARK: - Zeilen

struct IssueLink: View {
    let item: Located<ForgeIssue>
    let showsProject: Bool

    var body: some View {
        NavigationLink(value: OverviewView.Destination.issue(item.repository.url, remote: item.repository.remoteURL ?? "", item.value)) {
            VStack(alignment: .leading, spacing: 4) {
                if showsProject { ProjectName(repository: item.repository) }
                IssueRow(issue: item.value)
            }
        }
    }
}

struct PullLink: View {
    let item: Located<ForgePullRequest>
    let showsProject: Bool

    var body: some View {
        NavigationLink(value: OverviewView.Destination.pull(item.repository.url, remote: item.repository.remoteURL ?? "", item.value)) {
            VStack(alignment: .leading, spacing: 4) {
                if showsProject { ProjectName(repository: item.repository) }
                PullRequestRow(pull: item.value, kind: item.kind)
            }
        }
    }
}

private struct ProjectName: View {
    let repository: RepositorySummary
    @Environment(\.appSettings) private var settings

    var body: some View {
        Text(repository.name)
            .font(.badge)
            .foregroundStyle(settings.projectColors ? ProjectColor.color(for: repository.name) : Color.secondary)
    }
}

extension View {
    /// Knopf oben rechts, der ins Projekt führt.
    @ViewBuilder
    func openProjectButton(_ url: URL?, section: RepositorySection?, onOpen: @escaping (URL, RepositorySection?) -> Void) -> some View {
        if let url {
            toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Projekt öffnen", systemImage: "folder") { onOpen(url, section) }
                }
            }
        } else {
            self
        }
    }
}
