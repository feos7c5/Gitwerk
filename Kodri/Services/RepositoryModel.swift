import Foundation
import Observation
import SwiftUI

/// Hinweisbanner (Erfolg oder Fehler), das über dem Inhalt eingeblendet wird.
struct Banner: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

/// Zustand und Aktionen eines geöffneten Repositories.
@MainActor
@Observable
final class RepositoryModel {
    let url: URL
    var name: String { url.lastPathComponent }

    private(set) var head = HeadInfo.empty
    private(set) var status: [StatusEntry] = [] { didSet { sortStatus() } }
    private(set) var conflicted: [StatusEntry] = []
    private(set) var staged: [StatusEntry] = []
    private(set) var unstaged: [StatusEntry] = []
    private(set) var untracked: [StatusEntry] = []
    private var statusByPath: [String: StatusEntry] = [:]
    private var changedFolders: Set<String> = []
    private(set) var branches: [BranchInfo] = []
    private(set) var tags: [TagInfo] = []
    private(set) var remotes: [RemoteInfo] = []
    private(set) var stashes: [StashInfo] = []
    private(set) var commits: [CommitInfo] = []
    private(set) var hasMoreCommits = true
    private(set) var isLoaded = false
    private(set) var submodules: [SubmoduleInfo] = []
    private(set) var rebaseProgress: RebaseProgress?
    private(set) var lfsPatterns: [String] = []
    private(set) var hasRebaseBackup = false
    /// Pausierter interaktiver Rebase (bei Konflikt).
    private(set) var interactiveRebase: InteractiveRebaseProgress?
    /// Wohin der Sync-Knopf synchronisiert (Name des Remotes).
    private(set) var syncTarget: String?
    /// Ziele, die bei jedem Push automatisch mitgesichert werden.
    private(set) var mirrorTargets: Set<String> = []

    /// Wird gesetzt, wenn der Commit-Dialog geöffnet werden soll (z. B. nach Squash).
    var requestCommitComposer = false

    /// Name der laufenden Operation (für Fortschrittsanzeige), nil wenn untätig.
    private(set) var activity: String?
    private(set) var transfer: TransferStats?
    var banner: Banner?

    /// Nachricht, die z. B. nach einem Revert vorbelegt wird.
    var draftCommitMessage = ""

    /// Pull Requests, Issues und CI des Hosting-Dienstes.
    let team = TeamModel()

    /// Wird gesetzt, wenn eine Anmeldung fehlt – die Oberfläche bietet dann „Konto verbinden“ an.
    var accountRequest: AccountRequest?

    struct AccountRequest: Identifiable {
        let id = UUID()
        let host: String?
    }

    /// Host des Remotes „origin“ (bzw. des ersten Remotes), z. B. „github.com“.
    var remoteHost: String? {
        let remote = remotes.first { $0.name == "origin" } ?? remotes.first
        guard let url = remote?.url else { return nil }
        return ForgeRepo.host(of: url)
    }

    /// Ein Pull oder Merge würde Konflikte bringen – die Oberfläche fragt nach.
    var mergeWarning: MergeWarning?

    struct MergeWarning: Identifiable {
        enum Action { case pull(rebase: Bool), merge(BranchInfo) }
        let id = UUID()
        let preview: MergePreview
        let action: Action
    }

    /// Warnung des Geheimnis-Scanners vor einem Push.
    var secretWarning: SecretWarning?

    struct SecretWarning: Identifiable {
        let id = UUID()
        let findings: [SecretFinding]
        let force: Bool
    }

    @ObservationIgnored private let worker: GitWorker
    @ObservationIgnored private var cancelToken: CancelToken?
    @ObservationIgnored private let pageSize = 100
    @ObservationIgnored private var isLoadingMore = false

    init(url: URL) {
        self.url = url
        worker = GitWorker(label: url.lastPathComponent)
    }

    var localBranches: [BranchInfo] { branches.filter { !$0.isRemote } }
    var remoteBranches: [BranchInfo] { branches.filter(\.isRemote) }
    var isBusy: Bool { activity != nil }

    func statusFor(relativePath: String) -> StatusEntry? { statusByPath[relativePath] }

