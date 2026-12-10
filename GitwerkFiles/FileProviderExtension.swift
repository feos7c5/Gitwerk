import FileProvider
import Foundation
import UniformTypeIdentifiers

/// File-Provider-Erweiterung: zeigt die Gitwerk-Repositories als eigenen Speicherort in der Dateien-App
/// und in allen Apps mit Dokumentenauswahl. Änderungen landen direkt in den Repositories.
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension {
    let domain: NSFileProviderDomain
    private let fileManager = FileManager.default

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        super.init()
    }

    func invalidate() {}

    func item(for identifier: NSFileProviderItemIdentifier, request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        do {
            completionHandler(try FileProviderItem(identifier: identifier), nil)
        } catch {
            completionHandler(nil, error)
        }
        return Progress()
    }

    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier, version requestedVersion: NSFileProviderItemVersion?,
                       request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        do {
            guard let source = FileIdentityIndex.shared.url(for: itemIdentifier) else { throw NSFileProviderError(.noSuchItem) }
            let temporary = try temporaryURL(named: source.lastPathComponent)
            try fileManager.copyItem(at: source, to: temporary)
            progress.completedUnitCount = 1
            completionHandler(temporary, try FileProviderItem(url: source), nil)
        } catch {
            completionHandler(nil, nil, error)
        }
        return progress
    }

    func createItem(basedOn itemTemplate: NSFileProviderItem, fields: NSFileProviderItemFields, contents url: URL?,
                    options: NSFileProviderCreateItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        do {
            guard let parent = FileIdentityIndex.shared.url(for: itemTemplate.parentItemIdentifier) else {
                throw NSFileProviderError(.noSuchItem)
            }
            let target = parent.appendingPathComponent(itemTemplate.filename)
            if fileManager.fileExists(atPath: target.path) {
                if options.contains(.mayAlreadyExist) {
                    completionHandler(try FileProviderItem(url: target), [], false, nil)
                    return Progress()
                }
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteFileExistsError)
            }
            if itemTemplate.contentType == .folder {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if let url {
                try fileManager.copyItem(at: url, to: target)
            } else {
                try Data().write(to: target)
            }
            completionHandler(try FileProviderItem(url: target), [], false, nil)
        } catch {
            completionHandler(nil, [], false, error)
        }
        return Progress()
    }

    func modifyItem(_ item: NSFileProviderItem, baseVersion version: NSFileProviderItemVersion,
                    changedFields: NSFileProviderItemFields, contents newContents: URL?,
                    options: NSFileProviderModifyItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        do {
            guard var current = FileIdentityIndex.shared.url(for: item.itemIdentifier) else {
                throw NSFileProviderError(.noSuchItem)
            }
            if changedFields.contains(.contents), let newContents {
                let staged = try temporaryURL(named: current.lastPathComponent)
                try fileManager.copyItem(at: newContents, to: staged)
                _ = try fileManager.replaceItemAt(current, withItemAt: staged)
            }
            if changedFields.contains(.filename) || changedFields.contains(.parentItemIdentifier) {
                guard let parent = FileIdentityIndex.shared.url(for: item.parentItemIdentifier) else {
                    throw NSFileProviderError(.noSuchItem)
                }
                let destination = parent.appendingPathComponent(item.filename)
                if destination.standardizedFileURL != current.standardizedFileURL {
                    try fileManager.moveItem(at: current, to: destination)
                    current = destination
                }
            }
            if changedFields.contains(.contentModificationDate), let date = item.contentModificationDate ?? nil {
                try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: current.path)
            }
            completionHandler(try FileProviderItem(url: current), [], false, nil)
        } catch {
            completionHandler(nil, [], false, error)
        }
        return Progress()
    }

    func deleteItem(identifier: NSFileProviderItemIdentifier, baseVersion version: NSFileProviderItemVersion,
                    options: NSFileProviderDeleteItemOptions = [], request: NSFileProviderRequest,
                    completionHandler: @escaping (Error?) -> Void) -> Progress {
        do {
            guard let url = FileIdentityIndex.shared.url(for: identifier) else {
                completionHandler(nil) // bereits weg
                return Progress()
            }
            try fileManager.removeItem(at: url)
            FileIdentityIndex.shared.forget(identifier)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
        return Progress()
    }

    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier,
                    request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        FileProviderEnumerator(container: containerItemIdentifier)
    }

    private func temporaryURL(named name: String) throws -> URL {
        let base: URL
        if let manager = NSFileProviderManager(for: domain) {
            base = try manager.temporaryDirectoryURL()
        } else {
            base = fileManager.temporaryDirectory
        }
        let folder = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }
}
