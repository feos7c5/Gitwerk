import SwiftUI
import UniformTypeIdentifiers

struct FileItem: Identifiable, Hashable {
    var id: String { relativePath }
    let name: String
    let relativePath: String
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let modified: Date?
}

struct FileBrowserView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel
    let relativePath: String

    @State private var items: [FileItem] = []
    @State private var filter = ""
    @State private var newItem: NewItemKind?
    @State private var newItemName = ""
    @State private var renaming: FileItem?
    @State private var renameText = ""
    @State private var pendingDelete: FileItem?
    @State private var showImporter = false

    enum NewItemKind: Identifiable {
        case file, folder
        var id: Self { self }
    }

    private var directoryURL: URL {
        relativePath.isEmpty ? model.url : model.url.appendingPathComponent(relativePath, isDirectory: true)
    }

    private var filtered: [FileItem] {
        guard !filter.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        withDialogs(withToolbar(listContent))
    }

    private var readme: FileItem? {
        guard relativePath.isEmpty else { return nil }
        return items.first { $0.name.lowercased().hasPrefix("readme") && !$0.isDirectory }
    }

    private var countSummary: String {
        let folders = items.filter(\.isDirectory).count
        let files = items.count - folders
        return "\(folders) Ordner, \(files) Dateien"
    }

    private var title: String {
        relativePath.isEmpty ? model.name : (relativePath as NSString).lastPathComponent
    }

    private var addMenuPlacement: ToolbarItemPlacement {
        relativePath.isEmpty ? .topBarLeading : .topBarTrailing
    }

    private var newItemTitle: String {
        newItem == .folder ? "Neuer Ordner" : "Neue Datei"
    }

    private var listContent: some View {
        List {
            if let readme {
                Section {
                    NavigationLink(value: RepositoryRoute.file(readme.relativePath)) {
                        Label(readme.name, systemImage: "book.closed")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
            Section {
                ForEach(filtered) { item in
                    row(for: item)
                        .draggable(item.url)
                }
            } footer: {
                if !items.isEmpty {
                    Text(countSummary)
                }
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("Leerer Ordner", systemImage: "folder")
                    } actions: {
                        Button("Neue Datei") { startNew(.file) }
                            .buttonStyle(.glass)
                    }
                }
            }
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Dateien filtern")
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: addMenuPlacement) { addMenu }
            }
            .task(id: model.status) { load() }
    }

    private func withDialogs(_ content: some View) -> some View {
        withImport(content
            .alert(newItemTitle, isPresented: Binding(
                get: { newItem != nil }, set: { if !$0 { newItem = nil } }
            )) {
                TextField("Name", text: $newItemName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Anlegen") { createItem() }
            }
            .alert("Umbenennen", isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } }
            )) {
                TextField("Name", text: $renameText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Speichern") { renameItem() }
            }
            .alert("Löschen?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), presenting: pendingDelete) { item in
                Button("Abbrechen", role: .cancel) {}
                Button("„\(item.name)“ löschen", role: .destructive) { delete(item) }
            })
    }

    private func withImport(_ content: some View) -> some View {
        content
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                importFiles(result)
            }
            .dropDestination(for: URL.self) { urls, _ in
                // iPad: Dateien aus anderen Apps hierher ziehen
                let target = relativePath
                Task {
                    await model.importFiles(urls, into: target)
                    load()
                }
                return !urls.isEmpty
            }
    }

    private var addMenu: some View {
        Menu {
            Button { startNew(.file) } label: { Label("Neue Datei", systemImage: "doc.badge.plus") }
            Button { startNew(.folder) } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
            Button { showImporter = true } label: { Label("Dateien importieren", systemImage: "square.and.arrow.down") }
        } label: {
            Label("Hinzufügen", systemImage: "plus")
        }
    }

    private func detailText(for item: FileItem) -> String {
        let size = ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        guard let modified = item.modified else { return size }
        return "\(size) · \(modified.relativeDescription)"
    }

    @ViewBuilder
    private func row(for item: FileItem) -> some View {
        let route: RepositoryRoute = item.isDirectory ? .folder(item.relativePath) : .file(item.relativePath)
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: FileIcon.systemImage(for: item.name, isDirectory: item.isDirectory))
                    .foregroundStyle(FileIcon.color(for: item.name, isDirectory: item.isDirectory))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .lineLimit(1)
                    if !item.isDirectory {
                        Text(detailText(for: item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if item.isDirectory {
                    if model.directoryHasChanges(item.relativePath) {
                        Circle().fill(.orange).frame(width: 8, height: 8)
                    }
                } else if let status = model.statusFor(relativePath: item.relativePath) {
                    StatusBadge(kind: status.displayKind)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { pendingDelete = item } label: { Label("Löschen", systemImage: "trash") }
            Button { renameText = item.name; renaming = item } label: { Label("Umbenennen", systemImage: "pencil") }
                .tint(.blue)
        }
        .contextMenu {
            Button { renameText = item.name; renaming = item } label: { Label("Umbenennen", systemImage: "pencil") }
            Button { UIPasteboard.general.string = item.relativePath } label: {
                Label("Pfad kopieren", systemImage: "doc.on.doc")
            }
            if !item.isDirectory {
                ShareLink(item: item.url) { Label("Teilen", systemImage: "square.and.arrow.up") }
            }
            Divider()
            Button(role: .destructive) { pendingDelete = item } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    // MARK: Aktionen

    private func load() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let options: FileManager.DirectoryEnumerationOptions = settings.showHiddenFiles ? [] : [.skipsHiddenFiles]
        let urls = (try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: keys, options: options)) ?? []
        items = urls.compactMap { url -> FileItem? in
            let name = url.lastPathComponent
            if name == ".git" { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let path = relativePath.isEmpty ? name : relativePath + "/" + name
            return FileItem(name: name, relativePath: path, url: url, isDirectory: values?.isDirectory ?? false,
                            size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate)
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func startNew(_ kind: NewItemKind) {
        newItemName = ""
        newItem = kind
    }

    private func createItem() {
        let name = newItemName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let kind = newItem else { return }
        let target = directoryURL.appendingPathComponent(name)
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                throw GitError("„\(name)“ existiert bereits.")
            }
            switch kind {
            case .file:
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: target)
            case .folder:
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            }
            load()
            model.filesChanged()
        } catch {
            model.show(error)
        }
    }

    private func renameItem() {
        guard let item = renaming else { return }
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != item.name else { return }
        do {
            try FileManager.default.moveItem(at: item.url, to: item.url.deletingLastPathComponent().appendingPathComponent(name))
            load()
            model.filesChanged()
        } catch {
            model.show(error)
        }
    }

    private func delete(_ item: FileItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
            load()
            model.filesChanged()
        } catch {
            model.show(error)
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let target = directoryURL.appendingPathComponent(url.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: target.path) {
                        try FileManager.default.removeItem(at: target)
                    }
                    try FileManager.default.copyItem(at: url, to: target)
                } catch {
                    model.show(error)
                }
            }
            load()
            model.filesChanged()
        case .failure(let error):
            model.show(error)
        }
    }
}