    /// Einmal je Änderung sortiert, damit Listen nicht bei jeder Zeile alles durchsuchen.
    private func sortStatus() {
        conflicted = status.filter(\.isConflicted)
        staged = status.filter(\.isStaged)
        unstaged = status.filter(\.hasUnstagedChanges)
        untracked = status.filter(\.isUntracked)
        statusByPath = Dictionary(status.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        changedFolders = []
        for entry in status {
            var folder = (entry.path as NSString).deletingLastPathComponent
            while !folder.isEmpty, changedFolders.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
        }
    }

    /// Hat das Verzeichnis (relativ) geänderte Dateien?
    func directoryHasChanges(_ relativePath: String) -> Bool { changedFolders.contains(relativePath) }

    func refresh() async {
        let limit = max(pageSize, commits.count)
        do {
            try await read { repo -> @MainActor (RepositoryModel) -> Void in
                let head = repo.headInfo(), status = (try? repo.status()) ?? [], branches = (try? repo.branches()) ?? []
                let tags = repo.tags(), remotes = repo.remotes(), stashes = repo.stashes(), submodules = repo.submodules()
                let commits = (try? repo.log(limit: limit)) ?? []
                let rebase = repo.rebaseProgress(), interactive = repo.interactiveRebaseProgress(), backup = repo.hasRebaseBackup
                let patterns = GitLFS.trackedPatterns(workingDirectory: repo.workingDirectory)
                let target = repo.defaultRemoteName(), mirrors = Set(repo.mirrorRemoteNames())
                return { model in
                    model.set(\.head, head)
                    model.set(\.status, status)
                    model.set(\.branches, branches)
                    model.set(\.tags, tags)
                    model.set(\.remotes, remotes)
                    model.set(\.stashes, stashes)
                    model.set(\.commits, commits)
                    model.set(\.submodules, submodules)
                    model.set(\.rebaseProgress, rebase)
                    model.set(\.interactiveRebase, interactive)
                    model.set(\.hasRebaseBackup, backup)
                    model.set(\.lfsPatterns, patterns)
                    model.set(\.syncTarget, target)
                    model.set(\.mirrorTargets, mirrors)
                    model.set(\.hasMoreCommits, commits.count >= limit)
                }
            }(self)
            FileProviderBridge.signalChanges()
            WidgetBridge.update(url: url, head: head, changes: status.count)
        } catch {
            show(error)
        }
        set(\.isLoaded, true)
    }

    /// Schreibt nur echte Änderungen, sonst würde jedes Neuladen alle Ansichten neu zeichnen.
    private func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<RepositoryModel, Value>, _ value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    /// Liest auf der Hintergrund-Queue des Projekts.
    private func read<T>(_ work: @escaping (GitRepository) throws -> T) async throws -> T {
        let url = self.url
        return try await worker.run { try work(GitRepository(at: url)) }
    }

    /// Wie `read`; ein Fehler erscheint als Hinweis.
    private func readOrShow<T>(_ empty: T, _ work: @escaping (GitRepository) throws -> T) async -> T {
        do {
            return try await read(work)
        } catch {
            show(error)
            return empty
        }
    }

    func refreshStatus() async {
        guard let (newHead, newStatus) = try? await read({ (repo) in (repo.headInfo(), try repo.status()) }) else { return }
        set(\.head, newHead)
        set(\.status, newStatus)
        WidgetBridge.update(url: url, head: head, changes: status.count)
    }

    func loadMoreCommits() async {
        guard hasMoreCommits, !isLoadingMore, activity == nil else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let skip = commits.count, size = pageSize, newest = commits.first
        guard let more = try? await read({ try $0.log(limit: size, skip: skip) }), commits.count == skip, commits.first == newest else { return }
        commits.append(contentsOf: more)
        hasMoreCommits = more.count >= size
    }

    func show(_ error: Error) {
        banner = Banner(message: error.localizedDescription, isError: true)
    }

    func show(message: String) {
        banner = Banner(message: message, isError: false)
    }

    /// Führt eine lokale Git-Operation aus, zeigt Erfolg/Fehler und lädt danach neu.
    @discardableResult
    private func perform<T>(_ title: String, success: String? = nil,
                            fullRefresh: Bool = true,
                            _ work: @escaping (GitRepository) throws -> T) async -> T? {
        activity = title
        defer { activity = nil }
        do {
            let value = try await read(work)
            if let success { show(message: success) }
            if fullRefresh { await refresh() } else { await refreshStatus() }
            return value
        } catch {
            show(error)
            await refresh()
            return nil
        }
    }

    /// Führt eine Netzwerkoperation mit Zugangsdaten, Fortschritt und Abbruch aus.
    @discardableResult
    private func performRemote<T>(_ title: String, success: ((T) -> String?)? = nil,
                                  _ work: @escaping (GitRepository, RemoteSession) throws -> T) async -> T? {
        activity = title
        transfer = nil
        let token = CancelToken()
        cancelToken = token
        let live = LiveActivityHandle(operation: title, repository: name, symbol: LiveActivityHandle.symbol(for: title))
        defer {
            activity = nil
            transfer = nil
            cancelToken = nil
        }
        let session = RemoteSession(
            credentialProvider: { CredentialStore.credential(forRemoteURL: $0) },
            progressHandler: { [weak self] stats in
                Task { @MainActor in
                    self?.transfer = stats
                    live.update(stats)
                }
            },
            isCancelled: { token.isCancelled }
        )
        do {
            let value = try await read { try work($0, session) }
            let message = success?(value)
            if let message { show(message: message) }
            live.finish(message: message ?? String(localized: "Abgeschlossen"), isError: false)
            await refresh()
            return value
        } catch {
            show(error)
            live.finish(message: error.localizedDescription, isError: true)
            if let gitError = error as? GitError, gitError.kind == .authentication {
                accountRequest = AccountRequest(host: remoteHost)
            }
            await refresh()
            return nil
        }
    }

    func cancelRemoteOperation() {
        cancelToken?.cancel()
    }

    func stage(_ entries: [StatusEntry]) async {
        let paths = entries.map(\.path)
        await perform(String(localized: "Stagen"), fullRefresh: false) { try $0.stage(paths: paths) }
    }

    func stageAll() async {
        await perform(String(localized: "Alles stagen"), fullRefresh: false) { try $0.stageAll() }
    }

    func unstage(_ entries: [StatusEntry]) async {
        let paths = entries.map(\.path)
        await perform("Unstagen", fullRefresh: false) { try $0.unstage(paths: paths) }
    }

    func unstageAll() async {
        let paths = staged.map(\.path)
        guard !paths.isEmpty else { return }
        await perform("Unstagen", fullRefresh: false) { try $0.unstage(paths: paths) }
    }

    func discard(_ entries: [StatusEntry]) async {
        await perform(String(localized: "Verwerfen"), success: String(localized: "Änderungen verworfen."), fullRefresh: false) {
            $0.protectWork(String(localized: "Vor dem Verwerfen"))
            try $0.discard(entries: entries)
        }
    }

    func commit(message: String, amend: Bool, stageAllFirst: Bool, identity: GitIdentity, pushAfterwards: Bool,
                secretsAcknowledged: Bool = false) async -> Bool {
        let replacesPushedCommit = amend && head.upstream != nil && head.ahead == 0 && head.behind == 0
        let result = await perform("Commit", success: amend ? String(localized: "Commit geändert.") : String(localized: "Commit erstellt.")) { repo -> String in
            if stageAllFirst { try repo.stageAll() }
            return try repo.commit(message: message, identity: identity, amend: amend)
        }
        guard result != nil else { return false }
        draftCommitMessage = ""
        if pushAfterwards {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                await self.push(force: replacesPushedCommit, checkSecrets: !secretsAcknowledged)
            }
        }
        return true
    }

