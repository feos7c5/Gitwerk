import SwiftUI

/// Zeile der Übersicht: ein Account mit seiner Heatmap.
struct AccountHeatmapRow: View {
    let account: WidgetSnapshot.Account

    var body: some View {
        let counts = DayCounts(account)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(account.name).lineLimit(1)
                Text(account.service).font(.rowDetail).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(counts.sum(days: 7)) in 7 Tagen").font(.rowDetail.monospacedDigit()).foregroundStyle(.secondary)
            }
            Heatmap(counts: counts, color: Theme.added).frame(height: 100)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(account.name), \(account.service), \(counts.sum(days: 7)) Beiträge in 7 Tagen")
    }
}

/// Aktivität eines Accounts und seine Projekte.
struct AccountActivityView: View {
    let accountID: String
    let onOpen: (URL, RepositorySection?) -> Void
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings

    private var feed: ProjectFeed { .shared }

    var body: some View {
        let projects = store.repositories.filter { feed.accountID(for: $0) == accountID }
            .map { repository in (repository: repository, count: ProjectFeed.week.reduce(0) { $0 + feed.commitCount(repository, on: $1) }) }
            .sorted { $0.count > $1.count }
        List {
            if let account = feed.accounts.first(where: { $0.id == accountID }) {
                let counts = DayCounts(account)
                Section(account.service) {
                    Heatmap(counts: counts, color: Theme.added).frame(height: 110).padding(.vertical, 6)
                }
                Section {
                    LabeledContent("Heute", value: "\(counts[counts.today])")
                    LabeledContent("Letzte 7 Tage", value: "\(counts.sum(days: 7))")
                    LabeledContent("Letzte 30 Tage", value: "\(counts.sum(days: 30))")
                    LabeledContent("Serie", value: counts.streak == 1 ? "1 Tag" : "\(counts.streak) Tage")
                } footer: {
                    Text(feed.isLocal(accountID) ? "Der Server liefert keine Zahlen. Gezählt sind deine Commits in den Projekten auf diesem Gerät."
                         : "Beiträge laut \(account.service), auch aus Projekten, die nicht auf diesem Gerät liegen.")
                }
            }
            if !projects.isEmpty {
                Section("Projekte, Commits in 7 Tagen") {
                    ForEach(projects, id: \.repository.id) { item in
                        Button { onOpen(item.repository.url, .history) } label: {
                            BreakdownRow(title: item.repository.name, count: item.count, maximum: projects[0].count,
                                         color: settings.projectColors ? ProjectColor.color(for: item.repository.name) : Theme.accent)
                        }
                    }
                }
            }
        }
        .navigationTitle(accountID.split(separator: "/").last.map(String.init) ?? "Account")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await feed.refresh(store.repositories, maxAge: 0) }
    }
}
