import SwiftUI

// MARK: - Blame

/// Zeigt für jede Zeile, in welchem Commit und von wem sie zuletzt geändert wurde.
/// Links steht nur ein schmaler Farbstreifen mit Datum; Antippen einer Zeile zeigt unten den Commit dazu.
struct BlameView: View {
    let model: RepositoryModel
    let path: String

    @State private var lines: [BlameLine] = []
    @State private var text = ""
    @State private var hunks: [CodeAnnotations.BlameHunk] = []
    @State private var commits: [String: CommitInfo] = [:]
    @State private var picked: BlameLine?
    @State private var isLoading = true
    @State private var selectedCommit: CommitInfo?

    private var fileName: String { (path as NSString).lastPathComponent }

    var body: some View {
        withDecorations(content)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ProgressView("Blame wird berechnet …")
        } else if lines.isEmpty {
            ContentUnavailableView("Keine Daten", systemImage: "person.text.rectangle",
                                   description: Text("Die Datei ist noch nicht committet oder leer."))
        } else {
            CodeEditor(text: .constant(text), fileName: fileName, isEditable: false,
                       annotations: CodeAnnotations(blame: hunks)) { number in
                picked = lines.first { $0.lineNumber == number }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { commitBar }
        }
    }

    private func withDecorations(_ content: some View) -> some View {
        content
            .navigationTitle(fileName)
            .navigationSubtitle("Blame")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedCommit) { commit in
                CommitDetailView(model: model, commit: commit)
            }
            .task { await load() }
    }

    private var commitBar: some View {
        Group {
            if let picked {
                let commit = commits[picked.commitID]
                Button {
                    selectedCommit = commit
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(commit?.summary ?? "Commit \(picked.commitID.prefix(7))")
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text("\(picked.author) · \(picked.date.relativeDescription) · \(String(picked.commitID.prefix(7)))")
                                .font(.rowDetail)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if commit != nil {
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(commit == nil)
            } else {
                Text("Tippe auf eine Zeile, um ihren Commit zu sehen.")
                    .font(.note)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func load() async {
        guard isLoading else { return }
        let loaded = await model.blame(path: path)
        // Blame gilt für den letzten Commit – eigene Änderungen würden die Zeilen verschieben.
        var committed: String?
        if let head = model.commits.first?.id { committed = await model.fileContent(path: path, at: head) }
        text = committed ?? loaded.map(\.content.withoutCarriageReturn).joined(separator: "\n")
        hunks = Self.hunks(from: loaded)
        lines = loaded
        isLoading = false
        for commit in await model.fileHistory(path: path) { commits[commit.id] = commit }
        for commit in model.commits where commits[commit.id] == nil { commits[commit.id] = commit }
    }

    /// Aufeinanderfolgende Zeilen desselben Commits zu einem Block zusammenfassen.
    private static func hunks(from lines: [BlameLine]) -> [CodeAnnotations.BlameHunk] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yy"
        var result: [CodeAnnotations.BlameHunk] = []
        var lastCommit = ""
        for line in lines {
            if line.commitID == lastCommit, let last = result.indices.last {
                result[last].to = line.lineNumber
            } else {
                result.append(CodeAnnotations.BlameHunk(from: line.lineNumber, to: line.lineNumber,
                                                        label: formatter.string(from: line.date),
                                                        color: color(for: line.commitID)))
                lastCommit = line.commitID
            }
        }
        return result
    }

    /// Feste Farbe je Commit, lesbar auf hellem und dunklem Grund.
    private static func color(for sha: String) -> String {
        let palette = ["#3B82F6", "#A855F7", "#E07B00", "#0D9F9F", "#E0458B", "#2E9E44", "#6D70F0", "#B07D2B", "#1597C9", "#E5534B"]
        let value = sha.unicodeScalars.prefix(6).reduce(0) { $0 &+ Int($1.value) }
        return palette[value % palette.count]
    }
}

// MARK: - Datei-Verlauf

struct FileHistoryView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel
    let path: String

    @State private var commits: [CommitInfo] = []
    @State private var isLoading = true
    @State private var restoreTarget: CommitInfo?
    @State private var shownCommit: CommitInfo?

    var body: some View {
        withDialogs(withDecorations(historyList))
    }

    private var historyList: some View {
        List {
            ForEach(commits) { commit in
                historyRow(commit)
            }
        }
        .listStyle(.plain)
    }

    private func historyRow(_ commit: CommitInfo) -> some View {
        let isHead = commit.id.hasPrefix(model.head.shortSHA ?? "-")
        return NavigationLink(value: RepositoryRoute.fileAtCommit(path: path, commit: commit)) {
            CommitRow(commit: commit, labels: [], isHead: isHead)
        }
        .contextMenu {
            Button { shownCommit = commit } label: {
                Label("Commit anzeigen", systemImage: "doc.text.magnifyingglass")
            }
            Button { restoreTarget = commit } label: {
                Label("Wiederherstellen", systemImage: "clock.arrow.circlepath")
            }
            Button { UIPasteboard.general.string = commit.id } label: {
                Label("SHA kopieren", systemImage: "doc.on.doc")
            }
        }
    }

    private func withDecorations(_ content: some View) -> some View {
        content
            .overlay {
                if isLoading {
                    ProgressView("Verlauf wird gesucht …")
                } else if commits.isEmpty {
                    ContentUnavailableView("Kein Verlauf", systemImage: "clock",
                                           description: Text("Diese Datei wurde noch nicht committet."))
                }
            }
            .navigationTitle((path as NSString).lastPathComponent)
            .navigationSubtitle("\(commits.count) Commits")
            .navigationBarTitleDisplayMode(.inline)
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .navigationDestination(for: RepositoryRoute.self) { route in
                RepositoryRouteView(model: model, route: route)
            }
            .navigationDestination(item: $shownCommit) { commit in
                CommitDetailView(model: model, commit: commit)
            }
            .alert("Version wiederherstellen?", isPresented: Binding(
                get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }
            ), presenting: restoreTarget) { commit in
                Button("Abbrechen", role: .cancel) {}
                Button("Stand aus \(commit.shortID) übernehmen", role: .destructive) {
                    Task { await model.restoreFile(path: path, from: commit) }
                }
            } message: { _ in
                Text("Die Datei im Arbeitsverzeichnis wird überschrieben. Danach kannst du die Änderung committen.")
            }
            .task {
                commits = await model.fileHistory(path: path)
                isLoading = false
            }
    }
}

/// Inhalt einer Datei in einem bestimmten Commit (nur lesen).
struct FileAtCommitView: View {
    let model: RepositoryModel
    let path: String
    let commit: CommitInfo

    @State private var text: String?
    @State private var isLoading = true
    @State private var confirmRestore = false

    var body: some View {
        withToolbar(mainContent)
    }

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if let text {
                CodeEditor(text: .constant(text), fileName: (path as NSString).lastPathComponent, isEditable: false)
            } else if isLoading {
                ProgressView()
            } else {
                ContentUnavailableView("Nicht vorhanden", systemImage: "doc.questionmark",
                                       description: Text("Die Datei existiert in diesem Commit nicht."))
            }
        }
    }

    private var subtitle: String { "\(commit.shortID) · \(commit.date.relativeDescription)" }

    private func withToolbar(_ content: some View) -> some View {
        content
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { confirmRestore = true } label: {
                        Label("Wiederherstellen", systemImage: "clock.arrow.circlepath")
                    }
                    if let text {
                        Button { UIPasteboard.general.string = text } label: {
                            Label("Inhalt kopieren", systemImage: "doc.on.doc")
                        }
                    }
                } label: {
                    Label("Mehr", systemImage: "ellipsis")
                }
            }
        }
        .alert("Version wiederherstellen?", isPresented: $confirmRestore) {
            Button("Abbrechen", role: .cancel) {}
            Button("Überschreiben", role: .destructive) {
                Task { await model.restoreFile(path: path, from: commit) }
            }
        }
        .task {
            text = await model.fileContent(path: path, at: commit.id)
            isLoading = false
        }
    }
}