    func diff(for entry: StatusEntry, staged: Bool) async -> FileDiff? {
        let path = entry.path
        return await readOrShow(nil) { try $0.workingDiff(path: path, staged: staged) }
    }

    func diff(forCommit sha: String) async -> [FileDiff] {
        return await readOrShow([]) { try $0.diff(forCommit: sha) }
    }

    func fetch() async {
        await performRemote("Fetch", success: { _ in String(localized: "Fetch abgeschlossen.") }) { repo, session in
            try repo.fetchAll(session: session)
        }
    }

    /// Holt neue Commits. Gäbe es dabei Konflikte, wird erst gefragt (`mergeWarning`) und nichts verändert.
    func pull(identity: GitIdentity, rebase: Bool = false, ignoringConflicts: Bool = false) async {
        enum Outcome { case done(GitRepository.PullResult), warning(MergePreview) }
        let outcome = await performRemote(rebase ? "Pull (Rebase)" : "Pull") { repo, session -> Outcome in
            try repo.fetch(session: session)
            if !ignoringConflicts, let preview = try? repo.previewUpstream(), preview.needsWarning { return .warning(preview) }
            repo.protectWork(String(localized: "Vor dem Pull"))
            return .done(try repo.pull(identity: identity, rebase: rebase, session: session))
        }
        switch outcome {
        case .done(let result): banner = Banner(message: result.message, isError: result.hasConflicts)
        case .warning(let preview): mergeWarning = MergeWarning(preview: preview, action: .pull(rebase: rebase))
        case nil: break
        }
    }

    /// Setzt eine Aktion nach der Konflikt-Warnung trotzdem fort.
    func proceed(_ warning: MergeWarning, identity: GitIdentity) async {
        switch warning.action {
        case .pull(let rebase): await pull(identity: identity, rebase: rebase, ignoringConflicts: true)
        case .merge(let branch): await merge(branch, identity: identity, ignoringConflicts: true)
        }
    }

    /// Was der nächste Pull bringt, ohne etwas zu ändern.
    func incoming() async -> MergePreview? {
        (try? await read { try $0.previewUpstream() }) ?? nil
    }

