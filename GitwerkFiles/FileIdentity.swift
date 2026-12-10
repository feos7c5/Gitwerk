import FileProvider
import Foundation
import UniformTypeIdentifiers

/// Gemeinsamer Speicherort aller Repositories (App Group).
enum SharedRoot {
    static let appGroup = "group.de.gitwerk.app"

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static var repositories: URL {
        let url = (container ?? FileManager.default.temporaryDirectory).appendingPathComponent("Repositories", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var stateDirectory: URL {
        let url = (container ?? FileManager.default.temporaryDirectory).appendingPathComponent("FileProvider", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Stabile Kennungen über die Inode-Nummer, damit Umbenennen/Verschieben die Identität nicht ändert.
final class FileIdentityIndex: @unchecked Sendable {
    static let shared = FileIdentityIndex()

    private let lock = NSLock()
    private var paths: [UInt64: String] = [:]
    private let indexURL = SharedRoot.stateDirectory.appendingPathComponent("index.json")

    private init() {
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            for (key, value) in decoded {
                if let inode = UInt64(key) { paths[inode] = value }
            }
        }
    }

    static func inode(of url: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    static func isHidden(_ name: String) -> Bool {
        name == ".git" || name == ".DS_Store"
    }

    func identifier(for url: URL) -> NSFileProviderItemIdentifier {
        let root = SharedRoot.repositories.standardizedFileURL
        if url.standardizedFileURL.path == root.path { return .rootContainer }
        guard let inode = Self.inode(of: url) else { return NSFileProviderItemIdentifier(relativePath(of: url)) }
        remember(inode: inode, path: relativePath(of: url))
        return NSFileProviderItemIdentifier(String(inode))
    }

    func relativePath(of url: URL) -> String {
        let rootPath = SharedRoot.repositories.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath) else { return url.lastPathComponent }
        return String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func remember(inode: UInt64, path: String) {
        lock.lock()
        let changed = paths[inode] != path
        paths[inode] = path
        lock.unlock()
        if changed { scheduleSave() }
    }

    func forget(_ identifier: NSFileProviderItemIdentifier) {
        guard let inode = UInt64(identifier.rawValue) else { return }
        lock.lock()
        paths.removeValue(forKey: inode)
        lock.unlock()
        scheduleSave()
    }

    /// Findet die URL zu einer Kennung; bei Bedarf wird der Baum neu durchsucht.
    func url(for identifier: NSFileProviderItemIdentifier) -> URL? {
        let root = SharedRoot.repositories
        if identifier == .rootContainer { return root }
        guard let inode = UInt64(identifier.rawValue) else {
            let candidate = root.appendingPathComponent(identifier.rawValue)
            return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
        }
        lock.lock()
        let cached = paths[inode]
        lock.unlock()
        if let cached {
            let candidate = root.appendingPathComponent(cached)
            if Self.inode(of: candidate) == inode { return candidate }
        }
        // Neu suchen (z. B. nach Umbenennen durch die App).
        let found = rescan(looking: inode)
        return found
    }

    @discardableResult
    func rescan(looking target: UInt64? = nil) -> URL? {
        let root = SharedRoot.repositories
        var result: URL?
        var fresh: [UInt64: String] = [:]
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [],
                                                           errorHandler: nil) {
            for case let url as URL in enumerator {
                if Self.isHidden(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                guard let inode = Self.inode(of: url) else { continue }
                fresh[inode] = relativePath(of: url)
                if inode == target { result = url }
            }
        }
        lock.lock()
        paths = fresh
        lock.unlock()
        scheduleSave()
        return result
    }

    private var savePending = false

    private func scheduleSave() {
        lock.lock()
        guard !savePending else { lock.unlock(); return }
        savePending = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.savePending = false
            let snapshot = Dictionary(uniqueKeysWithValues: self.paths.map { (String($0.key), $0.value) })
            self.lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: self.indexURL, options: .atomic)
            }
        }
    }
}
