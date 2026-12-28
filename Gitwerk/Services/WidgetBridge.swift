import Foundation
import WidgetKit

/// Sammelt die Daten für die Widgets und legt sie in den gemeinsamen Speicher.
@MainActor
enum WidgetBridge {
    /// Nur dieser Name ist im Projekt eingetragen; daran hängt der Speicherort der Projekte.
    /// Für die Widgets gelten auch umbenannte Gruppen (siehe `SharedContainer`).
    nonisolated static let appGroup = SharedContainer.originalGroup

    private static let worker = GitWorker(label: "widgets")
    /// `nil`, solange die Projektliste noch nicht geladen ist – sonst würde ein leerer Stand die Widgets leeren.
    private static var summaries: [RepositorySummary]?
    private static var cache = Cache.load()
    private static var pending: Task<Void, Never>?
    private static var lastPublished: WidgetSnapshot?

    /// Teure Ergebnisse je Projekt, damit nicht jedes Mal der ganze Verlauf gelesen wird.
    private struct Cache: Codable {
        struct Entry: Codable {
            var head: String
            var day: Int
            var identity: String
            var activity: WidgetSnapshot.Activity
            var commits: [WidgetSnapshot.Commit]
        }
        struct Team: Codable {
            var date: Date
            var items: [WidgetSnapshot.Item]
        }
        var entries: [String: Entry] = [:]
        var team: [String: Team] = [:]

        private static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("widget-cache.json")

        static func load() -> Cache {
            guard let data = try? Data(contentsOf: url) else { return Cache() }
            return (try? JSONDecoder().decode(Cache.self, from: data)) ?? Cache()
        }

        func save() {
            try? JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
        }
    }

    // MARK: Anstoßen

    /// Neue Projektliste (Start, Rückkehr zur Liste, Fetch).
    static func publish(_ repositories: [RepositorySummary]) {
        summaries = repositories
        schedule(after: .milliseconds(100))
    }

    /// Ein geöffnetes Projekt hat sich geändert (Commit, Push, gespeicherte Datei …).
    static func update(url: URL, head: HeadInfo, changes: Int) {
        guard var list = summaries, let index = list.firstIndex(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        let old = list[index]
        guard old.head != head || old.changeCount != changes else { return }
        list[index] = RepositorySummary(url: old.url, name: old.name, head: head, changeCount: changes,
                                             remoteURL: old.remoteURL, lastModified: old.lastModified,
                                             isLinked: old.isLinked, place: old.place)
        summaries = list
        schedule(after: .seconds(1))
    }

    private static func schedule(after delay: Duration) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    /// Wartet, bis die Widgets auf dem neuesten Stand sind (Hintergrundlauf, Fetch-Knopf).
    static func finish() async {
        pending?.cancel()
        await refresh()
    }

    // MARK: Zusammenstellen

    private static func refresh() async {
        guard let current = summaries else { return }
        await loadActivity(for: current)
        save(current)
        guard !Task.isCancelled else { return }
        if await loadTeam(for: current) { save(current) }
    }

    private static func loadActivity(for repositories: [RepositorySummary]) async {
        let identity = RepositoryLocator.identity
        let identityKey = "\(identity.name)|\(identity.email)"
        let today = WidgetSnapshot.day(.now)
        for repository in repositories {
            let url = repository.url
            let known = cache.entries[url.path]
            let entry = try? await worker.run { () -> Cache.Entry? in
                let repo = try GitRepository(at: url)
                let commits = (try? repo.log(limit: 6)) ?? []
                let head = commits.first?.id ?? ""
                if let known, known.head == head, known.day == today, known.identity == identityKey { return nil }
                return Cache.Entry(head: head, day: today, identity: identityKey,
                                   activity: repo.activity(identity: identity, today: today),
                                   commits: commits.map {
                                       WidgetSnapshot.Commit(id: $0.id, summary: String($0.summary.prefix(120)),
                                                             author: $0.authorName, date: $0.date)
                                   })
            }
            if let entry { cache.entries[url.path] = entry }
            if Task.isCancelled { return }
        }
        let paths = Set(repositories.map(\.url.path))
        cache.entries = cache.entries.filter { paths.contains($0.key) }
        cache.team = cache.team.filter { paths.contains($0.key) }
        cache.save()
    }

    /// Offene Pull Requests und Issues – nur für verbundene Konten und höchstens alle 15 Minuten je Projekt.
    private static func loadTeam(for repositories: [RepositorySummary]) async -> Bool {
        var changed = false
        for repository in repositories.prefix(30) {
            let key = repository.url.path
            if let known = cache.team[key], known.date > .now.addingTimeInterval(-15 * 60) { continue }
            guard let remote = repository.remoteURL, let forge = ForgeRepo.parse(remoteURL: remote) else { continue }
            let client = ForgeClient(repo: forge)
            guard client.isAuthenticated else { continue }
            guard let pulls = try? await client.pullRequests(state: .open) else { continue }
            let issues = (try? await client.issues(state: .open)) ?? []
            if Task.isCancelled { return changed }
            let items = pulls.prefix(20).map {
                WidgetSnapshot.Item(kind: .pull, repository: repository.name, number: $0.number,
                                    title: String($0.title.prefix(120)), author: $0.author,
                                    date: $0.updatedAt ?? $0.createdAt, isDraft: $0.isDraft)
            } + issues.prefix(20).map {
                WidgetSnapshot.Item(kind: .issue, repository: repository.name, number: $0.number,
                                    title: String($0.title.prefix(120)), author: $0.author,
                                    date: $0.createdAt, isDraft: false)
            }
            cache.team[key] = Cache.Team(date: .now, items: items)
            changed = true
        }
        if changed { cache.save() }
        return changed
    }

    private static func save(_ repositories: [RepositorySummary]) {
        let accent = AccentTheme.current.hex
        let accentPair = ColorPair(light: accent.light, dark: accent.dark)
        let usesProjectColors = AppSettings.shared.projectColors
        let entries = repositories.map { repository in
            let known = cache.entries[repository.url.path]
            return WidgetSnapshot.Repository(
                name: repository.name, monogram: ProjectColor.monogram(for: repository.name),
                color: usesProjectColors ? ProjectColor.pair(for: repository.name) : accentPair,
                branch: repository.head.displayName, changes: repository.changeCount,
                ahead: repository.head.ahead, behind: repository.head.behind,
                commits: known?.commits ?? [], activity: known?.activity ?? .empty)
        }
        let items = repositories.flatMap { cache.team[$0.url.path]?.items ?? [] }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        var snapshot = WidgetSnapshot(updated: .now, accent: accentPair, repositories: entries, items: Array(items.prefix(60)))
        guard snapshot.save() else { return }
        // iOS begrenzt, wie oft Widgets neu geladen werden – nur bei echten Änderungen anstoßen.
        snapshot.updated = .distantPast
        guard snapshot != lastPublished else { return }
        lastPublished = snapshot
        WidgetCenter.shared.reloadAllTimelines()
    }
}