    func push(force: Bool = false, checkSecrets: Bool = true) async {
        guard !isBusy else { return }
        let defaults = UserDefaults.standard
        if checkSecrets, defaults.isOn("scanSecrets") {
            let findings = await outgoingSecrets()
            if !findings.isEmpty {
                secretWarning = SecretWarning(findings: findings, force: force)
                return
            }
        }
        if defaults.bool(forKey: "confirmPush") {
            let reason = force ? String(localized: "Force-Push zum Server bestätigen") : String(localized: "Push zum Server bestätigen")
            guard await DeviceAuth.authenticate(reason: reason) else {
                show(message: String(localized: "Push abgebrochen."))
                return
            }
        }
        await performRemote(force ? "Force-Push" : "Push", success: { (report: MirrorReport) in report.message }) { repo, session in
            try repo.push(force: force, session: session)
            let primary = repo.defaultRemoteName()
            var report = MirrorReport()
            for mirror in repo.mirrorRemoteNames() where mirror != primary {
                session.reset()
                do {
                    try repo.push(force: force, remoteName: mirror, updatesUpstream: false, session: session)
                    report.saved.append(mirror)
                } catch {
                    report.failed.append("\(mirror): \(error.localizedDescription)")
                }
            }
            return report
        }
    }

    /// Sucht in allen noch nicht gepushten Commits nach Geheimnissen.
    func outgoingSecrets() async -> [SecretFinding] {
        activity = String(localized: "Sicherheitsprüfung")
        defer { activity = nil }
        return (try? await read { repo -> [SecretFinding] in
            var findings: [SecretFinding] = []
            for sha in try repo.outgoingCommitIDs() {
                findings += SecretScanner.scan(try repo.diff(forCommit: sha), commit: sha)
                if findings.count >= 50 { break }
            }
            return findings
        }) ?? []
    }

    /// Sucht in den Änderungen des nächsten Commits nach Geheimnissen.
    func stagedSecrets(includeUnstaged: Bool) async -> [SecretFinding] {
        SecretScanner.scan(await diffsForCommit(includeUnstaged: includeUnstaged))
    }

    func checkout(_ branch: BranchInfo) async {
        let name = branch.name
        if branch.isRemote {
            await perform("Checkout", success: String(localized: "Zu \(branch.shortName) gewechselt.")) { try $0.checkout(remoteBranch: name) }
        } else {
            await perform("Checkout", success: String(localized: "Zu \(name) gewechselt.")) { try $0.checkout(localBranch: name) }
        }
    }

    func createBranch(name: String, from sha: String?, checkout: Bool) async {
        await perform(String(localized: "Branch anlegen"), success: String(localized: "Branch „\(name)“ angelegt.")) {
            try $0.createBranch(name: name, from: sha, checkout: checkout)
        }
    }

    func deleteBranch(_ branch: BranchInfo) async {
        let name = branch.name
        let remote = branch.isRemote
        await perform(String(localized: "Branch löschen"), success: String(localized: "Branch „\(name)“ gelöscht.")) {
            try $0.deleteBranch(name: name, isRemote: remote)
        }
    }

    func renameBranch(_ branch: BranchInfo, to newName: String) async {
        let old = branch.name
        await perform(String(localized: "Umbenennen"), success: String(localized: "Branch umbenannt.")) { try $0.renameBranch(from: old, to: newName) }
    }

    func merge(_ branch: BranchInfo, identity: GitIdentity, ignoringConflicts: Bool = false) async {
        let ref = branch.fullReferenceName
        let display = branch.name
        if !ignoringConflicts {
            if let preview = try? await read({ try $0.previewMerge(reference: ref, name: display) }), preview.needsWarning {
                mergeWarning = MergeWarning(preview: preview, action: .merge(branch))
                return
            }
        }
        let outcome = await perform("Merge") { try $0.merge(referenceName: ref, displayName: display, identity: identity) }
        if let outcome { banner = Banner(message: outcome.message, isError: outcome == .conflicts) }
    }

    func abortMerge() async {
        if interactiveRebase != nil {
            await abortInteractiveRebase()
            return
        }
        let isRebase = head.state == .rebase
        await perform(String(localized: "Abbrechen"), success: String(localized: "Vorgang abgebrochen.")) { repo in
            repo.protectWork(String(localized: "Vor dem Abbrechen"))
            if isRebase { try repo.rebaseAbort() } else { try repo.abortMerge() }
        }
    }

    func setUpstream(_ branch: BranchInfo, upstream: String?) async {
        let name = branch.name
        await perform("Upstream", success: String(localized: "Upstream gesetzt.")) { try $0.setUpstream(branch: name, upstream: upstream) }
    }

    func createTag(name: String, sha: String?, message: String?, identity: GitIdentity) async {
        await perform(String(localized: "Tag anlegen"), success: String(localized: "Tag „\(name)“ angelegt.")) {
            try $0.createTag(name: name, sha: sha, message: message, identity: identity)
        }
    }

    func deleteTag(_ tag: TagInfo) async {
        let name = tag.name
        await perform(String(localized: "Tag löschen"), success: String(localized: "Tag gelöscht.")) { try $0.deleteTag(name: name) }
    }

    func reset(to commit: CommitInfo, mode: ResetMode) async {
        let sha = commit.id
        await perform("Reset", success: String(localized: "Auf \(commit.shortID) zurückgesetzt.")) {
            $0.protectWork(String(localized: "Vor dem Zurücksetzen"))
            try $0.reset(to: sha, mode: mode)
        }
    }

