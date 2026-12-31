#if !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif
import Foundation

/// Holt im Hintergrund regelmäßig Neuigkeiten und meldet sie (siehe `ProjectNotifications`).
/// iOS entscheidet selbst, wann und wie oft die App im Hintergrund laufen darf (meist einige Male am Tag).
enum BackgroundRefresh {
    static let identifier = "de.kodri.refresh"

    /// Von Anfang an an; abschalten lässt es sich unter „Mitteilungen“.
    static var isEnabled: Bool { (UserDefaults.standard.object(forKey: "backgroundFetch") as? Bool) ?? true }

    /// Plant den nächsten Lauf (frühestens in 30 Minuten).
    static func schedule() {
        #if targetEnvironment(macCatalyst)
        return
        #else
        guard isEnabled else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    /// Ein Hintergrundlauf: alle Repositories mit Remote fetchen und Neuigkeiten melden.
    static func run() async {
        schedule()
        guard isEnabled else { return }
        // Zuerst Builds, Reviews und Issues: iOS lässt nur etwa 30 Sekunden Zeit.
        await RepositoryStore.shared.refresh()
        await ProjectFeed.shared.refresh(RepositoryStore.shared.repositories, maxAge: 60)
        let root = RepositoryLocator.root
        let fm = FileManager.default
        let items = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                  options: [.skipsHiddenFiles])) ?? [])
            + LinkedRepositories.resolveAll()

        for item in items where GitRepository.isRepository(item) {
            if Task.isCancelled { break }
            let result = await Task.detached(priority: .utility) { () -> (name: String, newCommits: Int, branch: String?)? in
                let me = RepositoryLocator.identity.email.lowercased()
                guard let repo = try? GitRepository(at: item), !repo.remotes().isEmpty else { return nil }
                let before = repo.headInfo()
                let session = RemoteSession(credentialProvider: { CredentialStore.credential(forRemoteURL: $0) })
                guard (try? repo.fetchAll(session: session)) != nil else { return nil }
                let after = repo.headInfo()
                let count = max(after.behind - before.behind, 0)
                guard count > 0, let upstream = after.upstream else { return nil }
                // Eigene Commits, zum Beispiel vom Mac gepusht, sind keine Neuigkeit.
                let new = (try? repo.commits(of: "refs/remotes/\(upstream)", limit: count)) ?? []
                let own = me.isEmpty ? 0 : new.filter { $0.authorEmail.lowercased() == me }.count
                return (item.lastPathComponent, count - own, after.branchName)
            }.value
            guard let result, result.newCommits > 0 else { continue }
            let branch = result.branch.map { " (\($0))" } ?? ""
            let text = result.newCommits == 1 ? String(localized: "1 neuer Commit") : String(localized: "\(result.newCommits) neue Commits")
            let encoded = result.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? result.name
            guard ProjectNotifications.isOn(.commits), !ProjectNotifications.isMuted(result.name) else { continue }
            Notifier.post(title: text, subtitle: result.name, body: String(localized: "Auf dem Server\(branch)"),
                          info: ["link": "kodri://repo/\(encoded)"],
                          identifier: "fetch-\(result.name)")
        }
        UserDefaults.standard.set(Date(), forKey: "lastBackgroundFetch")
        // Widgets mit den neuen „↓“-Zahlen aktualisieren
        await RepositoryStore.shared.refresh()
        await WidgetBridge.finish()
    }
}
