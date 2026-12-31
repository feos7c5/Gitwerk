import SwiftUI

/// Nächste Version veröffentlichen: Nummer und Notizen kommen als Vorschlag aus den Commits.
struct ReleaseView: View {
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appSettings) private var settings
    @State private var commits: [CommitInfo] = []
    @State private var lastTag: String?
    @State private var version = ""
    @State private var notes = ""
    @State private var isPrerelease = false
    @State private var isLoading = true
    @State private var isPublishing = false
    @State private var error: String?
    /// Tag, der in diesem Blatt schon angelegt wurde – ein zweiter Versuch macht dort weiter.
    @State private var publishedTag: String?
    @State private var release: ForgeRelease?

    private var tag: String { version.trimmingCharacters(in: .whitespaces) }
    private var isTaken: Bool { tag != publishedTag && model.tags.contains { $0.name == tag } }
    /// Nur mit verbundenem Konto entsteht auch eine Release-Seite, sonst bleibt es beim Tag.
    private var client: ForgeClient? { model.team.client.flatMap { $0.isAuthenticated && $0.repo.kind.hasReleases ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form {
                if let release {
                    Section {
                        Label("\(release.name) ist veröffentlicht", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.added)
                        if let url = release.url {
                            Link(destination: url) { Label("Release ansehen", systemImage: "safari") }
                        }
                    }
                } else {
                    form
                }
            }
            .overlay { if isLoading { ProgressView() } }
            .navigationTitle("Neues Release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }.disabled(isPublishing)
                }
                if release == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if isPublishing {
                            ProgressView()
                        } else {
                            Button("Veröffentlichen") { Task { await publish() } }
                                .disabled(tag.isEmpty || isTaken || isLoading || model.isBusy)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isPublishing)
        .task { await prepare() }
    }

    @ViewBuilder
    private var form: some View {
        Section {
            LabeledContent("Version") {
                TextField("v1.0.0", text: $version)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if let lastTag { LabeledContent("Bisher", value: lastTag) }
            if client != nil, model.team.forge?.kind != .gitlab { Toggle("Vorabversion", isOn: $isPrerelease) }
        } footer: {
            if isTaken {
                Text("Diese Version gibt es schon.").foregroundStyle(Theme.deleted)
            } else if !isLoading {
                Text(commits.count == 1 ? String(localized: "1 Commit seit der letzten Version.") : String(localized: "\(commits.count) Commits seit der letzten Version."))
            }
        }
        Section("Was ist neu") {
            TextEditor(text: $notes).frame(minHeight: 220)
        }
        Section {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.deleted)
            }
        } footer: {
            Text(explanation)
        }
    }

    private var explanation: String {
        if model.remotes.isEmpty { return String(localized: "Nur der Tag wird angelegt.") }
        if client == nil, model.team.forge?.kind.hasReleases ?? true { return String(localized: "Commits und Tag werden gepusht. Für eine Release-Seite verbinde ein Konto.") }
        return String(localized: "Commits und Tag werden gepusht.")
    }

    private func prepare() async {
        lastTag = SemanticVersion.latest(in: model.tags.map(\.name))
        commits = await model.commits(sinceTag: lastTag)
        version = SemanticVersion.next(after: lastTag, commits: commits)
        notes = ReleaseNotes.text(for: commits)
        isLoading = false
    }

    private func publish() async {
        isPublishing = true
        error = nil
        defer { isPublishing = false }
        if !model.remotes.isEmpty {
            if settings.scanSecrets, !(await model.outgoingSecrets()).isEmpty {
                error = String(localized: "In den Commits steckt vielleicht ein Passwort oder Schlüssel. Prüfe das zuerst mit einem normalen Push.")
                return
            }
            if settings.confirmPush {
                guard await DeviceAuth.authenticate(reason: String(localized: "Release bestätigen")) else { return }
            }
        }
        let name = tag
        guard await model.publishTag(name: name, message: notes.isEmpty ? name : notes, identity: settings.identity) else {
            if model.tags.contains(where: { $0.name == name }) { publishedTag = name }
            error = model.banner?.message ?? String(localized: "Der Tag konnte nicht übertragen werden.")
            return
        }
        publishedTag = name
        guard let client else {
            release = ForgeRelease(name: name, url: nil)
            return
        }
        do {
            release = try await client.createRelease(tag: name, title: name, notes: notes, isPrerelease: isPrerelease)
        } catch {
            self.error = String(localized: "Der Tag ist gepusht, die Release-Seite fehlt noch: \(error.localizedDescription)")
        }
    }
}
