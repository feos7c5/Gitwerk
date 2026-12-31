import Foundation
import libgit2

extension GitRepository {
    func withSignature<R>(_ identity: GitIdentity, _ body: (UnsafeMutablePointer<git_signature>) throws -> R) throws -> R {
        guard identity.isValid else {
            throw GitError(String(localized: "Bitte Name und E-Mail in den Einstellungen hinterlegen."))
        }
        var signatureOut: UnsafeMutablePointer<git_signature>?
        try gitCheck(git_signature_now(&signatureOut, identity.name, identity.email), String(localized: "Signatur"))
        guard let signature = signatureOut else { throw GitError(String(localized: "Signatur konnte nicht erstellt werden.")) }
        defer { git_signature_free(signature) }
        return try body(signature)
    }

    /// Öffnet einen Rebase und führt `body` damit aus. Neue Commits entstehen über `createCommitObject`, werden also auch signiert.
    private func withRebase<R>(_ context: String, _ open: (inout OpaquePointer?, inout git_rebase_options) -> Int32,
                               _ body: (OpaquePointer) throws -> R) throws -> R {
        var options = git_rebase_options()
        try gitCheck(git_rebase_options_init(&options, UInt32(GIT_REBASE_OPTIONS_VERSION)), "Rebase")
        options.checkout_options = try checkoutOptions(GIT_CHECKOUT_SAFE, GIT_CHECKOUT_ALLOW_CONFLICTS)
        options.payload = Unmanaged.passUnretained(self).toOpaque()
        options.commit_create_cb = { out, author, committer, _, message, tree, count, parents, payload in
            guard let out, let author, let committer, let message, let tree, let payload else { return -1 }
            let repository = Unmanaged<GitRepository>.fromOpaque(payload).takeUnretainedValue()
            let commits = (0..<count).compactMap { parents?[$0] }
            guard let oid = try? repository.createCommitObject(author: author, committer: committer, message: String(cString: message),
                                                               tree: tree, parents: commits) else { return -1 }
            out.pointee = oid
            return 0
        }
        var rebase: OpaquePointer?
        try gitCheck(open(&rebase, &options), context)
        guard let rebase else { throw GitError(String(localized: "Kein laufender Rebase gefunden.")) }
        defer { git_rebase_free(rebase) }
        return try withExtendedLifetime(self) { try body(rebase) }
    }

    private func withOpenRebase<R>(_ body: (OpaquePointer) throws -> R) throws -> R {
        try withRebase(String(localized: "Rebase öffnen"), { git_rebase_open(&$0, pointer, &$1) }, body)
    }

    /// Setzt die Commits des aktuellen Branches auf `upstreamReference` neu auf.
    func rebase(onto upstreamReference: String, identity: GitIdentity) throws -> RebaseOutcome {
        try requireIdle()
        if isHeadUnborn { throw GitError(.unbornBranch, String(localized: "Der Branch hat noch keine Commits.")) }

        var upstreamRef: OpaquePointer?
        try gitCheck(git_reference_lookup(&upstreamRef, pointer, upstreamReference), "Branch")
        defer { git_reference_free(upstreamRef) }

        var upstream: OpaquePointer?
        try gitCheck(git_annotated_commit_from_ref(&upstream, pointer, upstreamRef), String(localized: "Rebase vorbereiten"))
        defer { git_annotated_commit_free(upstream) }

        var headOID = git_oid()
        try gitCheck(git_reference_name_to_id(&headOID, pointer, "HEAD"), "HEAD")
        if let upstreamID = git_annotated_commit_id(upstream) {
            if git_oid_equal(&headOID, upstreamID) == 1 || git_graph_descendant_of(pointer, &headOID, upstreamID) == 1 {
                return .upToDate
            }
        }

        return try withRebase(String(localized: "Rebase starten"), { git_rebase_init(&$0, pointer, nil, upstream, nil, &$1) }) {
            try runRebase($0, identity: identity, commitCurrent: false)
        }
    }

    /// Setzt einen unterbrochenen Rebase nach dem Lösen der Konflikte fort.
    func rebaseContinue(identity: GitIdentity) throws -> RebaseOutcome {
        try withOpenRebase { try runRebase($0, identity: identity, commitCurrent: true) }
    }

    /// Überspringt den aktuellen Commit des Rebase.
    func rebaseSkip(identity: GitIdentity) throws -> RebaseOutcome {
        try withOpenRebase { rebase in
            if let head = try headCommit() {
                defer { git_commit_free(head) }
                try reset(to: head, GIT_RESET_HARD, String(localized: "Überspringen"))
            }
            return try runRebase(rebase, identity: identity, commitCurrent: false)
        }
    }

