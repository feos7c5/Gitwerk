import SwiftUI
import WidgetKit

// MARK: - Daten (Gegenstück zu WidgetBridge.Entry in der App)

struct WidgetRepository: Codable, Hashable {
    let name: String
    let branch: String
    let changes: Int
    let ahead: Int
    let behind: Int
    let updated: Date
}

enum WidgetStore {
    static let appGroup = "group.de.gitwerk.app"
    static let fileName = "widget-repositories.json"

    static func load() -> [WidgetRepository] {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let data = try? Data(contentsOf: container.appendingPathComponent(fileName)),
              let entries = try? JSONDecoder().decode([WidgetRepository].self, from: data) else { return [] }
        // Repositories mit Änderungen zuerst.
        return entries.sorted { lhs, rhs in
            if (lhs.changes > 0) != (rhs.changes > 0) { return lhs.changes > 0 }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func link(for name: String) -> URL? {
        var components = URLComponents()
        components.scheme = "gitwerk"
        components.host = "repo"
        components.path = "/" + name
        return components.url
    }
}

// MARK: - Timeline

struct RepositoryEntry: TimelineEntry {
    let date: Date
    let repositories: [WidgetRepository]
}

struct RepositoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> RepositoryEntry {
        RepositoryEntry(date: .now, repositories: [
            WidgetRepository(name: "mein-projekt", branch: "main", changes: 3, ahead: 1, behind: 0, updated: .now),
            WidgetRepository(name: "website", branch: "develop", changes: 0, ahead: 0, behind: 2, updated: .now),
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (RepositoryEntry) -> Void) {
        let repositories = WidgetStore.load()
        completion(repositories.isEmpty ? placeholder(in: context) : RepositoryEntry(date: .now, repositories: repositories))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RepositoryEntry>) -> Void) {
        let entry = RepositoryEntry(date: .now, repositories: WidgetStore.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

// MARK: - Darstellung

struct RepositoryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RepositoryEntry

    private var totalChanges: Int { entry.repositories.reduce(0) { $0 + $1.changes } }
    private var limit: Int {
        switch family {
        case .systemLarge, .systemExtraLarge: 7
        case .systemMedium: 3
        default: 1
        }
    }

    var body: some View {
        if entry.repositories.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.slash")
                    .font(.title2)
                Text("Keine Repositories")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if family == .systemSmall {
            small
        } else {
            list
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Gitwerk", systemImage: "arrow.triangle.branch")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(totalChanges)")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .widgetAccentable()
            Text(totalChanges == 1 ? "Änderung" : "Änderungen")
                .font(.caption)
            Text("in \(entry.repositories.filter { $0.changes > 0 }.count) von \(entry.repositories.count) Repos")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(entry.repositories.first.flatMap { WidgetStore.link(for: $0.name) })
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Gitwerk", systemImage: "arrow.triangle.branch")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            ForEach(entry.repositories.prefix(limit), id: \.self) { repo in
                Link(destination: WidgetStore.link(for: repo.name) ?? URL(string: "gitwerk://")!) {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.connected.to.line.below.fill")
                            .foregroundStyle(.tint)
                            .widgetAccentable()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(repo.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            HStack(spacing: 4) {
                                Text(repo.branch)
                                if repo.ahead > 0 { Text("↑\(repo.ahead)") }
                                if repo.behind > 0 { Text("↓\(repo.behind)") }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if repo.changes > 0 {
                            Text("\(repo.changes)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.orange.opacity(0.2), in: .capsule)
                                .foregroundStyle(.orange)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct RepositoriesWidget: Widget {
    let kind = "GitwerkRepositories"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RepositoryProvider()) { entry in
            RepositoryWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Repositories")
        .description("Zeigt deine Repositories mit offenen Änderungen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct GitwerkWidgetBundle: WidgetBundle {
    var body: some Widget {
        RepositoriesWidget()
        #if !targetEnvironment(macCatalyst)
        LockScreenRepositoriesWidget()
        GitOperationLiveActivity()
        FetchAllControl()
        OpenGitwerkControl()
        #endif
    }
}

// MARK: - Sperrbildschirm-Widgets (nur iPhone/iPad)

#if !targetEnvironment(macCatalyst)

struct LockScreenRepositoriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GitwerkLockScreen", provider: RepositoryProvider()) { entry in
            LockScreenView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Gitwerk kompakt")
        .description("Offene Änderungen auf dem Sperrbildschirm.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RepositoryEntry

    private var total: Int { entry.repositories.reduce(0) { $0 + $1.changes } }
    private var dirty: [WidgetRepository] { entry.repositories.filter { $0.changes > 0 } }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "arrow.triangle.branch").font(.caption)
                    Text("\(total)").font(.title3.weight(.bold).monospacedDigit())
                }
            }
        case .accessoryInline:
            Label(total == 0 ? "Alles committet" : "\(total) Änderungen in \(dirty.count) Repos",
                  systemImage: "arrow.triangle.branch")
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Gitwerk", systemImage: "arrow.triangle.branch")
                    .font(.caption.weight(.semibold))
                if dirty.isEmpty {
                    Text("Alles committet").font(.caption)
                } else {
                    ForEach(dirty.prefix(2), id: \.self) { repo in
                        Text("\(repo.name): \(repo.changes)").font(.caption).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
