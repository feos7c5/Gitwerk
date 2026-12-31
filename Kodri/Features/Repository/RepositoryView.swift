import SwiftUI

enum RepositorySection: String, CaseIterable, Identifiable, Hashable {
    case files, changes, history, branches, team
    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: String(localized: "Dateien")
        case .changes: String(localized: "Änderungen")
        case .history: String(localized: "Verlauf")
        case .branches: "Branches"
        case .team: "Team"
        }
    }

    var helpTopic: HelpTopic {
        switch self {
        case .files: .repository
        case .changes: .stage
        case .history: .commit
        case .branches: .branch
        case .team: .pullRequest
        }
    }

    var systemImage: String {
        switch self {
        case .files: "folder"
        case .changes: "plusminus.circle"
        case .history: "clock.arrow.circlepath"
        case .branches: "arrow.triangle.branch"
        case .team: "person.2"
        }
    }
}

/// Navigationsziele innerhalb eines Repositories.
enum RepositoryRoute: Hashable {
    case folder(String)
    case file(String)
    case commit(CommitInfo)
    case fileDiff(FileDiff, title: String)
    case blame(String)
    case fileHistory(String)
    case conflict(String)
    case fileAtCommit(path: String, commit: CommitInfo)
    case pullRequest(ForgePullRequest)
    case issue(ForgeIssue)
    case reflog
    case timeTravel(String)
    case webPreview(String)
    case sideBySide(String)
    case review(ForgePullRequest, focus: String?)
    case incoming
    case snapshots
    case snapshot(SnapshotInfo)
    case cleanup
    case buildFiles
}

/// Zeigt das Ziel einer `RepositoryRoute` an (für Navigation in Stack und Sheets).
struct RepositoryRouteView: View {
    let model: RepositoryModel
    let route: RepositoryRoute

    var body: some View {
        destination
            .toolbar(hidesTabBar ? .hidden : .automatic, for: .tabBar)
    }

    /// Code braucht den ganzen Platz: Auf dem iPhone verschwindet die Tab-Leiste, sie läge sonst über den Zeilen.
    private var hidesTabBar: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        switch route {
        case .file, .fileDiff, .blame, .conflict, .fileAtCommit, .timeTravel, .sideBySide, .webPreview, .review: return true
        case .folder, .commit, .fileHistory, .pullRequest, .issue, .reflog, .incoming, .snapshots, .snapshot, .cleanup, .buildFiles: return false
        }
    }

    @ViewBuilder
    private var destination: some View {
        switch route {
        case .folder(let path):
            FileBrowserView(model: model, relativePath: path)
        case .file(let path):
            FileEditorView(model: model, relativePath: path)
        case .commit(let commit):
            CommitDetailView(model: model, commit: commit)
        case .fileDiff(let diff, let title):
            DiffView(diff: diff, title: title)
        case .blame(let path):
            BlameView(model: model, path: path)
        case .fileHistory(let path):
            FileHistoryView(model: model, path: path)
        case .conflict(let path):
            ConflictsView(model: model, focusPath: path)
        case .fileAtCommit(let path, let commit):
            FileAtCommitView(model: model, path: path, commit: commit)
        case .pullRequest(let pull):
            PullRequestDetailView(model: model, pull: pull)
        case .issue(let issue):
            IssueDetailView(model: model, issue: issue)
        case .reflog:
            ReflogView(model: model)
        case .timeTravel(let path):
            TimeTravelView(model: model, path: path)
        case .webPreview(let path):
            WebPreviewView(model: model, path: path)
        case .sideBySide(let path):
            SideBySideEditorView(model: model, relativePath: path)
        case .review(let pull, let focus):
            if let client = model.team.client {
                PullRequestReviewView(client: client, pull: pull, focus: focus)
            }
        case .incoming:
            IncomingView(model: model)
        case .snapshots:
            SnapshotsView(model: model)
        case .snapshot(let snapshot):
            SnapshotDetailView(model: model, snapshot: snapshot)
        case .cleanup:
            CleanupView(model: model)
        case .buildFiles:
            if let client = model.team.client { BuildFilesView(client: client) }
        }
    }
}

