import SwiftUI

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
    @State private var selection: SidebarItem?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var actions = ProjectActions()

    var body: some View {
        withObservers(splitView)
            .projectActions(actions, onOpen: open) { if selection == .repository($0) { selection = nil } }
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
                    Text("Noch keine Projekte")
                        .font(.note)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.repositories) { repo in
                    SidebarRepositoryRow(summary: repo, showsProjectColor: settings.projectColors)
                        .tag(SidebarItem.repository(repo.url))
                        .contextMenu { ProjectMenu(actions: actions, repository: repo) }
                }
            }
            Section("Kodri") {
                Label("Suchen", systemImage: "magnifyingglass").tag(SidebarItem.search)
                Label("Einstellungen", systemImage: "gearshape").tag(SidebarItem.settings)
                Label("Hilfe", systemImage: "questionmark.circle").tag(SidebarItem.help)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Kodri")
        .refreshable { await store.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Projekt hinzufügen", systemImage: "plus") { AddProjectMenu(actions: actions) }
            }
        }
    }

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
            OverviewView(onOpen: openSection, onAdd: { actions.showClone = true })
        case .overview, nil:
            WorkspaceWelcome(onClone: { actions.showClone = true },
                             onCreate: { actions.showCreate = true },
                             onOpenFolder: { actions.showOpenFolder = true })
        }
    }

    private func withObservers(_ content: some View) -> some View {
        content
            .onChange(of: store.pendingOpen) { _, target in
                if let target {
                    open(target)
                    store.pendingOpen = nil
                }
            }
            .onChange(of: selection) { _, newValue in
                store.openRepository = if case .repository(let url)? = newValue { url } else { nil }
                Task { await store.refresh() }
            }
            .onChange(of: store.repositories.map(\.url)) { _, _ in
                showStartPage()
            }
            .onAppear(perform: showStartPage)
    }

    /// Unsichtbarer Knopf für ⇧⌘F (Suche in allen Projekten).
    private var searchShortcut: some View {
        Button("Suchen") { selection = .search }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Öffnet ein Projekt – auch eines, das gerade erst geklont wurde und noch nicht in der Liste steht.
    private func open(_ url: URL) {
        let match = store.repositories.first { $0.url.standardizedFileURL == url.standardizedFileURL }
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
}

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
            ChangeCountBadge(count: summary.changeCount)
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

private struct WorkspaceWelcome: View {
    let onClone: () -> Void
    let onCreate: () -> Void
    let onOpenFolder: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Willkommen bei Kodri", systemImage: "square.stack.3d.up")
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
