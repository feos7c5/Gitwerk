import SwiftUI

/// Diff einer Datei im Review: feste Zeilennummern, Code seitwärts scrollbar, Kommentare direkt unter der Zeile.
struct ReviewFileBody: View {
    let file: FileDiff
    let session: ReviewSession
    let width: CGFloat
    let onCompose: (PullRequestReviewView.Composition) -> Void

    @State private var colored: [Int: AttributedString] = [:]
    @State private var shownLines = 400

    /// Zusammenhängende Codezeilen oder die Kommentare zu einer Zeile.
    private enum Block: Identifiable {
        case hunk(DiffHunk), code([DiffLine]), comments(DiffLine)
        var id: String {
            switch self {
            case .hunk(let hunk): "h\(hunk.id)"
            case .code(let lines): "c\(lines[0].id)"
            case .comments(let line): "k\(line.id)"
            }
        }
    }

    private var totalLines: Int { file.hunks.reduce(0) { $0 + $1.lines.count } }

    /// Höchstens 60 Zeilen je Block: So lädt die Liste lange Dateien stückweise.
    private var blocks: [Block] {
        var result: [Block] = []
        var remaining = shownLines
        for hunk in file.hunks where remaining > 0 {
            result.append(.hunk(hunk))
            var run: [DiffLine] = []
            for line in hunk.lines.prefix(remaining) {
                run.append(line)
                let hasComments = !session.shownThreads(in: file, at: line).isEmpty || !session.shownDrafts(in: file, at: line).isEmpty
                if hasComments || run.count == 60 {
                    result.append(.code(run))
                    run = []
                }
                if hasComments { result.append(.comments(line)) }
            }
            if !run.isEmpty { result.append(.code(run)) }
            remaining -= hunk.lines.count
        }
        return result
    }

    var body: some View {
        Group {
            // Eigene Zeile für die Aufgabe: An der Gruppe liefe sie für jede Zeile einmal.
            Color.clear
                .frame(height: 0)
                .task(id: file) { await colorize() }
            ForEach(session.detachedThreads(in: file)) { thread in
                ThreadCard(thread: thread, session: session, line: nil, note: String(localized: "Zu einem älteren Stand")) { reply(thread, nil) }
            }
            if file.isBinary {
                placeholder(String(localized: "Binärdatei"), "doc.zipper")
            } else if file.hunks.isEmpty {
                placeholder(String(localized: "Keine Textänderungen"), "equal.circle")
            }
            ForEach(blocks) { block in
                switch block {
                case .hunk(let hunk):
                    Text(hunk.header.withoutCarriageReturn)
                        .font(.code)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.renamed.opacity(0.08))
                case .code(let lines):
                    CodeBlock(lines: lines, colored: colored, width: width) { compose($0) }
                case .comments(let line):
                    comments(line)
                }
            }
            if totalLines > shownLines {
                Button("Weitere \(totalLines - shownLines) Zeilen zeigen") { shownLines += 1000 }
                    .font(.note)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        }
    }

    private func placeholder(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.note)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding()
    }

    @ViewBuilder
    private func comments(_ line: DiffLine) -> some View {
        ForEach(session.shownThreads(in: file, at: line)) { thread in
            ThreadCard(thread: thread, session: session, line: line) { reply(thread, line) }
                .id("\(thread.id)-\(thread.isResolved)")
        }
        ForEach(session.shownDrafts(in: file, at: line)) { draft in
            DraftCard(draft: draft) {
                onCompose(.init(mode: .edit(draft), line: line, fileName: file.newPath))
            } onDelete: {
                session.drafts.removeAll { $0.id == draft.id }
            }
        }
    }

    private func compose(_ line: DiffLine) {
        guard session.client.isAuthenticated, let anchor = ReviewSession.anchor(for: line, in: file) else { return }
        onCompose(.init(mode: .new(anchor), line: line, fileName: file.newPath))
    }

    private func reply(_ thread: ReviewThread, _ line: DiffLine?) {
        onCompose(.init(mode: .reply(thread), line: line, fileName: file.newPath))
    }

    /// Färbt je Hunk am Stück ein, damit mehrzeilige Kommentare und Strings stimmen.
    private func colorize() async {
        guard AppSettings.shared.syntaxColors,
              let language = SyntaxLanguage.detect(fileName: (file.newPath as NSString).lastPathComponent) else { return }
        let file = self.file
        colored = await Task.detached { Self.colorize(file, language) }.value
    }

    nonisolated private static func colorize(_ file: FileDiff, _ language: SyntaxLanguage) -> [Int: AttributedString] {
        let highlighter = SyntaxHighlighter(language: language)
        let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        var result: [Int: AttributedString] = [:]
        for hunk in file.hunks {
            let lines = hunk.lines.prefix(3000)
            let texts = lines.map { CodeBlock.display($0) }
            let storage = NSTextStorage(string: texts.joined(separator: "\n"))
            guard storage.length < 300_000 else { continue }
            highlighter.highlight(storage, font: font)
            var location = 0
            for (line, text) in zip(lines, texts) {
                let length = (text as NSString).length
                var piece = AttributedString()
                storage.enumerateAttribute(.foregroundColor, in: NSRange(location: location, length: length)) { color, range, _ in
                    var part = AttributedString(storage.attributedSubstring(from: range).string)
                    if let color = color as? UIColor { part.foregroundColor = Color(uiColor: color) }
                    piece.append(part)
                }
                result[line.id] = piece
                location += length + 1
            }
        }
        return result
    }
}

/// Codezeilen mit festen Nummern. Nur der Code scrollt seitwärts.
struct CodeBlock: View {
    let lines: [DiffLine]
    let colored: [Int: AttributedString]
    let width: CGFloat
    let onTap: (DiffLine) -> Void

    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 20