    func revert(_ commit: CommitInfo) async {
        let sha = commit.id
        let result = await perform("Revert", success: String(localized: "Revert vorbereitet – bitte committen.")) { try $0.revert(sha) }
        if result != nil {
            draftCommitMessage = "Revert \"\(commit.summary)\"\n\nThis reverts commit \(commit.id)."
        }
    }

    func checkoutDetached(_ commit: CommitInfo) async {
        let sha = commit.id
        await perform("Checkout", success: String(localized: "\(commit.shortID) ausgecheckt (losgelöster HEAD).")) { try $0.checkoutDetached(sha) }
    }

    func stash(message: String, includeUntracked: Bool, identity: GitIdentity) async {
        await perform("Stash", success: String(localized: "Änderungen gestasht.")) {
            try $0.stashSave(message: message, identity: identity, includeUntracked: includeUntracked)
        }
    }

    func popStash(_ stash: StashInfo) async {
        let index = stash.index
        await perform(String(localized: "Stash anwenden"), success: String(localized: "Stash angewendet.")) {
            $0.protectWork(String(localized: "Vor dem Stash"))
            try $0.stashPop(index: index)
        }
    }

    func dropStash(_ stash: StashInfo) async {
        let index = stash.index
        await perform(String(localized: "Stash löschen"), success: String(localized: "Stash gelöscht.")) { try $0.stashDrop(index: index) }
    }

    func addRemote(name: String, url remoteURL: String) async {
        await perform("Remote", success: String(localized: "Remote „\(name)“ hinzugefügt.")) { try $0.addRemote(name: name, url: remoteURL) }
    }

    func updateRemote(_ remote: RemoteInfo, name: String, url remoteURL: String) async {
        let oldName = remote.name
        await perform("Remote", success: String(localized: "Remote gespeichert.")) { repo in
            if remoteURL != remote.url { try repo.setRemoteURL(name: oldName, url: remoteURL) }
            if name != oldName {
                let wasTarget = repo.configString(GitRepository.syncTargetKey) == oldName
                try repo.renameRemote(from: oldName, to: name)
                if wasTarget { try repo.setConfigString(GitRepository.syncTargetKey, name) }
            }
        }
    }

    func deleteRemote(_ remote: RemoteInfo) async {
        let name = remote.name
        let remoteURL = remote.url
        await perform("Remote", success: String(localized: "Ziel „\(name)“ entfernt.")) {
            try $0.deleteRemote(name: name)
            LocalRemoteAccess.forget(remoteURL)
        }
    }

    /// Macht ein Ziel zum Haupt-Ziel des Sync-Knopfs.
    func setSyncTarget(_ name: String) async {
        await performRemote(String(localized: "Ziel wechseln"), success: { (_: Void) in String(localized: "Synchronisiert jetzt mit „\(name)“.") }) { repo, session in
            try repo.setConfigString(GitRepository.syncTargetKey, name)
            try? repo.fetch(remoteName: name, session: session)
            try repo.alignUpstream(to: name)
        }
    }

    func setMirror(_ name: String, enabled: Bool) async {
        let message = enabled ? String(localized: "„\(name)“ wird bei jedem Push mitgesichert.") : String(localized: "„\(name)“ wird nicht mehr automatisch gesichert.")
        await perform(String(localized: "Sicherung"), success: message) { try $0.setMirror(name, enabled: enabled) }
    }

    /// Fügt ein Server-Ziel hinzu (GitHub, GitLab, eigener Server …).
    @discardableResult
    func addSyncTarget(name: String, url remoteURL: String, makePrimary: Bool, mirror: Bool) async -> Bool {
        let added = await perform(String(localized: "Ziel hinzufügen")) { repo -> Bool in
            try repo.addRemote(name: name, url: remoteURL)
            if mirror { try repo.setMirror(name, enabled: true) }
            return true
        } ?? false
        guard added else { return false }
        if makePrimary {
            await setSyncTarget(name)
        } else {
            show(message: String(localized: "Ziel „\(name)“ hinzugefügt."))
        }
        return true
    }

    /// Fügt einen Ordner als Ziel hinzu (iCloud Drive, USB-Stick, Netzlaufwerk …) und sichert gleich den aktuellen Stand dorthin.
    @discardableResult
    func addFolderTarget(name: String, folder: URL, makePrimary: Bool, mirror: Bool) async -> Bool {
        let projectName = self.name
        let added = await perform(String(localized: "Ordner vorbereiten")) { repo -> Bool in
            let started = folder.startAccessingSecurityScopedResource()
            defer { if started { folder.stopAccessingSecurityScopedResource() } }
            let target = try GitRepository.prepareFolderTarget(in: folder, projectName: projectName, branch: repo.headInfo().branchName ?? "main")
            try LocalRemoteAccess.remember(target)
            try repo.addRemote(name: name, url: target.path)
            if mirror { try repo.setMirror(name, enabled: true) }
            if makePrimary { try repo.setConfigString(GitRepository.syncTargetKey, name) }
            return true
        } ?? false
        guard added else { return false }
        guard !head.isUnborn, head.branchName != nil else { return true }
        await performRemote(String(localized: "Sichern"), success: { (_: Void) in String(localized: "Ordner „\(folder.lastPathComponent)“ ist eingerichtet und der Stand gesichert.") }) { repo, session in
            try repo.push(remoteName: name, updatesUpstream: makePrimary, session: session)
        }
        return true
    }

