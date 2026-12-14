import SwiftUI

/// „Rückgängig für alles“: Zeitleiste aller Aktionen (Commits, Wechsel, Merges, Rebases, Resets).
/// Jeder frühere Stand lässt sich mit einem Tipp wiederherstellen.
struct ReflogView: View {
    let model: RepositoryModel
    @Environment(\.appSettings) private var settings
    @State private var entries: [ReflogEntry] = []
    @State private var isLoading = true
    @State private var pending: PendingJump?

    private struct PendingJump: Identifiable {
        let id = UUID()
        let sha: String
        let description: String
    }

    var body: some View {
        withDialogs(timelineList)
    }

    /// Letzter Eintrag, der rückgängig gemacht werden kann.
    private var undoableEntry: ReflogEntry? {
        guard let last = entries.first, !last.oldID.isEmpty, !last.oldID.allSatisfy({ $0 == "0" }) else { return nil }
        return last
    }

    private var timelineList: some View {
        List {
            if let last = undoableEntry {
                undoSection(last)
            }
            Section("Zeitleiste") {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if entries.isEmpty {
                    Text("Noch keine Aktionen aufgezeichnet.").foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    entryRow(entry)
                }
            }
        }
    }

    private func undoSection(_ last: ReflogEntry) -> some View {
        Section {
            Button {
                pending = PendingJump(sha: last.oldID, description: "vor „\(last.title)“")
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Letzte Aktion rückgängig").font(.headline)
                        Text(last.title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        } footer: {
            Text("Gitwerk merkt sich jede Aktion. Du kannst zu jedem früheren Stand zurückspringen – auch nach einem missglückten Merge, Rebase oder Reset. Offene Änderungen werden vorher automatisch gesichert.")
        }
    }

    private func entryRow(_ entry: ReflogEntry) -> some View {
        TimelineRow(entry: entry, isCurrent: entry.id == 0, isLast: entry.id == entries.count - 1)
            .swipeActions(edge: .trailing) {
                if entry.id != 0 {
                    Button("Hierhin", systemImage: "clock.arrow.circlepath") {
                        pending = PendingJump(sha: entry.newID, description: entry.title)
                    }
                    .tint(.accentColor)
                }
            }
            .contextMenu {
                if entry.id != 0 {
                    Button("Hierhin zurück", systemImage: "clock.arrow.circlepath") {
                        pending = PendingJump(sha: entry.newID, description: entry.title)
                    }
                }
                Button("SHA kopieren", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = entry.newID
                }
            }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .navigationTitle("Rückgängig-Verlauf")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .refreshable { await load() }
            .alert("Zu diesem Stand zurückkehren?", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { jump in
                Button("Abbrechen", role: .cancel) {}
                Button("Zurück zu: \(jump.description)") {
                    Task {
                        await model.travel(to: jump.sha, identity: settings.identity, description: jump.description)
                        await load()
                    }
                }
            } message: { _ in
                Text("Der aktuelle Branch zeigt danach auf diesen Stand. Der jetzige Stand bleibt in der Zeitleiste – du kannst jederzeit wieder vorspringen.")
            }
    }

    private func load() async {
        entries = await model.reflog()
        isLoading = false
    }
}

private struct TimelineRow: View {
    let entry: ReflogEntry
    let isCurrent: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Image(systemName: entry.systemImage)
                    .font(.title3)
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                    .frame(width: 28, height: 28)
                if !isLast {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .lineLimit(2)
                    if isCurrent {
                        Text("Jetzt")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundStyle(.white)
                            .background(Color.accentColor, in: .capsule)
                    }
                }
                HStack(spacing: 6) {
                    Text(entry.date, format: .relative(presentation: .named))
                    Text("·")
                    Text(String(entry.newID.prefix(7))).monospaced()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.bottom, 6)
        }
    }
}
