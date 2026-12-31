import Foundation
import libgit2

/// Hält alle Daten, die libgit2-Callbacks während einer Netzwerkoperation brauchen.
final class RemoteSession {
    let credentialProvider: (String) -> GitCredential?
    let progressHandler: ((TransferStats) -> Void)?
    let isCancelled: () -> Bool

    var credentialAttempts = 0
    var authenticationFailed = false
    var missingCredential = false
    var rejectedReferences: [String] = []
    private var lastProgressReport = Date.distantPast

    init(credentialProvider: @escaping (String) -> GitCredential?,
         progressHandler: ((TransferStats) -> Void)? = nil,
         isCancelled: @escaping () -> Bool = { false }) {
        self.credentialProvider = credentialProvider
        self.progressHandler = progressHandler
        self.isCancelled = isCancelled
    }

    func report(_ stats: TransferStats) {
        let now = Date()
        let finished = stats.totalObjects > 0 && stats.receivedObjects == stats.totalObjects
            && stats.indexedDeltas == stats.totalDeltas
        guard finished || now.timeIntervalSince(lastProgressReport) > 0.1 else { return }
        lastProgressReport = now
        progressHandler?(stats)
    }

    var payload: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }

    static func from(_ payload: UnsafeMutableRawPointer?) -> RemoteSession? {
        guard let payload else { return nil }
        return Unmanaged<RemoteSession>.fromOpaque(payload).takeUnretainedValue()
    }

    /// Übersetzt libgit2-Fehler unter Berücksichtigung des Callback-Zustands.
    func error(for code: Int32, context: String) -> GitError {
        if isCancelled() { return GitError(.cancelled, String(localized: "Vorgang abgebrochen.")) }
        if missingCredential {
            return GitError(.authentication, String(localized: "Für diesen Server ist noch kein Konto verbunden. Bitte unter Einstellungen → Konten verbinden – das dauert nur einen Tipp."))
        }
        if authenticationFailed || code == GIT_EAUTH.rawValue {
            return GitError(.authentication, String(localized: "Anmeldung fehlgeschlagen. Bitte Benutzername und Token prüfen."))
        }
        return GitError.fromLibgit2(code: code, context: context)
    }
}

// MARK: - C-Callbacks (dürfen keinen Kontext einfangen)

private let credentialCallback: git_credential_acquire_cb = { out, url, _, allowedTypes, payload in
    guard let session = RemoteSession.from(payload) else { return -1 }
    session.credentialAttempts += 1
    let urlString = url.map { String(cString: $0) } ?? ""

    guard let credential = session.credentialProvider(urlString) else {
        session.missingCredential = true
        return -1
    }
    // Zweiter Versuch mit denselben Daten bedeutet: falsche Zugangsdaten.
    guard session.credentialAttempts <= 1 else {
        session.authenticationFailed = true
        return -1
    }
    guard allowedTypes & UInt32(GIT_CREDENTIAL_USERPASS_PLAINTEXT.rawValue) != 0 else {
        session.authenticationFailed = true
        return -1
    }
    return git_credential_userpass_plaintext_new(out, credential.username, credential.secret)
}

private let transferCallback: git_indexer_progress_cb = { stats, payload in
    guard let session = RemoteSession.from(payload) else { return 0 }
    if session.isCancelled() { return -1 }
    if let stats = stats?.pointee {
        session.report(TransferStats(receivedObjects: Int(stats.received_objects),
                                     totalObjects: Int(stats.total_objects),
                                     indexedDeltas: Int(stats.indexed_deltas),
                                     totalDeltas: Int(stats.total_deltas),
                                     receivedBytes: Int(stats.received_bytes)))
    }
    return 0
}

private let pushReferenceCallback: git_push_update_reference_cb = { refname, status, payload in
    guard let session = RemoteSession.from(payload), let status else { return 0 }
    let name = refname.map { String(cString: $0) } ?? "?"
    session.rejectedReferences.append("\(name): \(String(cString: status))")
    return 0
}

func configureRemoteCallbacks(_ callbacks: inout git_remote_callbacks, session: RemoteSession) {
    callbacks.credentials = credentialCallback
    callbacks.transfer_progress = transferCallback
    callbacks.push_update_reference = pushReferenceCallback
    callbacks.payload = session.payload
}

// MARK: - Netzwerkoperationen

