import SwiftUI
import UniformTypeIdentifiers

struct CloneRepositoryView: View {
    @Environment(\.repositoryStore) private var store
    @Environment(\.credentialStore) private var credentials
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss

    var onCloned: (URL) -> Void

    @State private var remoteURL = ""
    @State private var name = ""
    @State private var nameEdited = false
    @State private var errorMessage: String?
    @State private var isCloning = false
    @State private var showAccountEditor = false
    @State private var location: StorageLocation = .app

    private var host: String? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespaces)
        if let ssh = SSHURL(trimmed) { return ssh.host.lowercased() }
        return URLComponents(string: trimmed)?.host?.lowercased()
    }

    private var hasAccount: Bool {
        guard let host else { return false }
        return credentials.accounts.contains { CredentialStore.normalizeHost($0.host) == host }
    }

    var body: some View {
        NavigationStack {
            withToolbar(formContent)
        }
        .presentationDetents([.medium, .large])
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { name },
            set: { name = $0; nameEdited = true }
        )
    }

    private var formContent: some View {
        Form {
            remoteSection

            Section("Name des Projekts") {
                TextField("Ordnername", text: nameBinding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            StorageLocationSection(location: $location, projectName: name)

            if let ssh = SSHURL(remoteURL) {
                sshSection(ssh)
            } else if let host {
                accountSection(host)
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.deleted)
                }
            }
        }
    }

    private var remoteSection: some View {
        Section {
            TextField("https://… oder git@host:nutzer/projekt.git", text: $remoteURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: remoteURL) { _, newValue in
                    if !nameEdited { name = RepositoryStore.suggestedName(for: newValue) }
                }
            if UIPasteboard.general.hasStrings {
                Button {
                    if let text = UIPasteboard.general.string { remoteURL = text }
                } label: {
                    Label("Aus Zwischenablage einfügen", systemImage: "doc.on.clipboard")
                }
            }
        } header: {
            Text("Woher? – Adresse des Servers")
        } footer: {
            Text("Öffentliche Projekte kannst du sofort klonen, für private verbinde einmal dein Konto. Adressen wie git@… nutzen deinen SSH-Schlüssel. Diese Adresse wird automatisch das Sync-Ziel des Projekts.")
        }
    }

    @ViewBuilder
    private func sshSection(_ ssh: SSHURL) -> some View {
        Section {
            if hasAccount {
                Label("Wird über dein Konto bei \(ssh.host) geladen – kein SSH-Schlüssel nötig", systemImage: "checkmark.circle.fill")
            } else if !SSHKeyStore.all().isEmpty {
                Label("SSH-Schlüssel vorhanden", systemImage: "key.horizontal.fill")
            } else {
                Button("Mit \(ssh.host) verbinden", systemImage: "person.crop.circle.badge.plus") {
                    showAccountEditor = true
                }
                NavigationLink {
                    SSHKeysView()
                } label: {
                    Label("SSH-Schlüssel erzeugen", systemImage: "key.horizontal")
                }
            }
        } header: {
            Text("Anmeldung")
        } footer: {
            if !hasAccount && SSHKeyStore.all().isEmpty {
                Text("Am einfachsten: Konto verbinden. Dann lädt Gitwerk diese Adresse über HTTPS. Ein SSH-Schlüssel muss zusätzlich beim Server hinterlegt werden.")
            }
        }
    }

    private func accountSection(_ host: String) -> some View {
        Section("Konto") {
            if hasAccount {
                Label("Mit \(host) verbunden", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.added)
            } else {
                Button {
                    showAccountEditor = true
                } label: {
                    Label("Mit \(host) verbinden (für private Projekte)", systemImage: "person.crop.circle.badge.plus")
                }
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Vom Server klonen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klonen", role: .confirm) { startClone() }
                        .disabled(remoteURL.isEmpty || name.isEmpty || isCloning)
                }
            }
            .sheet(isPresented: $showAccountEditor) {
                OAuthLoginView(host: host)
            }
    }

    private func startClone() {
        errorMessage = nil
        isCloning = true
        let url = remoteURL
        let folder = name
        let submodules = settings.cloneSubmodules
        let location = self.location
        // Sheet schließen, Fortschritt erscheint in der Liste.
        dismiss()
        Task {
            do {
                let destination = try await store.clone(remoteURL: url, name: folder, withSubmodules: submodules, location: location)
                onCloned(destination)
            } catch {
                // Das Sheet ist bereits geschlossen – Fehler global anzeigen.
                NotificationCenter.default.post(name: .gitwerkGlobalError, object: error.localizedDescription)
            }
        }
    }
}

extension Notification.Name {
    static let gitwerkGlobalError = Notification.Name("gitwerkGlobalError")
}

struct NewRepositoryView: View {
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss

    var onCreated: (URL) -> Void

    @State private var name = ""
    @State private var branch = ""
    @State private var withReadme = true
    @State private var errorMessage: String?
    @State private var location: StorageLocation = .app
    @State private var showOpenFolder = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { showOpenFolder = true } label: {
                        Label("Vorhandenen Ordner verwenden …", systemImage: "folder.badge.gearshape")
                    }
                } footer: {
                    Text("Deine Dateien liegen schon in einem Ordner? Wähle ihn aus – ist dort schon Git drin, wird das Projekt einfach geöffnet, sonst richtet Gitwerk Git darin ein.")
                }
                Section("Oder neu anlegen – Name") {
                    TextField("mein-projekt", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                StorageLocationSection(location: $location, projectName: name)
                Section {
                    TextField(settings.defaultBranch, text: $branch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("README.md anlegen und committen", isOn: $withReadme)
                } header: {
                    Text("Start-Branch")
                } footer: {
                    if withReadme && !settings.identity.isValid {
                        Text("Ohne Name und E-Mail in den Einstellungen wird die README nur angelegt, aber nicht committet.")
                    }
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.deleted)
                    }
                }
                Section {
                } footer: {
                    Text("Wohin synchronisiert wird (GitHub, eigener Server, iCloud-Ordner …), legst du danach oben im Projekt unter „Sync-Ziel festlegen“ fest.")
                }
            }
            .openFolderFlow(isPresented: $showOpenFolder) { url in
                dismiss()
                onCreated(url)
            }
            .navigationTitle("Neues Projekt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen", role: .confirm) { create() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() {
        let initialBranch = branch.isEmpty ? settings.defaultBranch : branch
        Task {
            do {
                let url = try await store.createRepository(
                    name: name,
                    initialBranch: initialBranch,
                    withReadme: withReadme,
                    identity: settings.identity,
                    location: location)
                dismiss()
                onCreated(url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
