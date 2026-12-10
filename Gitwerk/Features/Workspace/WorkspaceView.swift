import SwiftUI
import UniformTypeIdentifiers

/// Was in der Seitenleiste ausgewählt ist.
enum SidebarItem: Hashable {
    case repository(URL)
    case search
    case settings
    case help
}

/// iPad und Mac: links alle Projekte, rechts das geöffnete Projekt.
/// Einstellungen, Suche und Hilfe sitzen unten in der Seitenleiste – immer erreichbar, nie im Weg.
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
    @State private var didRestore = false
    /// Zuletzt geöffnetes Projekt – wird beim nächsten Start wieder geöffnet.
    @AppStorage("lastRepositoryName") private var lastRepositoryName = ""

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
                ForEach(store.repositories) { repo in
                    SidebarRepositoryRow(summary: repo, showsProjectColor: settings.projectColors)
                        .tag(SidebarItem.repository(repo.url))
                        .contextMenu { repositoryMenu(repo) }
                }
            } header: {
                if !store.repositories.isEmpty {
                    Text("Projekte")
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .navigationTitle("Gitwerk")
        .refreshable { await store.refresh() }
        .overlay {
            if store.repositories.isEmpty && store.cloneJob == nil && !store.isLoading {
                ContentUnavailableView("Noch keine Projekte", systemImage: "square.stack.3d.up.slash",
                                       description: Text("Hol dir oben ein Projekt vom Server oder leg ein neues an."))
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { sidebarHeader }
        .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
        .coachMarks(.sidebar)
    }

    private var sidebarHeader: some View {
        Menu {
            addMenuItems
        } label: {
            Label("Projekt hinzufügen", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .glassEffect(.regular.tint(Color.accentColor).interactive(), in: .capsule)
        .coachMarkTarget("sidebarAdd")
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var addMenuItems: some View {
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
        .keyboardShortcut("o", modifiers: .command)
        Divider()
        Button { showImporter = true } label: {
            Label("Projekt-Datei importieren (.tar)", systemImage: "shippingbox")
        }
        Button { showReceive = true } label: {
            Label("Von Gerät in der Nähe empfangen", systemImage: "dot.radiowaves.left.and.right")
        }
    }

    private var sidebarFooter: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                footerButton(.settings, symbol: "gearshape", title: "Einstellungen", showsTitle: true)
                    .coachMarkTarget("sidebarSettings")
                Spacer(minLength: 0)
                footerButton(.search, symbol: "magnifyingglass", title: "Suchen")
                footerButton(.help, symbol: "questionmark", title: "Hilfe")
                    .coachMarkTarget("sidebarHelp")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func footerButton(_ item: SidebarItem, symbol: String, title: String, showsTitle: Bool = false) -> some View {
        let isSelected = selection == item
        let glass: Glass = isSelected ? .regular.tint(Color.accentColor).interactive() : .regular.interactive()
        return Button {
            selection = item
        } label: {
            footerLabel(symbol: symbol, title: title, showsTitle: showsTitle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .glassEffect(glass, in: .capsule)
        .accessibilityLabel(title)
        .help(title)
    }

    @ViewBuilder
    private func footerLabel(symbol: String, title: String, showsTitle: Bool) -> some View {
        if showsTitle {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .contentShape(.capsule)
        } else {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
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
            NavigationStack {
                RepositoryView(url: url)
            }
            .id(url)
        case .search:
            SearchView()
        case .settings:
            SettingsView()
        case .help:
            NavigationStack {
                HelpView()
            }
        case nil:
            WorkspaceOverview(repositories: store.repositories,
                              showsProjectColor: settings.projectColors,
                              onOpen: { selection = .repository($0) },
                              onClone: { showClone = true },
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
                    lastRepositoryName = url.lastPathComponent
                }
                // Zähler in der Seitenleiste aktualisieren
                Task { await store.refresh() }
            }
            .onChange(of: store.repositories.map(\.url)) { _, _ in
                restoreLastRepository()
            }
            .onAppear(perform: restoreLastRepository)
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

    private func restoreLastRepository() {
        guard !didRestore, selection == nil, !lastRepositoryName.isEmpty else { return }
        guard let match = store.repositories.first(where: { $0.url.lastPathComponent == lastRepositoryName }) else { return }
        didRestore = true
        selection = .repository(match.url)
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
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                branchLine
                if summary.isLinked, let place = summary.place {
                    LinkedPlaceLabel(place: place)
                }
            }
            Spacer(minLength: 0)
            if summary.changeCount > 0 {
                Text("\(summary.changeCount)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.modified)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.modified.opacity(0.15), in: .capsule)
                    .accessibilityLabel("\(summary.changeCount) Änderungen")
            }
        }
        .padding(.vertical, 2)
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
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

// MARK: - Übersicht, wenn kein Projekt gewählt ist

struct WorkspaceOverview: View {
    let repositories: [RepositorySummary]
    let showsProjectColor: Bool
    let onOpen: (URL) -> Void
    let onClone: () -> Void
    let onCreate: () -> Void
    let onOpenFolder: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if !repositories.isEmpty {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        ForEach(repositories) { repo in
                            card(repo)
                        }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .navigationTitle("Übersicht")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(repositories.isEmpty ? "Willkommen bei Gitwerk" : "Woran arbeitest du heute?")
                .font(.largeTitle.weight(.bold))
            Text(repositories.isEmpty
                 ? "Hol dir ein Projekt vom Server (z. B. von GitHub), leg ein neues an oder öffne einen Ordner, in dem deine Dateien schon liegen."
                 : "Wähle ein Projekt – links in der Seitenleiste oder hier.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(action: onClone) {
                    Label("Vom Server klonen", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.glassProminent)
                Button(action: onCreate) {
                    Label("Neues Projekt", systemImage: "plus")
                }
                .buttonStyle(.glass)
                Button(action: onOpenFolder) {
                    Label("Ordner öffnen", systemImage: "folder")
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
    }

    private func card(_ repo: RepositorySummary) -> some View {
        Button {
            onOpen(repo.url)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if showsProjectColor {
                        ProjectMonogram(name: repo.name, size: 40)
                    } else {
                        Image(systemName: "externaldrive.connected.to.line.below")
                            .font(.title2)
                            .foregroundStyle(.tint)
                            .frame(width: 40, height: 40)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(repo.name)
                            .font(.headline)
                            .lineLimit(1)
                        Label(repo.head.displayName, systemImage: "arrow.triangle.branch")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                cardFooter(repo)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
    }

    private func cardFooter(_ repo: RepositorySummary) -> some View {
        HStack(spacing: 10) {
            if repo.changeCount > 0 {
                Label("\(repo.changeCount) geändert", systemImage: "pencil")
                    .foregroundStyle(Theme.modified)
            } else {
                Label("Alles gespeichert", systemImage: "checkmark")
                    .foregroundStyle(Theme.added)
            }
            Spacer(minLength: 0)
            AheadBehindView(ahead: repo.head.ahead, behind: repo.head.behind)
        }
        .font(.caption.weight(.medium))
    }
}
