import Combine
import SwiftUI
import UniformTypeIdentifiers

struct RepositoryListView: View {
    @Environment(\.repositoryStore) private var store
    @State private var path = NavigationPath()
    @State private var showClone = false
    @State private var showCreate = false
    @State private var showOpenFolder = false
    @State private var pendingDelete: RepositorySummary?
    @State private var renaming: RepositorySummary?
    @State private var renameText = ""
    @State private var banner: Banner?
    @State private var showHelp = false
    @State private var showImporter = false
    @State private var showReceive = false
    @State private var sharing: RepositorySummary?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        withStoreObservers(
            NavigationStack(path: $path) {
                withBanner(withDialogs(withSheets(withToolbar(listContent))))
                    .coachMarks(.repositories(isEmpty: store.repositories.isEmpty))
            }
        )
    }

    private var listContent: some View {
        List {
            if let job = store.cloneJob {
                Section {
                    CloneProgressRow(job: job)
                }
            }
            Section {
                ForEach(store.repositories) { repo in
                    repositoryRow(repo)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if showsEmptyState {
                emptyState
            }
        }
    }

    private var showsEmptyState: Bool {
        store.repositories.isEmpty && store.cloneJob == nil && !store.isLoading
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Noch keine Projekte", systemImage: "square.stack.3d.up.slash")
        } description: {
            Text("Hol dir ein Projekt vom Server, leg ein neues an oder öffne einen Ordner, in dem deine Dateien schon liegen.")
        } actions: {
            Button("Vom Server klonen") { showClone = true }
                .buttonStyle(.glassProminent)
                .coachMarkTarget("clone")
            Button("Neues Projekt") { showCreate = true }
                .buttonStyle(.glass)
            Button("Vorhandenen Ordner öffnen") { showOpenFolder = true }
                .buttonStyle(.glass)
        }
    }

    private func repositoryRow(_ repo: RepositorySummary) -> some View {
        NavigationLink(value: repo.url) {
            RepositoryRow(summary: repo)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { pendingDelete = repo } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
        .contextMenu {
            repositoryMenu(repo)
        }
    }

    @ViewBuilder
    private func repositoryMenu(_ repo: RepositorySummary) -> some View {
        if supportsMultipleWindows {
            Button { openWindow(id: "repository", value: repo.url) } label: {
                Label("In neuem Fenster öffnen", systemImage: "macwindow.badge.plus")
            }
        }
        #if targetEnvironment(macCatalyst)
        Button { UIApplication.shared.open(repo.url) } label: {
            Label("Im Finder zeigen", systemImage: "folder")
        }
        #endif
        Button { sharing = repo } label: {
            Label("Offline teilen (AirDrop, in der Nähe) …", systemImage: "airplayaudio")
        }
        if !repo.isLinked {
            Button { startRename(repo) } label: { Label("Umbenennen", systemImage: "pencil") }
        }
        if let remote = repo.remoteURL {
            Button { UIPasteboard.general.string = remote } label: {
                Label("Remote-URL kopieren", systemImage: "doc.on.doc")
            }
        }
        Divider()
        Button(role: .destructive) { pendingDelete = repo } label: {
            Label("Löschen", systemImage: "trash")
        }
    }

    private var addMenu: some View {
        Menu {
            Button { showClone = true } label: {
                Label("Vom Server klonen …", systemImage: "arrow.down.circle")
            }
            Button { showCreate = true } label: {
                Label("Neues Projekt …", systemImage: "plus.square.on.square")
            }
            .keyboardShortcut("n", modifiers: .command)
            Button { showOpenFolder = true } label: {
                Label("Vorhandenen Ordner öffnen …", systemImage: "folder")
            }
            Divider()
            Button { showImporter = true } label: {
                Label("Repository-Datei importieren (.tar)", systemImage: "shippingbox")
            }
            Button { showReceive = true } label: {
                Label("Von Gerät in der Nähe empfangen", systemImage: "dot.radiowaves.left.and.right")
            }
        } label: {
            Label("Hinzufügen", systemImage: "plus")
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Projekte")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showHelp = true } label: {
                        Label("Hilfe", systemImage: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu
                }
            }
            .refreshable { await store.refresh() }
            .navigationDestination(for: URL.self) { url in
                RepositoryView(url: url)
            }
    }

    private static let archiveTypes: [UTType] = [UTType(filenameExtension: "tar") ?? .data]

    private func withSheets(_ content: some View) -> some View {
        content
            .sheet(isPresented: $showHelp) {
                NavigationStack { HelpView(showsCloseButton: true) }
            }
            .sheet(isPresented: $showReceive) {
                ReceiveNearbyView()
            }
            .sheet(item: $sharing) { repo in
                ShareRepositoryView(repositoryURL: repo.url)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.archiveTypes) { result in
                handleImport(result)
            }
            .sheet(isPresented: $showClone) {
                CloneRepositoryView { url in path = NavigationPath([url]) }
            }
            .sheet(isPresented: $showCreate) {
                NewRepositoryView { url in path = NavigationPath([url]) }
            }
            .openFolderFlow(isPresented: $showOpenFolder) { url in path = NavigationPath([url]) }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        Task {
            do {
                let message = try await store.importArchive(url)
                banner = Banner(message: message, isError: false)
            } catch {
                banner = Banner(message: error.localizedDescription, isError: true)
            }
        }
    }

    private var deleteDialogShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var renameAlertShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .confirmationDialog(pendingDelete?.isLinked == true ? "Projekt entfernen?" : "Projekt löschen?",
                                isPresented: deleteDialogShown,
                                titleVisibility: .visible, presenting: pendingDelete) { repo in
                Button(repo.isLinked ? "„\(repo.name)“ aus Gitwerk entfernen" : "„\(repo.name)“ endgültig löschen",
                       role: .destructive) {
                    delete(repo)
                }
            } message: { repo in
                Text(repo.isLinked
                     ? "Der Ordner und alle Dateien bleiben erhalten – Gitwerk zeigt das Projekt nur nicht mehr an."
                     : "Alle lokalen Dateien und nicht gepushten Commits gehen verloren.")
            }
            .alert("Umbenennen", isPresented: renameAlertShown) {
                TextField("Name", text: $renameText)
                Button("Abbrechen", role: .cancel) {}
                Button("Speichern") { commitRename() }
            }
    }

    private func delete(_ repo: RepositorySummary) {
        Task {
            do { try await store.delete(repo) } catch { banner = Banner(message: error.localizedDescription, isError: true) }
        }
    }

    private func commitRename() {
        guard let repo = renaming else { return }
        let newName = renameText
        Task {
            do { try await store.rename(repo, to: newName) } catch {
                banner = Banner(message: error.localizedDescription, isError: true)
            }
        }
    }

    private func withBanner(_ content: some View) -> some View {
        content
            .banner($banner)
            .onReceive(NotificationCenter.default.publisher(for: .gitwerkGlobalError)) { note in
                if let message = note.object as? String {
                    banner = Banner(message: message, isError: true)
                }
            }
    }

    private func withStoreObservers(_ content: some View) -> some View {
        content
            .onChange(of: store.requestClone) { _, requested in
                if requested { store.requestClone = false; showClone = true }
            }
            .onChange(of: store.requestCreate) { _, requested in
                if requested { store.requestCreate = false; showCreate = true }
            }
            .onChange(of: store.notice) { _, notice in
                if let notice {
                    banner = notice
                    store.notice = nil
                }
            }
            .onChange(of: store.pendingOpen) { _, target in
                if let target {
                    path = NavigationPath([target])
                    store.pendingOpen = nil
                }
            }
            .onChange(of: path) { _, newValue in
                if newValue.isEmpty { Task { await store.refresh() } }
            }
    }

    private func startRename(_ repo: RepositorySummary) {
        renameText = repo.name
        renaming = repo
    }
}

