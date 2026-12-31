import Foundation
import Observation

/// Kurzinfo für die Repository-Liste.
struct RepositorySummary: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    var head: HeadInfo
    var changeCount: Int
    let remoteURL: String?
    let lastModified: Date
    /// Liegt in einem eigenen Ordner außerhalb von Kodri (verknüpft).
    var isLinked = false
    /// Anzeige des Ortes bei verknüpften Projekten, z. B. „iCloud Drive“.
    var place: String?
}

extension RepositorySummary {
    /// Liest ein Projekt vom Speicher; `nil`, wenn der Ordner kein Git enthält.
    init?(folder: URL, isLinked: Bool) {
        guard let repository = try? GitRepository(at: folder) else { return nil }
        let remotes = repository.remotes()
        let modified = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        self.init(url: folder, name: folder.lastPathComponent, head: repository.headInfo(), changeCount: (try? repository.status().count) ?? 0,
                  remoteURL: (remotes.first { $0.name == "origin" } ?? remotes.first)?.url, lastModified: modified ?? .distantPast,
                  isLinked: isLinked, place: isLinked ? LinkedRepositories.placeDescription(for: folder) : nil)
    }
}

/// Wo ein neues oder geklontes Projekt auf dem Gerät liegen soll.
enum StorageLocation: Equatable, Sendable {
    /// In Kodri (empfohlen; in der Dateien-App unter „Kodri“ sichtbar).
    case app
    /// In einem Ordner nach Wahl – das Projekt wird dort als Unterordner angelegt und verknüpft.
    case folder(URL)
}

/// Thread-sicheres Abbruch-Flag für lange Netzwerkoperationen.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() { lock.withLock { cancelled = true } }
}

/// Laufender Klon-Vorgang (für Fortschrittsanzeige).
@MainActor
@Observable
final class CloneJob: Identifiable {
    let id = UUID()
    let name: String
    var stats = TransferStats()
    @ObservationIgnored let token = CancelToken()

    init(name: String) { self.name = name }
}

@MainActor
@Observable
final class RepositoryStore {
    private(set) var repositories: [RepositorySummary] = []
    private(set) var isLoading = false
    var cloneJob: CloneJob?
    /// Vom Widget oder per Link angefordertes Repository.
    var pendingOpen: URL?
    /// Bereich, den das angeforderte Repository zeigen soll (z. B. „Verlauf“ aus einem Widget).
    var pendingSection: SectionRequest?

    struct SectionRequest: Equatable {
        let url: URL
        let section: RepositorySection
        var tab: TeamTab?
        var action: ProjectAction?
    }

    /// Blatt, das sich im Projekt gleich mit öffnet.
    enum ProjectAction { case commit, syncTargets, share }

    /// iPhone: das gerade geöffnete Projekt (ersetzt die Projektliste samt Tab-Leiste).
    var openRepository: URL?
    /// Von der Einführung angeforderte Aktionen.
    var requestClone = false
    var requestCreate = false
    /// Hinweis für die Repository-Liste (z. B. nach einem Import).
    var notice: Banner?

    @ObservationIgnored private let worker = GitWorker(label: "store")
    @ObservationIgnored private let cloneWorker = GitWorker(label: "clone")

