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
                Section {
                    emptyState
                }
            }

            ForEach(keys) { key in
                keySection(key)
            }

            addSection

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }

            knownHostsSection
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Kein SSH-Schlüssel", systemImage: "key.horizontal")
        } description: {
            Text("Erzeuge einen Schlüssel oder importiere einen vorhandenen, um Repositories per SSH zu klonen und zu pushen.")
        } actions: {
            Button("Ed25519-Schlüssel erzeugen") { generate(.ed25519) }
                .buttonStyle(.glassProminent)
            Button("Schlüssel importieren") { startImport() }
                .buttonStyle(.glass)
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
                VStack(alignment: .leading, spacing: 4) {
                    Label(key.displayName, systemImage: icon)
                        .font(.headline)
                    Text(key.fingerprint)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Button("Öffentlichen Schlüssel kopieren", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = key.publicKeyString
            }
            .swipeActions {
                Button(role: .destructive) { pendingDelete = key } label: { Label("Löschen", systemImage: "trash") }
            }
        }
    }

    private static func generateTitle(_ type: SSHKeyType) -> String {
        if type == .rsa { return "RSA 4096 Bit" }
        if type == .ed25519 { return "\(type.label) (empfohlen)" }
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
                Label("Schlüssel einfügen …", systemImage: "doc.on.clipboard")
            }
            Button { showFileImporter = true } label: {
                Label("Schlüsseldatei importieren …", systemImage: "folder")
            }
        } footer: {
            Text("Unterstützt: Ed25519, ECDSA (P-256/384/521) und RSA (Anmeldung mit rsa-sha2-512) – im OpenSSH-, PKCS#1-, SEC1- oder PKCS#8-Format, auch mit Passphrase. Alle Schlüssel werden beim Verbinden der Reihe nach angeboten.")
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
                    Text(hostKeyPreview(host))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        KnownHosts.remove(host: host)
                        knownHosts = KnownHosts.all()
                    } label: { Label("Entfernen", systemImage: "trash") }
                }
            }
        } header: {
            Text("Bekannte Hosts")
        } footer: {
            Text("Beim ersten Verbinden wird der Host-Schlüssel gespeichert. Ändert er sich später, bricht Gitwerk die Verbindung zum Schutz ab.")
        }
    }

    private var deleteDialogShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .navigationTitle("SSH-Schlüssel")
            .overlay {
                if isWorking { ProgressView("Schlüssel wird verarbeitet …").padding().glassEffect(.regular, in: .rect(cornerRadius: 16)) }
            }
            .onAppear { reload() }
            .confirmationDialog("Schlüssel löschen?", isPresented: deleteDialogShown,
                                titleVisibility: .visible, presenting: pendingDelete) { key in
                Button("„\(key.displayName)“ löschen", role: .destructive) {
                    SSHKeyStore.delete(key)
                    reload()
                }
            }
            .sheet(isPresented: $showImport) { importSheet }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
                handleFileImport(result)
            }
    }

    private func handleFileImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            importText = text
            passphrase = ""
            needsPassphrase = false
            runImport()
        } else {
            errorMessage = "Datei konnte nicht gelesen werden."
        }
    }

    private var importSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $importText)
                        .font(.caption.monospaced())
                        .frame(minHeight: 200)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } footer: {
                    Text("Inhalt der privaten Schlüsseldatei einfügen, z. B. ~/.ssh/id_ed25519 oder ~/.ssh/id_rsa.")
                }
                if needsPassphrase {
                    Section("Passphrase") {
                        SecureField("Passphrase", text: $passphrase)
                            .textContentType(.password)
                    }
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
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

    private func startImport() {
        let clipboard = UIPasteboard.general.string ?? ""
        importText = clipboard.contains("PRIVATE KEY") ? clipboard : ""
        passphrase = ""
        needsPassphrase = false
        errorMessage = nil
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
                    reload()
                case .failure(let error as SSHKeyError) where error == .passphraseRequired:
                    needsPassphrase = true
                    errorMessage = "Bitte die Passphrase eingeben."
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
            let result = Result { try SSHKeyStore.generate(type: type, comment: "gitwerk@\(device)") }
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
    var onChange: (SSHKeyRecord) -> Void
    @State private var copied = false

    private var copyTitle: String { copied ? "Kopiert" : "Kopieren" }

    var body: some View {
        List {
            Section {
                LabeledContent("Typ", value: record.type.label)
                LabeledContent("Erstellt", value: record.created.formatted(date: .abbreviated, time: .shortened))
                TextField("Kommentar", text: $record.comment)
                    .onSubmit { onChange(record) }
            }
            Section {
                Text(record.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
            } header: {
                Text("Fingerprint")
            }
            Section {
                Text(record.publicKeyString)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                HStack {
                    Button(copyTitle, systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = record.publicKeyString
                        copied = true
                    }
                    .buttonStyle(.glassProminent)
                    ShareLink(item: record.publicKeyString) { Label("Teilen", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.glass)
                }
            } header: {
                Text("Öffentlicher Schlüssel")
            } footer: {
                Text("GitHub: Settings → SSH and GPG keys · GitLab: Preferences → SSH Keys · Codeberg: Einstellungen → SSH-/GPG-Schlüssel")
            }
        }
        .navigationTitle(record.type.label)
        .onDisappear { onChange(record) }
    }
}
