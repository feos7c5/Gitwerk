import SwiftUI
import UserNotifications

@main
struct GitwerkApp: App {
    @State private var store = RepositoryStore.shared
    @State private var settings = AppSettings.shared
    @State private var credentials = CredentialStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Einmalig: Tokens, SSH-Schlüssel und Einstellungs-Sicherung über den iCloud-Schlüsselbund teilen.
        SSHKeyStore.separateDeviceKeys()
        Keychain.migrateToSynchronizable(
            services: [CredentialStore.keychainService, "de.gitwerk.oauth", "de.gitwerk.ssh", "de.gitwerk.vault"],
            keepLocal: ["de.gitwerk.ssh/\(SSHKeyStore.localAccount)"])
        GitRuntime.ensureInitialized()
        FileProviderBridge.register()
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        ProjectNotifications.registerActions()
        #if !targetEnvironment(macCatalyst)
        FetchAllIntent.handler = {
            await RepositoryStore.shared.fetchAllRepositories()
            await WidgetBridge.finish()
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(settings)
                .environment(credentials)
                .appAppearance(settings.appearance)
                .gitwerkStyle()
                .onAppear {
                    NearbySync.shared.store = store
                    NotificationDelegate.shared.openURL = { url in store.handle(url: url) }
                }
        }
        .commands {
            GitCommands(settings: settings)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                BackgroundRefresh.schedule()
                // Einstellungen für eine spätere Neuinstallation im Schlüsselbund sichern.
                SettingsVault.backup()
                Task { await WidgetBridge.finish() }
            }
        }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1180, height: 780)
        #else
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
        #endif

        // iPad: Repositories in eigenen Fenstern nebeneinander öffnen
        WindowGroup("Repository", id: "repository", for: URL.self) { $url in
            if let url {
                RepositoryView(url: url)
                .environment(store)
                .environment(settings)
                .environment(credentials)
                .appAppearance(settings.appearance)
                .gitwerkStyle()
            } else {
                ContentUnavailableView("Kein Repository", systemImage: "square.stack.3d.up.slash")
            }
        }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1100, height: 760)
        #endif
    }
}

enum AppTab: Hashable {
    case overview, repositories, settings, search
}

struct RootView: View {
    @Environment(\.repositoryStore) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection: AppTab = .overview
    /// Zuletzt gesehene Version – für „Neu in Gitwerk …“ nach einem Update.
    @AppStorage("lastSeenVersion") private var lastSeenVersion = ""
    @State private var whatsNew: WhatsNewSheet?

    struct WhatsNewSheet: Identifiable {
        let id = UUID()
        let version: String
        let items: [WhatsNewItem]
    }

    var body: some View {
        layout
            .task { await store.refresh() }
            .task { await macPeriodicFetch() }
            // Erstinstallation: direkt in die App.
            // Nach einem Update: einmalig „Neu in Gitwerk …“.
            .onAppear(perform: checkWhatsNew)
            .sheet(item: $whatsNew, onDismiss: { lastSeenVersion = WhatsNew.currentVersion }) { sheet in
                WhatsNewView(version: sheet.version, items: sheet.items)
                    .presentationDetents([.large])
            }
            .onOpenURL { url in
                selection = .repositories
                store.handle(url: url)
            }
    }

    /// Das iPhone behält auch im Querformat seine Tab-Leiste (große iPhones melden dort „regular“).
    private var usesSidebar: Bool {
        sizeClass == .regular && UIDevice.current.userInterfaceIdiom != .phone
    }

    /// iPad und Mac: Seitenleiste mit allen Projekten · iPhone: Tab-Leiste.
    @ViewBuilder
    private var layout: some View {
        if usesSidebar {
            WorkspaceView()
        } else {
            ZStack {
                if let url = store.openRepository {
                    // Ein Projekt bringt seine eigene Tab-Leiste mit (Dateien, Änderungen, Verlauf …).
                    RepositoryView(url: url, onClose: closeRepository)
                        .id(url)
                        .transition(.move(edge: .trailing))
                } else {
                    tabs
                        .transition(.move(edge: .leading))
                }
            }
            .animation(.snappy(duration: 0.3), value: store.openRepository)
            .onChange(of: store.pendingOpen) { _, target in
                if let target {
                    store.pendingOpen = nil
                    store.openRepository = target
                }
            }
        }
    }

    private func closeRepository() {
        store.openRepository = nil
        Task { await store.refresh() }
    }

    private func open(_ url: URL, section: RepositorySection?) {
        store.pendingSection = section.map { RepositoryStore.SectionRequest(url: url, section: $0) }
        store.openRepository = url
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            Tab("Übersicht", systemImage: "checklist", value: AppTab.overview) {
                OverviewView(onOpen: open, onAdd: { selection = .repositories })
            }
            Tab("Projekte", systemImage: "square.stack.3d.up.fill", value: AppTab.repositories) {
                RepositoryListView()
            }
            Tab("Einstellungen", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsView()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        #if !targetEnvironment(macCatalyst)
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .background {
            Button("Suchen") { selection = .search }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func checkWhatsNew() {
        let current = WhatsNew.currentVersion
        // Wer die frühere Einführung schon gesehen hat, ist kein Neuling.
        let isExistingUser = !lastSeenVersion.isEmpty || UserDefaults.standard.bool(forKey: "didOnboard")
        guard current != lastSeenVersion else { return }
        if isExistingUser, let items = WhatsNew.currentItems {
            whatsNew = WhatsNewSheet(version: current, items: items)
        } else {
            lastSeenVersion = current
        }
    }

    /// Auf dem Mac läuft die App meist dauerhaft: dort alle 30 Minuten nach Neuem suchen (wenn eingeschaltet).
    private func macPeriodicFetch() async {
        #if targetEnvironment(macCatalyst)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30 * 60))
            if BackgroundRefresh.isEnabled {
                await BackgroundRefresh.run()
            }
        }
        #endif
    }
}
