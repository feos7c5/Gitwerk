import AppIntents
import Foundation

/// Ort der Repositories, ohne MainActor (für Kurzbefehle).
enum RepositoryLocator {
    private static let documentsRoot: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Repositories", isDirectory: true)
    }()

    private static let sharedRoot: URL? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: WidgetBridge.appGroup)?
        .appendingPathComponent("Repositories", isDirectory: true)

    /// true, wenn die Repositories im App-Group-Container liegen (nötig für den File Provider).
    static var usesSharedContainer: Bool { sharedRoot != nil }

    /// Speicherort aller Repositories. Mit App Group im gemeinsamen Container (Dateien-App „Kodri“),
    /// sonst im Dokumentordner („Auf meinem iPhone → Kodri“).
    static let root: URL = {
        let fm = FileManager.default
        guard let shared = sharedRoot else {
            try? fm.createDirectory(at: documentsRoot, withIntermediateDirectories: true)
            return documentsRoot
        }
        try? fm.createDirectory(at: shared, withIntermediateDirectories: true)
        // War die App vorher ohne App Group signiert, liegen die Projekte noch im Dokumentordner.
        if let items = try? fm.contentsOfDirectory(at: documentsRoot, includingPropertiesForKeys: nil) {
            for item in items where !fm.fileExists(atPath: shared.appendingPathComponent(item.lastPathComponent).path) {
                try? fm.moveItem(at: item, to: shared.appendingPathComponent(item.lastPathComponent))
            }
        }
        return shared
    }()

    static func names() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                   options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static var identity: GitIdentity {
        let defaults = UserDefaults.standard
        return GitIdentity(name: defaults.string(forKey: "authorName") ?? "",
                           email: defaults.string(forKey: "authorEmail") ?? "")
    }

    static func session() -> RemoteSession {
        RemoteSession(credentialProvider: { CredentialStore.credential(forRemoteURL: $0) })
    }
}

// MARK: - Entity

struct RepositoryEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Repository"
    static let defaultQuery = RepositoryEntityQuery()

    let id: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)", image: .init(systemName: "externaldrive.connected.to.line.below"))
    }

    var url: URL { RepositoryLocator.root.appendingPathComponent(id, isDirectory: true) }
}

struct RepositoryEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RepositoryEntity] {
        let existing = Set(RepositoryLocator.names())
        return identifiers.filter(existing.contains).map(RepositoryEntity.init(id:))
    }

    func suggestedEntities() async throws -> [RepositoryEntity] {
        RepositoryLocator.names().map(RepositoryEntity.init(id:))
    }
}

private let intentWorker = GitWorker(label: "intents")

// MARK: - Intents

struct FetchRepositoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Repository fetchen"
    static let description: IntentDescription? = IntentDescription("Lädt neue Commits von allen Remotes.")

    @Parameter(title: "Repository") var repository: RepositoryEntity

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = repository.url
        try await intentWorker.run { try GitRepository(at: url).fetchAll(session: RepositoryLocator.session()) }
        let message = String(localized: "Fetch für \(repository.id) abgeschlossen.")
        return .result(value: message, dialog: "\(message)")
    }
}

struct PullRepositoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Repository pullen"
    static let description: IntentDescription? = IntentDescription("Holt und integriert Änderungen des Upstream-Branches.")

    @Parameter(title: "Repository") var repository: RepositoryEntity
    @Parameter(title: "Per Rebase", default: false) var rebase: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = repository.url
        let useRebase = rebase
        let result = try await intentWorker.run {
            try GitRepository(at: url).pull(identity: RepositoryLocator.identity, rebase: useRebase,
                                            session: RepositoryLocator.session())
        }
        return .result(value: result.message, dialog: "\(result.message)")
    }
}

struct PushRepositoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Repository pushen"
    static let description: IntentDescription? = IntentDescription("Überträgt den aktuellen Branch zum Remote.")

    @Parameter(title: "Repository") var repository: RepositoryEntity

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = repository.url
        try await intentWorker.run { try GitRepository(at: url).push(session: RepositoryLocator.session()) }
        let message = String(localized: "Push für \(repository.id) erfolgreich.")
        return .result(value: message, dialog: "\(message)")
    }
}