    func rebaseAbort() throws {
        try withOpenRebase { try gitCheck(git_rebase_abort($0), String(localized: "Rebase abbrechen")) }
    }

    func rebaseProgress() -> RebaseProgress? {
        guard state == .rebase else { return nil }
        return try? withOpenRebase { rebase in
            let total = git_rebase_operation_entrycount(rebase)
            let current = git_rebase_operation_current(rebase)
            guard current < total, let operation = git_rebase_operation_byindex(rebase, current) else {
                return RebaseProgress(current: 0, total: total, currentSummary: nil)
            }
            return RebaseProgress(current: current + 1, total: total, currentSummary: try? commitInfo(operation.pointee.id.hexString).summary)
        }
    }

    private func runRebase(_ rebase: OpaquePointer, identity: GitIdentity, commitCurrent: Bool) throws -> RebaseOutcome {
        try withSignature(identity) { signature in
            var applied = 0
            /// Liefert `false` bei Konflikten.
            func commitStep() throws -> Bool {
                guard try !hasConflicts() else { return false }
                var oid = git_oid()
                let result = git_rebase_commit(&oid, rebase, nil, signature, nil, nil)
                guard result != GIT_EAPPLIED.rawValue else { return true }
                try gitCheck(result, "Rebase-Commit")
                applied += 1
                return true
            }

            var isClean = try commitCurrent ? commitStep() : true
            var operation: UnsafeMutablePointer<git_rebase_operation>?
            while isClean {
                let result = git_rebase_next(&operation, rebase)
                if result == GIT_ITEROVER.rawValue { break }
                try gitCheck(result, "Rebase")
                isClean = try commitStep()
            }
            guard isClean else {
                return .conflicts(current: git_rebase_operation_current(rebase) + 1, total: git_rebase_operation_entrycount(rebase))
            }
            try gitCheck(git_rebase_finish(rebase, signature), String(localized: "Rebase abschließen"))
            return .completed(applied)
        }
    }

    /// Übernimmt einen Commit auf den aktuellen Branch. Gibt false zurück, wenn Konflikte bestehen.
    func cherryPick(_ sha: String, identity: GitIdentity) throws -> Bool {
        try requireIdle()
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }

        var options = git_cherrypick_options()
        try gitCheck(git_cherrypick_options_init(&options, UInt32(GIT_CHERRYPICK_OPTIONS_VERSION)), "Cherry-Pick")
        options.checkout_opts = try checkoutOptions(GIT_CHECKOUT_SAFE, GIT_CHECKOUT_ALLOW_CONFLICTS)
        if git_commit_parentcount(commit) > 1 {
            options.mainline = 1
        }
        try gitCheck(git_cherrypick(pointer, commit, &options), "Cherry-Pick")

        if try hasConflicts() { return false }

