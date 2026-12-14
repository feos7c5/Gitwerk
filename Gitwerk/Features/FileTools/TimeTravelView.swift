import SwiftUI

/// Zeitreise durch eine Datei: Mit dem Schieberegler durch alle Versionen blättern.
/// Neue Zeilen gegenüber der vorherigen Version sind grün markiert.
struct TimeTravelView: View {
    let model: RepositoryModel
    let path: String

    @State private var history: [CommitInfo] = []   // älteste zuerst
    @State private var position: Double = 0
    @State private var contents: [String: [String]] = [:]
    @State private var isLoading = true
    @State private var isPlaying = false
    @State private var confirmRestore = false

    private var index: Int { min(max(Int(position.rounded()), 0), max(history.count - 1, 0)) }
    private var current: CommitInfo? { history.indices.contains(index) ? history[index] : nil }

    var body: some View {
        withDialogs(withLifecycle(mainContent))
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack(spacing: 0) {
            if isLoading {
                ProgressView().frame(maxHeight: .infinity)
            } else if history.isEmpty {
                ContentUnavailableView("Kein Verlauf", systemImage: "clock",
                                       description: Text("Diese Datei wurde noch nie committet."))
            } else {
                content
            }
        }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .navigationTitle((path as NSString).lastPathComponent)
            .navigationSubtitle("Zeitreise")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if history.count > 1 { controls }
            }
            .task {
                let loaded = await model.fileHistory(path: path)
                history = loaded.reversed()
                position = Double(max(history.count - 1, 0))
                isLoading = false
                await ensureLoaded(index)
            }
            .onChange(of: index) { _, newIndex in
                Task { await ensureLoaded(newIndex) }
            }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .task(id: isPlaying) { await play() }
            .alert("Diese Version wiederherstellen?", isPresented: $confirmRestore) {
                Button("Abbrechen", role: .cancel) {}
                if let current {
                    Button(restoreTitle(for: current)) {
                        Task { await model.restoreFile(path: path, from: current) }
                    }
                }
            } message: {
                Text("Die Datei im Arbeitsverzeichnis wird durch diese Version ersetzt. Du kannst das unter „Änderungen“ prüfen und bei Bedarf verwerfen.")
            }
    }

    private func restoreTitle(for commit: CommitInfo) -> String {
        "Version vom \(commit.date.formatted(date: .abbreviated, time: .shortened)) wiederherstellen"
    }

    private func play() async {
        guard isPlaying else { return }
        if index >= history.count - 1 { position = 0 }
        while isPlaying && index < history.count - 1 {
            try? await Task.sleep(for: .milliseconds(900))
            guard isPlaying else { break }
            withAnimation(.easeInOut(duration: 0.3)) { position = Double(index + 1) }
        }
        isPlaying = false
    }

    private typealias Annotation = (lines: [AnnotatedLine], added: Int, removed: Int)

    private func annotation(for current: CommitInfo) -> Annotation? {
        guard let lines = contents[current.id] else { return nil }
        let previous: [String]? = index > 0 ? contents[history[index - 1].id] : lines
        return Self.annotate(lines: lines, previous: previous ?? [])
    }

    @ViewBuilder
    private var content: some View {
        if let current {
            let annotated = annotation(for: current)
            commitHeader(current, annotated: annotated)
            if let annotated {
                linesView(annotated.lines)
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
        }
    }

    private func commitHeader(_ current: CommitInfo, annotated: Annotation?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(current.summary).font(.subheadline.weight(.semibold)).lineLimit(2)
            HStack(spacing: 6) {
                Text(current.authorName)
                Text("·")
                Text(current.date.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                if let annotated {
                    Text("+\(annotated.added)").foregroundStyle(Theme.added)
                    Text("−\(annotated.removed)").foregroundStyle(Theme.deleted)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.top, 8)
        .contentTransition(.opacity)
    }

    private func linesView(_ lines: [AnnotatedLine]) -> some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { offset in
                    lineRow(lines[offset], number: offset + 1)
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 140)
        }
        .textSelection(.enabled)
    }

    private func lineRow(_ line: AnnotatedLine, number: Int) -> some View {
        let text = line.text.isEmpty ? " " : line.text
        let background: Color = line.isNew ? Color.green.opacity(0.18) : .clear
        return HStack(spacing: 0) {
            Text("\(number)")
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(text)
                .padding(.leading, 10)
                .fixedSize()
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
    }

    private var firstDateText: String {
        history.first?.date.formatted(date: .abbreviated, time: .omitted) ?? ""
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 8) {
                HStack {
                    Text(firstDateText)
                    Spacer()
                    Text("Version \(index + 1) von \(history.count)").bold()
                    Spacer()
                    Text("Heute")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                Slider(value: $position, in: 0...Double(history.count - 1), step: 1)
                HStack(spacing: 12) {
                    Button {
                        withAnimation { position = max(position - 1, 0) }
                    } label: { Image(systemName: "backward.fill") }
                    .buttonStyle(.glass)
                    .disabled(index == 0)
                    Button {
                        isPlaying.toggle()
                    } label: { Image(systemName: isPlaying ? "pause.fill" : "play.fill") }
                    .buttonStyle(.glassProminent)
                    Button {
                        withAnimation { position = min(position + 1, Double(history.count - 1)) }
                    } label: { Image(systemName: "forward.fill") }
                    .buttonStyle(.glass)
                    .disabled(index == history.count - 1)
                    Spacer()
                    Button("Wiederherstellen", systemImage: "arrow.uturn.backward") { confirmRestore = true }
                        .buttonStyle(.glass)
                        .disabled(index == history.count - 1)
                }
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    private func ensureLoaded(_ position: Int) async {
        for candidate in [position, position - 1] where history.indices.contains(candidate) {
            let commit = history[candidate]
            if contents[commit.id] == nil {
                let text = await model.fileContent(path: path, at: commit.id) ?? ""
                contents[commit.id] = text.components(separatedBy: "\n")
            }
        }
    }

    struct AnnotatedLine {
        let text: String
        let isNew: Bool
    }

    /// Markiert Zeilen, die gegenüber der vorherigen Version neu sind.
    static func annotate(lines: [String], previous: [String]) -> (lines: [AnnotatedLine], added: Int, removed: Int) {
        guard lines.count + previous.count < 40_000 else {
            return (lines.map { AnnotatedLine(text: $0, isNew: false) }, 0, 0)
        }
        let difference = lines.difference(from: previous)
        var inserted = Set<Int>()
        var removed = 0
        for change in difference {
            switch change {
            case .insert(let offset, _, _): inserted.insert(offset)
            case .remove: removed += 1
            }
        }
        let annotated = lines.enumerated().map { AnnotatedLine(text: $0.element, isNew: inserted.contains($0.offset)) }
        return (annotated, inserted.count, removed)
    }
}
