import SwiftUI

/// Editor und Diff nebeneinander (iPad) bzw. untereinander (iPhone).
/// Der Diff zeigt live, was sich gegenüber dem letzten Commit ändert – schon während des Tippens.
struct SideBySideEditorView: View {
    let model: RepositoryModel
    let relativePath: String

    @Environment(\.appSettings) private var settings
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var text = ""
    @State private var savedText = ""
    @State private var original: [String] = []
    @State private var diffLines: [LineDiff.Line] = []
    @State private var isLoaded = false

    private var fileURL: URL { model.url.appendingPathComponent(relativePath) }
    private var fileName: String { (relativePath as NSString).lastPathComponent }
    private var isDirty: Bool { text != savedText }

    var body: some View {
        withLifecycle(layoutContent)
    }

    @ViewBuilder
    private var layoutContent: some View {
        Group {
            if !isLoaded {
                ProgressView()
            } else if sizeClass == .regular {
                HStack(spacing: 0) {
                    editor
                    Divider()
                    diffPane
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    editor
                    Divider()
                    diffPane
                        .frame(maxHeight: 280)
                }
            }
        }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
        .navigationTitle(fileName)
        .navigationSubtitle(summary)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isDirty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sichern", systemImage: "checkmark") { save() }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
        }
        .task { await load() }
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let current = text.components(separatedBy: "\n")
            let base = original
            diffLines = await Task.detached { () -> [LineDiff.Line] in LineDiff.lines(old: base, new: current) }.value
        }
        .onDisappear { if isDirty { save() } }
    }

    private var editor: some View {
        CodeTextView(text: $text, fontSize: settings.editorFontSize, wrapLines: settings.wrapLines,
                     language: editorLanguage)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let added = diffLines.filter { $0.kind == .addition }.count
        let removed = diffLines.filter { $0.kind == .deletion }.count
        if added == 0 && removed == 0 { return "Keine Änderungen seit dem letzten Commit" }
        return "+\(added) −\(removed) seit dem letzten Commit"
    }

    private var diffPane: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if hasNoChanges {
                    Text("Noch keine Änderungen.")
                        .foregroundStyle(.secondary)
                        .padding()
                }
                ForEach(diffLines) { line in
                    diffRow(line)
                }
            }
            .padding(.vertical, 6)
        }
        .background(Color(.secondarySystemBackground))
    }

    private func diffRow(_ line: LineDiff.Line) -> some View {
        let number = line.number.map { String($0) } ?? ""
        let content = line.text.isEmpty ? " " : line.text
        let textColor: Color = line.kind == .gap ? .secondary : .primary
        return HStack(spacing: 0) {
            Text(number)
                .frame(width: 36, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(line.kind.marker)
                .frame(width: 16)
                .foregroundStyle(line.kind.color)
            Text(content)
                .fixedSize()
                .foregroundStyle(textColor)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(line.kind.background)
    }

    private var editorLanguage: SyntaxLanguage? {
        settings.syntaxHighlighting ? SyntaxLanguage.detect(fileName: fileName) : nil
    }

    private var hasNoChanges: Bool {
        diffLines.allSatisfy { $0.kind == .context || $0.kind == .gap }
    }

    private func load() async {
        let data = (try? Data(contentsOf: fileURL)) ?? Data()
        let decoded = String(decoding: data, as: UTF8.self)
        text = decoded
        savedText = decoded
        if let head = model.commits.first?.id, let previous = await model.fileContent(path: relativePath, at: head) {
            original = previous.components(separatedBy: "\n")
        } else {
            original = []
        }
        isLoaded = true
    }

    private func save() {
        do {
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
            savedText = text
            model.filesChanged()
        } catch {
            model.show(error)
        }
    }
}

/// Einfacher zeilenbasierter Diff mit Kontext (für Live-Ansichten).
enum LineDiff {
    enum Kind: Equatable, Sendable {
        case context, addition, deletion, gap

        var marker: String {
            switch self {
            case .addition: "+"
            case .deletion: "−"
            case .gap: "⋯"
            case .context: " "
            }
        }

        var color: Color {
            switch self {
            case .addition: .green
            case .deletion: .red
            default: .secondary
            }
        }

        var background: Color {
            switch self {
            case .addition: .green.opacity(0.16)
            case .deletion: .red.opacity(0.16)
            default: .clear
            }
        }
    }

    struct Line: Identifiable, Equatable, Sendable {
        let id: Int
        let kind: Kind
        let number: Int?
        let text: String
    }

    /// Liefert nur geänderte Zeilen mit je drei Zeilen Kontext.
    static func lines(old: [String], new: [String], context: Int = 3) -> [Line] {
        guard old.count + new.count < 60_000 else { return [] }
        let difference = new.difference(from: old)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // Vollständige Folge aufbauen
        var full: [(kind: Kind, number: Int?, text: String)] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < old.count || newIndex < new.count {
            if oldIndex < old.count, removed.contains(oldIndex) {
                full.append((.deletion, nil, old[oldIndex]))
                oldIndex += 1
            } else if newIndex < new.count, inserted.contains(newIndex) {
                full.append((.addition, newIndex + 1, new[newIndex]))
                newIndex += 1
            } else {
                if newIndex < new.count { full.append((.context, newIndex + 1, new[newIndex])) }
                oldIndex += 1
                newIndex += 1
            }
        }
        // Auf Änderungen mit Kontext reduzieren
        var keep = Set<Int>()
        for (index, entry) in full.enumerated() where entry.kind != .context {
            for neighbor in max(0, index - context)...min(full.count - 1, index + context) { keep.insert(neighbor) }
        }
        var result: [Line] = []
        var previous = -1
        for index in keep.sorted() {
            if previous >= 0 && index > previous + 1 {
                result.append(Line(id: -index, kind: .gap, number: nil, text: "\(index - previous - 1) unveränderte Zeilen"))
            }
            let entry = full[index]
            result.append(Line(id: index, kind: entry.kind, number: entry.number, text: entry.text))
            previous = index
        }
        return result
    }
}