extension GitRepository {
    /// Klont ein Repository per HTTPS.
    static func clone(from remoteURL: String, to destination: URL, session: RemoteSession) throws {
        GitRuntime.ensureInitialized()
        var options = git_clone_options()
        try gitCheck(git_clone_options_init(&options, UInt32(GIT_CLONE_OPTIONS_VERSION)), String(localized: "Klonen"))
        options.checkout_opts.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
        configureRemoteCallbacks(&options.fetch_opts.callbacks, session: session)

        var repo: OpaquePointer?
        // Auch aus einem Ordner (iCloud Drive, USB-Stick, Netzlaufwerk) klonen.
        let result = try LocalRemoteAccess.withAccess(to: remoteURL) { source in
            withExtendedLifetime(session) {
                git_clone(&repo, source, destination.path, &options)
            }
        }
        git_repository_free(repo)
        if result < 0 {
            throw session.error(for: result, context: String(localized: "Klonen"))
        }
        try checkoutSomething(in: destination)
    }

    /// Zeigt der Server auf einen Branch, den es nicht gibt, bliebe der Klon leer. Dann den wahrscheinlichsten nehmen.
    private static func checkoutSomething(in destination: URL) throws {
        let repository = try GitRepository(at: destination)
        guard repository.isHeadUnborn else { return }
        let remote = try repository.branches().filter { $0.isRemote && $0.shortName != "HEAD" }
        guard let branch = remote.first(where: { $0.shortName == "main" }) ?? remote.first(where: { $0.shortName == "master" }) ?? remote.first
        else { return }
        try repository.checkout(remoteBranch: branch.name)
    }

    // MARK: Remotes

    func remotes() -> [RemoteInfo] {
        var list = git_strarray()
        guard git_remote_list(&list, pointer) == 0 else { return [] }
        let names = consumeGitStrArray(&list)
        return names.compactMap { name -> RemoteInfo? in
            var remoteOut: OpaquePointer?
            guard git_remote_lookup(&remoteOut, pointer, name) == 0, let remote = remoteOut else { return nil }
            defer { git_remote_free(remote) }
            let url = git_remote_url(remote).map { String(cString: $0) } ?? ""
            let pushURL = git_remote_pushurl(remote).map { String(cString: $0) }
            return RemoteInfo(name: name, url: url, pushURL: pushURL)
        }
    }

    func addRemote(name: String, url: String) throws {
        var remote: OpaquePointer?
        try gitCheck(git_remote_create(&remote, pointer, name, url), String(localized: "Remote anlegen"))
        git_remote_free(remote)
    }

    func setRemoteURL(name: String, url: String) throws {
        try gitCheck(git_remote_set_url(pointer, name, url), String(localized: "Remote-URL ändern"))
    }

    func renameRemote(from oldName: String, to newName: String) throws {
        var problems = git_strarray()
        try gitCheck(git_remote_rename(&problems, pointer, oldName, newName), String(localized: "Remote umbenennen"))
        _ = consumeGitStrArray(&problems)
    }

    func deleteRemote(name: String) throws {
        try gitCheck(git_remote_delete(pointer, name), String(localized: "Remote löschen"))
    }

    /// Bestimmt das Remote für Fetch/Pull/Push: das gewählte Sync-Ziel, sonst der Upstream des Branches,
    /// sonst "origin", sonst das erste.
    func defaultRemoteName() -> String? {
        if let target = configuredSyncTarget() { return target }
        let head = headInfo()
        if let upstream = head.upstream, let slash = upstream.firstIndex(of: "/") {
            return String(upstream[..<slash])
        }
        let names = remotes().map(\.name)
        if names.contains("origin") { return "origin" }
        return names.first
    }

    func fetch(remoteName: String? = nil, session: RemoteSession) throws {
        guard let name = remoteName ?? defaultRemoteName() else {
            throw GitError(.notFound, String(localized: "Kein Sync-Ziel festgelegt. Bitte unter „Sync-Ziele“ eines hinzufügen."))
        }
        try withRemoteAccess(name) {
            try fetchResolved(name: name, session: session)
        }
    }

    /// Öffnet bei Ordner-Zielen den Zugriff und korrigiert den Pfad, falls er sich geändert hat.
    private func withRemoteAccess(_ name: String, _ work: () throws -> Void) throws {
        var configured = remoteURL(named: name) ?? ""
        // SSH-Adresse ohne Schlüssel, aber mit verbundenem Konto: dauerhaft auf HTTPS umstellen.
        let preferred = SSHURL.preferredURL(for: configured, preferAccount: false)
        if preferred != configured, (try? setRemoteURL(name: name, url: preferred)) != nil {
            configured = preferred
        }
        try LocalRemoteAccess.withAccess(to: configured) { current in
            if current != configured && LocalRemoteAccess.isLocal(configured) {
                try? setRemoteURL(name: name, url: current)
            }
            try work()
        }
    }

