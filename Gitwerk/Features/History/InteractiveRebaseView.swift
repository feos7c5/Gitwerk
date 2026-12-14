import SwiftUI

/// Interaktiver Rebase: Commits umsortieren, Nachrichten ändern, zusammenfassen oder entfernen.
struct InteractiveRebaseView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    let model: RepositoryModel
    let base: String
    @State var items: [RebaseTodoItem]

    @State private var editing: RebaseTodoItem?
    @State private var isRunning = false
    @State private var confirm = false

    private var summary: String {
        let counts = Dictionary(grouping: items, by: \.action).mapValues(\.count)
        return RebaseAction.allCases.compactMap { action in
            guard let count = counts[action], count > 0, action != .pick else { return nil }
            return "\(count)× \(action.label)"
        }.joined(separator: " · ")
    }

    private var hasChanges: Bool {
        items.contains { $0.action != .pick } || items.map(\.commit.id) != initialIDs
    }

    @State private var initialIDs: [String] = []

    var body: some View {
        NavigationStack {
            withDialogs(withToolbar(todoList))
        }
    }

    private var todoList: some View {
        List {
            Section {
                ForEach($items) { $item in
                    row($item)
                }
                .onMove { from, to in
                    items.move(fromOffsets: from, toOffset: to)
                }
            } header: {
                Text("Älteste oben · Ziehen zum Umsortieren")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !summary.isEmpty { Text(summary).bold() }
                    Text("Tippe auf das Symbol links, um zu wählen, was mit einem Commit passieren soll. Gibt es unterwegs einen Konflikt, pausiert Gitwerk und zeigt dir, was zu tun ist. Abbrechen ist jederzeit möglich.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
    }

    private var subtitle: String { "\(items.count) Commits auf \(model.head.displayName)" }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Interaktiver Rebase")
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ausführen", role: .confirm) { confirm = true }
                        .disabled(!hasChanges || isRunning)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isRunning {
                    ActivityCapsule(title: "Verlauf wird neu geschrieben …", transfer: nil)
                        .padding(.bottom, 8)
                }
            }
    }

    private func editorTitle(for item: RebaseTodoItem) -> String {
        item.action == .squash ? "Zusammengefasste Nachricht" : "Commit-Nachricht"
    }

    private func editorText(for item: RebaseTodoItem) -> String {
        item.action == .squash ? squashPreview(for: item) : item.message
    }

    private func updateMessage(of item: RebaseTodoItem, to newText: String) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].message = newText
        }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .alert("Verlauf neu schreiben?", isPresented: $confirm) {
                Button("Abbrechen", role: .cancel) {}
                Button("Rebase ausführen") { run() }
            } message: {
                Text("Die Commits erhalten neue IDs. Der vorherige Stand wird gesichert und kann im Verlauf rückgängig gemacht werden. Bereits gepushte Commits erfordern danach einen Force-Push.")
            }
            .sheet(item: $editing) { item in
                MessageEditor(title: editorTitle(for: item), text: editorText(for: item)) { newText in
                    updateMessage(of: item, to: newText)
                }
            }
            .onAppear {
                if initialIDs.isEmpty {
                    initialIDs = items.map(\.commit.id)
                }
            }
    }

    private func displayTitle(_ value: RebaseTodoItem) -> String {
        guard value.action == .reword || value.action == .squash else { return value.commit.summary }
        if let first = value.message.split(separator: "\n").first { return String(first) }
        return value.commit.summary
    }

    private func actions(for value: RebaseTodoItem) -> [RebaseAction] {
        value.commit.isMerge ? RebaseAction.forMerges : RebaseAction.allCases
    }

    @ViewBuilder
    private func row(_ item: Binding<RebaseTodoItem>) -> some View {
        let value = item.wrappedValue
        HStack(spacing: 12) {
            Menu {
                Picker("Aktion", selection: item.action) {
                    ForEach(actions(for: value)) { action in
                        Label(action.label, systemImage: action.symbol).tag(action)
                    }
                }
                Section {
                    Text(value.action.explanation)
                }
            } label: {
                actionIcon(value.action)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle(value))
                    .strikethrough(value.action == .drop)
                    .foregroundStyle(value.action == .drop ? Color.secondary : Color.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if value.commit.isMerge {
                        Label("Merge", systemImage: "arrow.triangle.merge")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.indigo)
                    }
                    Text(value.commit.shortID).monospaced()
                    Text("·")
                    Text(value.commit.authorName)
                    Text(value.action.label).foregroundStyle(color(for: value.action))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if value.action == .reword || value.action == .squash {
                Button {
                    editing = value
                } label: {
                    Image(systemName: "text.cursor")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
            }
        }
        .padding(.vertical, 2)
    }

    private func actionIcon(_ action: RebaseAction) -> some View {
        let tint = color(for: action)
        return Image(systemName: action.symbol)
            .font(.title3)
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .glassEffect(.regular.tint(tint.opacity(0.18)).interactive(), in: .circle)
    }

    private func color(for action: RebaseAction) -> Color {
        switch action {
        case .pick: .green
        case .reword: .blue
        case .squash: .purple
        case .fixup: .indigo
        case .drop: .red
        }
    }

    /// Vorschlag für die zusammengefasste Nachricht (vorheriger Commit + dieser).
    private func squashPreview(for item: RebaseTodoItem) -> String {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return item.message }
        let previous = items[..<index].last { $0.action != .drop }
        let previousMessage = previous.map { $0.action == .reword ? $0.message : $0.commit.message } ?? ""
        if item.message != item.commit.message.trimmingCharacters(in: .whitespacesAndNewlines) { return item.message }
        return previousMessage.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + item.message
    }

    private func run() {
        isRunning = true
        let todo = items
        Task {
            let ok = await model.interactiveRebase(base: base, todo: todo, identity: settings.identity)
            isRunning = false
            if ok { dismiss() }
        }
    }
}

/// Einfacher Editor für Commit-Nachrichten.
struct MessageEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @State var text: String
    var onSave: (String) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body.monospaced())
                .padding(.horizontal)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Übernehmen", role: .confirm) {
                            onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
