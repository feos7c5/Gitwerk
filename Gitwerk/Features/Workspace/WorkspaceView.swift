import SwiftUI
import UniformTypeIdentifiers

/// Was in der Seitenleiste ausgewählt ist.
enum SidebarItem: Hashable {
    case overview
    case repository(URL)
    case search
    case settings
    case help
}

/// iPad und Mac: links alle Projekte, rechts das geöffnete Projekt.
/// Suche, Einstellungen und Hilfe sind normale Einträge der Seitenleiste, „+“ sitzt in der Leiste oben.
struct WorkspaceView: View {
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    @State private var selection: SidebarItem?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showClone = false
    @State private var showCreate = false
    @State private var showOpenFolder = false
    @State private var showImporter = false
    @State private var showReceive = false
    @State private var sharing: RepositorySummary?
    @State private var pendingDelete: RepositorySummary?
    @State private var renaming: RepositorySummary?
    @State private var renameText = ""
    @State private var banner: Banner?

    var body: some View {
        withObservers(withDialogs(withSheets(splitView)))
            .banner($banner)
            .background { searchShortcut }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: Seitenleiste

    private var sidebar: some View {
        List(selection: $selection) {
            if let job = store.cloneJob {
                Section {
                    CloneProgressRow(job: job)
                }
            }
            Section {
                Label("Übersicht", systemImage: "checklist").tag(SidebarItem.overview)
            }
            Section("Projekte") {
                if store.repositories.isEmpty && store.cloneJob == nil && !store.isLoading {
                    Text("Über „+“ holst du ein Projekt vom Server, legst ein neues an oder öffnest einen Ordner.")
                        .font(.note)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.repositories) { repo in
                    SidebarRepositoryRow(summary: repo, showsProjectColor: settings.projectColors)
                        .tag(SidebarItem.repository(repo.url))
                        .contextMenu { repositoryMenu(repo) }
                }
            }
            Section("Gitwerk") {
                Label("Suchen", systemImage: "magnifyingglass").tag(SidebarItem.search)
                Label("Einstellungen", systemImage: "gearshape").tag(SidebarItem.settings)
                Label("Hilfe", systemImage: "questionmark.circle").tag(SidebarItem.help)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Gitwerk")
        .refreshable { await store.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    addMenuItems
                } label: {
                    Label("Projekt hinzufügen", systemImage: "plus")
                }
            }
        }
    }

    @ViewBuilder
    private var addMenuItems: some View {
        Button { showClone = true } label: {
            Label("Vom Server klonen", systemImage: "arrow.down.circle")
        }
        Button { showCreate = true } label: {
            Label("Neues Projekt", systemImage: "plus.square.on.square")
        }
        .keyboardShortcut("n", modifiers: .command)
        Button { showOpenFolder = true } label: {
            Label("Ordner öffnen", systemImage: "folder")
        }
        .keyboardShortcut("o", modifiers: .command)
        Divider()
        Button { showImporter = true } label: {
            Label("Archiv importieren", systemImage: "shippingbox")
        }
        Button { showReceive = true } label: {
            Label("Aus der Nähe empfangen", systemImage: "dot.radiowaves.left.and.right")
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
            Label("Offline teilen", systemImage: "airplayaudio")
        }
        if !repo.isLinked {
            Button {
                renameText = repo.name
                renaming = repo
            } label: {
                Label("Umbenennen", systemImage: "pencil")
            }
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

    // MARK: Inhalt rechts

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .repository(let url):
            RepositoryView(url: url)
                .id(url)
        case .search:
            SearchView()
        case .settings:
            SettingsView()
        case .help:
            NavigationStack {
                HelpView()
            }
        case .overview where !store.repositories.isEmpty:
            OverviewView(onOpen: openSection, onAdd: { showClone = true })
        case .overview, nil:
            WorkspaceWelcome(onClone: { showClone = true },
                             onCreate: { showCreate = true },
                             onOpenFolder: { showOpenFolder = true })
        }
    }

    // MARK: Blätter, Dialoge, Beobachter

    private static let archiveTypes: [UTType] = [UTType(filenameExtension: "tar") ?? .data]

    private func withSheets(_ content: some View) -> some View {
        content
            .sheet(isPresented: $showClone) {
                CloneRepositoryView { url in open(url) }
            }
            .sheet(isPresented: $showCreate) {
                NewRepositoryView { url in open(url) }
            }
            .openFolderFlow(isPresented: $showOpenFolder) { url in open(url) }
            .sheet(isPresented: $showReceive) {
                ReceiveNearbyView()
            }
            .sheet(item: $sharing) { repo in
                ShareRepositoryView(repositoryURL: repo.url)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.archiveTypes) { result in
                handleImport(result)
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
            .alert(pendingDelete?.isLinked == true ? "Projekt entfernen?" : "Projekt löschen?",
                   isPresented: deleteDialogShown, presenting: pendingDelete) { repo in
                Button("Abbrechen", role: .cancel) {}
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

    private func withObservers(_ content: some View) -> some View {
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
                    open(target)
                    store.pendingOpen = nil
                }
            }
            .onChange(of: selection) { _, newValue in
                if case .repository(let url)? = newValue {
                    // Wird das Fenster schmal, bleibt dasselbe Projekt offen.
                    store.openRepository = url
                } else {
                    store.openRepository = nil
                }
                // Zähler in der Seitenleiste aktualisieren
                Task { await store.refresh() }
            }
            .onChange(of: store.repositories.map(\.url)) { _, _ in
                showStartPage()
            }
            .onAppear(perform: showStartPage)
            .onReceive(NotificationCenter.default.publisher(for: .gitwerkGlobalError)) { note in
                if let message = note.object as? String {
                    banner = Banner(message: message, isError: true)
                }
            }
    }

    /// Unsichtbarer Knopf für ⇧⌘F (Suche in allen Projekten).
    private var searchShortcut: some View {
        Button("Suchen") { selection = .search }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Aktionen

    /// Öffnet ein Projekt – auch eines, das gerade erst geklont wurde und noch nicht in der Liste steht.
    private func open(_ url: URL) {
        let match = store.repositories.first { $0.url.lastPathComponent == url.lastPathComponent }
        selection = .repository(match?.url ?? url)
        Task { await store.refresh() }
    }

    private func openSection(_ url: URL, section: RepositorySection?) {
        store.pendingSection = section.map { RepositoryStore.SectionRequest(url: url, section: $0) }
        selection = .repository(url)
    }

    /// Start mit der Übersicht. War vorher (schmales Fenster) ein Projekt offen, bleibt es offen.
    private func showStartPage() {
        guard selection == nil else { return }
        selection = store.openRepository.map { .repository($0) } ?? .overview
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

    private func delete(_ repo: RepositorySummary) {
        if selection == .repository(repo.url) { selection = nil }
        Task {
            do { try await store.delete(repo) } catch {
                banner = Banner(message: error.localizedDescription, isError: true)
            }
        }
    }

    private func commitRename() {
        guard let repo = renaming else { return }
        let newName = renameText
        if selection == .repository(repo.url) { selection = nil }
        Task {
            do { try await store.rename(repo, to: newName) } catch {
                banner = Banner(message: error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Zeile in der Seitenleiste

struct SidebarRepositoryRow: View {
    let summary: RepositorySummary
    let showsProjectColor: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .lineLimit(1)
                branchLine
                if summary.isLinked, let place = summary.place {
                    LinkedPlaceLabel(place: place)
                }
            }
            Spacer(minLength: 0)
            if summary.changeCount > 0 {
                Text("\(summary.changeCount)")
                    .font(.badge.monospacedDigit())
                    .foregroundStyle(Theme.modified)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.modified.opacity(0.15), in: .capsule)
                    .accessibilityLabel("\(summary.changeCount) Änderungen")
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if showsProjectColor {
            ProjectMonogram(name: summary.name, size: 30)
        } else {
            Image(systemName: "externaldrive.connected.to.line.below")
                .foregroundStyle(.tint)
                .frame(width: 30)
        }
    }

    private var branchLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
            Text(summary.head.displayName)
                .lineLimit(1)
            if summary.head.ahead > 0 {
                Text("↑\(summary.head.ahead)")
            }
            if summary.head.behind > 0 {
                Text("↓\(summary.head.behind)")
            }
        }
        .font(.rowDetail.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

// MARK: - Willkommen, solange es keine Projekte gibt

private struct WorkspaceWelcome: View {
    let onClone: () -> Void
    let onCreate: () -> Void
    let onOpenFolder: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Willkommen bei Gitwerk", systemImage: "square.stack.3d.up")
        } description: {
            Text("Hol dir ein Projekt vom Server, leg ein neues an oder öffne einen Ordner, in dem deine Dateien schon liegen.")
        } actions: {
            HStack(spacing: 12) {
                Button("Vom Server klonen", systemImage: "arrow.down.circle", action: onClone)
                Button("Neues Projekt", systemImage: "plus", action: onCreate)
                Button("Ordner öffnen", systemImage: "folder", action: onOpenFolder)
            }
            .buttonStyle(.bordered)
        }
        .background(Theme.canvas)
    }
}
