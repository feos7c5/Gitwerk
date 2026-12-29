import Foundation
import Observation

/// Pull Requests, Issues und Builds aller Projekte an einer Stelle.
/// Übersicht und Widgets lesen daraus; jedes Projekt wird höchstens alle paar Minuten neu geladen.
@MainActor
@Observable
final class ProjectFeed {
    static let shared = ProjectFeed()

    struct Entry: Codable {
        var date: Date
        /// Benutzername des verbundenen Kontos.
        var me: String
        var pulls: [ForgePullRequest]
        var issues: [ForgeIssue]
        /// Prüfungen des aktuellen Branches auf dem Server.
        var builds: ForgeCIStatus?
        var error: String?

        var buildState: CheckStatus? { builds?.overall }
    }

    /// Schlüssel: Pfad des Projekts.
    private(set) var entries: [String: Entry] = [:]
    private(set) var isLoading = false
    @ObservationIgnored private var running: Task<Void, Never>?

    private static let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("project-feed.json")

    private init() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let stored = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = stored
    }

    func entry(for repository: RepositorySummary) -> Entry? { entries[repository.url.path] }

    /// Lädt veraltete Projekte neu; `maxAge` in Sekunden. Gleichzeitige Aufrufe warten aufeinander.
    func refresh(_ repositories: [RepositorySummary], maxAge: TimeInterval = 15 * 60) async {
        if let running { await running.value }
        let task = Task { await load(repositories, maxAge: maxAge) }
        running = task
        await task.value
        running = nil
    }

    private func load(_ repositories: [RepositorySummary], maxAge: TimeInterval) async {
        let paths = Set(repositories.map(\.url.path))
        entries = entries.filter { paths.contains($0.key) }
        let due = repositories.filter { repository in
            guard let remote = repository.remoteURL, let forge = ForgeRepo.parse(remoteURL: remote),
                  ForgeClient(repo: forge).isAuthenticated else {
                entries[repository.url.path] = nil
                return false
            }
            return (entries[repository.url.path]?.date ?? .distantPast) < .now.addingTimeInterval(-maxAge)
        }
        guard !due.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        await withTaskGroup(of: (String, Entry).self) { group in
            var waiting = due.makeIterator()
            func startNext() {
                guard let next = waiting.next(), let remote = next.remoteURL, let forge = ForgeRepo.parse(remoteURL: remote) else { return }
                let path = next.url.path, known = entries[path]
                let branch = next.head.upstream.map { $0.split(separator: "/", maxSplits: 1).last.map(String.init) ?? $0 }
                group.addTask { (path, await Self.fetch(forge, branch: branch, known: known)) }
            }
            // Höchstens vier Projekte gleichzeitig, damit kein Server uns ausbremst.
            for _ in 0..<4 { startNext() }
            for await (path, entry) in group {
                entries[path] = entry
                startNext()
            }
        }
        try? JSONEncoder().encode(entries).write(to: Self.cacheURL, options: .atomic)
    }

    /// Nur die Builds neu laden – für laufende Pipelines.
    func refreshBuilds(_ repositories: [RepositorySummary]) async {
        for repository in repositories {
            guard let remote = repository.remoteURL, let forge = ForgeRepo.parse(remoteURL: remote),
                  let branch = entries[repository.url.path]?.builds?.branch,
                  let status = try? await ForgeClient(repo: forge).ciStatus(branch: branch) else { continue }
            entries[repository.url.path]?.builds = status
        }
    }

    nonisolated private static func fetch(_ forge: ForgeRepo, branch: String?, known: Entry?) async -> Entry {
        let client = ForgeClient(repo: forge)
        do {
            async let pulls = client.pullRequests(state: .open)
            async let issues = client.issues(state: .open)
            let me: String
            if let known, !known.me.isEmpty { me = known.me } else { me = (try? await client.currentUser()) ?? "" }
            let target: String?
            if let branch { target = branch } else { target = try? await client.defaultBranch() }
            var builds: ForgeCIStatus?
            if let target, !target.isEmpty { builds = try? await client.ciStatus(branch: target) }
            // Issues sind bei manchen Projekten abgeschaltet – das ist kein Fehler.
            return Entry(date: .now, me: me, pulls: try await pulls, issues: (try? await issues) ?? [], builds: builds, error: nil)
        } catch {
            return Entry(date: .now, me: known?.me ?? "", pulls: known?.pulls ?? [], issues: known?.issues ?? [],
                         builds: known?.builds, error: error.localizedDescription)
        }
    }
}
