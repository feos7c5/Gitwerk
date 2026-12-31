import Foundation

/// Projekte, die nicht in Kodri selbst liegen, sondern in einem Ordner nach Wahl
/// (z. B. „Dokumente/Projekte“ auf dem Mac, ein USB-Stick oder iCloud Drive).
/// Kodri merkt sich den Zugriff per Lesezeichen und öffnet ihn beim Start wieder.
enum LinkedRepositories {
    private static let key = "linkedRepositories"
    private static let lock = NSLock()
    /// Ordner, auf die gerade zugegriffen wird (Pfad → URL). Der Zugriff bleibt offen, solange die App läuft.
    private static var active: [String: URL] = [:]

    private static var stored: [Data] {
        get { UserDefaults.standard.array(forKey: key) as? [Data] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private static func normalized(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Projekt-Ordner verknüpfen. Muss aufgerufen werden, solange der Zugriff auf den Ordner (oder seinen Elternordner) offen ist.
    static func add(_ url: URL) throws {
        let data = try SecurityBookmark.create(for: url)
        lock.lock()
        defer { lock.unlock() }
        let path = normalized(url)
        var list = stored.filter { existing in
            guard let resolved = SecurityBookmark.resolve(existing) else { return true }
            return normalized(resolved.url) != path
        }
        list.append(data)
        stored = list
        if active[path] == nil, url.startAccessingSecurityScopedResource() {
            active[path] = url
        }
        SettingsVault.backup()
    }

    /// Verknüpfung lösen – die Dateien bleiben, wo sie sind.
    static func remove(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let path = normalized(url)
        stored = stored.filter { existing in
            guard let resolved = SecurityBookmark.resolve(existing) else { return true }
            return normalized(resolved.url) != path
        }
        if let open = active.removeValue(forKey: path) {
            open.stopAccessingSecurityScopedResource()
        }
    }

    static func isLinked(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active[normalized(url)] != nil
            || stored.contains { SecurityBookmark.resolve($0).map { normalized($0.url) } == normalized(url) }
    }

    /// Alle verknüpften Ordner – mit geöffnetem Zugriff. Nicht erreichbare (z. B. abgezogener USB-Stick) fehlen.
    static func resolveAll() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        var result: [URL] = []
        var refreshed: [Data] = []
        for data in stored {
            guard let resolution = SecurityBookmark.resolve(data) else {
                refreshed.append(data)
                continue
            }
            let url = resolution.url
            let path = normalized(url)
            if active[path] == nil, url.startAccessingSecurityScopedResource() {
                active[path] = url
            }
            if resolution.isStale, let fresh = try? SecurityBookmark.create(for: url) {
                refreshed.append(fresh)
            } else {
                refreshed.append(data)
            }
            if FileManager.default.fileExists(atPath: url.path) {
                result.append(url)
            }
        }
        stored = refreshed
        return result
    }

    /// Wo liegt der Ordner? Für die Anzeige, z. B. „iCloud Drive“ oder „Dokumente“.
    static func placeDescription(for url: URL) -> String {
        let path = url.path
        if path.contains("Mobile Documents") { return "iCloud Drive" }
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? String(localized: "Eigener Ordner") : parent
    }
}

/// Was steckt in einem ausgewählten Ordner?
enum FolderContents: Equatable {
    /// Ein Projekt mit Arbeitskopie (.git darin).
    case project
    /// Eine Sicherung ohne Arbeitskopie (z. B. „projekt.git“ aus einem Sync-Ziel).
    case backup
    /// Ein ganz normaler Ordner ohne Git.
    case plain

    static func inspect(_ folder: URL) -> FolderContents {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent(".git").path) { return .project }
        if fm.fileExists(atPath: folder.appendingPathComponent("HEAD").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("objects").path) {
            return .backup
        }
        return .plain
    }
}
