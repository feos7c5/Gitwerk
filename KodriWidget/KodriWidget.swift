import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Timeline

struct SnapshotEntry<Configuration>: TimelineEntry {
    let date: Date
    let data: WidgetSnapshot.Loaded
    let configuration: Configuration
}

struct SnapshotProvider<Configuration: WidgetConfigurationIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry<Configuration> {
        SnapshotEntry(date: .now, data: .ready(.example), configuration: Configuration())
    }

    func snapshot(for configuration: Configuration, in context: Context) async -> SnapshotEntry<Configuration> {
        let data = WidgetSnapshot.load()
        // In der Galerie Beispieldaten zeigen, solange es keine eigenen gibt.
        if context.isPreview {
            guard case .ready(let snapshot) = data, !snapshot.repositories.isEmpty else {
                return SnapshotEntry(date: .now, data: .ready(.example), configuration: configuration)
            }
        }
        return SnapshotEntry(date: .now, data: data, configuration: configuration)
    }

    func timeline(for configuration: Configuration, in context: Context) async -> Timeline<SnapshotEntry<Configuration>> {
        // Die App lädt neu, sobald sich etwas ändert. Dazwischen nur, damit „vor 2 Std.“ und die Serie stimmen.
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(24 * 3600)).addingTimeInterval(30)
        let next = min(Date.now.addingTimeInterval(30 * 60), midnight)
        return Timeline(entries: [SnapshotEntry(date: .now, data: WidgetSnapshot.load(), configuration: configuration)],
                        policy: .after(next))
    }
}

/// Zeigt den Inhalt oder sagt, warum es keinen gibt.
struct SnapshotContent<Content: View>: View {
    let data: WidgetSnapshot.Loaded
    @ViewBuilder let content: (WidgetSnapshot) -> Content

    var body: some View {
        switch data {
        case .ready(let snapshot) where snapshot.repositories.isEmpty:
            WidgetMessage(symbol: "square.stack.3d.up", title: String(localized: "Noch keine Projekte"), detail: String(localized: "Lege in Kodri ein Projekt an oder klone eins."))
        case .ready(let snapshot):
            content(snapshot)
        case .neverWritten:
            WidgetMessage(symbol: "hand.tap", title: String(localized: "Kodri öffnen"), detail: String(localized: "Einmal öffnen, dann erscheinen hier deine Projekte."))
        case .noAccess:
            WidgetMessage(symbol: "lock", title: String(localized: "Kein Zugriff"), detail: String(localized: "Beim Signieren fehlt die App Group. App neu signieren."))
        }
    }
}

// MARK: - Widgets

