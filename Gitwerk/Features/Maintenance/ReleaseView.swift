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
    private var client: ForgeClient? { model.team.client.flatMap { $0.isAuthenticated ? $0 : nil } }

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
                Text(commits.count == 1 ? "1 Commit seit der letzten Version." : "\(commits.count) Commits seit der letzten Version.")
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
        if model.remotes.isEmpty { return "Ohne Server wird nur der Tag in diesem Projekt angelegt." }
        if client == nil { return "Commits und Tag werden gepusht. Für eine Release-Seite verbinde ein Konto." }
        return "Commits und Tag werden gepusht, danach erstellt Gitwerk die Release-Seite."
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
                error = "In den Commits steckt vielleicht ein Passwort oder Schlüssel. Prüfe das zuerst mit einem normalen Push."
                return
            }
            if settings.confirmPush {
                guard await DeviceAuth.authenticate(reason: "Release bestätigen") else { return }
            }
        }
        let name = tag
        guard await model.publishTag(name: name, message: notes.isEmpty ? name : notes, identity: settings.identity) else {
            if model.tags.contains(where: { $0.name == name }) { publishedTag = name }
            error = model.banner?.message ?? "Der Tag konnte nicht übertragen werden."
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
            self.error = "Der Tag ist gepusht, die Release-Seite fehlt noch: \(error.localizedDescription)"
        }
    }
}

/// Versionsnummern nach dem Muster 1.2.3, mit oder ohne „v“.
enum SemanticVersion {
    static func parse(_ tag: String) -> [Int]? {
        let core = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        let numbers = parts.compactMap { $0 }
        return numbers.count == 2 ? numbers + [0] : numbers
    }

    static func latest(in tags: [String]) -> String? {
        tags.compactMap { tag in parse(tag).map { (tag, $0) } }
            .max { $0.1.lexicographicallyPrecedes($1.1) }?.0
    }

    /// Bruch → große Stelle, neue Funktion → mittlere, sonst die kleine. Vor 1.0 rückt alles eine Stelle nach hinten.
    static func next(after tag: String?, commits: [CommitInfo]) -> String {
        guard let tag, var numbers = parse(tag) else { return "v1.0.0" }
        let entries = commits.map(ReleaseNotes.Entry.init)
        var position = entries.contains(where: \.isBreaking) ? 0 : entries.contains { $0.type == "feat" } ? 1 : 2
        if numbers[0] == 0, position < 2 { position += 1 }
        numbers[position] += 1
        for index in numbers.indices where index > position { numbers[index] = 0 }
        return (tag.hasPrefix("v") ? "v" : "") + numbers.map(String.init).joined(separator: ".")
    }
}

/// Notizen aus Commits im Format „feat(bereich): Text“.
enum ReleaseNotes {
    struct Entry {
        var type = ""
        var text: String
        var isBreaking: Bool

        init(_ commit: CommitInfo) {
            text = commit.summary
            isBreaking = commit.message.contains("BREAKING CHANGE")
            guard let colon = commit.summary.range(of: ": ") else { return }
            var head = commit.summary[..<colon.lowerBound]
            if head.hasSuffix("!") {
                head = head.dropLast()
                isBreaking = true
            }
            let name = head.prefix { $0 != "(" }
            guard !name.isEmpty, name.count <= 10, name.allSatisfy({ $0.isLetter && $0.isLowercase }) else { return }
            type = String(name)
            text = String(commit.summary[colon.upperBound...])
        }
    }

    static func text(for commits: [CommitInfo]) -> String {
        let entries = commits.filter { !$0.summary.hasPrefix("Merge ") }.map(Entry.init)
        let internalTypes: Set<String> = ["chore", "ci", "test", "build", "style", "refactor", "docs"]
        func section(_ title: String, _ items: [Entry]) -> String? {
            items.isEmpty ? nil : "## \(title)\n" + items.map { "- \($0.text)" }.joined(separator: "\n")
        }
        return [
            section("Breaking changes", entries.filter(\.isBreaking)),
            section("Features", entries.filter { !$0.isBreaking && $0.type == "feat" }),
            section("Fixes", entries.filter { !$0.isBreaking && $0.type == "fix" }),
            section("Other changes", entries.filter { !$0.isBreaking && !["feat", "fix"].contains($0.type) && !internalTypes.contains($0.type) }),
        ].compactMap { $0 }.joined(separator: "\n\n")
    }
}
