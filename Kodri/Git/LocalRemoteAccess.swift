import Foundation

/// Lesezeichen für Ordner außerhalb der App, die der Nutzer selbst ausgewählt hat.
/// Auf dem Mac braucht es dafür den „Security Scope“, auf iPhone/iPad genügt ein normales Lesezeichen.
enum SecurityBookmark {
    #if targetEnvironment(macCatalyst)
    private static let createOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let createOptions: URL.BookmarkCreationOptions = []
    private static let resolveOptions: URL.BookmarkResolutionOptions = []
    #endif

    static func create(for url: URL) throws -> Data {
        try url.bookmarkData(options: createOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ data: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolveOptions,
                                 relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
        return (url, isStale)
    }
}

/// Zugriff auf Sync-Ziele in Ordnern außerhalb der App – iCloud Drive, USB-Stick, Netzlaufwerk (SMB),
/// Dropbox & Co. über die Dateien-App. iOS erlaubt das nur über ein gespeichertes Lesezeichen
/// des Ordners, den der Nutzer selbst ausgewählt hat.
enum LocalRemoteAccess {
    private static let prefix = "folderTarget.bookmark."

    /// Ist die Remote-Adresse ein Ordner (statt eines Servers)?
    static func isLocal(_ remoteURL: String) -> Bool {
        remoteURL.hasPrefix("/") || remoteURL.lowercased().hasPrefix("file://")
    }

    static func path(of remoteURL: String) -> String {
        if remoteURL.lowercased().hasPrefix("file://"), let url = URL(string: remoteURL) {
            return url.path
        }
        return remoteURL
    }

    private static func key(for path: String) -> String {
        prefix + URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// Merkt sich den Zugriff auf einen Ordner dauerhaft (auch nach Neustart der App).
    static func remember(_ url: URL) throws {
        UserDefaults.standard.set(try SecurityBookmark.create(for: url), forKey: key(for: url.path))
    }

    static func forget(_ remoteURL: String) {
        guard isLocal(remoteURL) else { return }
        UserDefaults.standard.removeObject(forKey: key(for: path(of: remoteURL)))
    }

    /// Führt `work` mit Zugriff auf das Ziel aus. Übergibt den aktuellen Pfad –
    /// er kann sich ändern, wenn ein USB-Stick oder Netzlaufwerk neu verbunden wurde.
    static func withAccess<T>(to remoteURL: String, _ work: (String) throws -> T) throws -> T {
        guard isLocal(remoteURL) else { return try work(remoteURL) }
        let path = path(of: remoteURL)
        let folderName = URL(fileURLWithPath: path).lastPathComponent
        guard let data = UserDefaults.standard.data(forKey: key(for: path)) else {
            // Ordner innerhalb der App: kein Lesezeichen nötig.
            return try work(path)
        }
        guard let resolution = SecurityBookmark.resolve(data) else {
            throw unreachable(folderName)
        }
        let resolved = resolution.url
        let isStale = resolution.isStale
        let started = resolved.startAccessingSecurityScopedResource()
        defer {
            if started { resolved.stopAccessingSecurityScopedResource() }
        }
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            throw unreachable(folderName)
        }
        if isStale || resolved.standardizedFileURL.path != URL(fileURLWithPath: path).standardizedFileURL.path {
            try? remember(resolved)
        }
        return try work(resolved.path)
    }

    private static func unreachable(_ name: String) -> GitError {
        GitError(.notFound, String(localized: "Der Ordner „\(name)“ ist gerade nicht erreichbar. Ist der USB-Stick angesteckt bzw. das Netzlaufwerk verbunden? Notfalls das Ziel unter „Sync-Ziele“ neu auswählen."))
    }
}