        let message = git_commit_message(commit).map { String(cString: $0) } ?? "Cherry-Pick"
        let tree = try withIndex(writeTree)
        defer { git_tree_free(tree) }
        let head = try headCommit()
        defer { git_commit_free(head) }
        try withSignature(identity) { committer in
            _ = try createCommitObject(author: git_commit_author(commit), committer: committer, message: message, tree: tree,
                                       parents: head.map { [$0] } ?? [], reflogMessage: "cherry-pick: \(message.prefix { !$0.isNewline })")
        }
        git_repository_state_cleanup(pointer)
        return true
    }

    /// Fasst alle Commits von `sha` (einschließlich) bis HEAD zusammen: Soft-Reset auf den Parent von `sha`.
    /// Gibt die kombinierte Nachricht zurück, damit sie im Commit-Dialog vorbelegt werden kann.
    func prepareSquash(from sha: String) throws -> String {
        guard !isHeadUnborn else { throw GitError(.unbornBranch, String(localized: "Keine Commits vorhanden.")) }
        let target = try lookupCommit(sha)
        defer { git_commit_free(target) }
        let targetID = git_commit_id(target)

        var messages: [String] = []
        var found = false
        try walk(from: { walker in
            git_revwalk_simplify_first_parent(walker)
            try Self.fromHead(walker)
        }, visit: { commit in
            messages.append(git_commit_message(commit).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            found = git_oid_equal(git_commit_id(commit), targetID) == 1
            return !found
        })
        guard found else { throw GitError(String(localized: "Der Commit liegt nicht im Verlauf des aktuellen Branches.")) }

        let ancestors = try parents(of: target)
        defer { ancestors.forEach { git_commit_free($0) } }
        guard let parent = ancestors.first else {
            throw GitError(String(localized: "Der erste Commit eines Repositories kann nicht zusammengefasst werden."))
        }
        try gitCheck(git_reset(pointer, parent, GIT_RESET_SOFT, nil), String(localized: "Zusammenfassen"))

        return messages.reversed().joined(separator: "\n\n")
    }

    func blame(path: String) throws -> [BlameLine] {
        var options = git_blame_options()
        try gitCheck(git_blame_options_init(&options, UInt32(GIT_BLAME_OPTIONS_VERSION)), "Blame")
        var blameOut: OpaquePointer?
        try gitCheck(git_blame_file(&blameOut, pointer, path, &options), "Blame")
        guard let blame = blameOut else { return [] }
        defer { git_blame_free(blame) }

        let fileURL = workingDirectory.appendingPathComponent(path)
        let text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        var result: [BlameLine] = []
        let count = git_blame_hunkcount(blame)
        for index in 0..<count {
            guard let hunk = git_blame_hunk_byindex(blame, index)?.pointee else { continue }
            let commitID = hunk.final_commit_id.hexString
            var author = "?"
            var date = Date.distantPast
            if let signature = hunk.final_signature?.pointee {
                author = signature.name.map { String(cString: $0) } ?? "?"
                date = dateFrom(signature.when)
            }
            let start = Int(hunk.final_start_line_number)
            for offset in 0..<Int(hunk.lines_in_hunk) {
                let number = start + offset
                let content = number - 1 < lines.count && number >= 1 ? lines[number - 1] : ""
                result.append(BlameLine(id: number, lineNumber: number, content: content, commitID: commitID,
                                        author: author, date: date, startsHunk: offset == 0))
            }
        }
        return result.sorted { $0.lineNumber < $1.lineNumber }
    }

    /// Commits, die die Datei verändert haben (ohne Umbenennungen zu verfolgen).
    func fileHistory(path: String, limit: Int = 200) throws -> [CommitInfo] {
        var result: [CommitInfo] = []
        var scanned = 0
        try walk { commit in
            scanned += 1
            let tree = try tree(of: commit)
            defer { git_tree_free(tree) }
            let parentTree = parentTree(of: commit)
            defer { git_tree_free(parentTree) }
            if entryID(path, in: tree) != entryID(path, in: parentTree) { result.append(Self.makeCommitInfo(commit)) }
            return result.count < limit && scanned < 20_000
        }
        return result
    }

    /// Inhalt einer Datei in einem bestimmten Commit.
    func fileContent(path: String, at sha: String) throws -> Data? {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        let tree = try tree(of: commit)
        defer { git_tree_free(tree) }
        return entryID(path, in: tree).flatMap(blob)
    }

    /// Stellt eine Datei im Stand eines Commits im Arbeitsverzeichnis wieder her.
    func restoreFile(path: String, from sha: String) throws {
        guard let data = try fileContent(path: path, at: sha) else {
            throw GitError(.notFound, String(localized: "Die Datei existiert in diesem Commit nicht."))
        }
        let url = workingDirectory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func apply(patch: String, toIndex: Bool) throws {
        var diffOut: OpaquePointer?
        try gitCheck(git_diff_from_buffer(&diffOut, patch, patch.utf8.count), String(localized: "Patch lesen"))
        guard let diff = diffOut else { throw GitError(String(localized: "Patch ist leer.")) }
        defer { git_diff_free(diff) }
        var options = git_apply_options()
        try gitCheck(git_apply_options_init(&options, UInt32(GIT_APPLY_OPTIONS_VERSION)), "Patch")
        let location = toIndex ? GIT_APPLY_LOCATION_INDEX : GIT_APPLY_LOCATION_WORKDIR
        try gitCheck(git_apply(pointer, diff, location, &options), String(localized: "Patch anwenden"))
    }

    /// Beide Fassungen einer Datei im Konflikt aus dem Index (Stufe 2 = unsere, 3 = ihre).
    /// `nil` heißt: Auf dieser Seite wurde die Datei gelöscht.
    func conflictVersions(path: String) throws -> ConflictVersions {
        try withIndex { index in
            var ancestor: UnsafePointer<git_index_entry>?
            var ours: UnsafePointer<git_index_entry>?
            var theirs: UnsafePointer<git_index_entry>?
            guard git_index_conflict_get(&ancestor, &ours, &theirs, index, path) == 0 else {
                return ConflictVersions(base: nil, ours: nil, theirs: nil, isConflicted: false)
            }
            func content(_ entry: UnsafePointer<git_index_entry>?) -> Data? { entry.flatMap { blob($0.pointee.id) } }
            return ConflictVersions(base: content(ancestor), ours: content(ours), theirs: content(theirs), isConflicted: true)
        }
    }

    /// Löst einen Konflikt durch Löschen der Datei (z. B. bei „gelöscht vs. geändert“).
    func resolveByDeleting(path: String) throws {
        try? FileManager.default.removeItem(at: workingDirectory.appendingPathComponent(path))
        try stage(paths: [path])
    }

    private final class SubmoduleCollector {
        var names: [String] = []
    }

    func submodules() -> [SubmoduleInfo] {
        let collector = SubmoduleCollector()
        _ = git_submodule_foreach(pointer, { _, name, payload in
            guard let payload, let name else { return 0 }
            Unmanaged<SubmoduleCollector>.fromOpaque(payload).takeUnretainedValue().names.append(String(cString: name))
            return 0
        }, Unmanaged.passUnretained(collector).toOpaque())

        let names = withExtendedLifetime(collector) { collector.names }
        return names.compactMap { name -> SubmoduleInfo? in
            var submoduleOut: OpaquePointer?
            guard git_submodule_lookup(&submoduleOut, pointer, name) == 0, let submodule = submoduleOut else { return nil }
            defer { git_submodule_free(submodule) }
            var status: UInt32 = 0
            _ = git_submodule_status(&status, pointer, name, GIT_SUBMODULE_IGNORE_UNSPECIFIED)
            let uninitializedFlag: UInt32 = UInt32(GIT_SUBMODULE_STATUS_WD_UNINITIALIZED.rawValue)
            let uninitialized = (status & uninitializedFlag) != 0
            var modifiedMask: UInt32 = UInt32(GIT_SUBMODULE_STATUS_WD_MODIFIED.rawValue)
            modifiedMask |= UInt32(GIT_SUBMODULE_STATUS_WD_INDEX_MODIFIED.rawValue)
            modifiedMask |= UInt32(GIT_SUBMODULE_STATUS_WD_WD_MODIFIED.rawValue)
            modifiedMask |= UInt32(GIT_SUBMODULE_STATUS_INDEX_MODIFIED.rawValue)
            return SubmoduleInfo(
                name: name,
                path: git_submodule_path(submodule).map { String(cString: $0) } ?? name,
                url: git_submodule_url(submodule).map { String(cString: $0) } ?? "",
                isInitialized: !uninitialized,
                isModified: (status & modifiedMask) != 0,
                headID: git_submodule_head_id(submodule)?.pointee.hexString)
        }
    }

    /// Initialisiert und aktualisiert alle (oder ein) Submodule, auf Wunsch rekursiv.
    func updateSubmodules(only name: String? = nil, recursive: Bool = true, session: RemoteSession) throws {
        let targets = submodules().filter { name == nil || $0.name == name }
        for info in targets {
            var submoduleOut: OpaquePointer?
            try gitCheck(git_submodule_lookup(&submoduleOut, pointer, info.name), String(localized: "Submodul \(info.name)"))
            guard let submodule = submoduleOut else { continue }
            defer { git_submodule_free(submodule) }

            var options = git_submodule_update_options()
            try gitCheck(git_submodule_update_options_init(&options, UInt32(GIT_SUBMODULE_UPDATE_OPTIONS_VERSION)), String(localized: "Submodul"))
            options.checkout_opts.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
            options.allow_fetch = 1
            configureRemoteCallbacks(&options.fetch_opts.callbacks, session: session)

            session.credentialAttempts = 0
            let result = withExtendedLifetime(session) {
                git_submodule_update(submodule, 1, &options)
            }
            if result < 0 { throw session.error(for: result, context: String(localized: "Submodul \(info.name)")) }

            if recursive {
                let nested = workingDirectory.appendingPathComponent(info.path)
                if let child = try? GitRepository(at: nested), !child.submodules().isEmpty {
                    try child.updateSubmodules(recursive: true, session: session)
                }
            }
        }
    }

    func syncSubmoduleURLs() throws {
        for info in submodules() {
            var submoduleOut: OpaquePointer?
            guard git_submodule_lookup(&submoduleOut, pointer, info.name) == 0, let submodule = submoduleOut else { continue }
            defer { git_submodule_free(submodule) }
            try gitCheck(git_submodule_sync(submodule), String(localized: "Submodul synchronisieren"))
        }
    }
}
