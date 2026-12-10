import SwiftUI
import UniformTypeIdentifiers

// MARK: - Beschreibung eines Ziels

/// Lesbare Beschreibung eines Remotes: „GitHub“, „iCloud Drive“, „nas.local (SSH)“ …
struct SyncTargetInfo {
    let title: String
    let detail: String
    let symbol: String

    init(remoteURL: String) {
        if LocalRemoteAccess.isLocal(remoteURL) {
            let url = URL(fileURLWithPath: LocalRemoteAccess.path(of: remoteURL))
            let parent = url.deletingLastPathComponent().lastPathComponent
            let place = "\(parent)/\(url.lastPathComponent)"
            if remoteURL.contains("Mobile Documents") {
                title = "iCloud Drive"
                symbol = "icloud.fill"
            } else {
                title = "Ordner"
                symbol = "folder.fill"
            }
            detail = place
            return
        }
        if let ssh = SSHURL(remoteURL) {
            title = ssh.host
            detail = "Eigener Server (SSH)"
            symbol = "server.rack"
            return
        }
        let host = ForgeRepo.host(of: remoteURL) ?? remoteURL
        let path = URLComponents(string: remoteURL)?.path ?? ""
        let cleanPath = path.hasSuffix(".git") ? String(path.dropLast(4)) : path
        detail = cleanPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch host.lowercased() {
        case "github.com":
            title = "GitHub"; symbol = "cloud.fill"
        case "gitlab.com":
            title = "GitLab"; symbol = "cloud.fill"
        case "codeberg.org":
            title = "Codeberg"; symbol = "cloud.fill"
        case "bitbucket.org":
            title = "Bitbucket"; symbol = "cloud.fill"
        default:
            title = host; symbol = "server.rack"
        }
    }
}

/// Art des neuen Ziels im Assistenten.
enum SyncTargetKind: String, CaseIterable, Identifiable, Hashable {
    case service, ssh, folder
    var id: String { rawValue }

    var title: String {
        switch self {
        case .service: "Git-Dienst im Internet"
        case .ssh: "Eigener Server (SSH)"
        case .folder: "Ordner"
        }
    }

    var subtitle: String {
        switch self {
        case .service: "GitHub, GitLab, Codeberg, Bitbucket, Gitea …"
        case .ssh: "NAS, Raspberry Pi, VPS – alles mit SSH-Zugang"
        case .folder: "iCloud Drive, USB-Stick, Netzlaufwerk, Dropbox …"
        }
    }

    var symbol: String {
        switch self {
        case .service: "cloud.fill"
        case .ssh: "server.rack"
        case .folder: "folder.fill"
        }
    }
}

// MARK: - Übersicht

/// „Sync-Ziele“: wohin dieses Projekt synchronisiert wird. Jedes Projekt hat seine eigenen Ziele.
struct SyncTargetsView: View {
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: RemoteInfo?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            List {
                targetsSection
                addSection
                offlineSection
            }
            .navigationTitle("Sync-Ziele")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", role: .close) { dismiss() }
                }
            }
            .navigationDestination(for: SyncTargetKind.self) { kind in
                AddSyncTargetView(model: model, kind: kind)
            }
            .confirmationDialog("Ziel entfernen?", isPresented: deleteShown, titleVisibility: .visible,
                                presenting: pendingDelete) { remote in
                Button("„\(remote.name)“ entfernen", role: .destructive) {
                    Task { await model.deleteRemote(remote) }
                }
            } message: { _ in
                Text("Nur die Verbindung wird entfernt – die Daten am Ziel bleiben erhalten.")
            }
            .sheet(isPresented: $showShare) {
                ShareRepositoryView(repositoryURL: model.url)
            }
            .banner(Binding(get: { model.banner }, set: { model.banner = $0 }))
        }
        .presentationDetents([.medium, .large])
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var targetsSection: some View {
        Section {
            if model.remotes.isEmpty {
                Label("Noch kein Ziel – dieses Projekt liegt nur auf diesem Gerät.", systemImage: "iphone")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.remotes) { remote in
                targetRow(remote)
            }
        } header: {
            Text("Dieses Projekt synchronisiert mit")
        } footer: {
            Text("Der Sync-Knopf benutzt das Haupt-Ziel. Ziele mit Schild werden bei jedem Push automatisch mitgesichert – zum Beispiel GitHub als Haupt-Ziel und ein Ordner auf dem NAS als Backup.")
        }
    }

    private func targetRow(_ remote: RemoteInfo) -> some View {
        let isPrimary = model.syncTarget == remote.name
        let isMirror = model.mirrorTargets.contains(remote.name)
        return Menu {
            if !isPrimary {
                Button { Task { await model.setSyncTarget(remote.name) } } label: {
                    Label("Als Haupt-Ziel verwenden", systemImage: "star")
                }
            }
            Button { Task { await model.setMirror(remote.name, enabled: !isMirror) } } label: {
                Label(isMirror ? "Nicht mehr mitsichern" : "Bei jedem Push mitsichern",
                      systemImage: isMirror ? "shield.slash" : "checkmark.shield")
            }
            .disabled(isPrimary)
            Button { UIPasteboard.general.string = remote.url } label: {
                Label("Adresse kopieren", systemImage: "doc.on.doc")
            }
            Divider()
            Button(role: .destructive) { pendingDelete = remote } label: {
                Label("Entfernen", systemImage: "trash")
            }
        } label: {
            SyncTargetRow(remote: remote, isPrimary: isPrimary, isMirror: isMirror && !isPrimary)
        }
        .disabled(model.isBusy)
        .swipeActions {
            Button(role: .destructive) { pendingDelete = remote } label: {
                Label("Entfernen", systemImage: "trash")
            }
        }
    }

    private var addSection: some View {
        Section("Ziel hinzufügen") {
            ForEach(SyncTargetKind.allCases) { kind in
                NavigationLink(value: kind) {
                    KindRow(kind: kind)
                }
            }
        }
    }

    private var offlineSection: some View {
        Section {
            Button { showShare = true } label: {
                KindRowContent(symbol: "dot.radiowaves.left.and.right",
                               title: "Gerät in der Nähe",
                               subtitle: "AirDrop oder direkt an iPhone, iPad, Mac – ohne Internet")
            }
            .buttonStyle(.plain)
        } footer: {
            Text("Schickt das ganze Projekt einmalig an ein anderes Gerät.")
        }
    }
}