    func rebase(onto branch: BranchInfo, identity: GitIdentity) async {
        let reference = branch.fullReferenceName
        report(await perform("Rebase") { try $0.rebase(onto: reference, identity: identity) })
    }

    private func report(_ outcome: RebaseOutcome?) {
        if let outcome { banner = Banner(message: outcome.message, isError: outcome.hasConflicts) }
    }

    func rebaseContinue(identity: GitIdentity) async {
        report(await perform(String(localized: "Rebase fortsetzen")) { try $0.rebaseContinue(identity: identity) })
    }

    func rebaseSkip(identity: GitIdentity) async {
        report(await perform(String(localized: "Überspringen")) { try $0.rebaseSkip(identity: identity) })
    }

    func cherryPick(_ commit: CommitInfo, identity: GitIdentity) async {
        let sha = commit.id
        let clean = await perform("Cherry-Pick") { try $0.cherryPick(sha, identity: identity) }
        if let clean {
            banner = clean
                ? Banner(message: String(localized: "\(commit.shortID) übernommen."), isError: false)
                : Banner(message: String(localized: "Konflikte beim Cherry-Pick. Bitte lösen und committen."), isError: true)
            if !clean { draftCommitMessage = commit.message }
        }
    }

    /// Fasst Commits ab `commit` bis HEAD zusammen und öffnet den Commit-Dialog.
    func squash(from commit: CommitInfo) async {
        let sha = commit.id
        let message = await perform(String(localized: "Zusammenfassen")) { try $0.prepareSquash(from: sha) }
        if let message {
            draftCommitMessage = message
            requestCommitComposer = true
        }
    }

    /// Liefert Basis und Commits, wenn ab `commit` (einschließlich) bearbeitet werden soll.
    func interactiveRebasePlan(from commit: CommitInfo) async -> (base: String, commits: [CommitInfo])? {
        guard let base = commit.parentIDs.first else {
            show(GitError(String(localized: "Der erste Commit eines Repositories kann nicht neu geschrieben werden.")))
            return nil
        }
        let commits: [CommitInfo]? = await readOrShow(nil) { try $0.commits(after: base) }
        return commits.map { (base, $0) }
    }

    func interactiveRebase(base: String, todo: [RebaseTodoItem], identity: GitIdentity) async -> Bool {
        let result = await perform(String(localized: "Interaktiver Rebase")) {
            try $0.interactiveRebase(base: base, todo: todo, identity: identity)
        }
        guard let result else { return false }
        report(result)
        return true
    }

    /// Nach dem Lösen eines Konflikts weitermachen.
    func continueInteractiveRebase(identity: GitIdentity) async {
        let result = await perform(String(localized: "Rebase fortsetzen")) { try $0.continueInteractiveRebase(identity: identity) }
        if let result { report(result) }
    }

    /// Den Commit mit dem Konflikt weglassen und weitermachen.
    func skipInteractiveRebaseStep(identity: GitIdentity) async {
        let result = await perform(String(localized: "Überspringen")) { try $0.skipInteractiveRebaseStep(identity: identity) }
        if let result { report(result) }
    }

    func abortInteractiveRebase() async {
        await perform(String(localized: "Abbrechen"), success: String(localized: "Rebase abgebrochen – alles ist wieder wie vorher.")) {
            try $0.abortInteractiveRebase()
        }
    }

    private func report(_ result: InteractiveRebaseResult) {
        switch result.kind {
        case .paused:
            banner = Banner(message: String(localized: "Pause bei Schritt \(result.step) von \(result.total) („\(result.summary)“): Hier gibt es einen Konflikt. Unter „Änderungen“ lösen und dann „Weiter“ tippen."),
                            isError: true)
        case .finished:
            var parts = [String(localized: "Fertig! Verlauf neu geschrieben")]
            if result.rewritten > 0 { parts.append(String(localized: "\(result.rewritten) Commits neu")) }
            if result.dropped > 0 { parts.append(String(localized: "\(result.dropped) entfernt")) }
            banner = Banner(message: parts.joined(separator: " · ") + String(localized: ". Wurde schon gepusht? Dann ist ein Force-Push nötig."),
                            isError: false)
        }
    }

    func undoInteractiveRebase() async {
        await perform(String(localized: "Rückgängig"), success: String(localized: "Stand vor dem interaktiven Rebase wiederhergestellt.")) {
            try $0.undoInteractiveRebase()
        }
    }