struct RepositoryView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.repositoryStore) private var store
    @State private var model: RepositoryModel
    @State private var section: RepositorySection = .files
    @State private var showRemotes = false
    @State private var showTargets = false
    @State private var showCommit = false
    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var confirmForcePush = false
    @State private var helpTopic: HelpTopic?
    @State private var showShare = false
    @State private var showRelease = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var showConnect = false
    @State private var connectHost = ""
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    /// Zurück zur Projektliste (iPhone). Auf iPad und Mac wählt man in der Seitenleiste.
    var onClose: (() -> Void)? = nil

    init(url: URL, onClose: (() -> Void)? = nil) {
        _model = State(initialValue: RepositoryModel(url: url))
        self.onClose = onClose
    }

    var body: some View {
        withLifecycle(withDialogs(withSheets(tabs)))
            .focusedSceneValue(\.repositoryModel, model)
            .kodriStyle()
    }

    /// Die Bereiche als echte Tab-Leiste von iOS – sieht aus und verhält sich wie die Leiste der Projektliste.
    /// Jeder Bereich hat seinen eigenen Navigationsstapel.
    private var tabs: some View {
        TabView(selection: $section) {
            ForEach(RepositorySection.allCases) { item in
                Tab(item.title, systemImage: item.systemImage, value: item) {
                    NavigationStack {
                        withChrome(sectionContent(item))
                    }
                }
                .badge(badge(for: item))
            }
        }
        #if !targetEnvironment(macCatalyst)
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .background { shortcutButtons }
    }

    @ViewBuilder
    private func sectionContent(_ section: RepositorySection) -> some View {
        switch section {
        case .files:
            FileBrowserView(model: model, relativePath: "")
        case .changes:
            ChangesView(model: model, showCommit: $showCommit)
        case .history:
            HistoryView(model: model)
        case .branches:
            BranchesView(model: model)
        case .team:
            TeamView(model: model)
        }
    }

    /// Abbrechen-Aktion für die Aktivitätsanzeige (nur bei Netzwerkoperationen).
    private func cancelAction(for activity: String) -> (() -> Void)? {
        let cancellable = model.transfer != nil || ["Fetch", "Pull", "Push", "Force-Push"].contains(activity)
        guard cancellable else { return nil }
        let model = self.model
        return { model.cancelRemoteOperation() }
    }

    private func badge(for item: RepositorySection) -> Int {
        item == .changes ? model.status.count : 0
    }

    /// Fortschritt laufender Vorgänge – schwebt direkt über der Tab-Leiste.
    @ViewBuilder
    private var activityBar: some View {
        if let activity = model.activity {
            ActivityCapsule(title: activity, transfer: model.transfer, onCancel: cancelAction(for: activity))
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Tastaturkürzel ⌘1 … ⌘5 für die Bereiche
    private var shortcutButtons: some View {
        ForEach(Array(RepositorySection.allCases.enumerated()), id: \.element) { item in
            shortcutButton(item.element, number: item.offset + 1)
        }
    }

    private func shortcutButton(_ item: RepositorySection, number: Int) -> some View {
        let key = KeyEquivalent(Character("\(number)"))
        return Button(item.title) { section = item }
            .keyboardShortcut(key, modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func withChrome(_ content: some View) -> some View {
        content
            .navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom, spacing: 0) { activityBar }
            .animation(.spring(duration: 0.3), value: model.activity)
            .navigationDestination(for: RepositoryRoute.self) { route in
                RepositoryRouteView(model: model, route: route)
            }
    }

    private var accountRequestBinding: Binding<Bool> {
        Binding(get: { model.accountRequest != nil }, set: { if !$0 { model.accountRequest = nil } })
    }

    private func accountRequestMessage(_ request: RepositoryModel.AccountRequest) -> String {
        let host = request.host ?? String(localized: "diesen Server")
        return String(localized: "Für \(host) ist kein gültiges Konto verbunden.")
    }

    private var secretWarningBinding: Binding<RepositoryModel.SecretWarning?> {
        Binding(get: { model.secretWarning }, set: { model.secretWarning = $0 })
    }

    private func withSheets(_ content: some View) -> some View {
        content
            .sheet(item: $helpTopic) { topic in
                HelpSheet(project: model.url) { HelpTopicView(topic: topic) }
            }
            .sheet(isPresented: $showRemotes) {
                RemotesView(model: model)
            }
            .sheet(isPresented: $showTargets) {
                SyncTargetsView(model: model)
            }
            .sheet(isPresented: $showShare) {
                ShareRepositoryView(repositoryURL: model.url)
            }
            .sheet(isPresented: $showRelease) {
                ReleaseView(model: model)
            }
            .sheet(isPresented: $showCommit) {
                CommitComposerView(model: model)
            }
            .alert("Anmeldung nötig", isPresented: accountRequestBinding, presenting: model.accountRequest) { request in
                Button("Konto verbinden") {
                    connectHost = request.host ?? ""
                    showConnect = true
                }
                Button("Später", role: .cancel) {}
            } message: { request in
                Text(accountRequestMessage(request))
            }
            .sheet(isPresented: $showConnect) {
                OAuthLoginView(host: connectHost.isEmpty ? nil : connectHost)
            }
            .sheet(item: secretWarningBinding) { warning in
                SecretWarningView(findings: warning.findings, actionTitle: "pushen") {
                    Task { await model.push(force: warning.force, checkSecrets: false) }
                }
            }
    }

    private func createBranch() {
        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        guard !name.isEmpty else { return }
        Task { await model.createBranch(name: name, from: nil, checkout: true) }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .alert("Neuer Branch", isPresented: $showNewBranch) {
                TextField("Name, z. B. neue-funktion", text: $newBranchName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Anlegen") { createBranch() }
            }
            .dropDestination(for: URL.self) { urls, _ in
                // Dateien aus anderen Apps (z. B. Dateien) per Drag & Drop ins Repository kopieren
                Task { await model.importFiles(urls, into: "") }
                return !urls.isEmpty
            }
            .onChange(of: model.interactiveRebase) { _, paused in
                if paused != nil { withAnimation { section = .changes } }
            }
            .onChange(of: model.requestCommitComposer) { _, requested in
                if requested {
                    model.requestCommitComposer = false
                    section = .changes
                    showCommit = true
                }
            }
            .alert("Force-Push ausführen?", isPresented: $confirmForcePush) {
                Button("Abbrechen", role: .cancel) {}
                Button("Force-Push", role: .destructive) { Task { await model.push(force: true) } }
            } message: {
                Text("Überschreibt den Branch auf dem Remote. Commits anderer können verloren gehen.")
            }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .banner(Binding(get: { model.banner }, set: { model.banner = $0 }))
            .task {
                await model.refresh()
                if settings.fetchOnOpen && !model.remotes.isEmpty {
                    await model.fetch()
                }
            }
            .refreshable { await model.refresh() }
            // Dateien können inzwischen in einer anderen App geändert worden sein.
            .onReturnToApp { if !model.isBusy { await model.refresh() } }
            .mergeWarning(model)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { saveWork() }
            }
            .onAppear(perform: showRequestedSection)
            .onChange(of: store.pendingSection) { showRequestedSection() }
    }

    /// Sichert offene Änderungen beim Verlassen der App. iOS gibt dafür noch einen Moment Zeit.
    private func saveWork() {
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await model.saveSnapshot()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Ein Widget oder Link will einen bestimmten Bereich zeigen.
    private func showRequestedSection() {
        guard let request = store.pendingSection, request.url == model.url else { return }
        store.pendingSection = nil
        section = request.section
        if let tab = request.tab { model.team.requestedTab = tab }
        guard let action = request.action else { return }
        Task {
            // Erst muss das Blatt der Hilfe weg und das Projekt da sein.
            try? await Task.sleep(for: .seconds(0.7))
            switch action {
            case .commit: showCommit = true
            case .syncTargets: showTargets = true
            case .share: showShare = true
            }
        }
    }

    /// Gibt es eine index.html oder README.md für die Website-Vorschau?
    private var hasWebsite: Bool {
        ["index.html", "index.htm", "README.md", "docs/index.html"].contains {
            FileManager.default.fileExists(atPath: model.url.appendingPathComponent($0).path)
        }
    }

    /// Überschrift im Menü: wohin synchronisiert wird und wann zuletzt geprüft wurde.
    private var syncHeader: String {
        guard let name = model.syncTarget, let remote = model.remotes.first(where: { $0.name == name }) else {
            return String(localized: "Synchronisieren")
        }
        let title = SyncTargetInfo(remoteURL: remote.url).title
        let path = model.url.appendingPathComponent(".git/FETCH_HEAD").path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        guard let date = attributes?[.modificationDate] as? Date else { return title }
        return String(localized: "\(title) · geprüft \(date.relativeDescription)")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if let onClose {
            ToolbarItem(placement: .topBarLeading) {
                Button("Projekte", systemImage: "chevron.backward", action: onClose)
            }
        }
        ToolbarItem(placement: .principal) {
            RepositoryTitleMenu(model: model) {
                newBranchName = ""
                showNewBranch = true
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            RepositorySyncButton(model: model) { showTargets = true }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                syncSection
                moreSection
            } label: {
                Label("Mehr", systemImage: "ellipsis")
            }
        }
    }

    private var syncSection: some View {
        Section(syncHeader) {
            Button { Task { await model.fetch() } } label: {
                Label("Fetch (alle Remotes)", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { Task { await model.pull(identity: settings.identity) } } label: {
                Label("Pull (Merge)", systemImage: "arrow.down.circle")
            }
            Button { Task { await model.pull(identity: settings.identity, rebase: true) } } label: {
                Label("Pull (Rebase)", systemImage: "arrow.down.to.line.circle")
            }
            Button { Task { await model.push() } } label: {
                Label("Push", systemImage: "arrow.up.circle")
            }
            Button(role: .destructive) { confirmForcePush = true } label: {
                Label("Force-Push", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            }
        }
        .disabled(model.isBusy || model.remotes.isEmpty)
    }

    @ViewBuilder
    private var moreSection: some View {
        Section {
            Button { showCommit = true } label: {
                Label("Commit", systemImage: "checkmark.circle")
            }
            if model.head.upstream != nil {
                NavigationLink(value: RepositoryRoute.incoming) {
                    Label("Was ist neu", systemImage: "tray.and.arrow.down")
                }
            }
            Button { showRelease = true } label: {
                Label("Neues Release", systemImage: "shippingbox")
            }
            stateActions
        }
        Section {
            NavigationLink(value: RepositoryRoute.snapshots) {
                Label("Sicherungen", systemImage: "clock.badge.checkmark")
            }
            NavigationLink(value: RepositoryRoute.reflog) {
                Label("Rückgängig-Verlauf", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
            }
            NavigationLink(value: RepositoryRoute.cleanup) {
                Label("Aufräumen", systemImage: "sparkles")
            }
            Menu {
                projectActions
            } label: {
                Label("Projekt", systemImage: "folder")
            }
            Button { helpTopic = section.helpTopic } label: {
                Label("Was ist „\(section.title)“?", systemImage: "questionmark.circle")
            }
        }
    }

    @ViewBuilder
    private var projectActions: some View {
        Button { showTargets = true } label: {
            Label("Sync-Ziele", systemImage: "point.3.connected.trianglepath.dotted")
        }
        Button { showRemotes = true } label: {
            Label("Remotes & Submodule", systemImage: "network")
        }
        if hasWebsite {
            NavigationLink(value: RepositoryRoute.webPreview("")) {
                Label("Website-Vorschau", systemImage: "safari")
            }
        }
        Button { showShare = true } label: {
            Label("Offline teilen", systemImage: "airplayaudio")
        }
        if supportsMultipleWindows {
            Button { openWindow(id: "repository", value: model.url) } label: {
                Label("In neuem Fenster öffnen", systemImage: "macwindow.badge.plus")
            }
        }
    }

    @ViewBuilder
    private var stateActions: some View {
        if !model.submodules.isEmpty {
            Button { Task { await model.updateSubmodules() } } label: {
                Label("Submodule aktualisieren", systemImage: "square.stack.3d.down.right")
            }
        }
        if model.interactiveRebase != nil {
            Button { Task { await model.continueInteractiveRebase(identity: settings.identity) } } label: {
                Label("Rebase fortsetzen", systemImage: "play.circle")
            }
            .disabled(!model.conflicted.isEmpty)
        } else if model.head.state == .rebase {
            Button { Task { await model.rebaseContinue(identity: settings.identity) } } label: {
                Label("Rebase fortsetzen", systemImage: "play.circle")
            }
            Button { Task { await model.rebaseSkip(identity: settings.identity) } } label: {
                Label("Commit überspringen", systemImage: "forward.circle")
            }
        }
        if model.head.state != .none {
            Button(role: .destructive) { Task { await model.abortMerge() } } label: {
                Label("Vorgang abbrechen", systemImage: "xmark.octagon")
            }
        }
    }
}
