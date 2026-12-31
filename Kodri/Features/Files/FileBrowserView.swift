import SwiftUI
import UniformTypeIdentifiers

struct FileItem: Identifiable, Hashable, Sendable {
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
    @State private var searchResults: [FileItem] = []
    @State private var isSearchRunning = false
    /// Letzter Commit je Datei in diesem Ordner.
    @State private var commitDates: [String: Date] = [:]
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

    /// Im Suchmodus: Treffer aus allen Unterordnern, sonst der Inhalt dieses Ordners.
    private var filtered: [FileItem] {
        isSearching ? searchResults : items
    }

    private var isSearching: Bool {
        !filter.trimmingCharacters(in: .whitespaces).isEmpty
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
        return String(localized: "\(folders) Ordner, \(files) Dateien")
    }

    private var title: String {
        relativePath.isEmpty ? model.name : (relativePath as NSString).lastPathComponent
    }

    private var newItemTitle: String {
        newItem == .folder ? String(localized: "Neuer Ordner") : String(localized: "Neue Datei")
    }

    private var listContent: some View {
        List {
            if let readme, !isSearching {
                Section {
                    NavigationLink(value: RepositoryRoute.file(readme.relativePath)) {
                        Label(readme.name, systemImage: "book.closed")
                    }
                }
            }
            Section {
                ForEach(filtered) { item in
                    row(for: item)
                        .draggable(item.url)
                }
            } footer: {
                if isSearching {
                    if !searchResults.isEmpty {
                        Text(searchResults.count >= Self.searchLimit
                             ? String(localized: "Mehr als \(Self.searchLimit) Treffer – Suche genauer eingeben.")
                             : String(localized: "\(searchResults.count) Treffer"))
                    }
                } else if !items.isEmpty {
                    Text(countSummary)
                }
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .overlay {
                if isSearching {
                    if searchResults.isEmpty && !isSearchRunning {
                        ContentUnavailableView.search(text: filter)
                    }
                } else if items.isEmpty {
                    ContentUnavailableView("Leerer Ordner", systemImage: "folder",
                                           description: Text("Über „+“ legst du eine neue Datei oder einen Ordner an."))
                }
            }
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: relativePath.isEmpty ? String(localized: "Im Projekt suchen") : String(localized: "In diesem Ordner suchen"))
            .task(id: filter) { await search() }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { addMenu }
            }
            .task(id: model.status) { load() }
            .task(id: model.head.shortSHA) { await loadCommitDates() }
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
        // Noch nicht committet: wann die Datei zuletzt bearbeitet wurde. Sonst: der letzte Commit.
        if model.statusFor(relativePath: item.relativePath) != nil {
            guard let modified = item.modified else { return size }
            return String(localized: "\(size) · bearbeitet \(modified.relativeDescription)")
        }
        guard let date = commitDates[item.name] else { return size }
        return "\(size) · \(date.relativeDescription)"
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
                    if isSearching {
                        Text(searchDetail(for: item))
                            .font(.rowDetail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    } else if !item.isDirectory {
                        Text(detailText(for: item))
                            .font(.rowDetail)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if item.isDirectory {
                    if model.directoryHasChanges(item.relativePath) {
                        Circle().fill(Theme.modified).frame(width: 8, height: 8)
                    }
                } else if let status = model.statusFor(relativePath: item.relativePath) {
                    StatusBadge(kind: status.displayKind)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { pendingDelete = item } label: { Label("Löschen", systemImage: "trash") }
                .tint(.red)
            Button { renameText = item.name; renaming = item } label: { Label("Umbenennen", systemImage: "pencil") }
                .tint(Theme.accent)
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

    // MARK: Suche

    static let searchLimit = 300

    /// Ordner, in dem ein Treffer liegt (relativ zum aktuellen Ordner).
    private func searchDetail(for item: FileItem) -> String {
        let folder = (item.relativePath as NSString).deletingLastPathComponent
        var shown = folder
        if !relativePath.isEmpty, shown.hasPrefix(relativePath) {
            shown = String(shown.dropFirst(relativePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return shown.isEmpty ? String(localized: "Hier") : shown
    }

    /// Durchsucht diesen Ordner samt Unterordnern nach Datei- und Ordnernamen (kurz verzögert beim Tippen).
    private func search() async {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        isSearchRunning = true
        defer { isSearchRunning = false }
        let root = directoryURL
        let base = relativePath
        let showHidden = settings.showHiddenFiles
        let limit = Self.searchLimit
        let results = await Task.detached(priority: .userInitiated) { () -> [FileItem] in
            FileBrowserView.findItems(matching: query, in: root, base: base, showHidden: showHidden, limit: limit)
        }.value
        guard !Task.isCancelled else { return }
        searchResults = results
    }

    nonisolated static func findItems(matching query: String, in root: URL, base: String,
                                      showHidden: Bool, limit: Int) -> [FileItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: options) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var results: [FileItem] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name == ".git" {
                enumerator.skipDescendants()
                continue
            }
            guard name.localizedCaseInsensitiveContains(query) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            var relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
            let path = base.isEmpty ? relative : base + "/" + relative
            results.append(FileItem(name: name, relativePath: path, url: url,
                                    isDirectory: values?.isDirectory ?? false,
                                    size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate))
            if results.count >= limit { break }
        }
        return results.sorted { lhs, rhs in
            let lhsExact = lhs.name.lowercased().hasPrefix(query.lowercased())
            let rhsExact = rhs.name.lowercased().hasPrefix(query.lowercased())
            if lhsExact != rhsExact { return lhsExact }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
    }

    private func loadCommitDates() async {
        load()
        let names = items.filter { !$0.isDirectory }.map(\.name)
        let dates = await GitRepository.lastCommitDates(repository: model.url, directory: relativePath, names: names)
        guard !Task.isCancelled else { return }
        commitDates = dates
    }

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
                throw GitError(String(localized: "„\(name)“ existiert bereits."))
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