    /// Verlauf aller Branches für die Graph-Ansicht.
    func graphLog(limit: Int = 400) async -> [CommitInfo] {
        (try? await read { try $0.log(limit: limit, allBranches: true) }) ?? []
    }

    /// Sichert offene Änderungen im Hintergrund, z. B. wenn die App verlassen wird.
    func saveSnapshot() async {
        try? await read { $0.protectWork(String(localized: "Automatisch")) }
    }

    func snapshots() async -> [SnapshotInfo] {
        (try? await read { try $0.snapshots() }) ?? []
    }

    func deleteSnapshot(_ snapshot: SnapshotInfo) async {
        try? await read { $0.deleteSnapshot(snapshot) }
    }

    func restore(_ snapshot: SnapshotInfo, paths: [String]) async {
        let text = paths.count == 1 ? String(localized: "1 Datei zurückgeholt.") : String(localized: "\(paths.count) Dateien zurückgeholt.")
        await perform(String(localized: "Wiederherstellen"), success: text) { try $0.restoreSnapshot(snapshot, paths: paths) }
    }

    func cleanupReport() async -> CleanupReport? {
        try? await read { try $0.cleanupReport() }
    }

    func deleteBranches(_ branches: [BranchInfo]) async {
        let names = branches.map(\.name)
        await perform(String(localized: "Aufräumen"), success: names.count == 1 ? String(localized: "1 Branch gelöscht.") : String(localized: "\(names.count) Branches gelöscht.")) { repo in
            for name in names { try repo.deleteBranch(name: name, isRemote: false) }
        }
    }

    func commits(sinceTag tag: String?) async -> [CommitInfo] {
        (try? await read { try $0.commits(sinceTag: tag) }) ?? []
    }

    /// Legt den Tag an und überträgt Branch und Tag. Scheitert die Übertragung, bleibt der Tag lokal erhalten.
    func publishTag(name: String, message: String, identity: GitIdentity) async -> Bool {
        let hasRemote = !remotes.isEmpty
        let exists = tags.contains { $0.name == name }
        let done = await performRemote("Release") { repo, session -> Bool in
            if !exists { try repo.createTag(name: name, sha: nil, message: message, identity: identity) }
            guard hasRemote else { return true }
            if repo.headInfo().ahead > 0 || repo.headInfo().upstream == nil { try repo.push(session: session) }
            try repo.pushTag(name, session: session)
            return true
        }
        return done ?? false
    }

    func reflog() async -> [ReflogEntry] {
        return await readOrShow([]) { try $0.reflog() }
    }

    /// Springt zu einem früheren Stand (lokale Änderungen werden automatisch gesichert).
    func travel(to sha: String, identity: GitIdentity, description: String) async {
        let stashed = await perform(String(localized: "Rückgängig")) { repo -> Bool in
            repo.protectWork(String(localized: "Vor dem Zurückspringen"))
            return try repo.travel(to: sha, identity: identity)
        }
        if let stashed {
            show(message: String(localized: "Zurück zu: \(description).") + (stashed ? String(localized: " Deine offenen Änderungen liegen sicher im Stash.") : ""))
        }
    }

    /// Diffs für den nächsten Commit (gestaged, optional inklusive ungestagter Änderungen).
    func diffsForCommit(includeUnstaged: Bool) async -> [FileDiff] {
        (try? await read { repo -> [FileDiff] in
            var result = try repo.workingDiffs(staged: true)
            if includeUnstaged { result += try repo.workingDiffs(staged: false) }
            return result
        }) ?? []
    }

    /// Commits des aktuellen Branches, die im Ziel-Branch fehlen (für neue Pull Requests).
    func commitsAhead(of reference: String) async -> [CommitInfo] {
        (try? await read { try $0.commitsAhead(of: reference) }) ?? []
    }

    /// Diffs mehrerer Commits (für KI-Zusammenfassungen).
    func diffs(forCommits ids: [String]) async -> [FileDiff] {
        (try? await read { repo -> [FileDiff] in
            var result: [FileDiff] = []
            for id in ids.prefix(20) { result += try repo.diff(forCommit: id) }
            return result
        }) ?? []
    }

    func blame(path: String) async -> [BlameLine] {
        return await readOrShow([]) { try $0.blame(path: path) }
    }

    func fileHistory(path: String) async -> [CommitInfo] {
        return await readOrShow([]) { try $0.fileHistory(path: path) }
    }

    func fileContent(path: String, at sha: String) async -> String? {
        ((try? await read { try $0.fileContent(path: path, at: sha) }) ?? nil).map { String(decoding: $0, as: UTF8.self) }
    }

    func restoreFile(path: String, from commit: CommitInfo) async {
        let sha = commit.id
        await perform(String(localized: "Wiederherstellen"), success: String(localized: "Datei aus \(commit.shortID) wiederhergestellt."), fullRefresh: false) {
            try $0.restoreFile(path: path, from: sha)
        }
    }

