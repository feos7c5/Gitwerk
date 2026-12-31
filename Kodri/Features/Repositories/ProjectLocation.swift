import SwiftUI
import UniformTypeIdentifiers

// MARK: - Speicherort wählen (Klonen & Neu)

/// „Wo soll das Projekt auf diesem Gerät liegen?“ – in Kodri oder in einem eigenen Ordner.
struct StorageLocationSection: View {
    @Binding var location: StorageLocation
    let projectName: String
    @State private var showPicker = false

    var body: some View {
        Section {
            option(title: String(localized: "In Kodri"),
                   subtitle: String(localized: "Empfohlen"),
                   symbol: "internaldrive",
                   isSelected: location == .app) {
                location = .app
            }
            option(title: folderTitle,
                   subtitle: String(localized: "iCloud Drive, USB-Stick oder andere Apps"),
                   symbol: "folder",
                   isSelected: location != .app) {
                showPicker = true
            }
        } header: {
            Text("Speicherort")
        } footer: {
            footer
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { location = .folder(url) }
        }
    }

    private var folderTitle: String {
        if case .folder(let url) = location { return String(localized: "Eigener Ordner: \(url.lastPathComponent)") }
        return String(localized: "Eigener Ordner")
    }

    @ViewBuilder
    private var footer: some View {
        #if !targetEnvironment(macCatalyst)
        if case .folder(let url) = location, url.path.contains("Mobile Documents") {
            Text("iCloud lagert Dateien manchmal aus. Für große Projekte besser „In Kodri“.")
        }
        #endif
    }

    private func option(title: String, subtitle: String, symbol: String, isSelected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.rowDetail).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Vorhandenen Ordner öffnen

extension View {
    /// „Vorhandenen Ordner öffnen …“: verknüpft ein Projekt, richtet Git in einem normalen Ordner ein
    /// oder holt ein Projekt aus einer Sicherung – je nachdem, was im Ordner liegt.
    func openFolderFlow(isPresented: Binding<Bool>, onOpened: @escaping (URL) -> Void) -> some View {
        modifier(OpenFolderFlow(isPresented: isPresented, onOpened: onOpened))
    }
}

private struct OpenFolderFlow: ViewModifier {
    @Binding var isPresented: Bool
    let onOpened: (URL) -> Void
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @State private var pending: PendingFolder?

    struct PendingFolder: Identifiable {
        let id = UUID()
        let url: URL
        let contents: FolderContents
    }

    private var dialogShown: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.folder]) { result in
                guard case .success(let folder) = result else { return }
                inspect(folder)
            }
            .alert(dialogTitle, isPresented: dialogShown, presenting: pending) { folder in
                switch folder.contents {
                case .backup:
                    Button("Projekt daraus holen") { run { try await store.cloneFromBackup(folder.url) } }
                case .plain:
                    Button("Hier Git einrichten") {
                        let branch = settings.defaultBranch
                        run { try await store.linkFolder(folder.url, initializeWithBranch: branch) }
                    }
                case .project:
                    EmptyView()
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { folder in
                switch folder.contents {
                case .backup:
                    Text("„\(folder.url.lastPathComponent)“ ist eine Sicherung. Kodri holt daraus eine Arbeitskopie.")
                case .plain:
                    Text("In „\(folder.url.lastPathComponent)“ gibt es noch kein Git. Deine Dateien bleiben, wie sie sind.")
                case .project:
                    Text("")
                }
            }
    }

    private var dialogTitle: String {
        switch pending?.contents {
        case .backup?: String(localized: "Sicherung gefunden")
        case .plain?: String(localized: "Kein Git-Projekt")
        default: ""
        }
    }

    private func inspect(_ folder: URL) {
        let started = folder.startAccessingSecurityScopedResource()
        let contents = FolderContents.inspect(folder)
        if started { folder.stopAccessingSecurityScopedResource() }
        switch contents {
        case .project:
            run { try await store.linkFolder(folder) }
        case .backup, .plain:
            pending = PendingFolder(url: folder, contents: contents)
        }
    }

    private func run(_ work: @escaping () async throws -> URL) {
        Task {
            do {
                onOpened(try await work())
            } catch {
                NotificationCenter.default.post(name: .kodriGlobalError, object: error.localizedDescription)
            }
        }
    }
}

// MARK: - Kennzeichnung verknüpfter Projekte

/// Kleiner Hinweis „🔗 iCloud Drive“ bei Projekten in eigenen Ordnern.
struct LinkedPlaceLabel: View {
    let place: String

    var body: some View {
        Label(place, systemImage: "link")
            .font(.rowMeta)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .accessibilityLabel("Liegt in \(place)")
    }
}
