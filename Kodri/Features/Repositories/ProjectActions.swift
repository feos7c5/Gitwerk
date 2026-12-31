import SwiftUI
import UniformTypeIdentifiers

/// Was man mit Projekten tun kann: hinzufügen, umbenennen, teilen, löschen. Projektliste und Seitenleiste nutzen dasselbe.
@MainActor
@Observable
final class ProjectActions {
    var showClone = false
    var showCreate = false
    var showOpenFolder = false
    var showImporter = false
    var showReceive = false
    var sharing: RepositorySummary?
    var pendingDelete: RepositorySummary?
    var renaming: RepositorySummary?
    var newName = ""
    var banner: Banner?

    func rename(_ repository: RepositorySummary) {
        newName = repository.name
        renaming = repository
    }

    /// Führt etwas aus und zeigt einen Fehler als Hinweis.
    fileprivate func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { banner = Banner(message: error.localizedDescription, isError: true) }
        }
    }
}

/// Inhalt des „+“-Menüs.
struct AddProjectMenu: View {
    let actions: ProjectActions

    var body: some View {
        Button("Vom Server klonen", systemImage: "arrow.down.circle") { actions.showClone = true }
        Button("Neues Projekt", systemImage: "plus.square.on.square") { actions.showCreate = true }
            .keyboardShortcut("n", modifiers: .command)
        Button("Ordner öffnen", systemImage: "folder") { actions.showOpenFolder = true }
            .keyboardShortcut("o", modifiers: .command)
        Divider()
        Button("Archiv importieren", systemImage: "shippingbox") { actions.showImporter = true }
        Button("Aus der Nähe empfangen", systemImage: "dot.radiowaves.left.and.right") { actions.showReceive = true }
    }
}

/// Kontextmenü eines Projekts.
struct ProjectMenu: View {
    let actions: ProjectActions
    let repository: RepositorySummary
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        if supportsMultipleWindows {
            Button("In neuem Fenster öffnen", systemImage: "macwindow.badge.plus") { openWindow(id: "repository", value: repository.url) }
        }
        #if targetEnvironment(macCatalyst)
        Button("Im Finder zeigen", systemImage: "folder") { UIApplication.shared.open(repository.url) }
        #endif
        Button("Offline teilen", systemImage: "airplayaudio") { actions.sharing = repository }
        if !repository.isLinked {
            Button("Umbenennen", systemImage: "pencil") { actions.rename(repository) }
        }
        if let remote = repository.remoteURL {
            Button("Remote-URL kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = remote }
        }
        Divider()
        Button("Löschen", systemImage: "trash", role: .destructive) { actions.pendingDelete = repository }
    }
}

/// Blätter, Rückfragen und Hinweise zu `ProjectActions`.
private struct ProjectActionsModifier: ViewModifier {
    @Bindable var actions: ProjectActions
    let onOpen: (URL) -> Void
    let onLeave: (URL) -> Void
    @Environment(\.repositoryStore) private var store

    func body(content: Content) -> some View {
        observers(dialogs(sheets(content))).banner($actions.banner)
    }

    private func sheets(_ content: some View) -> some View {
        content
            .sheet(isPresented: $actions.showClone) { CloneRepositoryView(onCloned: onOpen) }
            .sheet(isPresented: $actions.showCreate) { NewRepositoryView(onCreated: onOpen) }
            .openFolderFlow(isPresented: $actions.showOpenFolder, onOpened: onOpen)
            .sheet(isPresented: $actions.showReceive) { ReceiveNearbyView() }
            .sheet(item: $actions.sharing) { ShareRepositoryView(repositoryURL: $0.url) }
            .fileImporter(isPresented: $actions.showImporter, allowedContentTypes: [UTType(filenameExtension: "tar") ?? .data]) { result in
                actions.run { actions.banner = Banner(message: try await store.importArchive(result.get()), isError: false) }
            }
    }

    private func dialogs(_ content: some View) -> some View {
        content
            .alert(actions.pendingDelete?.isLinked == true ? String(localized: "Projekt entfernen?") : String(localized: "Projekt löschen?"),
                   isPresented: Binding(isPresent: $actions.pendingDelete), presenting: actions.pendingDelete) { repository in
                Button("Abbrechen", role: .cancel) {}
                Button(repository.isLinked ? String(localized: "„\(repository.name)“ aus Kodri entfernen")
                       : String(localized: "„\(repository.name)“ endgültig löschen"), role: .destructive) {
                    onLeave(repository.url)
                    actions.run { try await store.delete(repository) }
                }
            } message: { repository in
                Text(repository.isLinked ? "Der Ordner und alle Dateien bleiben erhalten."
                     : "Alle lokalen Dateien und nicht gepushten Commits gehen verloren.")
            }
            .alert("Umbenennen", isPresented: Binding(isPresent: $actions.renaming), presenting: actions.renaming) { repository in
                TextField("Name", text: $actions.newName)
                Button("Abbrechen", role: .cancel) {}
                Button("Speichern") {
                    let name = actions.newName
                    onLeave(repository.url)
                    actions.run { try await store.rename(repository, to: name) }
                }
            }
    }

    private func observers(_ content: some View) -> some View {
        content
            .onChange(of: store.requestClone) { _, requested in
                if requested { store.requestClone = false; actions.showClone = true }
            }
            .onChange(of: store.requestCreate) { _, requested in
                if requested { store.requestCreate = false; actions.showCreate = true }
            }
            .onChange(of: store.notice) { _, notice in
                guard let notice else { return }
                actions.banner = notice
                store.notice = nil
            }
    }
}

extension View {
    /// `onOpen` öffnet ein neues Projekt, `onLeave` schließt eines, bevor es gelöscht oder umbenannt wird.
    func projectActions(_ actions: ProjectActions, onOpen: @escaping (URL) -> Void, onLeave: @escaping (URL) -> Void = { _ in }) -> some View {
        modifier(ProjectActionsModifier(actions: actions, onOpen: onOpen, onLeave: onLeave))
    }
}
