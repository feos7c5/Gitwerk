import SwiftUI
import UniformTypeIdentifiers

/// SSH-Schlüssel erzeugen, importieren (auch mit Passphrase und RSA), anzeigen sowie bekannte Hosts verwalten.
struct SSHKeysView: View {
    @State private var keys: [SSHKeyRecord] = SSHKeyStore.all()
    @State private var knownHosts: [String: String] = KnownHosts.all()
    @State private var showImport = false
    @State private var showFileImporter = false
    @State private var importText = ""
    @State private var passphrase = ""
    @State private var needsPassphrase = false
    @State private var pendingDelete: SSHKeyRecord?
    @State private var errorMessage: String?
    @State private var isWorking = false

    var body: some View {
        withDialogs(listContent)
    }

    private var listContent: some View {
        List {
            if keys.isEmpty {
                Section { ContentUnavailableView("Kein SSH-Schlüssel", systemImage: "key.horizontal") }
            }

            ForEach(keys) { key in
                keySection(key)
            }

            addSection

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.deleted)
                }
            }

            knownHostsSection
        }
    }

    private func keySection(_ key: SSHKeyRecord) -> some View {
        let icon = key.type == .rsa ? "key.fill" : "key.horizontal.fill"
        return Section {
            NavigationLink {
                SSHKeyDetailView(record: key) { updated in
                    SSHKeyStore.update(updated)
                    reload()
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(key.displayName, systemImage: icon)
                        .lineLimit(1)
                    Text(key.fingerprint)
                        .font(.code)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .swipeActions(allowsFullSwipe: false) {
                Button { pendingDelete = key } label: { Label("Löschen", systemImage: "trash") }
                    .tint(.red)
            }
            Button("Öffentlichen Schlüssel kopieren", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = key.publicKeyString
            }
        }
    }

    private static func generateTitle(_ type: SSHKeyType) -> String {
        if type == .rsa { return "RSA 4096 Bit" }
        if type == .ed25519 { return String(localized: "\(type.label) (empfohlen)") }
        return type.label
    }

    private var addSection: some View {
        Section {
            Menu {
                ForEach(SSHKeyType.generatable) { type in
                    Button(Self.generateTitle(type)) {
                        generate(type)
                    }
                }
            } label: {
                Label("Neuen Schlüssel erzeugen", systemImage: "plus.circle")
            }
            Button { startImport() } label: {
                Label("Schlüssel einfügen", systemImage: "doc.on.clipboard")
            }
            Button { showFileImporter = true } label: {
                Label("Schlüsseldatei importieren", systemImage: "folder")
            }
        } header: {
            HStack {
                Text("Hinzufügen")
                HelpButton(topic: .ssh)
            }
        }
    }

    private func hostKeyPreview(_ host: String) -> String {
        guard let key = knownHosts[host] else { return "" }
        return "\(key.prefix(60))…"
    }

    private var knownHostsSection: some View {
        Section {
            if knownHosts.isEmpty {
                Text("Noch keine Server verbunden.").foregroundStyle(.secondary)
            }
            ForEach(knownHosts.keys.sorted(), id: \.self) { host in
                VStack(alignment: .leading, spacing: 2) {
                    Text(host)
                        .lineLimit(1)
                    Text(hostKeyPreview(host))
                        .font(.code)
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        KnownHosts.remove(host: host)
                        knownHosts = KnownHosts.all()
                    } label: { Label("Entfernen", systemImage: "trash") }
                    .tint(.red)
                }
            }
        } header: {
            Text("Bekannte Hosts")
        } footer: {
            Text("Ändert sich ein Schlüssel, bricht Kodri die Verbindung ab.")
        }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .navigationTitle("SSH-Schlüssel")
            .overlay {
                if isWorking { ProgressView("Schlüssel wird verarbeitet …").padding().glassEffect(.regular, in: .rect(cornerRadius: 16)) }
            }
            .onAppear { reload() }
            .alert("Schlüssel löschen?", isPresented: Binding(isPresent: $pendingDelete), presenting: pendingDelete) { key in
                Button("Abbrechen", role: .cancel) {}
                Button("„\(key.displayName)“ löschen", role: .destructive) {
                    SSHKeyStore.delete(key)
                    reload()
                }
            }
            .sheet(isPresented: $showImport, onDismiss: clearImport) { importSheet }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
                handleFileImport(result)
            }
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            clearImport()
            importText = text
            runImport()
        } else {
            errorMessage = String(localized: "Datei konnte nicht gelesen werden.")
        }
    }

    private var importSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $importText)
                        .font(.code)
                        .frame(minHeight: 200)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                if needsPassphrase {
                    Section("Passphrase") {
                        SecureField("Passphrase", text: $passphrase)
                            .textContentType(.password)
                    }
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.deleted)
                    }
                }
            }
            .navigationTitle("Schlüssel importieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", role: .cancel) { showImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Importieren", role: .confirm) { runImport() }
                        .disabled(importText.isEmpty || isWorking)
                }
            }
        }
    }

    private func reload() {
        keys = SSHKeyStore.all()
        knownHosts = KnownHosts.all()
    }

    /// Der private Schlüssel und die Passphrase bleiben nicht im Speicher liegen.
    private func clearImport() {
        importText = ""
        passphrase = ""
        needsPassphrase = false
        errorMessage = nil
    }

    private func startImport() {
        clearImport()
        if let clipboard = UIPasteboard.general.string, clipboard.contains("PRIVATE KEY") { importText = clipboard }
        showImport = true
    }

    private func runImport() {
        let text = importText
        let pass = passphrase.isEmpty ? nil : passphrase
        isWorking = true
        errorMessage = nil
        Task.detached(priority: .userInitiated) {
            let result: Result<SSHKeyRecord, Error> = Result { try SSHKeyStore.importKey(text, passphrase: pass) }
            await MainActor.run {
                isWorking = false
                switch result {
                case .success:
                    showImport = false
                    clearImport()
                    reload()
                case .failure(let error as SSHKeyError) where error == .passphraseRequired:
                    needsPassphrase = true
                    errorMessage = String(localized: "Bitte die Passphrase eingeben.")
                    showImport = true
                case .failure(let error):
                    errorMessage = error.localizedDescription
                    if needsPassphrase { showImport = true }
                }
            }
        }
    }

    private func generate(_ type: SSHKeyType) {
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        isWorking = true
        errorMessage = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try SSHKeyStore.generate(type: type, comment: "kodri@\(device)") }
            await MainActor.run {
                isWorking = false
                if case .failure(let error) = result { errorMessage = error.localizedDescription }
                reload()
            }
        }
    }
}

