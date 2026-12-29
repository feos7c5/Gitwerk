import FileProvider
import Foundation

/// Listet Ordnerinhalte auf und meldet Änderungen (über Schnappschüsse von Inode, Datum und Größe).
final class FileProviderEnumerator: NSObject, NSFileProviderEnumerator {
    private let container: NSFileProviderItemIdentifier

    init(container: NSFileProviderItemIdentifier) {
        self.container = container
    }

    func invalidate() {}

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        if container == .workingSet || container == .trashContainer {
            observer.finishEnumerating(upTo: nil)
            return
        }
        guard let directory = FileIdentityIndex.shared.url(for: container) else {
            observer.finishEnumeratingWithError(NSFileProviderError(.noSuchItem))
            return
        }
        let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let items = children
            .filter { !FileIdentityIndex.isHidden($0.lastPathComponent) }
            .compactMap { try? FileProviderItem(url: $0) }
        observer.didEnumerate(items)
        observer.finishEnumerating(upTo: nil)
    }

    func enumerateChanges(for observer: NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        guard let previous = ChangeTracker.snapshot(for: anchor) else {
            observer.finishEnumeratingWithError(NSFileProviderError(.syncAnchorExpired))
            return
        }
        let (current, newAnchor) = ChangeTracker.capture()
        var updated: [NSFileProviderItem] = []
        for (inode, entry) in current where previous[inode] != entry {
            let url = SharedRoot.repositories.appendingPathComponent(entry.path)
            if let item = try? FileProviderItem(url: url) { updated.append(item) }
        }
        let deleted = previous.keys.filter { current[$0] == nil }.map { NSFileProviderItemIdentifier(String($0)) }
        if !updated.isEmpty { observer.didUpdate(updated) }
        if !deleted.isEmpty { observer.didDeleteItems(withIdentifiers: deleted) }
        observer.finishEnumeratingChanges(upTo: newAnchor, moreComing: false)
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        completionHandler(ChangeTracker.latestAnchor() ?? ChangeTracker.capture().1)
    }
}

/// Speichert Schnappschüsse des Dateibaums, um Änderungen zwischen zwei Ankern zu ermitteln.
enum ChangeTracker {
    struct Entry: Codable, Equatable {
        let path: String
        let modified: Double
        let size: Int
    }

    private static let lock = NSLock()

    private static func url(for anchor: String) -> URL {
        SharedRoot.stateDirectory.appendingPathComponent("snapshot-\(anchor).json")
    }

    static func capture() -> ([UInt64: Entry], NSFileProviderSyncAnchor) {
        lock.lock()
        defer { lock.unlock() }
        var entries: [UInt64: Entry] = [:]
        let root = SharedRoot.repositories
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                                           errorHandler: nil) {
            for case let url as URL in enumerator {
                if FileIdentityIndex.isHidden(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                guard let inode = FileIdentityIndex.inode(of: url) else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                let path = FileIdentityIndex.shared.relativePath(of: url)
                FileIdentityIndex.shared.remember(inode: inode, path: path)
                entries[inode] = Entry(path: path, modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                       size: values?.fileSize ?? 0)
            }
        }
        let anchorName = String(Int(Date().timeIntervalSince1970 * 1000))
        let encoded = Dictionary(uniqueKeysWithValues: entries.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(encoded) {
            try? data.write(to: url(for: anchorName), options: .atomic)
        }
        // Nur die letzten Schnappschüsse behalten.
        let directory = SharedRoot.stateDirectory
        let old = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasPrefix("snapshot-") }
            .sorted()
            .dropLast(3)
        for name in old { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
        UserDefaults(suiteName: SharedRoot.appGroup)?.set(anchorName, forKey: "fileProviderAnchor")
        return (entries, NSFileProviderSyncAnchor(Data(anchorName.utf8)))
    }

    static func snapshot(for anchor: NSFileProviderSyncAnchor) -> [UInt64: Entry]? {
        let name = String(decoding: anchor.rawValue, as: UTF8.self)
        guard let data = try? Data(contentsOf: url(for: name)),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return nil }
        var result: [UInt64: Entry] = [:]
        for (key, value) in decoded {
            if let inode = UInt64(key) { result[inode] = value }
        }
        return result
    }

    static func latestAnchor() -> NSFileProviderSyncAnchor? {
        guard let name = UserDefaults(suiteName: SharedRoot.appGroup)?.string(forKey: "fileProviderAnchor"),
              FileManager.default.fileExists(atPath: url(for: name).path) else { return nil }
        return NSFileProviderSyncAnchor(Data(name.utf8))
    }
}
