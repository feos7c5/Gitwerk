import SwiftUI

/// Was der nächste Pull bringt: Commits, Dateien und ob es Konflikte gibt. Es wird nur geschaut, nichts verändert.
struct IncomingView: View {
    let model: RepositoryModel
    @Environment(\.appSettings) private var settings
    @State private var preview: MergePreview?
    @State private var isLoading = true

    var body: some View {
        List {
            if let preview, !preview.isEmpty {
                Section { status(preview) }
                if !preview.conflicts.isEmpty { fileSection("Konflikte", preview.conflicts, preview) }
                if !preview.overlaps.isEmpty { fileSection(String(localized: "Von dir gerade geändert"), preview.overlaps, preview) }
                Section("Commits von \(preview.source)") {
                    ForEach(preview.commits) { commit in
                        NavigationLink(value: RepositoryRoute.commit(commit)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(commit.summary).lineLimit(2)
                                Text("\(commit.authorName) · \(commit.date.relativeDescription)")
                                    .font(.rowDetail).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Geänderte Dateien (\(preview.files.count))") {
                    ForEach(preview.files) { DiffFileLink(file: $0) }
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if preview?.isEmpty ?? true {
                ContentUnavailableView("Alles aktuell", systemImage: "checkmark.circle", description: Text("Es gibt keine neuen Commits."))
            }
        }
        .navigationTitle("Was ist neu")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let preview, !preview.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    AIActionButton(title: String(localized: "Was ist neu?"), compact: true) {
                        try await AIAssistant.summarizeIncoming(commits: preview.commits, diffs: preview.files)
                    }
                    Button("Pull", systemImage: "arrow.down") {
                        Task {
                            await model.pull(identity: settings.identity, rebase: settings.pullWithRebase)
                            await load()
                        }
                    }
                    .disabled(model.isBusy)
                }
            }
        }
        .task { await load() }
        .refreshable {
            await model.fetch()
            await load()
        }
    }

    private func load() async {
        preview = await model.incoming()
        isLoading = false
    }

    private func status(_ preview: MergePreview) -> some View {
        let safe = !preview.needsWarning
        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(safe ? String(localized: "Passt ohne Konflikte") : String(localized: "Hier wird es eng"))
                Text(safe ? String(localized: "Du kannst gefahrlos pullen.") : String(localized: "Der Pull überschneidet sich mit deiner Arbeit."))
                    .font(.rowDetail).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: safe ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(safe ? Theme.added : Theme.modified)
        }
    }

    private func fileSection(_ title: String, _ paths: [String], _ preview: MergePreview) -> some View {
        Section(title) {
            ForEach(paths, id: \.self) { path in
                if let file = preview.files.first(where: { $0.newPath == path }) {
                    DiffFileLink(file: file)
                } else {
                    Text(path).font(.code).lineLimit(1).truncationMode(.head)
                }
            }
        }
    }
}

/// Zeile einer geänderten Datei, führt zum Diff.
struct DiffFileLink: View {
    let file: FileDiff

    var body: some View {
        NavigationLink(value: RepositoryRoute.fileDiff(file, title: (file.newPath as NSString).lastPathComponent)) {
            HStack(spacing: 10) {
                StatusBadge(kind: file.kind)
                Text(file.displayPath).lineLimit(1).truncationMode(.head)
                Spacer()
                DiffCount(file: file)
            }
        }
    }
}

struct DiffCount: View {
    let file: FileDiff

    var body: some View {
        HStack(spacing: 6) {
            Text("+\(file.additions)").foregroundStyle(Theme.added)
            Text("−\(file.deletions)").foregroundStyle(Theme.deleted)
        }
        .font(.rowDetail.monospacedDigit())
    }
}

// MARK: - Rückfrage vor Konflikten

extension View {
    /// Fragt nach, wenn ein Pull oder Merge Konflikte bringen würde.
    func mergeWarning(_ model: RepositoryModel) -> some View { modifier(MergeWarningModifier(model: model)) }
}

private struct MergeWarningModifier: ViewModifier {
    let model: RepositoryModel
    @Environment(\.appSettings) private var settings

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { model.mergeWarning != nil }, set: { if !$0 { model.mergeWarning = nil } }),
                      presenting: model.mergeWarning) { warning in
            Button("Abbrechen", role: .cancel) {}
            Button("Trotzdem fortfahren") { Task { await model.proceed(warning, identity: settings.identity) } }
        } message: { warning in
            Text(message(warning.preview))
        }
    }

    private var title: String {
        guard let preview = model.mergeWarning?.preview else { return "Konflikte" }
        if preview.conflicts.isEmpty { return String(localized: "Offene Änderungen im Weg") }
        return preview.conflicts.count == 1 ? String(localized: "Konflikt in 1 Datei") : String(localized: "Konflikte in \(preview.conflicts.count) Dateien")
    }

    private func message(_ preview: MergePreview) -> String {
        func list(_ paths: [String]) -> String {
            let names = paths.prefix(4).map { ($0 as NSString).lastPathComponent }.joined(separator: "\n")
            return paths.count > 4 ? names + String(localized: "\nund \(paths.count - 4) weitere") : names
        }
        if !preview.conflicts.isEmpty {
            return list(preview.conflicts) + String(localized: "\n\nBisher wurde nichts verändert. Wenn du fortfährst, löst du die Konflikte unter „Änderungen“.")
        }
        return list(preview.overlaps) + String(localized: "\n\nDiese Dateien hast du geändert, aber noch nicht committet. Committe oder stashe sie zuerst.")
    }
}