struct CommitRepositoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Änderungen committen"
    static let description: IntentDescription? = IntentDescription("Erstellt einen Commit, optional mit allen Änderungen und anschließendem Push.")

    @Parameter(title: "Repository") var repository: RepositoryEntity
    @Parameter(title: "Nachricht") var message: String
    @Parameter(title: "Alle Änderungen stagen", default: true) var stageAll: Bool
    @Parameter(title: "Danach pushen", default: false) var push: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = repository.url
        let text = message
        let stage = stageAll
        let shouldPush = push
        let sha = try await intentWorker.run { () -> String in
            let repo = try GitRepository(at: url)
            if stage { try repo.stageAll() }
            let sha = try repo.commit(message: text, identity: RepositoryLocator.identity)
            if shouldPush { try repo.push(session: RepositoryLocator.session()) }
            return sha
        }
        let result = "Commit \(sha.prefix(7)) erstellt" + (shouldPush ? String(localized: " und gepusht.") : ".")
        return .result(value: result, dialog: "\(result)")
    }
}

struct RepositoryStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Status eines Repositorys"
    static let description: IntentDescription? = IntentDescription("Gibt Branch, Ahead/Behind und geänderte Dateien zurück.")

    @Parameter(title: "Repository") var repository: RepositoryEntity

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let url = repository.url
        let summary = try await intentWorker.run { () -> String in
            let repo = try GitRepository(at: url)
            let head = repo.headInfo()
            let status = try repo.status()
            var lines = ["Branch: \(head.displayName)"]
            if head.ahead > 0 || head.behind > 0 { lines.append("↑\(head.ahead) ↓\(head.behind)") }
            if status.isEmpty {
                lines.append(String(localized: "Keine Änderungen."))
            } else {
                lines.append(String(localized: "\(status.count) Änderungen:"))
                lines += status.prefix(50).map { "\($0.displayKind.letter) \($0.path)" }
            }
            return lines.joined(separator: "\n")
        }
        return .result(value: summary, dialog: "\(summary)")
    }
}

struct ReadRepositoryFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Datei aus Repository lesen"

    @Parameter(title: "Repository") var repository: RepositoryEntity
    @Parameter(title: "Pfad", description: "Relativ zum Repository, z. B. docs/notes.md") var path: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let url = repository.url.appendingPathComponent(path)
        guard url.standardizedFileURL.path.hasPrefix(repository.url.standardizedFileURL.path) else {
            throw GitError(String(localized: "Ungültiger Pfad."))
        }
        return .result(value: try String(contentsOf: url, encoding: .utf8))
    }
}

struct WriteRepositoryFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Datei in Repository schreiben"

    @Parameter(title: "Repository") var repository: RepositoryEntity
    @Parameter(title: "Pfad") var path: String
    @Parameter(title: "Inhalt") var content: String
    @Parameter(title: "Anhängen statt ersetzen", default: false) var append: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let url = repository.url.appendingPathComponent(path)
        guard url.standardizedFileURL.path.hasPrefix(repository.url.standardizedFileURL.path) else {
            throw GitError(String(localized: "Ungültiger Pfad."))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if append, let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(content.utf8))
        } else {
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        return .result(dialog: "\(path) gespeichert.")
    }
}

struct ListRepositoriesIntent: AppIntent {
    static let title: LocalizedStringResource = "Repositories auflisten"

    func perform() async throws -> some IntentResult & ReturnsValue<[RepositoryEntity]> {
        .result(value: RepositoryLocator.names().map(RepositoryEntity.init(id:)))
    }
}

struct KodriShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PullRepositoryIntent(),
                    phrases: ["Pull in \(.applicationName)", "Repository mit \(.applicationName) aktualisieren"],
                    shortTitle: "Pull", systemImageName: "arrow.down.circle")
        AppShortcut(intent: PushRepositoryIntent(),
                    phrases: ["Push in \(.applicationName)"],
                    shortTitle: "Push", systemImageName: "arrow.up.circle")
        AppShortcut(intent: CommitRepositoryIntent(),
                    phrases: ["Commit in \(.applicationName)"],
                    shortTitle: "Commit", systemImageName: "checkmark.circle")
        AppShortcut(intent: RepositoryStatusIntent(),
                    phrases: ["Status in \(.applicationName)"],
                    shortTitle: "Status", systemImageName: "list.bullet.rectangle")
    }
}
