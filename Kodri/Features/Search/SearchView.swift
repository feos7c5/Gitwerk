import SwiftUI

struct SearchHit: Identifiable, Hashable, Sendable {
    let id = UUID()
    let repository: URL
    let relativePath: String
    let lineNumber: Int?
    let snippet: String?
}

/// Durchsucht alle Repositories nach Dateinamen und Dateiinhalten.
struct SearchView: View {
    @Environment(\.repositoryStore) private var store
    @State private var query = ""
    @State private var results: [SearchHit] = []
    @State private var isSearching = false
    @State private var searchContents = true

    private struct SearchGroup: Identifiable {
        let repository: URL
        let hits: [SearchHit]
        var id: URL { repository }
    }

    private var grouped: [SearchGroup] {
        let dictionary = Dictionary(grouping: results, by: { $0.repository })
        let groups = dictionary.map { SearchGroup(repository: $0.key, hits: $0.value) }
        return groups.sorted { lhs, rhs in
            lhs.repository.lastPathComponent.localizedStandardCompare(rhs.repository.lastPathComponent) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            listContent
                .overlay { overlayContent }
                .navigationTitle("Suche")
                .searchable(text: $query, prompt: "Dateiname oder Text")
                .task(id: "\(query)|\(searchContents)") {
                    await runSearch()
                }
        }
    }

    private var listContent: some View {
        List {
            if !query.isEmpty {
                Section {
                    Toggle("Auch Dateiinhalte durchsuchen", isOn: $searchContents)
                }
            }
            ForEach(grouped) { group in
                Section(group.repository.lastPathComponent) {
                    ForEach(group.hits) { hit in
                        NavigationLink {
                            SearchResultDestination(hit: hit)
                        } label: {
                            SearchHitRow(hit: hit)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var overlayContent: some View {
        if query.isEmpty {
            ContentUnavailableView("Suche in allen Repositories", systemImage: "magnifyingglass",
                                   description: Text("Findet Dateinamen und Textstellen."))
        } else if isSearching && results.isEmpty {
            ProgressView("Suche …")
        } else if !isSearching && results.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func runSearch() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.count >= 2 else {
            results = []
            isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }

        isSearching = true
        let repos = store.repositories.map(\.url)
        let contents = searchContents
        let found = await Self.hits(for: term, in: repos, contents: contents)
        guard !Task.isCancelled else { return }
        results = found
        isSearching = false
    }

    /// Läuft abseits des Hauptthreads und hört auf, sobald weitergetippt wird.
    nonisolated private static func hits(for term: String, in repositories: [URL], contents: Bool) async -> [SearchHit] {
        search(term: term, in: repositories, contents: contents)
    }

    nonisolated private static func search(term: String, in repositories: [URL], contents: Bool) -> [SearchHit] {
        let fm = FileManager.default
        var hits: [SearchHit] = []
        let maxHits = 300

        for repo in repositories {
            guard let enumerator = fm.enumerator(at: repo, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if Task.isCancelled || hits.count >= maxHits { return hits }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true else { continue }
                let relative = String(url.path.dropFirst(repo.path.count + 1))

                if url.lastPathComponent.localizedCaseInsensitiveContains(term) {
                    hits.append(SearchHit(repository: repo, relativePath: relative, lineNumber: nil, snippet: nil))
                }
                guard contents, (values?.fileSize ?? 0) < 1_000_000,
                      let data = try? Data(contentsOf: url), !data.prefix(4000).contains(0),
                      let text = String(data: data, encoding: .utf8), text.localizedCaseInsensitiveContains(term) else { continue }

                var lineNumber = 0
                var perFile = 0
                text.enumerateLines { line, stop in
                    lineNumber += 1
                    if line.localizedCaseInsensitiveContains(term) {
                        hits.append(SearchHit(repository: repo, relativePath: relative, lineNumber: lineNumber,
                                              snippet: line.trimmingCharacters(in: .whitespaces)))
                        perFile += 1
                        if perFile >= 5 { stop = true }
                    }
                }
            }
        }
        return hits
    }
}

private struct SearchHitRow: View {
    let hit: SearchHit

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: FileIcon.systemImage(for: hit.relativePath, isDirectory: false))
                .foregroundStyle(FileIcon.color(for: hit.relativePath, isDirectory: false))
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.relativePath)
                    .lineLimit(1)
                    .truncationMode(.head)
                if let snippet = hit.snippet {
                    Text(snippet)
                        .font(.code)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if let line = hit.lineNumber {
                Spacer()
                Text("Z. \(line)")
                    .font(.rowDetail.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Öffnet einen Treffer im Editor (mit eigenem Repository-Modell).
private struct SearchResultDestination: View {
    let hit: SearchHit
    @State private var model: RepositoryModel

    init(hit: SearchHit) {
        self.hit = hit
        _model = State(initialValue: RepositoryModel(url: hit.repository))
    }

    var body: some View {
        FileEditorView(model: model, relativePath: hit.relativePath)
            .task { await model.refreshStatus() }
            .banner(Bindable(model).banner)
    }
}