    private func fetchResolved(name: String, session: RemoteSession) throws {
        var remote: OpaquePointer?
        try gitCheck(git_remote_lookup(&remote, pointer, name), "Remote \(name)")
        defer { git_remote_free(remote) }

        var options = git_fetch_options()
        try gitCheck(git_fetch_options_init(&options, UInt32(GIT_FETCH_OPTIONS_VERSION)), "Fetch")
        options.prune = GIT_FETCH_PRUNE
        configureRemoteCallbacks(&options.callbacks, session: session)

        let result = withExtendedLifetime(session) {
            git_remote_fetch(remote, nil, &options, nil)
        }
        if result < 0 {
            throw session.error(for: result, context: "Fetch")
        }
    }

    func fetchAll(session: RemoteSession) throws {
        let names = remotes().map(\.name)
        guard !names.isEmpty else {
            throw GitError(.notFound, String(localized: "Kein Sync-Ziel festgelegt. Bitte unter „Sync-Ziele“ eines hinzufügen."))
        }
        // Ein nicht erreichbares Ziel (z. B. abgezogener USB-Stick) soll die anderen nicht blockieren.
        let primary = defaultRemoteName()
        var failures: [(name: String, error: Error)] = []
        for name in names {
            session.credentialAttempts = 0
            session.missingCredential = false
            session.authenticationFailed = false
            do {
                try fetch(remoteName: name, session: session)
            } catch {
                if session.isCancelled() { throw error }
                failures.append((name, error))
            }
        }
        guard !failures.isEmpty else { return }
        if let main = failures.first(where: { $0.name == primary }) ?? (failures.count == names.count ? failures.first : nil) {
            throw main.error
        }
        let list = failures.map { "\($0.name): \($0.error.localizedDescription)" }.joined(separator: "\n")
        throw GitError(.general, String(localized: "Nicht alle Ziele erreichbar:\n") + list)
    }

    /// Pusht den aktuellen Branch und setzt bei Bedarf den Upstream.
    /// - Parameters:
    ///   - remoteName: Ziel; ohne Angabe das gewählte Sync-Ziel.
    ///   - updatesUpstream: Bei Sicherungs-Zielen (Spiegeln) bleibt der Upstream unverändert.
    func push(force: Bool = false, remoteName requestedRemote: String? = nil, updatesUpstream: Bool = true,
              session: RemoteSession) throws {
        let head = headInfo()
        guard let branch = head.branchName, !head.isDetached else {
            throw GitError(.general, String(localized: "Push ist nur auf einem Branch möglich (HEAD ist losgelöst)."))
        }
        guard !head.isUnborn else {
            throw GitError(.unbornBranch, String(localized: "Der Branch hat noch keine Commits zum Pushen."))
        }
        guard let remoteName = requestedRemote ?? defaultRemoteName() else {
            throw GitError(.notFound, String(localized: "Kein Sync-Ziel festgelegt. Bitte unter „Sync-Ziele“ eines hinzufügen."))
        }
        try withRemoteAccess(remoteName) {
            try pushResolved(branch: branch, head: head, remoteName: remoteName, force: force,
                             updatesUpstream: updatesUpstream, session: session)
        }
    }

