import SwiftUI

/// Kontext eines Diffs: nur lesen, ungestaged (Index → Arbeitsverzeichnis) oder gestaged (HEAD → Index).
enum DiffMode: Hashable {
    case readOnly, unstaged, staged
}

/// Zeigt den Diff einer Datei. Im Modus „ungestaged“/„gestaged“ lassen sich einzelne Hunks oder Zeilen
/// stagen, unstagen oder verwerfen.
struct DiffView: View {
    let diff: FileDiff
    let title: String
    var model: RepositoryModel? = nil
    var mode: DiffMode = .readOnly

    @Environment(\.dismiss) private var dismiss
    @State private var wrap = false
    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var confirmDiscard: Set<Int>?

    private var supportsPartial: Bool {
        model != nil && mode != .readOnly && !diff.isBinary && (diff.kind == .modified || diff.kind == .renamed)
    }

    var body: some View {
        withDialogs(withToolbar(scrollContent))
    }

    private var scrollAxes: Axis.Set {
        wrap ? .vertical : [.vertical, .horizontal]
    }

    private var scrollContent: some View {
        ScrollView(scrollAxes) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                summary
                    .padding()
                diffBody
            }
            .padding(.bottom, 120)
        }
    }

    @ViewBuilder
    private var diffBody: some View {
        if diff.isBinary {
            ContentUnavailableView("Binärdatei", systemImage: "doc.zipper",
                                   description: Text("Für Binärdateien wird kein Text-Diff angezeigt."))
        } else if diff.hunks.isEmpty {
            ContentUnavailableView("Keine Textänderungen", systemImage: "equal.circle",
                                   description: Text("Möglicherweise wurden nur Dateirechte geändert."))
        } else {
            ForEach(diff.hunks) { hunk in
                Section {
                    ForEach(hunk.lines) { line in
                        lineRow(line)
                    }
                } header: {
                    hunkHeader(hunk)
                }
            }
            if diff.isTruncated {
                Text("Diff gekürzt – die Datei enthält sehr viele Änderungen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    private func lineRow(_ line: DiffLine) -> some View {
        DiffLineRow(line: line, wrap: wrap,
                    isSelected: selected.contains(line.id),
                    selectable: selecting && line.isChange)
            .contentShape(.rect)
            .onTapGesture { toggle(line) }
    }

    private func toggle(_ line: DiffLine) {
        guard selecting, line.isChange else { return }
        if selected.contains(line.id) { selected.remove(line.id) } else { selected.insert(line.id) }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    toolbarButtons
                }
            }
    }

    @ViewBuilder
    private var toolbarButtons: some View {
        if !diff.isBinary {
            AIActionButton(title: "Einfach erklärt", compact: true) {
                try await AIAssistant.explain(diffs: [diff], title: nil)
            }
        }
        if supportsPartial {
            Button {
                withAnimation {
                    selecting.toggle()
                    if !selecting { selected = [] }
                }
            } label: {
                Label(selecting ? "Fertig" : "Zeilen wählen",
                      systemImage: selecting ? "checkmark.circle.fill" : "checklist")
            }
        }
        Button {
            wrap.toggle()
        } label: {
            Label(wrap ? "Nicht umbrechen" : "Zeilen umbrechen",
                  systemImage: wrap ? "arrow.left.and.right.text.vertical" : "text.word.spacing")
        }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if selecting && !selected.isEmpty {
                    selectionBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: selected.isEmpty)
            .alert("Ausgewählte Änderungen verwerfen?", isPresented: Binding(
                get: { confirmDiscard != nil }, set: { if !$0 { confirmDiscard = nil } }
            )) {
                Button("Abbrechen", role: .cancel) {}
                Button("Verwerfen", role: .destructive) {
                    if let lines = confirmDiscard { apply(lines, .discard) }
                }
            } message: {
                Text("Die Änderungen im Arbeitsverzeichnis gehen verloren.")
            }
    }

    private var selectionBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Text("\(selected.count) Zeilen")
                    .font(.subheadline.monospacedDigit())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                if mode == .unstaged {
                    Button("Stagen", systemImage: "plus.circle.fill") { apply(selected, .stage) }
                        .buttonStyle(.glassProminent)
                    Button("Verwerfen", systemImage: "arrow.uturn.backward", role: .destructive) {
                        confirmDiscard = selected
                    }
                    .buttonStyle(.glass)
                } else if mode == .staged {
                    Button("Unstagen", systemImage: "minus.circle.fill") { apply(selected, .unstage) }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(.bottom, 8)
    }

    private func hunkHeader(_ hunk: DiffHunk) -> some View {
        HStack {
            Text(hunk.header)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if supportsPartial {
                Menu {
                    if selecting {
                        Button("Alle Zeilen des Hunks auswählen", systemImage: "checkmark.circle") {
                            selected.formUnion(PatchBuilder.changeLineIDs(in: hunk))
                        }
                    }
                    if mode == .unstaged {
                        Button("Hunk stagen", systemImage: "plus.circle") {
                            apply(PatchBuilder.changeLineIDs(in: hunk), .stage)
                        }
                        Button("Hunk verwerfen", systemImage: "arrow.uturn.backward", role: .destructive) {
                            confirmDiscard = PatchBuilder.changeLineIDs(in: hunk)
                        }
                    } else {
                        Button("Hunk unstagen", systemImage: "minus.circle") {
                            apply(PatchBuilder.changeLineIDs(in: hunk), .unstage)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func apply(_ lines: Set<Int>, _ direction: PatchDirection) {
        guard let model else { return }
        Task {
            if await model.applyPartial(diff, lines: lines, direction: direction) {
                dismiss()
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            StatusBadge(kind: diff.kind)
            Text(diff.displayPath)
                .font(.subheadline.monospaced())
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if diff.additions > 0 {
                Text("+\(diff.additions)").foregroundStyle(Theme.added)
            }
            if diff.deletions > 0 {
                Text("−\(diff.deletions)").foregroundStyle(Theme.deleted)
            }
        }
        .font(.subheadline.monospacedDigit().weight(.semibold))
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

private struct DiffLineRow: View {
    let line: DiffLine
    let wrap: Bool
    var isSelected = false
    var selectable = false

    private var background: Color {
        if isSelected { return Color.accentColor.opacity(0.28) }
        switch line.kind {
        case .addition: return Theme.added.opacity(0.16)
        case .deletion: return Theme.deleted.opacity(0.16)
        case .noNewline: return .gray.opacity(0.1)
        case .context: return .clear
        }
    }

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "−"
        default: " "
        }
    }

    private var markerColor: Color {
        switch line.kind {
        case .addition: Theme.added
        case .deletion: Theme.deleted
        default: .secondary
        }
    }

    private var oldNumber: String { line.oldLineNumber.map { String($0) } ?? "" }
    private var newNumber: String { line.newLineNumber.map { String($0) } ?? "" }
    private var displayContent: String { line.content.isEmpty ? " " : line.content }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if selectable {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
            }
            Text(oldNumber)
                .frame(width: 40, alignment: .trailing)
            Text(newNumber)
                .frame(width: 40, alignment: .trailing)
            Text(marker)
                .frame(width: 18)
                .foregroundStyle(markerColor)
            Text(displayContent)
                .foregroundStyle(line.kind == .noNewline ? Color.secondary : Color.primary)
                .italic(line.kind == .noNewline)
                .fixedSize(horizontal: !wrap, vertical: true)
                .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
                .padding(.trailing, 12)
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.vertical, 1)
        .background(background)
        .textSelection(.enabled)
    }
}
