import SwiftUI

/// Automatische Sicherungen der nicht committeten Arbeit.
struct SnapshotsView: View {
    let model: RepositoryModel
    @State private var snapshots: [SnapshotInfo] = []
    @State private var isLoading = true

    var body: some View {
        List {
            if !snapshots.isEmpty {
                Section {
                    ForEach(snapshots) { snapshot in
                        NavigationLink(value: RepositoryRoute.snapshot(snapshot)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snapshot.reason)
                                Text(snapshot.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.rowDetail).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("Löschen", systemImage: "trash", role: .destructive) { delete(snapshot) }
                        }
                    }
                } footer: {
                    Text("Sicherungen liegen nur auf diesem Gerät. Die letzten 40 bleiben erhalten.")
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if snapshots.isEmpty {
                ContentUnavailableView("Noch keine Sicherungen", systemImage: "clock.badge.checkmark",
                                       description: Text("Gitwerk sichert offene Änderungen vor jedem riskanten Schritt und beim Verlassen der App."))
            }
        }
        .navigationTitle("Sicherungen")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        snapshots = await model.snapshots()
        isLoading = false
    }

    private func delete(_ snapshot: SnapshotInfo) {
        withAnimation { snapshots.removeAll { $0.id == snapshot.id } }
        Task { await model.deleteSnapshot(snapshot) }
    }
}

/// Inhalt einer Sicherung. Einzelne Dateien oder alles zurückholen.
struct SnapshotDetailView: View {
    let model: RepositoryModel
    let snapshot: SnapshotInfo
    @State private var files: [FileDiff] = []
    @State private var isLoading = true
    @State private var confirmAll = false

    /// Eine damals gelöschte Datei lässt sich nicht zurückholen.
    private var restorable: [String] { files.filter { $0.kind != .deleted }.map(\.newPath) }

    var body: some View {
        List {
            if !files.isEmpty {
                Section {
                    ForEach(files) { file in
                        DiffFileLink(file: file)
                            .swipeActions {
                                if file.kind != .deleted {
                                    Button("Zurückholen", systemImage: "arrow.uturn.backward") { restore([file.newPath]) }.tint(.green)
                                }
                            }
                            .contextMenu {
                                if file.kind != .deleted {
                                    Button("Zurückholen", systemImage: "arrow.uturn.backward") { restore([file.newPath]) }
                                }
                            }
                    }
                } header: {
                    Text(snapshot.date.formatted(date: .abbreviated, time: .shortened))
                } footer: {
                    Text("Nach links wischen holt eine einzelne Datei zurück.")
                }
                Section {
                    Button("Alle zurückholen", systemImage: "arrow.uturn.backward") { confirmAll = true }
                        .disabled(restorable.isEmpty || model.isBusy)
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if files.isEmpty {
                ContentUnavailableView("Keine Dateien", systemImage: "doc")
            }
        }
        .navigationTitle(snapshot.reason)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Alle Dateien zurückholen?", isPresented: $confirmAll) {
            Button("Abbrechen", role: .cancel) {}
            Button("Zurückholen") { restore(restorable) }
        } message: {
            Text("Der jetzige Stand der Dateien wird vorher selbst gesichert.")
        }
        .task {
            files = await model.diff(forCommit: snapshot.sha)
            isLoading = false
        }
    }

    private func restore(_ paths: [String]) {
        Task { await model.restore(snapshot, paths: paths) }
    }
}
