import UIKit
import UserNotifications

/// Entscheidet, welche Neuigkeiten als Mitteilung erscheinen, und stellt sie zu.
/// Auf der Apple Watch erscheinen sie von selbst, wenn das iPhone gesperrt ist.
@MainActor
enum ProjectNotifications {
    nonisolated static let failedBuildCategory = "build.failed"
    nonisolated static let rerunAction = "build.rerun"
    private nonisolated static let offKey = "notifications.off"
    private nonisolated static let mutedKey = "notifications.muted"

    // MARK: Einstellungen

    nonisolated static func isOn(_ kind: NotificationKind) -> Bool {
        !(UserDefaults.standard.stringArray(forKey: offKey) ?? []).contains(kind.rawValue)
    }

    static func set(_ kind: NotificationKind, on: Bool) { toggle(kind.rawValue, in: offKey, contained: !on) }

    nonisolated static func isMuted(_ project: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: mutedKey) ?? []).contains(project)
    }

    static func setMuted(_ project: String, _ muted: Bool) { toggle(project, in: mutedKey, contained: muted) }

    private static func toggle(_ value: String, in key: String, contained: Bool) {
        var values = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if contained { values.insert(value) } else { values.remove(value) }
        UserDefaults.standard.set(values.sorted(), forKey: key)
    }

    // MARK: Zustellen

    static func registerActions() {
        let rerun = UNNotificationAction(identifier: rerunAction, title: String(localized: "Neu starten"), options: [.authenticationRequired],
                                         icon: UNNotificationActionIcon(systemImageName: "arrow.clockwise"))
        let failed = UNNotificationCategory(identifier: failedBuildCategory, actions: [rerun], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([failed])
    }

    static func post(_ event: FeedEvent, repository: RepositorySummary, me: String) {
        guard BackgroundRefresh.isEnabled, isOn(event.kind), !isMuted(repository.name) else { return }
        let isBuild = event.kind == .buildFailed || event.kind == .buildFinished
        // Wer die App gerade offen hat, sieht die Übersicht. Nur auf Builds wartet man wirklich.
        if !isBuild, UIApplication.shared.applicationState == .active { return }
        if isBuild, CIWatcher.isWatching(repository: repository.name) { return }
        guard let remote = repository.remoteURL else { return }

        let tab = isBuild ? "ci" : event.kind == .issue ? "issues" : "pulls"
        var info = ["link": link(repository.name, tab: tab)]
        var category: String?
        if let check = event.check, let forge = ForgeRepo.parse(remoteURL: remote), let job = ForgeClient(repo: forge).jobID(check) {
            info["remote"] = remote
            info["job"] = job
            category = failedBuildCategory
        }
        Task {
            var body = event.body
            if event.kind == .comment, let number = event.number, let forge = ForgeRepo.parse(remoteURL: remote) {
                // Eigene Kommentare, z. B. aus dem Browser, nicht melden. Sonst gleich den Text zeigen.
                let client = ForgeClient(repo: forge)
                let isPull = ProjectFeed.shared.entry(for: repository)?.pulls.contains { $0.number == number } ?? true
                let comments = try? await (isPull ? client.pullRequestComments(number) : client.issueComments(number))
                if let last = comments?.last {
                    if last.author.lowercased() == me.lowercased() { return }
                    body = "\(event.body)\n\(last.author): \(last.body.prefix(160))"
                }
            }
            Notifier.post(title: event.title, subtitle: repository.name, body: body, info: info, category: category,
                          identifier: "\(repository.name)-\(event.key)")
        }
    }

    nonisolated static func link(_ project: String, tab: String) -> String {
        let name = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? project
        return "kodri://repo/\(name)?section=team&tab=\(tab)"
    }

    /// „Neu starten“ in der Mitteilung.
    nonisolated static func rerun(info: [AnyHashable: Any]) async {
        guard let remote = info["remote"] as? String, let job = info["job"] as? String, let forge = ForgeRepo.parse(remoteURL: remote) else { return }
        do {
            try await ForgeClient(repo: forge).rerun(job: job)
            Notifier.post(title: String(localized: "Build neu gestartet"), subtitle: forge.name, body: String(localized: "Du bekommst Bescheid, sobald er fertig ist."),
                          info: ["link": info["link"] as? String ?? ""], identifier: "rerun-\(forge.name)")
        } catch {
            Notifier.post(title: String(localized: "Neustart fehlgeschlagen"), subtitle: forge.name, body: error.localizedDescription, identifier: "rerun-\(forge.name)")
        }
    }
}
