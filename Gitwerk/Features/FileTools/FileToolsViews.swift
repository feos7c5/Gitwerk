import SwiftUI

// MARK: - Blame

/// Zeigt für jede Zeile, in welchem Commit und von wem sie zuletzt geändert wurde.
struct BlameView: View {
    let model: RepositoryModel
    let path: String

    @State private var lines: [BlameLine] = []
    @State private var isLoading = true
    @State private var selectedCommit: CommitInfo?

    var body: some View {
        withDecorations(blameList)
    }

    private var blameList: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    blameRow(line)
                }
            }
            .padding(.bottom, 80)
        }
    }

    private var fileName: String { (path as NSString).lastPathComponent }

    private func blameRow(_ line: BlameLine) -> some View {
        let content = line.content.isEmpty ? " " : line.content
        return HStack(alignment: .top, spacing: 0) {
            blameGutter(line)
                .frame(width: 110, alignment: .leading)
                .padding(.horizontal, 6)

            Rectangle()
                .fill(color(for: line.commitID))
                .frame(width: 3)

            Text("\(line.lineNumber)")
                .font(.rowDetail.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .padding(.trailing, 8)
            Text(content)
                .font(.code)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 16)
        }
        .padding(.top, line.startsHunk ? 6 : 0)
        .overlay(alignment: .top) {
            if line.startsHunk && line.lineNumber > 1 { Divider() }
        }
    }

    @ViewBuilder
    private func blameGutter(_ line: BlameLine) -> some View {
        if line.startsHunk {
            Button {
                Task { await openCommit(line.commitID) }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(line.commitID.prefix(7)))
                        .font(.code.weight(.semibold))
                        .foregroundStyle(color(for: line.commitID))
                    Text(line.author)
                        .font(.rowMeta)
                        .lineLimit(1)
                    Text(line.date.relativeDescription)
                        .font(.rowMeta)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        } else {
            Color.clear
        }
    }

    private func withDecorations(_ content: some View) -> some View {
        content
            .overlay {
                if isLoading {
                    ProgressView("Blame wird berechnet …")
                } else if lines.isEmpty {
                    ContentUnavailableView("Keine Daten", systemImage: "person.text.rectangle",
                                           description: Text("Die Datei ist noch nicht committet oder leer."))
                }
            }
            .navigationTitle("Blame: \(fileName)")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedCommit) { commit in
                CommitDetailView(model: model, commit: commit)
            }
            .task {
                lines = await model.blame(path: path)
                isLoading = false
            }
    }

    private func openCommit(_ sha: String) async {
        if let commit = model.commits.first(where: { $0.id == sha }) {
            selectedCommit = commit
        } else if let found = await model.fileHistory(path: path).first(where: { $0.id == sha }) {
            selectedCommit = found
        }
    }

    private func color(for sha: String) -> Color {
        let palette: [Color] = [.blue, .purple, .orange, .teal, .pink, .green, .indigo, .mint, .brown, .cyan]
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
    @Environment(\.appSettings) private var settings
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

    private var editorLanguage: SyntaxLanguage? {
        settings.syntaxHighlighting ? SyntaxLanguage.detect(fileName: (path as NSString).lastPathComponent) : nil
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
