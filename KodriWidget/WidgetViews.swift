import SwiftUI
import WidgetKit

// MARK: - Übersicht

struct OverviewView: View {
    let snapshot: WidgetSnapshot
    let family: WidgetFamily

    /// Auswahl und Reihenfolge legt „Widget bearbeiten“ fest.
    private var repositories: [WidgetSnapshot.Repository] { snapshot.repositories }
    private var changes: Int { snapshot.repositories.reduce(0) { $0 + $1.changes } }
    private var ahead: Int { snapshot.repositories.reduce(0) { $0 + $1.ahead } }
    private var behind: Int { snapshot.repositories.reduce(0) { $0 + $1.behind } }

    var body: some View {
        if family.isSmall { small } else { list }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: String(localized: "Projekte"), symbol: "square.stack.3d.up.fill", tint: snapshot.accent.color)
            Spacer(minLength: 4)
            if changes > 0 {
                Text("\(changes)")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .widgetAccentable()
                Text(changes == 1 ? String(localized: "Änderung offen") : String(localized: "Änderungen offen"))
                    .font(.system(size: 12, weight: .medium))
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(WidgetPalette.added.color)
                    .widgetAccentable()
                    .padding(.bottom, 4)
                Text("Alles committet").font(.system(size: 13, weight: .semibold))
            }
            HStack(spacing: 8) {
                Text(changes > 0 ? String(localized: "in \(repositories.filter { $0.changes > 0 }.count) von \(repositories.count)") : "\(repositories.count) \(repositories.count == 1 ? String(localized: "Projekt") : String(localized: "Projekte"))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                SyncCount(symbol: "arrow.up", count: ahead)
                SyncCount(symbol: "arrow.down", count: behind)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(repositories.first.map { WidgetSnapshot.link(repository: $0.name, section: $0.changes > 0 ? "changes" : nil) })
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: family.isLarge ? 11 : 8) {
            WidgetHeader(title: String(localized: "Projekte"), symbol: "square.stack.3d.up.fill", tint: snapshot.accent.color)
            ForEach(repositories.prefix(family.isLarge ? 7 : 3)) { repository in
                Link(destination: WidgetSnapshot.link(repository: repository.name, section: repository.changes > 0 ? "changes" : nil)) {
                    RepositoryRow(repository: repository, size: family.isLarge ? 30 : 26)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct RepositoryRow: View {
    let repository: WidgetSnapshot.Repository
    let size: CGFloat

    var body: some View {
        HStack(spacing: 9) {
            RepositoryBadge(repository: repository, size: size)
            VStack(alignment: .leading, spacing: 0) {
                Text(repository.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text([repository.branch, repository.commits.first?.date.widgetRelative].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            SyncCount(symbol: "arrow.up", count: repository.ahead)
            SyncCount(symbol: "arrow.down", count: repository.behind)
            ChangeCount(count: repository.changes)
        }
    }
}

// MARK: - Ein Projekt

struct RepositoryDetailView: View {
    let repository: WidgetSnapshot.Repository
    let family: WidgetFamily
    /// Bereich der App, der beim Antippen aufgeht.
    var section: String?

    var body: some View {
        Group {
            switch family {
            case .systemSmall: summary
            case .systemMedium:
                HStack(spacing: 14) {
                    summary.frame(width: 118)
                    CommitLines(commits: Array(repository.commits.prefix(3)))
                }
            default:
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        title
                        Spacer(minLength: 4)
                        SyncCount(symbol: "arrow.up", count: repository.ahead)
                        SyncCount(symbol: "arrow.down", count: repository.behind)
                        ChangeCount(count: repository.changes)
                        FetchButton()
                    }
                    Heatmap(counts: DayCounts([repository], onlyMine: false), color: repository.color.color)
                        .frame(height: 104)
                    CommitLines(commits: Array(repository.commits.prefix(4)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetSnapshot.link(repository: repository.name, section: section))
    }

    private var title: some View {
        HStack(spacing: 8) {
            RepositoryBadge(repository: repository, size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(repository.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(repository.branch).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Spacer(minLength: 4)
            if repository.changes > 0 {
                Text("\(repository.changes)")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .widgetAccentable()
                Text(repository.changes == 1 ? String(localized: "Änderung") : String(localized: "Änderungen")).font(.system(size: 12, weight: .medium))
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(WidgetPalette.added.color)
                    .widgetAccentable()
                    .padding(.bottom, 3)
                Text("Alles committet").font(.system(size: 12, weight: .medium))
            }
            HStack(spacing: 6) {
                if repository.ahead + repository.behind > 0 {
                    SyncCount(symbol: "arrow.up", count: repository.ahead)
                    SyncCount(symbol: "arrow.down", count: repository.behind)
                } else if let date = repository.commits.first?.date {
                    Text(date.widgetRelative).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Letzte Commits eines Projekts als Linie mit Punkten.
struct CommitLines: View {
    let commits: [WidgetSnapshot.Commit]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(commits) { commit in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(commit.id == commits.first?.id ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.25)))
                        .frame(width: 6, height: 6)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(commit.summary).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text("\(commit.author) · \(commit.date.widgetRelative)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            if commits.isEmpty {
                Text("Noch keine Commits").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Aktivität

struct ActivityView: View {
    let repositories: [WidgetSnapshot.Repository]
    let title: String
    let color: Color
    let onlyMine: Bool
    let family: WidgetFamily
    /// Gesetzt: Beiträge dieses Accounts vom Server statt der Commits auf dem Gerät.
    var account: WidgetSnapshot.Account?

    var body: some View {
        let counts = account.map { DayCounts($0) } ?? DayCounts(repositories, onlyMine: onlyMine)
        VStack(alignment: .leading, spacing: family.isSmall ? 8 : 10) {
            HStack(spacing: 6) {
                WidgetHeader(title: title, symbol: "square.grid.3x3.fill", tint: color, showsFetch: false)
                if !family.isSmall {
                    Text("\(counts.sum(days: 7)) diese Woche")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if family.isLarge {
                Heatmap(counts: counts, color: color, spacing: 3).frame(height: 108)
                HStack(spacing: 8) {
                    StatTile(value: "\(counts.sum(days: 30))", label: String(localized: "in 30 Tagen"))
                    StatTile(value: "\(counts.streak)", label: counts.streak == 1 ? String(localized: "Tag Serie") : String(localized: "Tage Serie"))
                }
                RankingList(repositories: repositories, onlyMine: onlyMine)
            } else {
                Heatmap(counts: counts, color: color)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(repositories.count == 1 ? WidgetSnapshot.link(repository: repositories[0].name, section: "history") : nil)
    }
}

/// Welche Projekte in den letzten 30 Tagen am meisten Commits hatten.
private struct RankingList: View {
    let repositories: [WidgetSnapshot.Repository]
    let onlyMine: Bool

    var body: some View {
        let ranked = repositories
            .map { (repository: $0, count: DayCounts([$0], onlyMine: onlyMine).sum(days: 30)) }
            .filter { $0.count > 0 }
            .sorted { $0.count > $1.count }
            .prefix(3)
        let peak = max(ranked.first?.count ?? 1, 1)
        VStack(spacing: 8) {
            ForEach(Array(ranked), id: \.repository.id) { entry in
                HStack(spacing: 8) {
                    Text(entry.repository.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .frame(width: 96, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(entry.repository.color.color)
                            .frame(width: max(proxy.size.width * CGFloat(entry.count) / CGFloat(peak), 6))
                    }
                    .frame(height: 7)
                    Text("\(entry.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .widgetAccentable()
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 11, style: .continuous))
    }
}

// MARK: - Statistik

struct StatsView: View {
    let repositories: [WidgetSnapshot.Repository]
    let title: String
    let color: Color
    let onlyMine: Bool
    let family: WidgetFamily
    /// Gesetzt: Beiträge dieses Accounts vom Server statt der Commits auf dem Gerät.
    var account: WidgetSnapshot.Account?

    var body: some View {
        let stats = WidgetStats(repositories, onlyMine: onlyMine, account: account)
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: title, symbol: "flame.fill", tint: WidgetPalette.changed.color, showsFetch: false)
            Spacer(minLength: 6)
            if family.isSmall {
                Text("\(stats.counts.streak)")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .widgetAccentable()
                Text(stats.counts.streak == 1 ? String(localized: "Tag in Folge") : String(localized: "Tage in Folge")).font(.system(size: 12, weight: .medium))
                Text("Heute \(stats.counts[stats.counts.today]) · Woche \(stats.counts.sum(days: 7))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            } else {
                HStack(spacing: 14) {
                    VStack(spacing: 7) {
                        HStack(spacing: 7) {
                            StatTile(value: "\(stats.counts.streak)", label: stats.counts.streak == 1 ? String(localized: "Tag Serie") : String(localized: "Tage Serie"))
                            StatTile(value: "\(stats.counts[stats.counts.today])", label: String(localized: "heute"))
                        }
                        HStack(spacing: 7) {
                            lineTile("+\(stats.added.compact)", color: WidgetPalette.added.color)
                            lineTile("−\(stats.removed.compact)", color: WidgetPalette.removed.color)
                        }
                    }
                    WeekBars(counts: stats.counts, color: color)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(repositories.count == 1 ? WidgetSnapshot.link(repository: repositories[0].name, section: "history") : nil)
    }

    private func lineTile(_ value: String, color: Color) -> some View {
        Text(value)
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(color.opacity(0.13), in: .rect(cornerRadius: 11, style: .continuous))
    }
}

/// Commits der letzten sieben Tage als Balken.
struct WeekBars: View {
    let counts: DayCounts
    let color: Color

    var body: some View {
        let values = counts.recent(days: 7)
        let peak = max(values.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 5) {
            Text("\(values.reduce(0, +)) in 7 Tagen").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    VStack(spacing: 4) {
                        GeometryReader { proxy in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(values[index] == 0 ? Color.primary.opacity(0.08) : index == 6 ? color : color.opacity(0.55))
                                .frame(height: max(proxy.size.height * CGFloat(values[index]) / CGFloat(peak), 5))
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        Text(letter(index)).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }
            .widgetAccentable()
        }
    }

    private func letter(_ index: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: index - 6, to: .now) ?? .now
        return ["S", "M", "D", "M", "D", "F", "S"][Calendar.current.component(.weekday, from: date) - 1]
    }
}

// MARK: - Letzte Commits

struct CommitsView: View {
    let repositories: [WidgetSnapshot.Repository]
    let title: String
    let accent: Color
    let family: WidgetFamily

    private struct Row: Identifiable {
        let repository: WidgetSnapshot.Repository
        let commit: WidgetSnapshot.Commit
        var id: String { repository.name + commit.id }
    }

    private var rows: [Row] {
        repositories.flatMap { repository in repository.commits.map { Row(repository: repository, commit: $0) } }
            .sorted { $0.commit.date > $1.commit.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family.isLarge ? 11 : 8) {
            WidgetHeader(title: title, symbol: "clock.arrow.circlepath", tint: accent)
            ForEach(rows.prefix(family.isLarge ? 7 : 3)) { row in
                Link(destination: WidgetSnapshot.link(repository: row.repository.name, section: "history")) {
                    HStack(spacing: 9) {
                        RepositoryBadge(repository: row.repository, size: family.isLarge ? 30 : 26)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.commit.summary).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(row.commit.author) · \(row.commit.date.widgetRelative)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            if rows.isEmpty {
                WidgetMessage(symbol: "clock", title: String(localized: "Noch keine Commits"), detail: String(localized: "Hier erscheinen deine letzten Commits."))
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Pull Requests und Issues

struct TeamItemsView: View {
    let items: [WidgetSnapshot.Item]
    let title: String
    let family: WidgetFamily

    private var pulls: Int { items.filter { $0.kind == .pull }.count }
    private var issues: Int { items.count - pulls }

    var body: some View {
        if family.isSmall {
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(title: title, symbol: "person.2.fill", tint: WidgetPalette.pull.color, showsFetch: false)
                Spacer(minLength: 0)
                count(pulls, label: pulls == 1 ? "Pull Request" : "Pull Requests", symbol: "arrow.triangle.pull", color: WidgetPalette.pull.color)
                count(issues, label: issues == 1 ? "Issue" : "Issues", symbol: "smallcircle.filled.circle", color: WidgetPalette.added.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(items.first.map { WidgetSnapshot.link(repository: $0.repository, section: "team") })
        } else if items.isEmpty {
            WidgetMessage(symbol: "tray", title: String(localized: "Nichts offen"),
                          detail: String(localized: "Offene Pull Requests und Issues deiner verbundenen Konten erscheinen hier."))
        } else {
            VStack(alignment: .leading, spacing: family.isLarge ? 11 : 8) {
                WidgetHeader(title: title, symbol: "person.2.fill", tint: WidgetPalette.pull.color)
                ForEach(items.prefix(family.isLarge ? 7 : 3)) { item in
                    Link(destination: WidgetSnapshot.link(repository: item.repository, section: "team")) { row(item) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func count(_ value: Int, label: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: -1) {
                Text("\(value)").font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit().widgetAccentable()
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ item: WidgetSnapshot.Item) -> some View {
        let color = item.isDraft ? Color.secondary : item.kind == .pull ? WidgetPalette.pull.color : WidgetPalette.added.color
        return HStack(spacing: 9) {
            Image(systemName: item.kind == .pull ? "arrow.triangle.pull" : "smallcircle.filled.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(color.opacity(0.15), in: .rect(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(["\(item.repository) #\(item.number)", item.author].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