    /// Wendet ausgewählte Zeilen eines Diffs an (stagen, unstagen oder verwerfen).
    @discardableResult
    func applyPartial(_ diff: FileDiff, lines: Set<Int>, direction: PatchDirection) async -> Bool {
        guard let patch = PatchBuilder.patch(for: diff, selectedLineIDs: lines, direction: direction) else {
            show(message: String(localized: "Keine Zeilen ausgewählt."))
            return false
        }
        let toIndex = direction != .discard
        let title: String
        switch direction {
        case .stage: title = String(localized: "Zeilen gestaged.")
        case .unstage: title = String(localized: "Zeilen aus dem Index entfernt.")
        case .discard: title = String(localized: "Zeilen verworfen.")
        }
        let result = await perform("Patch", success: title, fullRefresh: false) {
            if !toIndex { $0.protectWork(String(localized: "Vor dem Verwerfen")) }
            try $0.apply(patch: patch, toIndex: toIndex)
        }
        return result != nil
    }

    /// Speichert die aufgelöste Datei und markiert den Konflikt als gelöst.
    func resolveConflict(path: String, content: String) async -> Bool {
        await resolveConflict(path: path, data: Data(content.utf8))
    }

    /// Beide Fassungen einer Konfliktdatei (für Bilder, Binärdateien und „gelöscht vs. geändert“).
    func conflictVersions(path: String) async -> ConflictVersions? {
        try? await read { try $0.conflictVersions(path: path) }
    }

    /// Übernimmt eine komplette Fassung (z. B. ein Bild) und markiert den Konflikt als gelöst.
    func resolveConflict(path: String, data: Data) async -> Bool {
        let fileURL = url.appendingPathComponent(path)
        let result = await perform(String(localized: "Konflikt lösen"), success: String(localized: "Konflikt in \((path as NSString).lastPathComponent) gelöst."),
                                   fullRefresh: false) { repo in
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            try repo.stage(paths: [path])
        }
        return result != nil
    }

    func resolveByDeleting(path: String) async {
        await perform(String(localized: "Konflikt lösen"), success: String(localized: "Datei entfernt und als gelöst markiert."), fullRefresh: false) {
            try $0.resolveByDeleting(path: path)
        }
    }

    func updateSubmodules(only name: String? = nil) async {
        await performRemote("Submodule", success: { _ in String(localized: "Submodule aktualisiert.") }) { repo, session in
            try repo.updateSubmodules(only: name, session: session)
        }
    }

    func syncSubmodules() async {
        await perform("Submodule", success: String(localized: "Submodul-URLs synchronisiert.")) { try $0.syncSubmoduleURLs() }
    }

    func trackLFS(pattern: String) async {
        let root = url
        await perform("LFS", success: String(localized: "„\(pattern)“ wird mit LFS verwaltet. .gitattributes bitte committen.")) { _ in
            try GitLFS.track(pattern: pattern, workingDirectory: root)
        }
    }

    func untrackLFS(pattern: String) async {
        let root = url
        await perform("LFS", success: String(localized: "LFS-Muster entfernt.")) { _ in
            try GitLFS.untrack(pattern: pattern, workingDirectory: root)
        }
    }

    /// Kopiert Dateien (z. B. per Drag & Drop aus einer anderen App) in einen Ordner des Repositories.
    func importFiles(_ urls: [URL], into relativeFolder: String) async {
        let folder = relativeFolder.isEmpty ? url : url.appendingPathComponent(relativeFolder, isDirectory: true)
        do {
            let count = try await worker.run { () -> Int in
                let sources = urls.filter { $0.standardizedFileURL.deletingLastPathComponent() != folder.standardizedFileURL }
                for source in sources {
                    let accessing = source.startAccessingSecurityScopedResource()
                    defer { if accessing { source.stopAccessingSecurityScopedResource() } }
                    let target = folder.appendingPathComponent(source.lastPathComponent)
                    if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                    try FileManager.default.copyItem(at: source, to: target)
                }
                return sources.count
            }
            if count > 0 { show(message: count == 1 ? String(localized: "1 Datei hinzugefügt.") : String(localized: "\(count) Dateien hinzugefügt.")) }
        } catch {
            show(error)
        }
        await refreshStatus()
    }

    /// Nach Dateioperationen im Editor/Browser den Status aktualisieren.
    func filesChanged() {
        Task { await refreshStatus() }
    }
}

/// Ergebnis der automatischen Sicherung auf weitere Ziele.
struct MirrorReport: Sendable {
    var saved: [String] = []
    var failed: [String] = []

    var message: String {
        var text = String(localized: "Push erfolgreich.")
        if !saved.isEmpty { text += String(localized: " Auch gesichert auf: ") + saved.joined(separator: ", ") + "." }
        if !failed.isEmpty { text += String(localized: "\nNicht gesichert – ") + failed.joined(separator: "; ") }
        return text
    }
}
