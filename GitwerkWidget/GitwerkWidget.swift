import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Einstellungen der Widgets

/// Projekt zur Auswahl beim Bearbeiten eines Widgets.
struct WidgetRepositoryEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Projekt"
    static let defaultQuery = WidgetRepositoryQuery()

    let id: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct WidgetRepositoryQuery: EntityQuery {
    /// Auch Projekte liefern, die gerade fehlen – sonst vergisst das Widget seine Auswahl.
    func entities(for identifiers: [String]) async throws -> [WidgetRepositoryEntity] {
        identifiers.map(WidgetRepositoryEntity.init(id:))
    }

    func suggestedEntities() async throws -> [WidgetRepositoryEntity] {
        guard case .ready(let snapshot) = WidgetSnapshot.load() else { return [] }
        return snapshot.repositories.map { WidgetRepositoryEntity(id: $0.name) }
    }
}

enum CommitScope: String, AppEnum {
    case mine, everyone

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Commits"
    static let caseDisplayRepresentations: [CommitScope: DisplayRepresentation] = [
        .mine: "Nur meine", .everyone: "Von allen",
    ]
}

enum TeamScope: String, AppEnum {
    case all, pulls, issues

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Inhalt"
    static let caseDisplayRepresentations: [TeamScope: DisplayRepresentation] = [
        .all: "Alles", .pulls: "Pull Requests", .issues: "Issues",
    ]
}

enum LockScreenContent: String, AppEnum {
    case changes, streak, week

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Inhalt"
    static let caseDisplayRepresentations: [LockScreenContent: DisplayRepresentation] = [
        .changes: "Offene Änderungen", .streak: "Serie", .week: "Commits diese Woche",
    ]
}

struct RepositoryConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Projekt"

    @Parameter(title: "Projekt") var repository: WidgetRepositoryEntity?
}

struct ActivityConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Aktivität"
    static let description: IntentDescription? = IntentDescription("Ohne Auswahl zählen alle Projekte.")

    @Parameter(title: "Projekt") var repository: WidgetRepositoryEntity?
    @Parameter(title: "Commits", default: .mine) var scope: CommitScope
}

struct TeamConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Pull Requests und Issues"

    @Parameter(title: "Projekt") var repository: WidgetRepositoryEntity?
    @Parameter(title: "Inhalt", default: .all) var scope: TeamScope
}

struct LockScreenConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Sperrbildschirm"

    @Parameter(title: "Inhalt", default: .changes) var content: LockScreenContent
    @Parameter(title: "Projekt") var repository: WidgetRepositoryEntity?
}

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
            WidgetMessage(symbol: "square.stack.3d.up", title: "Noch keine Projekte", detail: "Lege in Gitwerk ein Projekt an oder klone eins.")
        case .ready(let snapshot):
            content(snapshot)
        case .neverWritten:
            WidgetMessage(symbol: "hand.tap", title: "Gitwerk öffnen", detail: "Einmal öffnen, dann erscheinen hier deine Projekte.")
        case .noAccess:
            WidgetMessage(symbol: "lock", title: "Kein Zugriff", detail: "Beim Signieren fehlt die App Group. App neu signieren.")
        }
    }
}

extension WidgetSnapshot {
    /// Das gewählte Projekt oder alle.
    func selection(_ entity: WidgetRepositoryEntity?) -> [Repository] {
        guard let entity, let match = repositories.first(where: { $0.name == entity.id }) else { return repositories }
        return [match]
    }

    /// Ohne Auswahl das Projekt, an dem zuletzt gearbeitet wurde.
    func single(_ entity: WidgetRepositoryEntity?) -> Repository? {
        if let entity { return repositories.first { $0.name == entity.id } }
        return repositories.max { ($0.commits.first?.date ?? .distantPast) < ($1.commits.first?.date ?? .distantPast) }
    }
}

// MARK: - Widgets

struct RepositoriesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "GitwerkRepositories", intent: OverviewConfiguration.self,
                               provider: SnapshotProvider<OverviewConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { OverviewView(snapshot: $0, family: family) }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Projekte")
        .description("Alle Projekte mit offenen Änderungen, ↑ und ↓.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Die Übersicht hat nichts einzustellen.
struct OverviewConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Projekte"
}