struct RepositoryRow: View {
    let summary: RepositorySummary
    @Environment(\.appSettings) private var settings

    var body: some View {
        HStack(spacing: 14) {
            icon

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.name)
                    .font(.headline)
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(summary.head.displayName)
                    AheadBehindView(ahead: summary.head.ahead, behind: summary.head.behind)
                }
                .font(.subheadline)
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
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if summary.changeCount > 0 {
                Text("\(summary.changeCount)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.modified)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.tint(Theme.modified.opacity(0.18)), in: .capsule)
                    .accessibilityLabel("\(summary.changeCount) Änderungen")
            }
        }
        .padding(.vertical, 4)
    }
}

extension RepositoryRow {
    @ViewBuilder
    fileprivate var icon: some View {
        if settings.projectColors {
            ProjectMonogram(name: summary.name, size: 44)
        } else {
            Image(systemName: "externaldrive.connected.to.line.below.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.15)), in: .rect(cornerRadius: 12))
        }
    }
}

struct CloneProgressRow: View {
    let job: CloneJob

    private var progressText: String {
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(job.stats.receivedBytes), countStyle: .file)
        return "\(job.stats.receivedObjects) von \(job.stats.totalObjects) Objekten · \(bytes)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Klone „\(job.name)“", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Abbrechen", role: .cancel) { job.token.cancel() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            ProgressView(value: job.stats.fraction)
            Text(progressText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