    /// Speicherort der Repositories (App-Group-Container für den File Provider, sonst Dokumentordner).
    let rootURL: URL = RepositoryLocator.root

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        let root = rootURL
        let summaries = (try? await worker.run { () -> [RepositorySummary] in
            let own = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            let folders = own.map { ($0, false) } + LinkedRepositories.resolveAll().map { ($0, true) }
            var result = [RepositorySummary?](repeating: nil, count: folders.count)
            result.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let slots = buffer
                DispatchQueue.concurrentPerform(iterations: folders.count) { index in
                    slots[index] = RepositorySummary(folder: folders[index].0, isLinked: folders[index].1)
                }
            }
            return result.compactMap { $0 }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }) ?? []
        if repositories != summaries { repositories = summaries }
        publish()
    }

    private func publish() {
        WidgetBridge.publish(repositories)
        FileProviderBridge.signalChanges()
    }

    /// Fetch für alle Repositories mit Remotes (z. B. aus dem Kontrollzentrum).
    func fetchAllRepositories() async {
        if repositories.isEmpty { await refresh() }
        let targets = repositories.filter { $0.remoteURL != nil }
        guard !targets.isEmpty else { return }
        let live = LiveActivityHandle(operation: "Fetch", repository: String(localized: "Alle Repositories"),
                                      symbol: LiveActivityHandle.symbol(for: "Fetch"))
        var failures: [String] = []
        for (index, target) in targets.enumerated() {
            live.update(detail: "\(index + 1)/\(targets.count): \(target.name)",
                        progress: Double(index) / Double(targets.count))
            let url = target.url
            do {
                try await worker.run {
                    let session = RemoteSession(credentialProvider: { CredentialStore.credential(forRemoteURL: $0) })
                    try GitRepository(at: url).fetchAll(session: session)
                }
            } catch {
                failures.append(target.name)
            }
        }
        live.finish(message: failures.isEmpty ? String(localized: "\(targets.count) Repositories aktualisiert.")
                                               : String(localized: "Fehler bei: ") + failures.joined(separator: ", "),
                    isError: !failures.isEmpty)
        await refresh()
    }

    /// Verarbeitet kodri://repo/<Name>?section=… und kodri://fetch-all.
    func handle(url: URL) {
        if url.isFileURL {
            guard url.pathExtension.lowercased() == "tar" else { return }
            Task {
                do {
                    let message = try await importArchive(url)
                    notice = Banner(message: message, isError: false)
                } catch {
                    notice = Banner(message: error.localizedDescription, isError: true)
                }
            }
            return
        }
        guard url.scheme == "kodri" else { return }
        if url.host == "fetch-all" {
            Task { await fetchAllRepositories() }
            return
        }
        guard url.host == "repo" else { return }
        let name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !name.isEmpty else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let section = query.first { $0.name == "section" }?.value.flatMap(RepositorySection.init(rawValue:))
        let tab = query.first { $0.name == "tab" }?.value.flatMap(TeamTab.init(rawValue:))
        let folder = rootURL.appendingPathComponent(name, isDirectory: true)
        guard let target = repositories.first(where: { $0.name == name })?.url
                ?? (FileManager.default.fileExists(atPath: folder.path) ? folder : nil) else { return }
        pendingSection = section.map { SectionRequest(url: target, section: $0, tab: tab) }
        pendingOpen = target
    }

    /// Schlägt einen Ordnernamen aus der Remote-URL vor.
    static func suggestedName(for remote: String) -> String {
        var name = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasSuffix("/") { name.removeLast() }
        name = (name as NSString).lastPathComponent
        if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
        if let colon = name.lastIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        return name
    }

    func uniqueURL(for name: String) throws -> URL {
        let url = rootURL.appendingPathComponent(try Self.folderName(name), isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw GitError(String(localized: "Ein Ordner „\(url.lastPathComponent)“ existiert bereits."))
        }
        return url
    }

    private static func folderName(_ name: String) throws -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !["", ".", ".."].contains(cleaned) else { throw GitError(String(localized: "Bitte einen gültigen Namen eingeben.")) }
        return cleaned
    }

    /// Ziel-Ordner für ein neues Projekt – in Kodri oder im gewählten Ordner.
    private func makeDestination(for name: String, in location: StorageLocation) throws -> URL {
        guard case .folder(let parent) = location else { return try uniqueURL(for: name) }
        let url = parent.appendingPathComponent(try Self.folderName(name), isDirectory: true)
        return try Self.withFolderAccess(location) {
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw GitError(String(localized: "In „\(parent.lastPathComponent)“ gibt es schon einen Ordner „\(url.lastPathComponent)“."))
            }
            return url
        }
    }

    func clone(remoteURL: String, name: String, withSubmodules: Bool = true,
               location: StorageLocation = .app) async throws -> URL {
        let trimmedURL = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmedURL.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") || SSHURL.isSSH(trimmedURL)
                || LocalRemoteAccess.isLocal(trimmedURL) else {
            throw GitError(String(localized: "Bitte eine HTTPS- oder SSH-Adresse angeben (z. B. https://codeberg.org/nutzer/projekt.git oder git@github.com:nutzer/projekt.git)."))
        }
        let sourceURL = SSHURL.preferredURL(for: trimmedURL, preferAccount: true)
        let destination = try makeDestination(for: name, in: location)
        let job = CloneJob(name: destination.lastPathComponent)
        cloneJob = job
        defer { cloneJob = nil }

        let token = job.token
        let live = LiveActivityHandle(operation: String(localized: "Klonen"), repository: destination.lastPathComponent,
                                      symbol: "square.and.arrow.down.fill")
        let session = RemoteSession(
            credentialProvider: { CredentialStore.credential(forRemoteURL: $0) },
            progressHandler: { stats in
                Task { @MainActor in
                    job.stats = stats
                    live.update(stats)
                }
            },
            isCancelled: { token.isCancelled }
        )
        do {
            try await cloneWorker.run {
                try Self.withFolderAccess(location) {
                    try GitRepository.clone(from: sourceURL, to: destination, session: session)
                    if withSubmodules {
                        let repo = try GitRepository(at: destination)
                        if !repo.submodules().isEmpty {
                            try repo.updateSubmodules(session: session)
                        }
                    }
                    if case .folder = location { try LinkedRepositories.add(destination) }
                }
            }
        } catch {
            try? Self.withFolderAccess(location) { try FileManager.default.removeItem(at: destination) }
            live.finish(message: error.localizedDescription, isError: true)
            throw error
        }
        live.finish(message: String(localized: "\(destination.lastPathComponent) ist bereit."), isError: false)
        await refresh()
        return destination
    }

    /// Zugriff auf den gewählten Ordner offen halten, solange `work` läuft.
    nonisolated static func withFolderAccess<T>(_ location: StorageLocation, _ work: () throws -> T) throws -> T {
        guard case .folder(let parent) = location else { return try work() }
        let started = parent.startAccessingSecurityScopedResource()
        defer { if started { parent.stopAccessingSecurityScopedResource() } }
        return try work()
    }

    func createRepository(name: String, initialBranch: String, withReadme: Bool, identity: GitIdentity,
                          location: StorageLocation = .app) async throws -> URL {
        let destination = try makeDestination(for: name, in: location)
        let branch = initialBranch.isEmpty ? "main" : initialBranch
        try await worker.run {
            try Self.withFolderAccess(location) {
                try GitRepository.create(at: destination, initialBranch: branch)
                if case .folder = location { try LinkedRepositories.add(destination) }
                if withReadme {
                    let readme = destination.appendingPathComponent("README.md")
                    try "# \(destination.lastPathComponent)\n".write(to: readme, atomically: true, encoding: .utf8)
                    if identity.isValid {
                        let repo = try GitRepository(at: destination)
                        try repo.stage(paths: ["README.md"])
                        try repo.commit(message: "Initial commit", identity: identity)
                    }
                }
            }
        }
        await refresh()
        return destination
    }

    /// Einen Ordner mit Projekt verknüpfen – oder in einem normalen Ordner Git einrichten.
    func linkFolder(_ folder: URL, initializeWithBranch branch: String? = nil) async throws -> URL {
        try await worker.run {
            try Self.withFolderAccess(.folder(folder)) {
                if let branch {
                    try GitRepository.create(at: folder, initialBranch: branch.isEmpty ? "main" : branch)
                }
                guard GitRepository.isRepository(folder) else {
                    throw GitError(String(localized: "In „\(folder.lastPathComponent)“ wurde kein Git-Projekt gefunden."))
                }
                try LinkedRepositories.add(folder)
            }
        }
        await refresh()
        return repositories.first { $0.url.standardizedFileURL.path == folder.standardizedFileURL.path }?.url ?? folder
    }

    /// Projekt aus einer Sicherung (z. B. „projekt.git“ in iCloud Drive) holen.
    func cloneFromBackup(_ folder: URL, location: StorageLocation = .app) async throws -> URL {
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }
        try LocalRemoteAccess.remember(folder)
        return try await clone(remoteURL: folder.path, name: Self.suggestedName(for: folder.path), location: location)
    }

    func delete(_ summary: RepositorySummary) async throws {
        let url = summary.url
        if summary.isLinked {
            LinkedRepositories.remove(url)
        } else {
            try await worker.run { try FileManager.default.removeItem(at: url) }
        }
        repositories.removeAll { $0.url == url }
        publish()
    }

    func rename(_ summary: RepositorySummary, to newName: String) async throws {
        guard !summary.isLinked else {
            throw GitError(String(localized: "Projekte in eigenen Ordnern bitte in der Dateien-App bzw. im Finder umbenennen."))
        }
        let destination = try uniqueURL(for: newName)
        try FileManager.default.moveItem(at: summary.url, to: destination)
        await refresh()
    }
}
