import Foundation
import Security

/// Sichert Konten-Liste und Einstellungen zusätzlich im Schlüsselbund.
///
/// Der Schlüsselbund übersteht das Löschen und Neuinstallieren der App, UserDefaults nicht.
/// Tokens und SSH-Schlüssel liegen ohnehin im Schlüsselbund; ohne diese Sicherung fehlte nach einer
/// Neuinstallation aber die Liste, zu welchem Server sie gehören – Konten müssten neu verbunden werden.
/// Voraussetzung: Die App wird wieder mit demselben Apple-Account signiert (gleiche Team-ID).
enum SettingsVault {
    private static let service = "de.gitwerk.vault"
    private static let account = "settings"
    /// Schutz gegen Ausreißer: Der Schlüsselbund ist nicht für große Daten gedacht.
    private static let maxBytes = 512 * 1024

    /// Einzelne Schlüssel in UserDefaults, die gesichert werden.
    private static let keys: [String] = [
        "gitwerk.accounts", "gitwerk.knownHosts", "linkedRepositories", "lastRepositoryName",
        "authorName", "authorEmail", "defaultBranch", "editorFontSize", "showHiddenFiles", "wrapLines",
        "fetchOnOpen", "pushAfterCommit", "pullWithRebase", "syntaxColors", "cloneSubmodules",
        "appearance", "confirmPush", "scanSecrets", "autoSnapshots", "notifications.off", "notifications.muted", "signCommits", "signingKeyID", "backgroundFetch",
        "accent", "projectColors", "liveActivities", "historyGraph", "didOnboard", "lastSeenVersion",
    ]
    /// Alle Schlüssel mit diesen Anfängen (pro Server bzw. Ordner).
    private static let prefixes: [String] = [
        "oauth.client.", "forgeKind.", "folderTarget.bookmark.",
    ]

    private static let lock = NSLock()
    private static var didRestore = false

    private static func isBackedUp(_ key: String) -> Bool {
        keys.contains(key) || prefixes.contains { key.hasPrefix($0) }
    }

    /// Schreibt den aktuellen Stand in den Schlüsselbund. Darf von jedem Thread aufgerufen werden.
    static func backup(_ defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        let values = defaults.dictionaryRepresentation().filter { isBackedUp($0.key) }
        guard !values.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0),
              data.count <= maxBytes else { return }
        Keychain.write(data, service: service, account: account)
    }

    /// Beim Start aufrufen, bevor Einstellungen gelesen werden: ergänzt fehlende Werte aus dem Schlüsselbund.
    /// Überschreibt nichts, was schon da ist.
    static func restoreIfNeeded(_ defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        guard !didRestore else { return }
        didRestore = true
        guard let data = Keychain.read(service: service, account: account),
              let values = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return }
        for (key, value) in values where isBackedUp(key) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    /// „Alles vergessen“: Sicherung entfernen.
    static func clear() {
        Keychain.delete(service: service, account: account)
    }
}