private struct SyncTargetRow: View {
    let remote: RemoteInfo
    let isPrimary: Bool
    let isMirror: Bool

    var body: some View {
        let info = SyncTargetInfo(remoteURL: remote.url)
        HStack(spacing: 12) {
            Image(systemName: info.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isPrimary ? Color.white : Color.accentColor)
                .frame(width: 36, height: 36)
                .background(isPrimary ? Color.accentColor : Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if isPrimary {
                        Text("Haupt-Ziel")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: .capsule)
                    }
                }
                Text("\(remote.name) · \(info.detail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if isMirror {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(Theme.added)
                    .accessibilityLabel("Wird mitgesichert")
            }
        }
        .contentShape(Rectangle())
    }
}

private struct KindRow: View {
    let kind: SyncTargetKind
    var body: some View {
        KindRowContent(symbol: kind.symbol, title: kind.title, subtitle: kind.subtitle)
    }
}

private struct KindRowContent: View {
    let symbol: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Neues Ziel

struct AddSyncTargetView: View {
    let model: RepositoryModel
    let kind: SyncTargetKind

    @Environment(\.dismiss) private var dismiss
    @Environment(\.credentialStore) private var credentials
    @State private var address = ""
    @State private var folder: URL?
    @State private var name = ""
    @State private var nameEdited = false
    @State private var makePrimary = false
    @State private var mirror = false
    @State private var showFolderPicker = false
    @State private var showConnect = false
    @State private var isSaving = false
    @State private var didSetDefaults = false

    var body: some View {
        Form {
            sourceSection
            accountSection
            Section {
                TextField("Name", text: nameBinding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Kurzname")
            } footer: {
                Text("Unter diesem Namen erscheint das Ziel, z. B. „github“, „nas“ oder „backup“.")
            }
            Section {
                Toggle(isOn: $makePrimary) {
                    Label("Haupt-Ziel (Sync-Knopf)", systemImage: "star")
                }
                Toggle(isOn: $mirror) {
                    Label("Bei jedem Push mitsichern", systemImage: "checkmark.shield")
                }
                .disabled(makePrimary)
            } header: {
                Text("Verwendung")
            } footer: {
                Text(makePrimary
                     ? "Fetch, Pull und Push laufen künftig über dieses Ziel."
                     : "Als Backup: Bei jedem Push wird automatisch auch hierhin gesichert.")
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Hinzufügen", role: .confirm) { save() }
                    .disabled(!canSave || isSaving)
            }
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                folder = url
                if !nameEdited { name = uniqueName(suggestedFolderName(url)) }
            }
        }
        .sheet(isPresented: $showConnect) {
            OAuthLoginView(host: host)
        }
        .onAppear(perform: setDefaults)
        .onChange(of: makePrimary) { _, primary in
            if primary { mirror = false }
        }
    }

    // MARK: Abschnitte