struct SingleRepositoryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "GitwerkRepository", intent: RepositoryConfiguration.self,
                               provider: SnapshotProvider<RepositoryConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    if let repository = snapshot.single(entry.configuration.repository) {
                        RepositoryDetailView(repository: repository, family: family)
                    } else {
                        WidgetMessage(symbol: "questionmark.folder", title: "Projekt fehlt", detail: "Halte das Widget gedrückt und wähle ein anderes.")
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
        AppIntentConfiguration(kind: "GitwerkActivity", intent: ActivityConfigurationIntent.self,
                               provider: SnapshotProvider<ActivityConfigurationIntent>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    let selection = snapshot.selection(entry.configuration.repository)
                    ActivityView(repositories: selection, title: selection.count == 1 ? selection[0].name : "Aktivität",
                                 color: selection.count == 1 ? selection[0].color.color : WidgetPalette.added.color,
                                 onlyMine: entry.configuration.scope == .mine, family: family)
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
        AppIntentConfiguration(kind: "GitwerkStats", intent: ActivityConfigurationIntent.self,
                               provider: SnapshotProvider<ActivityConfigurationIntent>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    let selection = snapshot.selection(entry.configuration.repository)
                    StatsView(repositories: selection, title: selection.count == 1 ? selection[0].name : "Statistik",
                              color: selection.count == 1 ? selection[0].color.color : snapshot.accent.color,
                              onlyMine: entry.configuration.scope == .mine, family: family)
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
        AppIntentConfiguration(kind: "GitwerkCommits", intent: RepositoryConfiguration.self,
                               provider: SnapshotProvider<RepositoryConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    CommitsView(repositories: snapshot.selection(entry.configuration.repository), accent: snapshot.accent.color, family: family)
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
        AppIntentConfiguration(kind: "GitwerkTeam", intent: TeamConfiguration.self,
                               provider: SnapshotProvider<TeamConfiguration>()) { entry in
            FamilyReader { family in
                SnapshotContent(data: entry.data) { snapshot in
                    TeamItemsView(items: items(snapshot, entry.configuration), title: title(entry.configuration), family: family)
                }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Pull Requests und Issues")
        .description("Was auf GitHub, GitLab und Codeberg offen ist.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }

    private func items(_ snapshot: WidgetSnapshot, _ configuration: TeamConfiguration) -> [WidgetSnapshot.Item] {
        snapshot.items.filter { item in
            if let repository = configuration.repository, item.repository != repository.id { return false }
            switch configuration.scope {
            case .all: return true
            case .pulls: return item.kind == .pull
            case .issues: return item.kind == .issue
            }
        }
    }

    private func title(_ configuration: TeamConfiguration) -> String {
        if let repository = configuration.repository { return repository.id }
        switch configuration.scope {
        case .all: return "Offen"
        case .pulls: return "Pull Requests"
        case .issues: return "Issues"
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
struct GitwerkWidgetBundle: WidgetBundle {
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
        OpenGitwerkControl()
        #endif
    }
}

// MARK: - Sperrbildschirm (nur iPhone/iPad)

#if !targetEnvironment(macCatalyst)
struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "GitwerkLockScreen", intent: LockScreenConfiguration.self,
                               provider: SnapshotProvider<LockScreenConfiguration>()) { entry in
            LockScreenView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Gitwerk kompakt")
        .description("Änderungen, Serie oder Commits der Woche.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry<LockScreenConfiguration>

    var body: some View {
        if case .ready(let snapshot) = entry.data {
            ready(snapshot.selection(entry.configuration.repository))
        } else {
            Label("Gitwerk öffnen", systemImage: "arrow.triangle.branch").font(.caption)
        }
    }

    @ViewBuilder
    private func ready(_ repositories: [WidgetSnapshot.Repository]) -> some View {
        let stats = WidgetStats(repositories, onlyMine: true)
        let dirty = repositories.filter { $0.changes > 0 }
        let changes = dirty.reduce(0) { $0 + $1.changes }
        switch entry.configuration.content {
        case .changes:
            LockScreenValue(family: family, symbol: "arrow.triangle.branch", value: changes,
                            title: changes == 0 ? "Alles committet" : changes == 1 ? "1 Änderung" : "\(changes) Änderungen",
                            detail: repositories.count == 1 ? "\(repositories[0].name) · \(repositories[0].branch)"
                                : dirty.isEmpty ? "\(repositories.count) Projekte" : dirty.prefix(2).map(\.name).joined(separator: ", "),
                            bars: nil)
        case .streak:
            LockScreenValue(family: family, symbol: "flame.fill", value: stats.counts.streak,
                            title: stats.counts.streak == 1 ? "1 Tag in Folge" : "\(stats.counts.streak) Tage in Folge",
                            detail: stats.counts[stats.counts.today] == 0 ? "Heute noch kein Commit" : "Heute \(stats.counts[stats.counts.today]) Commits",
                            bars: nil)
        case .week:
            LockScreenValue(family: family, symbol: "checkmark.circle", value: stats.counts.sum(days: 7),
                            title: "\(stats.counts.sum(days: 7)) Commits in 7 Tagen", detail: "", bars: stats.counts.recent(days: 7))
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
