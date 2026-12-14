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
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .padding(.trailing, 8)
            Text(content)
                .font(.system(size: 12, design: .monospaced))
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
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(color(for: line.commitID))
                    Text(line.author)
                        .font(.caption2)
                        .lineLimit(1)
                    Text(line.date.relativeDescription)
                        .font(.caption2)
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
                Label("Diese Version wiederherstellen", systemImage: "clock.arrow.circlepath")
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
                CodeTextView(text: .constant(text), fontSize: settings.editorFontSize, wrapLines: settings.wrapLines,
                             language: editorLanguage, isEditable: false)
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
                        Label("Diese Version wiederherstellen", systemImage: "clock.arrow.circlepath")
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

// MARK: - Konflikte lösen

struct ConflictResolverView: View {
    @Environment(\.dismiss) private var dismiss
    let model: RepositoryModel
    let path: String

    @State private var segments: [ConflictSegment] = []
    @State private var choices: [Int: ConflictChoice] = [:]
    @State private var aiSuggestions: [Int: [String]] = [:]
    @State private var aiWorking: Set<Int> = []
    @State private var isLoaded = false
    @State private var fileMissing = false

    private var conflictIDs: [Int] {
        segments.compactMap { segment -> Int? in
            if case .conflict(let id, _, _, _, _, _) = segment { return id }
            return nil
        }
    }

    private var allResolved: Bool {
        conflictIDs.allSatisfy { choices[$0] != nil }
    }

    var body: some View {
        withToolbar(resolverList)
    }

