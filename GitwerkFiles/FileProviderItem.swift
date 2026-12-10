import FileProvider
import Foundation
import UniformTypeIdentifiers

/// Eine Datei oder ein Ordner im Gitwerk-Speicherort der Dateien-App.
final class FileProviderItem: NSObject, NSFileProviderItem {
    let itemIdentifier: NSFileProviderItemIdentifier
    let parentItemIdentifier: NSFileProviderItemIdentifier
    let filename: String
    let contentType: UTType
    let documentSize: NSNumber?
    let contentModificationDate: Date?
    let creationDate: Date?
    let isDirectory: Bool

    init(url: URL) throws {
        let index = FileIdentityIndex.shared
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
                                                      .creationDateKey, .contentTypeKey])
        let root = SharedRoot.repositories.standardizedFileURL
        itemIdentifier = index.identifier(for: url)
        isDirectory = values.isDirectory ?? false
        if itemIdentifier == .rootContainer {
            parentItemIdentifier = .rootContainer
            filename = "Gitwerk"
        } else {
            let parent = url.deletingLastPathComponent()
            parentItemIdentifier = parent.standardizedFileURL.path == root.path ? .rootContainer : index.identifier(for: parent)
            filename = url.lastPathComponent
        }
        contentType = isDirectory ? .folder : (values.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data)
        documentSize = isDirectory ? nil : NSNumber(value: values.fileSize ?? 0)
        contentModificationDate = values.contentModificationDate
        creationDate = values.creationDate
    }

    convenience init(identifier: NSFileProviderItemIdentifier) throws {
        guard let url = FileIdentityIndex.shared.url(for: identifier) else {
            throw NSFileProviderError(.noSuchItem)
        }
        try self.init(url: url)
    }

    var capabilities: NSFileProviderItemCapabilities {
        if itemIdentifier == .rootContainer {
            return [.allowsReading, .allowsContentEnumerating, .allowsAddingSubItems]
        }
        var result: NSFileProviderItemCapabilities = [.allowsReading, .allowsRenaming, .allowsReparenting, .allowsDeleting]
        if isDirectory {
            result.formUnion([.allowsContentEnumerating, .allowsAddingSubItems])
        } else {
            result.insert(.allowsWriting)
        }
        return result
    }

    var itemVersion: NSFileProviderItemVersion {
        let stamp = Data("\(contentModificationDate?.timeIntervalSince1970 ?? 0)-\(documentSize?.intValue ?? 0)".utf8)
        let meta = Data("\(filename)-\(parentItemIdentifier.rawValue)".utf8) + stamp
        return NSFileProviderItemVersion(contentVersion: stamp, metadataVersion: meta)
    }
}
