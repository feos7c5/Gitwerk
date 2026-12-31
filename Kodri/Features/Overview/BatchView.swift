import SwiftUI

/// Dieselbe Aktion für mehrere Projekte.
struct BatchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.repositoryStore) private var store
    @Environment(\.appSettings) private var settings
    @State private var selected: Set<URL> = []
    @State private var action: Action = .pull
    @State private var branch = ""
    @State private var results: [URL: Result] = [:]
    @State private var isRunning = false

    enum Action: String, CaseIterable, Identifiable {
        case fetch, pull, push, branch
        var id: String { rawValue }
        var label: String {
            switch self {
            case .fetch: "Fetch"
            case .pull: "Pull"
            case .push: "Push"
            case .branch: "Branch"
            }
        }
        var explanation: String {
            switch self {
            case .fetch: ""
            case .pull: String(localized: "Projekte mit Konflikten werden übersprungen.")
            case .push: ""
            case .branch: ""
            }
        }
    }

    enum Result: Equatable {
        case running, done(String), skipped(String), failed(String)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Aktion", selection: $action) {
                        ForEach(Action.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if !action.explanation.isEmpty { Text(action.explanation) }
                }
                if action == .branch {
                    Section {
                        TextField("Branch", text: $branch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Section {
                    ForEach(store.repositories) { row($0) }
                } header: {
                    HStack {
                        Text("Projekte")
                        Spacer()
                        Button(selected.count == store.repositories.count ? String(localized: "Keins") : String(localized: "Alle")) {
                            selected = selected.count == store.repositories.count ? [] : Set(store.repositories.map(\.url))
                        }
                        .textCase(nil)
                    }
                }
                .disabled(isRunning)
            }
            .navigationTitle("Mehrere Projekte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isRunning {
                        ProgressView()
                    } else {
                        Button("Ausführen") { Task { await run() } }
                            .disabled(selected.isEmpty || (action == .branch && branch.isEmpty))
                    }
                }
            }
        }
        .interactiveDismissDisabled(isRunning)
        .onAppear { selected = Set(store.repositories.map(\.url)) }
        .onChange(of: action) { results = [:] }
    }

    private func row(_ repository: RepositorySummary) -> some View {
        let isSelected = selected.contains(repository.url)
        return Button {
            if isSelected { selected.remove(repository.url) } else { selected.insert(repository.url) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repository.name)
                    resultText(results[repository.url], repository)
                }
                Spacer(minLength: 0)
                resultIcon(results[repository.url])
            }
            .contentShape(.rect)
        }
    }

    private func resultText(_ result: Result?, _ repository: RepositorySummary) -> some View {
        let line: String
        switch result {
        case .done(let text), .skipped(let text), .failed(let text): line = text
        case .running: line = String(localized: "Läuft")
        case nil: line = repository.head.displayName
        }
        return Text(line).font(.rowDetail).foregroundStyle(.secondary).lineLimit(2)
    }

    @ViewBuilder
    private func resultIcon(_ result: Result?) -> some View {
        switch result {
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark").foregroundStyle(Theme.added)
        case .skipped: Image(systemName: "forward.end").foregroundStyle(Theme.modified)
        case .failed: Image(systemName: "xmark").foregroundStyle(Theme.deleted)
        case nil: EmptyView()
        }
    }

    private func run() async {
        if action == .push, settings.confirmPush {
            guard await DeviceAuth.authenticate(reason: String(localized: "Push in mehreren Projekten bestätigen")) else { return }
        }
        isRunning = true
        results = [:]
        let action = self.action, identity = settings.identity, rebase = settings.pullWithRebase
        let name = branch.trimmingCharacters(in: .whitespaces)
        let scan = (UserDefaults.standard.object(forKey: "scanSecrets") as? Bool) ?? true
        let worker = GitWorker(label: "batch")
        for repository in store.repositories where selected.contains(repository.url) {
            let url = repository.url
            results[url] = .running
            do {
                results[url] = try await worker.run {
                    try Self.perform(action, at: url, branch: name, identity: identity, rebase: rebase, scan: scan)
                }
            } catch {
                results[url] = .failed(error.localizedDescription)
            }
        }
        await store.refresh()
        isRunning = false
    }

    nonisolated private static func perform(_ action: Action, at url: URL, branch: String, identity: GitIdentity, rebase: Bool,
                                            scan: Bool) throws -> Result {
        let repository = try GitRepository(at: url)
        let session = RemoteSession(credentialProvider: { CredentialStore.credential(forRemoteURL: $0) })
        if action != .branch, repository.remotes().isEmpty { return .skipped(String(localized: "Kein Server")) }
        switch action {
        case .fetch:
            try repository.fetchAll(session: session)
            let behind = repository.headInfo().behind
            return .done(behind == 0 ? String(localized: "Aktuell") : behind == 1 ? String(localized: "1 neuer Commit") : String(localized: "\(behind) neue Commits"))
        case .pull:
            try repository.fetch(session: session)
            if let preview = try repository.previewUpstream() {
                if preview.isEmpty { return .done(String(localized: "Aktuell")) }
                if preview.needsWarning { return .skipped(String(localized: "Übersprungen, sonst gäbe es Konflikte")) }
            }
            repository.protectWork(String(localized: "Vor dem Pull"))
            return .done(try repository.pull(identity: identity, rebase: rebase, fetchFirst: false, session: session).message)
        case .push:
            let head = repository.headInfo()
            if head.ahead == 0, head.upstream != nil { return .done(String(localized: "Nichts zu pushen")) }
            if scan {
                for sha in try repository.outgoingCommitIDs() {
                    let diffs = try repository.diff(forCommit: sha)
                    if SecretScanner.scan(diffs, commit: sha).isEmpty { continue }
                    return .skipped(String(localized: "Mögliches Passwort oder Schlüssel gefunden, bitte einzeln pushen"))
                }
            }
            try repository.push(session: session)
            return .done(String(localized: "Gepusht"))
        case .branch:
            let all = try repository.branches()
            if all.contains(where: { $0.isHead && $0.name == branch }) { return .done(String(localized: "Schon auf \(branch)")) }
            if all.contains(where: { !$0.isRemote && $0.name == branch }) {
                try repository.checkout(localBranch: branch)
            } else if let remote = all.first(where: { $0.isRemote && $0.shortName == branch }) {
                try repository.checkout(remoteBranch: remote.name)
            } else {
                return .skipped(String(localized: "Branch gibt es hier nicht"))
            }
            return .done(String(localized: "Gewechselt"))
        }
    }
}