/// Details eines Schlüssels mit öffentlichem Schlüssel, Kommentar und Teilen.
struct SSHKeyDetailView: View {
    @State var record: SSHKeyRecord
    @State private var savedComment: String?
    var onChange: (SSHKeyRecord) -> Void
    @State private var copied = false

    private var copyTitle: String { copied ? String(localized: "Kopiert") : String(localized: "Kopieren") }

    var body: some View {
        List {
            Section {
                LabeledContent("Typ", value: record.type.label)
                LabeledContent("Erstellt", value: record.created.formatted(date: .abbreviated, time: .shortened))
                TextField("Kommentar", text: $record.comment)
                    .onSubmit(save)
            }
            Section {
                Text(record.fingerprint).font(.code).textSelection(.enabled)
            } header: {
                Text("Fingerprint")
            }
            Section {
                Text(record.publicKeyString)
                    .font(.code)
                    .textSelection(.enabled)
                Button(copyTitle, systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = record.publicKeyString
                    copied = true
                }
                ShareLink(item: record.publicKeyString) { Label("Teilen", systemImage: "square.and.arrow.up") }
            } header: {
                Text("Öffentlicher Schlüssel")
            } footer: {
                Text("GitHub: Settings → SSH and GPG keys · GitLab: Preferences → SSH Keys · Codeberg: Einstellungen → SSH-/GPG-Schlüssel")
            }
        }
        .navigationTitle(record.type.label)
        .onAppear { savedComment = savedComment ?? record.comment }
        .onDisappear(perform: save)
    }

    private func save() {
        guard let savedComment, savedComment != record.comment else { return }
        self.savedComment = record.comment
        onChange(record)
    }
}
