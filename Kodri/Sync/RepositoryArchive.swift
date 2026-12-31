import Foundation

/// Export und Import ganzer Repositories als TAR-Datei (z. B. per AirDrop – ganz ohne Internet).
enum RepositoryArchive {
    /// Ordner für temporäre Exporte.
    static var exportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
    }

    /// Packt das Repository (inklusive kompletter Historie) in `<Name>.tar`.
    static func export(repository url: URL, progress: ((Double) -> Void)? = nil) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let destination = exportDirectory.appendingPathComponent(url.lastPathComponent + ".tar")
        try TarArchive.create(from: url, to: destination, progress: progress)
        return destination
    }

    /// Entpackt ein Archiv in einen temporären Ordner und liefert den enthaltenen Repository-Ordner.
    static func unpack(_ archive: URL) throws -> URL {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("Import-" + UUID().uuidString, isDirectory: true)
        let topLevel = try TarArchive.extract(archive, to: staging)
        // Erwartet wird genau ein Ordner mit .git darin – oder .git direkt im Archiv.
        if topLevel.contains(".git") {
            let name = archive.deletingPathExtension().lastPathComponent
            let wrapped = staging.appendingPathComponent(name, isDirectory: true)
            let inner = fm.temporaryDirectory.appendingPathComponent("Import-" + UUID().uuidString, isDirectory: true)
            try fm.moveItem(at: staging, to: inner)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try fm.moveItem(at: inner, to: wrapped)
            return wrapped
        }
        guard let first = topLevel.first(where: { GitRepository.isRepository(staging.appendingPathComponent($0)) }) else {
            try? fm.removeItem(at: staging)
            throw GitError(String(localized: "Im Archiv wurde kein Git-Repository gefunden."))
        }
        return staging.appendingPathComponent(first, isDirectory: true)
    }
}

extension RepositoryStore {
    /// Importiert ein Repository-Archiv. Gibt es schon ein Repository mit gleichem Namen, wird das Archiv
    /// als Remote „<remoteName>“ eingebunden und gefetcht – so lassen sich Stände zweier Geräte zusammenführen.
    @discardableResult
    func importArchive(_ archive: URL, remoteName: String = "airdrop") async throws -> String {
        let accessing = archive.startAccessingSecurityScopedResource()
        defer { if accessing { archive.stopAccessingSecurityScopedResource() } }

        let root = rootURL
        let message = try await Task.detached(priority: .userInitiated) { () -> String in
            let fm = FileManager.default
            let unpacked = try RepositoryArchive.unpack(archive)
            let name = unpacked.lastPathComponent
            let existing = root.appendingPathComponent(name, isDirectory: true)

            if fm.fileExists(atPath: existing.path), GitRepository.isRepository(existing) {
                // Kopie dauerhaft ablegen, damit der Remote erreichbar bleibt
                let mirrors = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Mirrors", isDirectory: true)
                try fm.createDirectory(at: mirrors, withIntermediateDirectories: true)
                let mirror = mirrors.appendingPathComponent(name + "-" + remoteName, isDirectory: true)
                try? fm.removeItem(at: mirror)
                try fm.moveItem(at: unpacked, to: mirror)

                let repo = try GitRepository(at: existing)
                if repo.remotes().contains(where: { $0.name == remoteName }) {
                    try repo.setRemoteURL(name: remoteName, url: mirror.path)
                } else {
                    try repo.addRemote(name: remoteName, url: mirror.path)
                }
                try repo.fetch(remoteName: remoteName, session: RemoteSession(credentialProvider: { _ in nil }))
                return String(localized: "„\(name)“ gab es schon: Die empfangenen Branches liegen jetzt unter „\(remoteName)/…“ und können gemergt werden.")
            }

            var destination = existing
            var counter = 2
            while fm.fileExists(atPath: destination.path) {
                destination = root.appendingPathComponent("\(name) \(counter)", isDirectory: true)
                counter += 1
            }
            try fm.moveItem(at: unpacked, to: destination)
            return String(localized: "„\(destination.lastPathComponent)“ wurde mit kompletter Historie importiert.")
        }.value
        await refresh()
        return message
    }
}
