import SwiftUI

/// Zeitreise durch eine Datei: Mit dem Schieberegler durch alle Versionen blättern.
/// Neue Zeilen gegenüber der vorherigen Version sind grün markiert.
struct TimeTravelView: View {
    let model: RepositoryModel
    let path: String

    /// Eine Version der Datei samt Unterschied zur vorherigen.
    struct Version: Sendable {
        let text: String
        let addedLines: [Int]
        let removed: Int
    }

    @State private var history: [CommitInfo] = []   // älteste zuerst
    @State private var position: Double = 0
    @State private var versions: [String: Version] = [:]
    /// Die Version, die gerade zu sehen ist (bleibt stehen, bis die nächste geladen ist).
    @State private var shown: Version?
    @State private var hasMoved = false
    @State private var isLoading = true
    @State private var isPlaying = false
    @State private var confirmRestore = false

    private var fileName: String { (path as NSString).lastPathComponent }
    private var index: Int { min(max(Int(position.rounded()), 0), max(history.count - 1, 0)) }
    private var current: CommitInfo? { history.indices.contains(index) ? history[index] : nil }
    private var isNewest: Bool { index >= history.count - 1 }

    var body: some View {
        withDialogs(withLifecycle(mainContent))
    }

    @ViewBuilder
    private var mainContent: some View {
        if isLoading {
            ProgressView()
        } else if let current {
            VStack(spacing: 0) {
                commitHeader(current)
                Divider()
                if let shown {
                    CodeEditor(text: .constant(shown.text), fileName: fileName, isEditable: false,
                               annotations: CodeAnnotations(addedLines: shown.addedLines, revealsChange: hasMoved))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView("Kein Verlauf", systemImage: "clock",
                                   description: Text("Diese Datei wurde noch nie committet."))
        }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .navigationTitle(fileName)
            .navigationSubtitle("Zeitreise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isNewest {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Wiederherstellen", systemImage: "arrow.uturn.backward") { confirmRestore = true }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if history.count > 1 { controls }
            }
            .task {
                guard history.isEmpty else { return }
                let loaded = await model.fileHistory(path: path)
                history = loaded.reversed()
                position = Double(max(history.count - 1, 0))
                isLoading = false
                await show(index)
            }
            .onChange(of: index) { _, newIndex in
                guard shown != nil else { return }
                hasMoved = true
                Task { await show(newIndex) }
            }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .task(id: isPlaying) { await play() }
            .alert("Diese Version wiederherstellen?", isPresented: $confirmRestore) {
                Button("Abbrechen", role: .cancel) {}
                if let current {
                    Button("Wiederherstellen") {
                        Task { await model.restoreFile(path: path, from: current) }
                    }
                }
            } message: {
                Text("Die Datei im Arbeitsverzeichnis wird durch diese Version ersetzt. Du kannst das unter „Änderungen“ prüfen und bei Bedarf verwerfen.")
            }
    }

    private func play() async {
        guard isPlaying else { return }
        if isNewest { position = 0 }
        while isPlaying && !isNewest {
            try? await Task.sleep(for: .milliseconds(1200))
            guard isPlaying, !Task.isCancelled else { break }
            position = Double(index + 1)
        }
        isPlaying = false
    }

    private func commitHeader(_ current: CommitInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(current.summary)
                .font(.detailTitle)
                .lineLimit(1)
            HStack(spacing: 6) {
                Text(current.authorName).lineLimit(1)
                Text("·")
                Text(current.date.formatted(date: .abbreviated, time: .shortened)).lineLimit(1)
                Spacer()
                if let version = versions[current.id] {
                    Text("+\(version.addedLines.count)").foregroundStyle(Theme.added)
                    Text("−\(version.removed)").foregroundStyle(Theme.deleted)
                }
            }
            .font(.rowDetail.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Slider(value: $position, in: 0...Double(max(history.count - 1, 1)), step: 1)
                .accessibilityLabel("Version")
            HStack {
                Text("Version \(index + 1) von \(history.count)")
                    .font(.rowDetail.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                stepButton(String(localized: "Vorherige Version"), symbol: "backward.fill", isDisabled: index == 0) { position = Double(index - 1) }
                stepButton(isPlaying ? String(localized: "Pause") : String(localized: "Abspielen"), symbol: isPlaying ? "pause.fill" : "play.fill") {
                    isPlaying.toggle()
                }
                stepButton(String(localized: "Nächste Version"), symbol: "forward.fill", isDisabled: isNewest) { position = Double(index + 1) }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func stepButton(_ title: String, symbol: String, isDisabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(width: 48, height: 40)
            .contentShape(Rectangle())
            .disabled(isDisabled)
    }

    private func show(_ position: Int) async {
        guard history.indices.contains(position) else { return }
        let commit = history[position]
        if versions[commit.id] == nil {
            let text = await model.fileContent(path: path, at: commit.id) ?? ""
            var previous: String?
            if position > 0 { previous = await model.fileContent(path: path, at: history[position - 1].id) ?? "" }
            versions[commit.id] = await Self.compare(text, with: previous)
        }
        // Inzwischen weitergeblättert? Dann zeigt der spätere Aufruf seine Version.
        if position == index { shown = versions[commit.id] }
    }

    /// Welche Zeilen sind gegenüber der vorherigen Version neu? (Die erste Version gilt als unverändert.)
    nonisolated private static func compare(_ text: String, with previous: String?) async -> Version {
        guard let previous else { return Version(text: text, addedLines: [], removed: 0) }
        let changes = LineChanges(old: previous, new: text)
        return Version(text: text, addedLines: changes.addedLines, removed: changes.removed)
    }
}

/// Zeilenweiser Unterschied zweier Texte; unterschiedliche Zeilenenden zählen nicht.
struct LineChanges: Equatable, Sendable {
    /// Neue Zeilen, ab 1 gezählt.
    var addedLines: [Int] = []
    var removed = 0

    init() {}

    init(old: String, new: String) {
        let oldLines = old.withPlainLineEndings.components(separatedBy: "\n")
        let newLines = new.withPlainLineEndings.components(separatedBy: "\n")
        guard oldLines.count + newLines.count < 40_000 else { return }
        for change in newLines.difference(from: oldLines) {
            switch change {
            case .insert(let offset, _, _): addedLines.append(offset + 1)
            case .remove: removed += 1
            }
        }
        addedLines.sort()
    }
}