    /// Überträgt einen Tag zum Sync-Ziel.
    func pushTag(_ name: String, session: RemoteSession) throws {
        guard let remoteName = defaultRemoteName() else { throw GitError(.notFound, String(localized: "Kein Sync-Ziel festgelegt.")) }
        try withRemoteAccess(remoteName) {
            var remote: OpaquePointer?
            try gitCheck(git_remote_lookup(&remote, pointer, remoteName), "Remote \(remoteName)")
            defer { git_remote_free(remote) }
            var options = git_push_options()
            try gitCheck(git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)), "Push")
            configureRemoteCallbacks(&options.callbacks, session: session)
            let result = withExtendedLifetime(session) {
                withGitStrArray(["refs/tags/\(name):refs/tags/\(name)"]) { specs in
                    git_remote_push(remote, &specs, &options)
                }
            }
            if result < 0 { throw session.error(for: result, context: "Push") }
            if !session.rejectedReferences.isEmpty {
                throw GitError(.nonFastForward, String(localized: "Tag abgelehnt:\n") + session.rejectedReferences.joined(separator: "\n"))
            }
        }
    }

    private func pushResolved(branch: String, head: HeadInfo, remoteName: String, force: Bool,
                              updatesUpstream: Bool, session: RemoteSession) throws {
        var remote: OpaquePointer?
        try gitCheck(git_remote_lookup(&remote, pointer, remoteName), "Remote \(remoteName)")
        defer { git_remote_free(remote) }

        var options = git_push_options()
        try gitCheck(git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)), "Push")
        configureRemoteCallbacks(&options.callbacks, session: session)

        // Git-LFS-Objekte vor dem Push hochladen.
        if let remoteURL = remotes().first(where: { $0.name == remoteName })?.url,
           !LocalRemoteAccess.isLocal(remoteURL),
           !GitLFS.allLocalObjects(gitDirectory: gitDirectory).isEmpty {
            try GitLFS.uploadPending(gitDirectory: gitDirectory, remoteURL: remoteURL,
                                     configuredEndpoint: configString("lfs.url"))
        }

        let refspec = (force ? "+" : "") + "refs/heads/\(branch):refs/heads/\(branch)"
        let result = withExtendedLifetime(session) {
            withGitStrArray([refspec]) { specs in
                git_remote_push(remote, &specs, &options)
            }
        }
        if result < 0 {
            throw session.error(for: result, context: "Push")
        }
        if !session.rejectedReferences.isEmpty {
            throw GitError(.nonFastForward, String(localized: "Push abgelehnt:\n") + session.rejectedReferences.joined(separator: "\n"))
        }

        // Upstream setzen, wenn noch keiner da ist oder er auf ein anderes Ziel zeigt.
        let upstreamMatches = head.upstream?.hasPrefix(remoteName + "/") ?? false
        if updatesUpstream && !upstreamMatches {
            var local: OpaquePointer?
            if git_branch_lookup(&local, pointer, branch, GIT_BRANCH_LOCAL) == 0, let local {
                _ = git_branch_set_upstream(local, "\(remoteName)/\(branch)")
                git_reference_free(local)
            }
        }
    }

    /// Fetch + Merge des Upstreams in den aktuellen Branch.
    /// Ergebnis eines Pulls als Text und Konflikt-Kennzeichen.
    struct PullResult: Sendable {
        let message: String
        let hasConflicts: Bool
    }

    func pull(identity: GitIdentity, rebase useRebase: Bool = false, fetchFirst: Bool = true,
              session: RemoteSession) throws -> PullResult {
        var head = headInfo()
        guard let branch = head.branchName, !head.isDetached else {
            throw GitError(.general, String(localized: "Pull ist nur auf einem Branch möglich (HEAD ist losgelöst)."))
        }
        if fetchFirst { try fetch(session: session) }

        // Zeigt der Upstream auf ein anderes Ziel als das gewählte, neu verknüpfen.
        if let upstream = head.upstream, let target = defaultRemoteName(), !upstream.hasPrefix(target + "/") {
            head.upstream = nil
        }
        if head.upstream == nil {
            // Upstream automatisch auf <remote>/<branch> setzen, falls vorhanden.
            guard let remoteName = defaultRemoteName() else {
                throw GitError(.noUpstream, String(localized: "Kein Remote konfiguriert."))
            }
            var remoteRef: OpaquePointer?
            if git_reference_lookup(&remoteRef, pointer, "refs/remotes/\(remoteName)/\(branch)") == 0 {
                git_reference_free(remoteRef)
                if !head.isUnborn {
                    var local: OpaquePointer?
                    if git_branch_lookup(&local, pointer, branch, GIT_BRANCH_LOCAL) == 0, let local {
                        _ = git_branch_set_upstream(local, "\(remoteName)/\(branch)")
                        git_reference_free(local)
                    }
                }
                head.upstream = "\(remoteName)/\(branch)"
            } else {
                throw GitError(.noUpstream, String(localized: "Auf „\(remoteName)“ gibt es keinen Branch „\(branch)“. Zuerst pushen."))
            }
        }
        guard let upstream = head.upstream else { throw GitError(.noUpstream, String(localized: "Kein Upstream gesetzt.")) }
        if useRebase && !head.isUnborn {
            let outcome = try rebase(onto: "refs/remotes/\(upstream)", identity: identity)
            return PullResult(message: outcome.message, hasConflicts: outcome.hasConflicts)
        }
        let outcome = try merge(referenceName: "refs/remotes/\(upstream)", displayName: upstream, identity: identity)
        return PullResult(message: outcome.message, hasConflicts: outcome == .conflicts)
    }

    // MARK: Merge

    func merge(referenceName: String, displayName: String, identity: GitIdentity) throws -> MergeOutcome {
        if state != .none {
            throw GitError(.general, String(localized: "Es läuft bereits ein Vorgang (\(state.label ?? "")). Bitte zuerst abschließen."))
        }
        var reference: OpaquePointer?
        try gitCheck(git_reference_lookup(&reference, pointer, referenceName), "Branch \(displayName)")
        defer { git_reference_free(reference) }

        var annotated: OpaquePointer?
        try gitCheck(git_annotated_commit_from_ref(&annotated, pointer, reference), String(localized: "Merge vorbereiten"))
        defer { git_annotated_commit_free(annotated) }

        var heads: [OpaquePointer?] = [annotated]
        var analysis = GIT_MERGE_ANALYSIS_NONE
        var preference = GIT_MERGE_PREFERENCE_NONE
        try gitCheck(git_merge_analysis(&analysis, &preference, pointer, &heads, 1), String(localized: "Merge-Analyse"))

        let flags = UInt32(analysis.rawValue)
        if flags & UInt32(GIT_MERGE_ANALYSIS_UP_TO_DATE.rawValue) != 0 {
            return .upToDate
        }

        let fastForwardFlag: UInt32 = UInt32(GIT_MERGE_ANALYSIS_FASTFORWARD.rawValue)
        let unbornFlag: UInt32 = UInt32(GIT_MERGE_ANALYSIS_UNBORN.rawValue)
        if (flags & fastForwardFlag) != 0 || (flags & unbornFlag) != 0 {
            guard let targetID = git_annotated_commit_id(annotated) else {
                throw GitError(String(localized: "Ziel-Commit unbekannt."))
            }
            var target: OpaquePointer?
            try gitCheck(git_commit_lookup(&target, pointer, targetID), "Fast-Forward")
            defer { git_commit_free(target) }

            var checkout = git_checkout_options()
            try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Checkout")
            checkout.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
            try gitCheck(git_checkout_tree(pointer, target, &checkout), "Fast-Forward")

            if isHeadUnborn {
                let headName = "refs/heads/" + (symbolicHeadBranch() ?? "main")
                var newRef: OpaquePointer?
                try gitCheck(git_reference_create(&newRef, pointer, headName, targetID, 0, "pull: fast-forward"),
                             String(localized: "Branch anlegen"))
                git_reference_free(newRef)
            } else {
                var head: OpaquePointer?
                try gitCheck(git_repository_head(&head, pointer), "HEAD")
                defer { git_reference_free(head) }
                var updated: OpaquePointer?
                try gitCheck(git_reference_set_target(&updated, head, targetID, "merge \(displayName): fast-forward"),
                             "Fast-Forward")
                git_reference_free(updated)
            }
            return .fastForward
        }

        guard flags & UInt32(GIT_MERGE_ANALYSIS_NORMAL.rawValue) != 0 else {
            throw GitError(String(localized: "Merge nicht möglich."))
        }

        var mergeOptions = git_merge_options()
        try gitCheck(git_merge_options_init(&mergeOptions, UInt32(GIT_MERGE_OPTIONS_VERSION)), "Merge")
        var checkout = git_checkout_options()
        try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Merge")
        checkout.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue) | UInt32(GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue)

        try gitCheck(git_merge(pointer, &heads, 1, &mergeOptions, &checkout), "Merge")

        if try hasConflicts() {
            return .conflicts
        }
        let current = headInfo().branchName ?? "HEAD"
        try commit(message: "Merge \(displayName) into \(current)", identity: identity)
        return .merged
    }

    /// Bricht einen laufenden Merge ab und stellt HEAD wieder her.
    func abortMerge() throws {
        guard let head = try headCommit() else { return }
        defer { git_commit_free(head) }
        var options = git_checkout_options()
        try gitCheck(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), String(localized: "Abbrechen"))
        options.checkout_strategy = UInt32(GIT_CHECKOUT_FORCE.rawValue)
        try gitCheck(git_reset(pointer, head, GIT_RESET_HARD, &options), String(localized: "Merge abbrechen"))
        git_repository_state_cleanup(pointer)
    }
}
