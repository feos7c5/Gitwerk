import Foundation
import Observation

/// Zustand des Bereichs „Team“ (Pull Requests, Issues, CI) eines Repositories.
@MainActor
@Observable
final class TeamModel {
    private(set) var forge: ForgeRepo?
    /// Host des Remotes, falls der Dienst nicht automatisch erkannt wurde.
    private(set) var unknownHost: String?
    private(set) var pulls: [ForgePullRequest] = []
    private(set) var issues: [ForgeIssue] = []
    private(set) var ci: ForgeCIStatus?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var isAuthenticated = false
    private(set) var defaultBranch: String?

    var pullFilter: ForgeStateFilter = .open
    var issueFilter: ForgeStateFilter = .open
    /// Von einer Mitteilung oder einem Link gewünschter Bereich.
    var requestedTab: TeamTab?

    @ObservationIgnored private var remoteURL: String?

    var client: ForgeClient? { forge.map(ForgeClient.init(repo:)) }

    /// Ermittelt den Dienst anhand des Remotes „origin“ (oder des ersten Remotes).
    func configure(remotes: [RemoteInfo]) {
        let remote = remotes.first { $0.name == "origin" } ?? remotes.first
        guard let url = remote?.url else {
            forge = nil
            unknownHost = nil
            remoteURL = nil
            return
        }
        guard url != remoteURL || forge == nil else { return }
        remoteURL = url
        forge = ForgeRepo.parse(remoteURL: url)
        unknownHost = forge == nil ? ForgeRepo.host(of: url) : nil
        isAuthenticated = client?.isAuthenticated ?? false
    }

    /// Der Nutzer legt den Dienst für einen unbekannten Host fest (z. B. eigene GitLab-Instanz).
    func choose(kind: ForgeKind) {
        guard let host = unknownHost ?? forge?.host, let remoteURL else { return }
        ForgeRepo.setKind(kind, forHost: host)
        forge = ForgeRepo.parse(remoteURL: remoteURL, override: kind)
        unknownHost = nil
        isAuthenticated = client?.isAuthenticated ?? false
        pulls = []
        issues = []
        ci = nil
    }

    private func run(_ work: (ForgeClient) async throws -> Void) async {
        guard let client else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            try await work(client)
        } catch is CancellationError {
        } catch let urlError as URLError where urlError.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadPulls() async {
        let filter = pullFilter
        await run { pulls = try await $0.pullRequests(state: filter) }
    }

    func loadIssues() async {
        let filter = issueFilter
        await run { issues = try await $0.issues(state: filter) }
    }

    func loadCI(sha: String?) async {
        guard let sha else { ci = nil; return }
        await run { ci = try await $0.ciStatus(sha: sha) }
    }

    /// Nach dem Verbinden eines Kontos neu prüfen.
    func refreshAuthentication() {
        isAuthenticated = client?.isAuthenticated ?? false
    }

    func loadDefaultBranch() async {
        guard defaultBranch == nil, let client else { return }
        defaultBranch = try? await client.defaultBranch()
    }
}

/// Verfolgt eine CI-Pipeline und zeigt sie als Live-Aktivität auf dem Sperrbildschirm und in der Dynamic Island.
@MainActor
enum CIWatcher {
    private static var tasks: [String: Task<Void, Never>] = [:]

    private static var projects: [String: String] = [:]

    static func isWatching(sha: String) -> Bool { tasks[sha] != nil }
    static func isWatching(repository: String) -> Bool { projects.contains { $0.value == repository && tasks[$0.key] != nil } }

    /// Fragt alle 15 Sekunden den Status ab, bis alle Jobs fertig sind (höchstens 45 Minuten).
    static func watch(repo: ForgeRepo, sha: String, repositoryName: String, delay: Double = 0,
                      onUpdate: ((ForgeCIStatus) -> Void)? = nil) {
        guard tasks[sha] == nil else { return }
        let live = LiveActivityHandle(operation: "CI", repository: repositoryName, symbol: "gearshape.2.fill")
        let client = ForgeClient(repo: repo)
        projects[sha] = repositoryName
        tasks[sha] = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            let deadline = Date().addingTimeInterval(45 * 60)
            var lastError: String?
            while !Task.isCancelled && Date() < deadline {
                do {
                    let status = try await client.ciStatus(sha: sha)
                    lastError = nil
                    onUpdate?(status)
                    let total = status.checks.count
                    if total > 0, let overall = status.overall {
                        let running: [String] = status.checks.filter { !$0.status.isFinished }.map(\.name)
                        var detail: String = overall.label
                        if !running.isEmpty {
                            let runningText: String = running.prefix(2).joined(separator: ", ")
                            detail = String(localized: "\(status.finishedCount)/\(total) fertig · ") + runningText
                        }
                        let progress: Double = Double(status.finishedCount) / Double(total)
                        live.update(detail: detail, progress: progress)
                        if overall.isFinished {
                            let failed: [String] = status.checks.filter { $0.status == .failure }.map(\.name)
                            var finalMessage: String = String(localized: "Alle \(total) Prüfungen erfolgreich")
                            if !failed.isEmpty {
                                let failedText: String = failed.prefix(3).joined(separator: ", ")
                                finalMessage = String(localized: "Fehlgeschlagen: ") + failedText
                            }
                            live.finish(message: finalMessage, isError: overall == .failure)
                            Notifier.post(title: overall == .failure ? String(localized: "Build fehlgeschlagen") : String(localized: "Build erfolgreich"), subtitle: repositoryName,
                                          body: finalMessage, info: ["link": ProjectNotifications.link(repositoryName, tab: "ci")],
                                          identifier: "\(repositoryName)-build")
                            tasks[sha] = nil
                            return
                        }
                    } else {
                        live.update(detail: String(localized: "Warte auf Start der Pipeline …"), progress: nil)
                    }
                } catch {
                    lastError = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(15))
            }
            live.finish(message: lastError ?? String(localized: "Beobachtung beendet"), isError: lastError != nil)
            tasks[sha] = nil
        }
    }

    static func stop(sha: String) {
        tasks[sha]?.cancel()
        tasks[sha] = nil
    }
}
