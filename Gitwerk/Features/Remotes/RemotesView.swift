import SwiftUI

struct RemotesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.repositoryStore) private var store
    @Environment(\.openURL) private var openURL
    let model: RepositoryModel

    @State private var editing: RemoteInfo?
    @State private var isAdding = false
    @State private var name = ""
    @State private var url = ""
    @State private var pendingDelete: RemoteInfo?
    @State private var showLFSPattern = false
    @State private var lfsPattern = ""

    var body: some View {
        NavigationStack {
            withDialogs(withToolbar(listContent))
        }
        .presentationDetents([.medium, .large])
    }

    private var listContent: some View {
        List {
            remotesSection
            submodulesSection
            lfsSection
            repositorySection
        }
    }

    // MARK: Remotes

    private var remotesSection: some View {
        Section {
            ForEach(model.remotes) { remote in
                remoteRow(remote)
            }
            Button {
                name = model.remotes.isEmpty ? "origin" : ""
                url = ""
                isAdding = true
            } label: {
                Label("Remote hinzufügen", systemImage: "plus")
            }
        } header: {
            Text("Remotes")
        } footer: {
            Text("HTTPS (Token oder OAuth) und SSH (git@host:pfad) werden unterstützt. Konten und SSH-Schlüssel findest du unter Einstellungen → Konten.")
        }
    }

    private func remoteRow(_ remote: RemoteInfo) -> some View {
        Button {
            name = remote.name
            url = remote.url
            editing = remote
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(remote.name)
                    .foregroundStyle(.primary)
                Text(remote.url)
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button(role: .destructive) { pendingDelete = remote } label: { Label("Löschen", systemImage: "trash") }
                .tint(.red)
        }
        .contextMenu {
            Button { UIPasteboard.general.string = remote.url } label: {
                Label("URL kopieren", systemImage: "doc.on.doc")
            }
            if let web = webURL(for: remote.url) {
                Button { openURL(web) } label: { Label("Im Browser öffnen", systemImage: "safari") }
            }
        }
    }

    // MARK: Submodule

    private var submodulesSection: some View {
        Section {
            ForEach(model.submodules) { submodule in
                submoduleRow(submodule)
            }
            if model.submodules.isEmpty {
                Text("Keine Submodule.").foregroundStyle(.secondary)
            } else {
                Button {
                    Task { await model.updateSubmodules() }
                } label: {
                    Label("Alle aktualisieren", systemImage: "square.stack.3d.down.right")
                }
                .disabled(model.isBusy)
                Button {
                    Task { await model.syncSubmodules() }
                } label: {
                    Label("URLs synchronisieren", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Submodule")
        }
    }

    private func submoduleRow(_ submodule: SubmoduleInfo) -> some View {
        Button {
            // Submodul als eigenes Projekt öffnen.
            let url = model.url.appendingPathComponent(submodule.path)
            dismiss()
            store.pendingOpen = url
        } label: {
            SubmoduleRowLabel(submodule: submodule)
        }
        .disabled(!submodule.isInitialized)
        .swipeActions {
            Button { Task { await model.updateSubmodules(only: submodule.name) } } label: {
                Label("Aktualisieren", systemImage: "arrow.clockwise")
            }
            .tint(Theme.accent)
        }
    }

    // MARK: LFS

    private var lfsSection: some View {
        Section {
            ForEach(model.lfsPatterns, id: \.self) { pattern in
                Label(pattern, systemImage: "shippingbox")
                    .swipeActions {
                        Button(role: .destructive) { Task { await model.untrackLFS(pattern: pattern) } } label: {
                            Label("Entfernen", systemImage: "trash")
                        }
                        .tint(.red)
                    }
            }
            Button {
                lfsPattern = ""
                showLFSPattern = true
            } label: {
                Label("Dateityp mit LFS verwalten", systemImage: "plus")
            }
        } header: {
            Text("Git LFS")
        } footer: {
            Text("Große Dateien (z. B. *.psd, *.mp4) werden als LFS-Objekte gespeichert, beim Checkout automatisch geladen und beim Push hochgeladen.")
        }
    }

    // MARK: Repository

    private var commitsLoadedText: String {
        let suffix = model.hasMoreCommits ? "+" : ""
        return "\(model.commits.count)\(suffix)"
    }

    private var branchesText: String {
        "\(model.localBranches.count) lokal, \(model.remoteBranches.count) remote"
    }

    private var repositorySection: some View {
        Section("Repository") {
            LabeledContent("Branch", value: model.head.displayName)
            if let upstream = model.head.upstream {
                LabeledContent("Upstream", value: upstream)
            }
            LabeledContent("Commits geladen", value: commitsLoadedText)
            LabeledContent("Branches", value: branchesText)
            LabeledContent("Tags", value: "\(model.tags.count)")
            Button {
                if let files = URL(string: "shareddocuments://" + model.url.path) { openURL(files) }
            } label: {
                Label("In der Dateien-App zeigen", systemImage: "folder")
            }
        }
    }

    // MARK: Dialoge

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("Remotes, Submodule & LFS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", role: .close) { dismiss() }
                }
            }
    }

    private var remoteAlertTitle: String { isAdding ? "Remote hinzufügen" : "Remote bearbeiten" }

    private var remoteAlertShown: Binding<Bool> {
        Binding(
            get: { isAdding || editing != nil },
            set: { if !$0 { isAdding = false; editing = nil } }
        )
    }

    private var deleteDialogShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var bannerBinding: Binding<Banner?> {
        Binding(get: { model.banner }, set: { model.banner = $0 })
    }

    private func saveRemote() {
        let newName = name.trimmingCharacters(in: .whitespaces)
        let newURL = url.trimmingCharacters(in: .whitespaces)
        if let remote = editing {
            Task { await model.updateRemote(remote, name: newName, url: newURL) }
        } else {
            Task { await model.addRemote(name: newName, url: newURL) }
        }
    }

    private func addLFSPattern() {
        let pattern = lfsPattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return }
        Task { await model.trackLFS(pattern: pattern) }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .alert(remoteAlertTitle, isPresented: remoteAlertShown) {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("https://…", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Speichern") { saveRemote() }
            }
            .alert("LFS-Muster", isPresented: $showLFSPattern) {
                TextField("*.psd", text: $lfsPattern)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Hinzufügen") { addLFSPattern() }
            } message: {
                Text("Dateimuster wie in .gitattributes, z. B. *.zip oder assets/**")
            }
            .alert("Remote löschen?", isPresented: deleteDialogShown, presenting: pendingDelete) { remote in
                Button("Abbrechen", role: .cancel) {}
                Button("„\(remote.name)“ löschen", role: .destructive) { Task { await model.deleteRemote(remote) } }
            }
            .banner(bannerBinding)
    }

    private func webURL(for remote: String) -> URL? {
        guard var components = URLComponents(string: remote), components.scheme?.hasPrefix("http") == true else { return nil }
        components.user = nil
        components.password = nil
        if components.path.hasSuffix(".git") { components.path = String(components.path.dropLast(4)) }
        return components.url
    }
}


private struct SubmoduleRowLabel: View {
    let submodule: SubmoduleInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(submodule.path)
                if !submodule.isInitialized {
                    Text("nicht initialisiert")
                        .font(.badge)
                        .foregroundStyle(Theme.modified)
                } else if submodule.isModified {
                    Text("geändert")
                        .font(.badge)
                        .foregroundStyle(Theme.modified)
                }
            }
            Text(submodule.url).font(.rowDetail).foregroundStyle(.secondary).lineLimit(1)
            if let head = submodule.headID {
                Text(String(head.prefix(7))).font(.code).foregroundStyle(.tertiary)
            }
        }
    }
}
