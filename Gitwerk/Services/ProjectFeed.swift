import Foundation
import Observation

/// Pull Requests, Issues und Builds aller Projekte an einer Stelle.
/// Übersicht und Widgets lesen daraus; jedes Projekt wird höchstens alle paar Minuten neu geladen.
@MainActor
@Observable
final class ProjectFeed {
    static let shared = ProjectFeed()

    typealias Entry = ProjectFeedEntry

    /// Schlüssel: Pfad des Projekts.
    private(set) var entries: [String: Entry] = [:]
    private(set) var isLoading = false
    /// Commits je Tag, aus dem Verlauf auf dem Gerät. Schlüssel wie oben.
    var activities: [String: WidgetSnapshot.Activity] = [:]
    /// Verbundene Accounts mit Beiträgen je Tag.
    private(set) var accounts: [WidgetSnapshot.Account] = []
    /// Accounts, deren Server keine Zahlen liefert; gezählt sind dann die Commits auf dem Gerät.
    private var localAccounts = Set(UserDefaults.standard.stringArray(forKey: "accounts.local") ?? [])
    @ObservationIgnored private var accountsDate = Date.distantPast
    @ObservationIgnored private var connected: [HostAccount] = []
    @ObservationIgnored private var running: Task<Void, Never>?

    private static let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("project-feed.json")

    private static let accountsURL = cacheURL.deletingLastPathComponent().appendingPathComponent("account-activity.json")

    private init() {
        connected = CredentialStore.loadAccounts()
        if let data = try? Data(contentsOf: Self.accountsURL) {
            let known = Set(connected.map(\.feedID))
            accounts = ((try? JSONDecoder().decode([WidgetSnapshot.Account].self, from: data)) ?? []).filter { known.contains($0.id) }
        }
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let stored = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = stored
    }

    func entry(for repository: RepositorySummary) -> Entry? { entries[repository.url.path] }

    /// Lädt veraltete Projekte neu; `maxAge` in Sekunden. Gleichzeitige Aufrufe warten aufeinander.
    func refresh(_ repositories: [RepositorySummary], maxAge: TimeInterval = 15 * 60) async {
        if let running { await running.value }
        let task = Task {
            async let projects: Void = load(repositories, maxAge: maxAge)
            async let activity: Void = loadAccounts(repositories, maxAge: maxAge)
            _ = await (projects, activity)
        }
        running = task
        await task.value
        running = nil
    }

    func isLocal(_ accountID: String) -> Bool { localAccounts.contains(accountID) }

    func accountID(for repository: RepositorySummary) -> String? {
        repository.remoteURL.flatMap { CredentialStore.account(forRemoteURL: $0, in: connected)?.feedID }
    }

    /// Beiträge aller Accounts. Ein neu verbundener Account wird sofort geladen.
    private func loadAccounts(_ repositories: [RepositorySummary], maxAge: TimeInterval) async {
        connected = CredentialStore.loadAccounts()
        let ids = connected.map(\.feedID)
        guard accounts.map(\.id) != ids || accountsDate < .now.addingTimeInterval(-maxAge) else { return }
        let length = WidgetSnapshot.Activity.length
        let today = WidgetSnapshot.day(.now)
        let start = Calendar.current.date(byAdding: .day, value: -length, to: .now) ?? .now
        var result: [WidgetSnapshot.Account] = []
        var local: Set<String> = []
        for account in connected {
            let loaded = await Task.detached { () -> [Int: Int]? in
                guard let client = ForgeClient(account: account) else { return nil }
                return try? await client.contributions(since: start)
            }.value
            let provider = AccountProvider.detect(host: account.host)
            let service = provider == .custom ? account.host : provider.title
            if let loaded {
                let days = (0..<length).map { loaded[today - (length - 1 - $0)] ?? 0 }
                result.append(.init(id: account.feedID, name: account.username, service: service, days: days, lastDay: today))
            } else if let old = accounts.first(where: { $0.id == account.feedID }), !localAccounts.contains(old.id), old.days.contains(where: { $0 > 0 }) {
                // Gerade nicht erreichbar: die letzten Zahlen behalten.
                result.append(old)
            } else {
                local.insert(account.feedID)
                let own = repositories.filter { accountID(for: $0) == account.feedID }.compactMap { activities[$0.url.path] }
                let days = (0..<length).map { index in
                    own.reduce(0) { $0 + $1.value($1.mine, on: today - (length - 1 - index)) }
                }
                result.append(.init(id: account.feedID, name: account.username, service: service, days: days, lastDay: today))
            }
        }
        accounts = result
        localAccounts = local
        UserDefaults.standard.set(Array(local), forKey: "accounts.local")
        accountsDate = .now
        try? JSONEncoder().encode(result).write(to: Self.accountsURL, options: .atomic)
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

        var jobs = due.compactMap { repository -> (path: String, forge: ForgeRepo, branch: String?, known: Entry?)? in
            guard let forge = repository.remoteURL.flatMap({ ForgeRepo.parse(remoteURL: $0) }) else { return nil }
            let path = repository.url.path
            let branch = repository.head.upstream.map { $0.split(separator: "/", maxSplits: 1).last.map(String.init) ?? $0 }
            return (path, forge, branch, entries[path])
        }
        await withTaskGroup(of: (String, Entry).self) { group in
            // Höchstens vier Projekte gleichzeitig, damit kein Server uns ausbremst.
            var running = 0
            while running > 0 || !jobs.isEmpty {
                if running < 4, let job = jobs.popLast() {
                    group.addTask { (job.path, await Self.fetch(job.forge, branch: job.branch, known: job.known)) }
                    running += 1
                } else if let (path, entry) = await group.next() {
                    if let known = entries[path], known.error == nil, entry.error == nil { announce(from: known, to: entry, path: path, in: due) }
                    entries[path] = entry
                    running -= 1
                }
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
            guard let known = entries[repository.url.path] else { continue }
            var next = known
            next.builds = status
            entries[repository.url.path] = next
            announce(from: known, to: next, path: repository.url.path, in: [repository])
        }
    }

    private func announce(from old: Entry, to new: Entry, path: String, in repositories: [RepositorySummary]) {
        guard let repository = repositories.first(where: { $0.url.path == path }) else { return }
        for event in FeedEvent.changes(from: old, to: new) { ProjectNotifications.post(event, repository: repository, me: new.me) }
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
            var openPulls = try await pulls
            if forge.kind == .github, !openPulls.isEmpty, let counts = try? await client.githubCommentCounts() {
                for index in openPulls.indices { openPulls[index].commentCount = counts[openPulls[index].number] ?? openPulls[index].commentCount }
            }
            // Urteile nur für die eigenen, zuletzt geänderten Pull Requests – sonst werden es zu viele Anfragen.
            var verdicts: [Int: [String]] = [:]
            for pull in openPulls.filter({ !me.isEmpty && $0.author.lowercased() == me.lowercased() }).prefix(5) {
                if let reviews = try? await client.reviews(pull.number) {
                    verdicts[pull.number] = reviews.map { "\($0.author):\($0.verdict.rawValue)" }
                }
            }
            return Entry(date: .now, me: me, pulls: openPulls, issues: (try? await issues) ?? [], builds: builds, error: nil, verdicts: verdicts)
        } catch {
            return Entry(date: .now, me: known?.me ?? "", pulls: known?.pulls ?? [], issues: known?.issues ?? [],
                         builds: known?.builds, error: error.localizedDescription, verdicts: known?.verdicts)
        }
    }
}