    nonisolated static func display(_ line: DiffLine) -> String {
        let text = line.content.withoutCarriageReturn.replacingOccurrences(of: "\t", with: "    ")
        return text.isEmpty ? " " : text
    }

    private var digits: Int {
        max(3, String(lines.map { max($0.newLineNumber ?? 0, $0.oldLineNumber ?? 0) }.max() ?? 0).count)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(lines) { line in
                    HStack(spacing: 4) {
                        Text(line.kind == .deletion ? line.oldLineNumber.map(String.init) ?? "" : line.newLineNumber.map(String.init) ?? "")
                            .frame(width: CGFloat(digits) * 8, alignment: .trailing)
                        Text(line.kind == .addition ? "+" : line.kind == .deletion ? "−" : " ")
                            .foregroundStyle(line.kind == .addition ? Theme.added : Theme.deleted)
                            .frame(width: 10)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .frame(height: rowHeight)
                    .background(tint(line, strong: true))
                    .contentShape(.rect)
                    .onTapGesture { onTap(line) }
                    .accessibilityLabel("Zeile \(line.newLineNumber ?? line.oldLineNumber ?? 0) kommentieren")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        text(line)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: rowHeight)
                            .background(tint(line, strong: false))
                            .contentShape(.rect)
                            .onTapGesture { onTap(line) }
                            .contextMenu {
                                Button("Kommentieren", systemImage: "text.bubble") { onTap(line) }
                                Button("Zeile kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.content.withoutCarriageReturn }
                            }
                    }
                }
                .frame(minWidth: max(width - CGFloat(digits) * 8 - 24, 0), alignment: .leading)
            }
        }
        .font(.code)
    }

    private func text(_ line: DiffLine) -> Text {
        if line.kind == .noNewline { return Text("Kein Zeilenumbruch am Ende").italic().foregroundStyle(.secondary) }
        return colored[line.id].map { Text($0) } ?? Text(Self.display(line))
    }

    private func tint(_ line: DiffLine, strong: Bool) -> Color {
        switch line.kind {
        case .addition: Theme.added.opacity(strong ? 0.24 : 0.13)
        case .deletion: Theme.deleted.opacity(strong ? 0.24 : 0.13)
        case .context, .noNewline: strong ? Color.secondary.opacity(0.07) : .clear
        }
    }
}

/// Unterhaltung an einer Zeile.
private struct ThreadCard: View {
    let thread: ReviewThread
    let session: ReviewSession
    let line: DiffLine?
    var note: String?
    let onReply: () -> Void
    @State private var isExpanded: Bool
    @State private var isWorking = false
    @State private var confirmSuggestion = false

    init(thread: ReviewThread, session: ReviewSession, line: DiffLine?, note: String? = nil, onReply: @escaping () -> Void) {
        self.thread = thread
        self.session = session
        self.line = line
        self.note = note
        self.onReply = onReply
        _isExpanded = State(initialValue: !thread.isResolved)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if thread.isResolved || note != nil {
                Button { isExpanded.toggle() } label: {
                    HStack {
                        Label(thread.isResolved ? String(localized: "Erledigt") : note ?? "", systemImage: thread.isResolved ? "checkmark.circle" : "clock")
                        Spacer()
                        Image(systemName: "chevron.right").rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if isExpanded {
                ForEach(thread.comments) { CommentRow(comment: $0) }
                actions
            }
        }
        .reviewCard()
        .alert("Vorschlag übernehmen?", isPresented: $confirmSuggestion) {
            Button("Abbrechen", role: .cancel) {}
            Button("Übernehmen") {
                guard let suggestion = session.suggestion(in: thread) else { return }
                run { await session.apply(suggestion, thread, line: line) }
            }
        } message: {
            Text("Kodri schreibt die Änderung als Commit in „\(session.pull.sourceBranch)“ auf dem Server.")
        }
    }

    private var actions: some View {
        HStack(spacing: 18) {
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                Button("Antworten", systemImage: "arrowshape.turn.up.left", action: onReply)
                if session.canResolve(thread) {
                    Button(thread.isResolved ? String(localized: "Wieder öffnen") : String(localized: "Erledigt"), systemImage: thread.isResolved ? "arrow.uturn.backward" : "checkmark") {
                        run { await session.setResolved(!thread.isResolved, thread) }
                    }
                }
                if session.suggestion(in: thread) != nil {
                    Button("Übernehmen", systemImage: "wand.and.stars") { confirmSuggestion = true }
                }
            }
            Spacer(minLength: 0)
        }
        .font(.note)
        .lineLimit(1)
        .buttonStyle(.plain)
    }

    private func run(_ work: @escaping () async -> Void) {
        isWorking = true
        Task {
            await work()
            isWorking = false
        }
    }
}

/// Eigener, noch nicht abgeschickter Kommentar.
private struct DraftCard: View {
    let draft: ReviewDraft
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Noch nicht abgeschickt", systemImage: "pencil")
                    .font(.badge)
                    .foregroundStyle(Theme.modified)
                Spacer()
                Menu("Mehr", systemImage: "ellipsis") {
                    Button("Bearbeiten", systemImage: "pencil", action: onEdit)
                    Button("Löschen", systemImage: "trash", role: .destructive, action: onDelete)
                }
                .labelStyle(.iconOnly)
            }
            MarkdownText(draft.body).font(.note)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onEdit)
        .reviewCard()
    }
}

private extension View {
    func reviewCard() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color(uiColor: .separator), lineWidth: 0.5) }
            .frame(maxWidth: 720)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