    @ViewBuilder
    private var sourceSection: some View {
        switch kind {
        case .service:
            Section {
                addressField("https://github.com/name/projekt.git")
            } header: {
                Text("Adresse")
            } footer: {
                Text("Leg das Projekt beim Dienst zuerst an (leer genügt) und kopiere dann die HTTPS-Adresse hierher.")
            }
        case .ssh:
            Section {
                addressField("git@nas.local:git/projekt.git")
                sshKeyRow
            } header: {
                Text("Adresse")
            } footer: {
                Text("Auf dem Server einmal ein leeres Repository anlegen: git init --bare projekt.git – und deinen öffentlichen SSH-Schlüssel dort eintragen.")
            }
        case .folder:
            Section {
                Button { showFolderPicker = true } label: {
                    Label(folder?.lastPathComponent ?? "Ordner wählen …",
                          systemImage: folder == nil ? "folder.badge.plus" : "folder.fill")
                }
            } header: {
                Text("Ordner")
            } footer: {
                Text("Geht mit allem, was die Dateien-App kennt: iCloud Drive, USB-Stick, Dropbox, OneDrive und Netzlaufwerke (Dateien → ⋯ → „Mit Server verbinden“). Gitwerk legt dort „\(model.name).git“ an – oder übernimmt ein vorhandenes Git-Repository – und sichert gleich den aktuellen Stand.")
            }
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        if kind == .service, let host, !hasAccount {
            Section {
                Button { showConnect = true } label: {
                    Label("Mit \(host) verbinden", systemImage: "person.crop.circle.badge.plus")
                }
            } footer: {
                Text("Zum Hochladen brauchst du ein verbundenes Konto.")
            }
        }
    }

    @ViewBuilder
    private var sshKeyRow: some View {
        if SSHKeyStore.load() != nil {
            Label("SSH-Schlüssel vorhanden", systemImage: "key.horizontal.fill")
                .foregroundStyle(Theme.added)
        } else {
            NavigationLink {
                SSHKeysView()
            } label: {
                Label("SSH-Schlüssel erzeugen", systemImage: "key.horizontal")
            }
        }
    }

    private func addressField(_ placeholder: String) -> some View {
        TextField(placeholder, text: $address)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: address) { _, newValue in
                if !nameEdited { name = uniqueName(suggestedName(for: newValue)) }
            }
    }

    // MARK: Logik

    private var nameBinding: Binding<String> {
        Binding(get: { name }, set: { name = $0; nameEdited = true })
    }

    private var host: String? {
        ForgeRepo.host(of: address.trimmingCharacters(in: .whitespaces))
    }

    private var hasAccount: Bool {
        guard let host else { return false }
        return credentials.accounts.contains { CredentialStore.normalizeHost($0.host) == host.lowercased() }
    }

    private var cleanName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
    }

    private var canSave: Bool {
        guard !cleanName.isEmpty, !model.remotes.contains(where: { $0.name == cleanName }) else { return false }
        switch kind {
        case .folder: return folder != nil
        case .service, .ssh: return !address.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func setDefaults() {
        guard !didSetDefaults else { return }
        didSetDefaults = true
        makePrimary = model.remotes.isEmpty
        mirror = !makePrimary
        if name.isEmpty {
            name = uniqueName(model.remotes.isEmpty ? "origin" : defaultName)
        }
    }

    private var defaultName: String {
        switch kind {
        case .service: "cloud"
        case .ssh: "server"
        case .folder: "backup"
        }
    }

    private func suggestedName(for address: String) -> String {
        if model.remotes.isEmpty { return "origin" }
        let info = SyncTargetInfo(remoteURL: address)
        if kind == .ssh, let ssh = SSHURL(address) {
            return ssh.host.components(separatedBy: ".").first?.lowercased() ?? "server"
        }
        let title = info.title.lowercased()
        return title.isEmpty || title.contains("/") ? defaultName : title.components(separatedBy: ".").first ?? defaultName
    }

    private func suggestedFolderName(_ url: URL) -> String {
        if model.remotes.isEmpty { return "origin" }
        return url.path.contains("Mobile Documents") ? "icloud" : "backup"
    }

    /// Hängt bei Bedarf eine Zahl an: backup, backup-2 …
    private func uniqueName(_ base: String) -> String {
        let existing = Set(model.remotes.map(\.name))
        guard existing.contains(base) else { return base }
        var number = 2
        while existing.contains("\(base)-\(number)") { number += 1 }
        return "\(base)-\(number)"
    }

    private func save() {
        isSaving = true
        let name = cleanName
        let primary = makePrimary
        let mirror = self.mirror && !primary
        Task {
            let ok: Bool
            if kind == .folder, let folder {
                ok = await model.addFolderTarget(name: name, folder: folder, makePrimary: primary, mirror: mirror)
            } else {
                let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
                ok = await model.addSyncTarget(name: name, url: url, makePrimary: primary, mirror: mirror)
            }
            isSaving = false
            if ok { dismiss() }
        }
    }
}
