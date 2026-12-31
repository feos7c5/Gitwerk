import SwiftUI

struct RepositoryListView: View {
    @Environment(\.repositoryStore) private var store
    @State private var actions = ProjectActions()
    @State private var showHelp = false

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Projekte")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Hilfe", systemImage: "questionmark.circle") { showHelp = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Hinzufügen", systemImage: "plus") { AddProjectMenu(actions: actions) }
                    }
                }
                .refreshable { await store.refresh() }
                .sheet(isPresented: $showHelp) { HelpSheet(isLarge: true) { HelpView() } }
                .projectActions(actions) { store.openRepository = $0 }
        }
    }

    private var list: some View {
        List {
            if let job = store.cloneJob {
                Section { CloneProgressRow(job: job) }
            }
            Section {
                ForEach(store.repositories) { row($0) }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if store.repositories.isEmpty, store.cloneJob == nil, !store.isLoading {
                ContentUnavailableView("Noch keine Projekte", systemImage: "square.stack.3d.up.slash", description: Text("Mit „+“ hinzufügen."))
            }
        }
    }

    /// Der Löschen-Knopf ist nicht `destructive`: Sonst nimmt die Liste die Zeile schon vor der Rückfrage heraus.
    private func row(_ repository: RepositorySummary) -> some View {
        Button {
            store.openRepository = repository.url
        } label: {
            HStack {
                RepositoryRow(summary: repository)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Löschen", systemImage: "trash") { actions.pendingDelete = repository }.tint(.red)
        }
        .contextMenu { ProjectMenu(actions: actions, repository: repository) }
    }
}

struct RepositoryRow: View {
    let summary: RepositorySummary
    @Environment(\.appSettings) private var settings

    var body: some View {
        HStack(spacing: 12) {
            icon

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(summary.head.displayName)
                        .lineLimit(1)
                    AheadBehindView(ahead: summary.head.ahead, behind: summary.head.behind)
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if let remote = summary.remoteURL {
                        let target = SyncTargetInfo(remoteURL: remote)
                        Label(target.title, systemImage: target.symbol)
                            .lineLimit(1)
                    } else {
                        Label("Nur auf diesem Gerät", systemImage: "iphone")
                    }
                    if summary.isLinked, let place = summary.place {
                        LinkedPlaceLabel(place: place)
                    }
                }
                .font(.rowMeta)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            ChangeCountBadge(count: summary.changeCount)
        }
    }
}

extension RepositoryRow {
    @ViewBuilder
    private var icon: some View {
        if settings.projectColors {
            ProjectMonogram(name: summary.name, size: 40)
        } else {
            Image(systemName: "externaldrive.connected.to.line.below.fill")
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accent.opacity(0.15), in: .rect(cornerRadius: 10))
        }
    }
}

/// Zahl der offenen Änderungen; bei null nichts.
struct ChangeCountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.badge.monospacedDigit())
                .foregroundStyle(Theme.modified)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Theme.modified.opacity(0.15), in: .capsule)
                .accessibilityLabel("\(count) Änderungen")
        }
    }
}

struct CloneProgressRow: View {
    let job: CloneJob

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Klone „\(job.name)“", systemImage: "arrow.down.circle")
                    .lineLimit(1)
                Spacer()
                Button("Abbrechen", role: .cancel) { job.token.cancel() }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
            ProgressView(value: job.stats.fraction)
            Text(job.stats.summary)
                .font(.rowDetail.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
