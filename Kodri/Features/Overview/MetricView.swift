import SwiftUI

/// Aufteilung einer Kennzahl nach Projekten und Merkmalen. Jede Zeile führt eine Stufe tiefer.
struct MetricView: View {
    typealias Destination = OverviewView.Destination

    let metric: Metric
    let onOpen: (URL, RepositorySection?) -> Void
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @State private var selectedDay: Int?

    private var feed: ProjectFeed { .shared }
    private var repositories: [RepositorySummary] { store.repositories }

    private struct Share: Identifiable {
        let repository: RepositorySummary
        let count: Int
        var id: URL { repository.url }
    }

    var body: some View {
        List {
            switch metric {
            case .issues: issues
            case .pulls: pulls
            case .builds: builds
            case .commits: commits
            case .changes: changes
            case .sync: sync
            }
        }
        .overlay {
            if isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: metric.systemImage)
            }
        }
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if metric.needsAccount { await feed.refresh(repositories, maxAge: 0) } else { await store.fetchAllRepositories() }
        }
    }

    private var isEmpty: Bool {
        switch metric {
        case .issues: feed.issues(in: repositories).isEmpty
        case .pulls: feed.pulls(in: repositories).isEmpty
        case .builds: repositories.allSatisfy { feed.entry(for: $0)?.buildState == nil }
        case .commits: shares { _ in true }.isEmpty
        case .changes: repositories.allSatisfy { $0.changeCount == 0 }
        case .sync: repositories.allSatisfy { $0.head.ahead == 0 && $0.head.behind == 0 }
        }
    }

    private var emptyTitle: String {
        switch metric {
        case .issues: String(localized: "Keine offenen Issues")
        case .pulls: String(localized: "Keine offenen Pull Requests")
        case .builds: String(localized: "Keine Builds gefunden")
        case .commits: String(localized: "Keine Commits in den letzten 7 Tagen")
        case .changes: String(localized: "Keine offenen Änderungen")
        case .sync: String(localized: "Alles synchron")
        }
    }

    private func color(_ repository: RepositorySummary) -> Color {
        settings.projectColors ? ProjectColor.color(for: repository.name) : Theme.accent
    }

    /// Verteilung auf Projekte, größte zuerst.
    private func distribution<Value>(_ items: [Located<Value>]) -> [Share] {
        Dictionary(grouping: items, by: \.repository.url).values
            .compactMap { group in group.first.map { Share(repository: $0.repository, count: group.count) } }
            .sorted { ($1.count, $0.repository.name) < ($0.count, $1.repository.name) }
    }

    // MARK: Issues

    @ViewBuilder
    private var issues: some View {
        let all = feed.issues(in: repositories)
        let projects = distribution(all)
        // Bei nur einem Projekt wäre die Aufteilung ein Tipp ohne Nutzen.
        if projects.count == 1 {
            Section(projects[0].repository.name) {
                ForEach(all) { IssueLink(item: $0, showsProject: false) }
            }
        } else if !projects.isEmpty {
            Section("Projekte") {
                ForEach(projects) { share in
                    NavigationLink(value: Destination.issues(share.repository.url, label: nil)) {
                        BreakdownRow(title: share.repository.name, count: share.count, maximum: projects[0].count, color: color(share.repository))
                    }
                }
            }
        }
        let labels = labelCounts(all.map(\.value))
        if labels.count > 1 {
            Section("Labels") {
                ForEach(labels, id: \.name) { label in
                    NavigationLink(value: Destination.issues(nil, label: label.name)) {
                        BreakdownRow(title: label.name.isEmpty ? String(localized: "Ohne Label") : label.name, systemImage: label.name.isEmpty ? "tag.slash" : "tag",
                                     count: label.count, maximum: labels.map(\.count).max() ?? 1)
                    }
                }
            }
        }
    }

    /// Leerer Name: Issues ohne Label. Die stehen immer am Ende.
    private func labelCounts(_ issues: [ForgeIssue]) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for issue in issues {
            for label in issue.labels.isEmpty ? [""] : Set(issue.labels) { counts[label, default: 0] += 1 }
        }
        return counts.map { (name: $0.key, count: $0.value) }.sorted { first, second in
            if first.name.isEmpty != second.name.isEmpty { return second.name.isEmpty }
            return first.count != second.count ? first.count > second.count : first.name < second.name
        }
    }

    // MARK: Pull Requests

    @ViewBuilder
    private var pulls: some View {
        let all = feed.pulls(in: repositories)
        let groups = Dictionary(grouping: all) { PullGroup($0) }
        let projects = distribution(all)
        if groups.count > 1 {
            Section("Review") {
                ForEach(PullGroup.allCases) { group in
                    if let count = groups[group]?.count {
                        NavigationLink(value: Destination.pulls(nil, group: group)) {
                            BreakdownRow(title: group.title, systemImage: group.systemImage, count: count, maximum: all.count,
                                         color: group == .waiting ? Theme.modified : .secondary)
                        }
                    }
                }
            }
        }
        if projects.count == 1 {
            Section(projects[0].repository.name) {
                ForEach(all) { PullLink(item: $0, showsProject: false) }
            }
        } else if !projects.isEmpty {
            Section("Projekte") {
                ForEach(projects) { share in
                    NavigationLink(value: Destination.pulls(share.repository.url, group: nil)) {
                        BreakdownRow(title: share.repository.name, count: share.count, maximum: projects[0].count, color: color(share.repository))
                    }
                }
            }
        }
    }

    // MARK: Builds

    @ViewBuilder
    private var builds: some View {
        buildSection(String(localized: "Fehlgeschlagen")) { $0 == .failure }
        buildSection(String(localized: "Läuft")) { !$0.isFinished }
        buildSection(String(localized: "Erfolgreich")) { $0 == .success }
        buildSection(String(localized: "Weitere")) { $0.isFinished && $0 != .failure && $0 != .success }
    }

    @ViewBuilder
    private func buildSection(_ title: String, _ matches: (CheckStatus) -> Bool) -> some View {
        let found = repositories.filter { feed.entry(for: $0)?.buildState.map(matches) ?? false }
        if !found.isEmpty {
            Section(title) {
                ForEach(found) { repository in
                    NavigationLink(value: Destination.builds(repository.url)) {
                        buildRow(repository)
                    }
                }
            }
        }
    }

    private func buildRow(_ repository: RepositorySummary) -> some View {
        let status = feed.entry(for: repository)?.builds
        let failed = status?.checks.filter { $0.status == .failure }.map(\.name) ?? []
        return HStack(spacing: 12) {
            if let state = status?.overall {
                Image(systemName: state.systemImage).foregroundStyle(state.color).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.name)
                Text(failed.isEmpty ? String(localized: "\(status?.finishedCount ?? 0) von \(status?.checks.count ?? 0) Prüfungen fertig") : failed.joined(separator: ", "))
                    .font(.rowDetail).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(status?.branch ?? "").font(.rowDetail).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // MARK: Commits

    private func shares(_ isIncluded: (Int) -> Bool) -> [Share] {
        let days = ProjectFeed.week.filter(isIncluded)
        return repositories
            .map { repository in Share(repository: repository, count: days.reduce(0) { $0 + feed.commitCount(repository, on: $1) }) }
            .filter { $0.count > 0 }
            .sorted { $0.count > $1.count }
    }

    @ViewBuilder
    private var commits: some View {
        if !shares({ _ in true }).isEmpty {
            Section {
                WeekBars(counts: ProjectFeed.week.map { day in (day: day, count: repositories.reduce(0) { $0 + feed.commitCount($1, on: day) }) },
                         selection: $selectedDay)
            }
            let projects = shares { selectedDay == nil || $0 == selectedDay }
            Section(selectedDay.map(WeekBars.title) ?? String(localized: "Letzte 7 Tage")) {
                if projects.isEmpty { Text("Keine Commits").foregroundStyle(.secondary) }
                ForEach(projects) { share in
                    NavigationLink(value: Destination.commits(share.repository.url, day: selectedDay)) {
                        BreakdownRow(title: share.repository.name, count: share.count, maximum: projects[0].count, color: color(share.repository))
                    }
                }
            }
        }
    }

    // MARK: Änderungen und Sync

    @ViewBuilder
    private var changes: some View {
        let changed = repositories.filter { $0.changeCount > 0 }.sorted { $0.changeCount > $1.changeCount }
        if !changed.isEmpty {
            Section("Projekte") {
                ForEach(changed) { repository in
                    Button { onOpen(repository.url, .changes) } label: {
                        BreakdownRow(title: repository.name, detail: repository.head.displayName, count: repository.changeCount,
                                     maximum: changed[0].changeCount, color: color(repository))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sync: some View {
        let behind = repositories.filter { $0.head.behind > 0 }.sorted { $0.head.behind > $1.head.behind }
        let ahead = repositories.filter { $0.head.ahead > 0 }.sorted { $0.head.ahead > $1.head.ahead }
        if !behind.isEmpty {
            Section("Neu auf dem Server") {
                ForEach(behind) { repository in
                    NavigationLink(value: Destination.incoming(repository.url)) {
                        BreakdownRow(title: repository.name, detail: repository.head.displayName, count: repository.head.behind,
                                     maximum: behind[0].head.behind, color: color(repository))
                    }
                }
            }
        }
        if !ahead.isEmpty {
            Section("Noch nicht gepusht") {
                ForEach(ahead) { repository in
                    Button { onOpen(repository.url, .history) } label: {
                        BreakdownRow(title: repository.name, detail: repository.head.displayName, count: repository.head.ahead,
                                     maximum: ahead[0].head.ahead, color: color(repository))
                    }
                }
            }
        }
    }
}

/// Commits der letzten sieben Tage als antippbare Balken.
struct WeekBars: View {
    let counts: [(day: Int, count: Int)]
    @Binding var selection: Int?

    static func date(_ day: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: day - WidgetSnapshot.day(.now), to: .now) ?? .now
    }

    static func title(_ day: Int) -> String {
        date(day).formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    var body: some View {
        let highest = max(counts.map(\.count).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(counts, id: \.day) { item in
                Button {
                    withAnimation(.snappy) { selection = selection == item.day ? nil : item.day }
                } label: {
                    VStack(spacing: 6) {
                        Text("\(item.count)").font(.badge.monospacedDigit()).foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(item.count == 0 ? Color(uiColor: .tertiarySystemFill) : Theme.accent)
                            .opacity(selection == nil || selection == item.day ? 1 : 0.35)
                            .frame(height: max(4, 90 * CGFloat(item.count) / CGFloat(highest)))
                        Text(Self.date(item.day), format: .dateTime.weekday(.abbreviated))
                            .font(.rowMeta)
                            .foregroundStyle(selection == item.day ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 130, alignment: .bottom)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.title(item.day)), \(item.count) Commits")
                .accessibilityAddTraits(selection == item.day ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}