    private var resolverList: some View {
        List {
            statusSection
            ForEach(segments) { segment in
                segmentView(segment)
            }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if fileMissing {
            Section {
                Text("Die Datei wurde auf einer Seite gelöscht und auf der anderen geändert.")
                Button("Datei behalten (aktueller Stand)") {
                    Task {
                        if let entry = model.statusFor(relativePath: path) { await model.stage([entry]) }
                        dismiss()
                    }
                }
                Button("Datei löschen", role: .destructive) {
                    Task { await model.resolveByDeleting(path: path); dismiss() }
                }
            }
        } else if isLoaded && conflictIDs.isEmpty {
            Section {
                Label("Keine Konfliktmarker mehr gefunden.", systemImage: "checkmark.seal")
                Button("Als gelöst markieren") {
                    Task {
                        let text = ConflictParser.resolve(segments, choices: [:])
                        if await model.resolveConflict(path: path, content: text) { dismiss() }
                    }
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ segment: ConflictSegment) -> some View {
        switch segment {
        case .text(_, let lines):
            Section {
                Text(preview(lines))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
            }
        case .conflict(let id, let ours, let base, let theirs, let oursLabel, let theirsLabel):
            conflictSection(id: id, ours: ours, base: base, theirs: theirs,
                            oursLabel: oursLabel, theirsLabel: theirsLabel)
        }
    }

    private func oursChosen(_ id: Int) -> Bool {
        guard let choice = choices[id] else { return false }
        return choice == .ours || choice == .oursThenTheirs || choice == .theirsThenOurs
    }

    private func theirsChosen(_ id: Int) -> Bool {
        guard let choice = choices[id] else { return false }
        return choice == .theirs || choice == .oursThenTheirs || choice == .theirsThenOurs
    }

    private func conflictHeader(_ id: Int) -> String {
        let position = (conflictIDs.firstIndex(of: id) ?? 0) + 1
        return "Konflikt \(position) von \(conflictIDs.count)"
    }

    private func choiceBinding(_ id: Int) -> Binding<ConflictChoice?> {
        Binding(get: { choices[id] }, set: { choices[id] = $0 })
    }

    private func conflictSection(id: Int, ours: [String], base: [String]?, theirs: [String],
                                 oursLabel: String, theirsLabel: String) -> some View {
        let oursTitle = "Unsere (\(oursLabel.isEmpty ? "HEAD" : oursLabel))"
        let theirsTitle = "Ihre (\(theirsLabel))"
        return Section {
            conflictSide(title: oursTitle, lines: ours, color: .blue, isChosen: oursChosen(id))
            if let base, !base.isEmpty {
                conflictSide(title: "Basis", lines: base, color: .gray, isChosen: false)
            }
            conflictSide(title: theirsTitle, lines: theirs, color: .purple, isChosen: theirsChosen(id))
            Picker("Übernehmen", selection: choiceBinding(id)) {
                Text("Offen").tag(ConflictChoice?.none)
                ForEach(ConflictChoice.manual) { choice in
                    Text(choice.label).tag(ConflictChoice?.some(choice))
                }
                if aiSuggestions[id] != nil {
                    Text(ConflictChoice.custom.label).tag(ConflictChoice?.some(.custom))
                }
            }
            if let suggestion = aiSuggestions[id] {
                conflictSide(title: "KI-Vorschlag", lines: suggestion, color: .purple, isChosen: choices[id] == .custom)
            }
            if AIAssistant.isAvailable {
                aiButton(id: id, ours: ours, theirs: theirs, base: base)
            }
        } header: {
            Text(conflictHeader(id))
        }
    }

    private func aiButton(id: Int, ours: [String], theirs: [String], base: [String]?) -> some View {
        let title = aiSuggestions[id] == nil ? "KI-Vorschlag erstellen" : "Neuen Vorschlag erstellen"
        return Button {
            Task { await suggest(id: id, ours: ours, theirs: theirs, base: base) }
        } label: {
            HStack {
                Label(title, systemImage: "sparkles")
                if aiWorking.contains(id) {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(aiWorking.contains(id))
    }

    private var saveTitle: String {
        if allResolved { return "Speichern & als gelöst markieren" }
        let open = conflictIDs.filter { choices[$0] == nil }.count
        return "\(open) Konflikte offen"
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Konflikt: \((path as NSString).lastPathComponent)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Überall unsere Version") { conflictIDs.forEach { choices[$0] = .ours } }
                        Button("Überall ihre Version") { conflictIDs.forEach { choices[$0] = .theirs } }
                        Button("Auswahl zurücksetzen") { choices = [:] }
                    } label: {
                        Label("Alle", systemImage: "wand.and.stars")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !conflictIDs.isEmpty {
                    saveButton
                }
            }
            .task { load() }
    }

    private var saveButton: some View {
        Button {
            Task {
                let text = ConflictParser.resolve(segments, choices: choices, custom: aiSuggestions)
                if await model.resolveConflict(path: path, content: text) { dismiss() }
            }
        } label: {
            Label(saveTitle, systemImage: "checkmark.circle.fill")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .buttonStyle(.glassProminent)
        .disabled(!allResolved || model.isBusy)
        .padding(.bottom, 8)
    }

    private func suggest(id: Int, ours: [String], theirs: [String], base: [String]?) async {
        aiWorking.insert(id)
        defer { aiWorking.remove(id) }
        do {
            let text = try await AIAssistant.resolveConflict(fileName: (path as NSString).lastPathComponent,
                                                             ours: ours, theirs: theirs, base: base)
            aiSuggestions[id] = text.components(separatedBy: "\n")
            choices[id] = .custom
        } catch {
            model.show(error)
        }
    }

    private func conflictSide(title: String, lines: [String], color: Color, isChosen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
                Spacer()
                if isChosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(color) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(sideText(lines))
                    .font(.caption.monospaced())
                    .fixedSize()
            }
        }
        .padding(10)
        .glassEffect(.regular.tint(color.opacity(isChosen ? 0.2 : 0.06)), in: .rect(cornerRadius: 12))
        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
    }

    private func sideText(_ lines: [String]) -> String {
        lines.isEmpty ? "(leer)" : lines.joined(separator: "\n")
    }

    private func preview(_ lines: [String]) -> String {
        let trimmed: [String] = Array(lines.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty }))
        if trimmed.count <= 6 { return trimmed.joined(separator: "\n") }
        var shortened: [String] = Array(trimmed.prefix(3))
        shortened.append("…")
        shortened.append(contentsOf: trimmed.suffix(2))
        return shortened.joined(separator: "\n")
    }

    private func load() {
        let url = model.url.appendingPathComponent(path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            fileMissing = !FileManager.default.fileExists(atPath: url.path)
            isLoaded = true
            return
        }
        segments = ConflictParser.parse(text)
        isLoaded = true
    }
}