struct RepositoriesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriRepositories", intent: OverviewConfiguration.self,
                               provider: SnapshotProvider<OverviewConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    let shown = entry.configuration.apply(to: snapshot)
                    if shown.repositories.isEmpty {
                        entry.configuration.emptyMessage
                    } else {
                        OverviewView(snapshot: shown, family: family)
                    }
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Projekte")
        .description("Alle Projekte mit offenen Änderungen, ↑ und ↓.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SingleRepositoryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriRepository", intent: RepositoryConfiguration.self,
                               provider: SnapshotProvider<RepositoryConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    if let repository = snapshot.project(entry.configuration.project) {
                        RepositoryDetailView(repository: repository, family: family, section: entry.configuration.target.section(for: repository))
                    } else {
                        WidgetMessage(symbol: "questionmark.folder", title: String(localized: "Projekt fehlt"), detail: String(localized: "Halte das Widget gedrückt und wähle ein anderes."))
                    }
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Ein Projekt")
        .description("Branch, Änderungen und letzte Commits eines Projekts.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ActivityWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriActivity", intent: ActivityConfigurationIntent.self,
                               provider: SnapshotProvider<ActivityConfigurationIntent>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    let selection = snapshot.projects(entry.configuration.source)
                    ActivityView(repositories: selection, title: snapshot.title(entry.configuration.source, all: String(localized: "Aktivität")),
                                 color: entry.configuration.source?.projectName != nil ? selection.first?.color.color ?? WidgetPalette.added.color : WidgetPalette.added.color,
                                 onlyMine: entry.configuration.onlyMine, family: family, account: snapshot.account(entry.configuration.source))
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Aktivität")
        .description("Commits der letzten Wochen als Kästchen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct StatsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriStats", intent: ActivityConfigurationIntent.self,
                               provider: SnapshotProvider<ActivityConfigurationIntent>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    let selection = snapshot.projects(entry.configuration.source)
                    StatsView(repositories: selection, title: snapshot.title(entry.configuration.source, all: String(localized: "Statistik")),
                              color: entry.configuration.source?.projectName != nil ? selection.first?.color.color ?? snapshot.accent.color : snapshot.accent.color,
                              onlyMine: entry.configuration.onlyMine, family: family, account: snapshot.account(entry.configuration.source))
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Statistik")
        .description("Serie, Commits und geänderte Zeilen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct CommitsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriCommits", intent: CommitsConfiguration.self,
                               provider: SnapshotProvider<CommitsConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    CommitsView(repositories: snapshot.projects(entry.configuration.source),
                                title: snapshot.title(entry.configuration.source, all: String(localized: "Letzte Commits")), accent: snapshot.accent.color, family: family)
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Letzte Commits")
        .description("Die neuesten Commits aller Projekte oder eines Projekts.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TeamWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriTeam", intent: TeamConfiguration.self,
                               provider: SnapshotProvider<TeamConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    TeamItemsView(items: items(snapshot, entry.configuration), title: title(snapshot, entry.configuration), family: family)
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Pull Requests und Issues")
        .description("Was auf GitHub, GitLab und Codeberg offen ist.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }

    private func items(_ snapshot: WidgetSnapshot, _ configuration: TeamConfiguration) -> [WidgetSnapshot.Item] {
        let names = Set(snapshot.projects(configuration.source).map(\.name))
        return snapshot.items.filter { item in
            guard names.contains(item.repository) else { return false }
            switch configuration.scope {
            case .all: return true
            case .pulls: return item.kind == .pull
            case .issues: return item.kind == .issue
            }
        }
    }

    private func title(_ snapshot: WidgetSnapshot, _ configuration: TeamConfiguration) -> String {
        switch configuration.scope {
        case .all: snapshot.title(configuration.source, all: String(localized: "Offen"))
        case .pulls: snapshot.title(configuration.source, all: "Pull Requests")
        case .issues: snapshot.title(configuration.source, all: "Issues")
        }
    }
}

/// Reicht die Größe des Widgets als Wert weiter.
struct FamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content

    var body: some View { content(family) }
}

@main
struct KodriWidgetBundle: WidgetBundle {
    var body: some Widget {
        RepositoriesWidget()
        SingleRepositoryWidget()
        ActivityWidget()
        StatsWidget()
        CommitsWidget()
        TeamWidget()
        #if !targetEnvironment(macCatalyst)
        LockScreenWidget()
        GitOperationLiveActivity()
        FetchAllControl()
        OpenKodriControl()
        #endif
    }
}

// MARK: - Sperrbildschirm (nur iPhone/iPad)

#if !targetEnvironment(macCatalyst)
struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "KodriLockScreen", intent: LockScreenConfiguration.self,
                               provider: SnapshotProvider<LockScreenConfiguration>()) { entry in
            LockScreenView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Kodri kompakt")
        .description("Änderungen, Serie oder Commits der Woche.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry<LockScreenConfiguration>

    var body: some View {
        if case .ready(let snapshot) = entry.data {
            ready(snapshot.projects(entry.configuration.source), account: snapshot.account(entry.configuration.source))
        } else {
            Label("Kodri öffnen", systemImage: "arrow.triangle.branch").font(.caption)
        }
    }

    @ViewBuilder
    private func ready(_ repositories: [WidgetSnapshot.Repository], account: WidgetSnapshot.Account?) -> some View {
        let stats = WidgetStats(repositories, onlyMine: true, account: account)
        let dirty = repositories.filter { $0.changes > 0 }
        let changes = dirty.reduce(0) { $0 + $1.changes }
        switch entry.configuration.content {
        case .changes:
            LockScreenValue(family: family, symbol: "arrow.triangle.branch", value: changes,
                            title: changes == 0 ? String(localized: "Alles committet") : changes == 1 ? String(localized: "1 Änderung") : String(localized: "\(changes) Änderungen"),
                            detail: repositories.count == 1 ? "\(repositories[0].name) · \(repositories[0].branch)"
                                : dirty.isEmpty ? String(localized: "\(repositories.count) Projekte") : dirty.prefix(2).map(\.name).joined(separator: ", "),
                            bars: nil)
        case .streak:
            LockScreenValue(family: family, symbol: "flame.fill", value: stats.counts.streak,
                            title: stats.counts.streak == 1 ? String(localized: "1 Tag in Folge") : String(localized: "\(stats.counts.streak) Tage in Folge"),
                            detail: stats.counts[stats.counts.today] == 0 ? String(localized: "Heute noch kein Commit") : String(localized: "Heute \(stats.counts[stats.counts.today]) Commits"),
                            bars: nil)
        case .week:
            LockScreenValue(family: family, symbol: "checkmark.circle", value: stats.counts.sum(days: 7),
                            title: String(localized: "\(stats.counts.sum(days: 7)) Commits in 7 Tagen"), detail: "", bars: stats.counts.recent(days: 7))
        }
    }
}

private struct LockScreenValue: View {
    let family: WidgetFamily
    let symbol: String
    let value: Int
    let title: String
    let detail: String
    let bars: [Int]?

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                    Text(value.compact)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                }
                .widgetAccentable()
            }
        case .accessoryInline:
            Label(title, systemImage: symbol)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
                if let bars {
                    let peak = max(bars.max() ?? 0, 1)
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(0..<bars.count, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 2)
                                .opacity(bars[index] == 0 ? 0.25 : 1)
                                .frame(height: max(26 * CGFloat(bars[index]) / CGFloat(peak), 4))
                        }
                    }
                    .frame(height: 26, alignment: .bottom)
                } else {
                    Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
