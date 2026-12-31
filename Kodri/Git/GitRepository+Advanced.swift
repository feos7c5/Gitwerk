import Foundation
import libgit2

extension GitRepository {
    // MARK: - Signatur-Helfer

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

    // MARK: - Rebase

    private func rebaseOptions() throws -> git_rebase_options {
        var options = git_rebase_options()
        try gitCheck(git_rebase_options_init(&options, UInt32(GIT_REBASE_OPTIONS_VERSION)), "Rebase")
        options.checkout_options.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue) |
            UInt32(GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue)
        return options
    }

    /// Setzt die Commits des aktuellen Branches auf `upstreamReference` neu auf.
    func rebase(onto upstreamReference: String, identity: GitIdentity) throws -> RebaseOutcome {
        if state != .none {
            throw GitError(String(localized: "Es läuft bereits ein Vorgang (\(state.label ?? "")). Bitte zuerst abschließen."))
        }
        if isHeadUnborn { throw GitError(.unbornBranch, String(localized: "Der Branch hat noch keine Commits.")) }

        var upstreamRef: OpaquePointer?
        try gitCheck(git_reference_lookup(&upstreamRef, pointer, upstreamReference), "Branch")
        defer { git_reference_free(upstreamRef) }

        var upstream: OpaquePointer?
        try gitCheck(git_annotated_commit_from_ref(&upstream, pointer, upstreamRef), String(localized: "Rebase vorbereiten"))
        defer { git_annotated_commit_free(upstream) }

        // Bereits enthalten?
        var headOID = git_oid()
        try gitCheck(git_reference_name_to_id(&headOID, pointer, "HEAD"), "HEAD")
        if let upstreamID = git_annotated_commit_id(upstream) {
            if git_oid_equal(&headOID, upstreamID) == 1 || git_graph_descendant_of(pointer, &headOID, upstreamID) == 1 {
                return .upToDate
            }
        }

        var options = try rebaseOptions()
        var rebaseOut: OpaquePointer?
        try gitCheck(git_rebase_init(&rebaseOut, pointer, nil, upstream, nil, &options), String(localized: "Rebase starten"))
        guard let rebase = rebaseOut else { throw GitError(String(localized: "Rebase konnte nicht gestartet werden.")) }
        defer { git_rebase_free(rebase) }
        return try runRebase(rebase, identity: identity, commitCurrent: false)
    }

    /// Setzt einen unterbrochenen Rebase nach dem Lösen der Konflikte fort.
    func rebaseContinue(identity: GitIdentity) throws -> RebaseOutcome {
        var options = try rebaseOptions()
        var rebaseOut: OpaquePointer?
        try gitCheck(git_rebase_open(&rebaseOut, pointer, &options), String(localized: "Rebase öffnen"))
        guard let rebase = rebaseOut else { throw GitError(String(localized: "Kein laufender Rebase gefunden.")) }
        defer { git_rebase_free(rebase) }
        return try runRebase(rebase, identity: identity, commitCurrent: true)
    }

    /// Überspringt den aktuellen Commit des Rebase.
    func rebaseSkip(identity: GitIdentity) throws -> RebaseOutcome {
        var options = try rebaseOptions()
        var rebaseOut: OpaquePointer?
        try gitCheck(git_rebase_open(&rebaseOut, pointer, &options), String(localized: "Rebase öffnen"))
        guard let rebase = rebaseOut else { throw GitError(String(localized: "Kein laufender Rebase gefunden.")) }
        defer { git_rebase_free(rebase) }
        // Änderungen des aktuellen Schritts verwerfen.
        if let head = try headCommit() {
            defer { git_commit_free(head) }
            var checkout = git_checkout_options()
            try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), String(localized: "Überspringen"))
            checkout.checkout_strategy = UInt32(GIT_CHECKOUT_FORCE.rawValue)
            try gitCheck(git_reset(pointer, head, GIT_RESET_HARD, &checkout), String(localized: "Überspringen"))
        }
        return try runRebase(rebase, identity: identity, commitCurrent: false)
    }

    func rebaseAbort() throws {
        var options = try rebaseOptions()
        var rebaseOut: OpaquePointer?
        try gitCheck(git_rebase_open(&rebaseOut, pointer, &options), String(localized: "Rebase öffnen"))
        guard let rebase = rebaseOut else { return }
        defer { git_rebase_free(rebase) }
        try gitCheck(git_rebase_abort(rebase), String(localized: "Rebase abbrechen"))
    }

    func rebaseProgress() -> RebaseProgress? {
        guard state == .rebase else { return nil }
        var options = git_rebase_options()
        guard git_rebase_options_init(&options, UInt32(GIT_REBASE_OPTIONS_VERSION)) == 0 else { return nil }
        var rebaseOut: OpaquePointer?
        guard git_rebase_open(&rebaseOut, pointer, &options) == 0, let rebase = rebaseOut else { return nil }
        defer { git_rebase_free(rebase) }
        let total = git_rebase_operation_entrycount(rebase)
        let current = git_rebase_operation_current(rebase)
        var summary: String?
        if current >= 0, current < total, let operation = git_rebase_operation_byindex(rebase, current) {
            var oid = operation.pointee.id
            var commit: OpaquePointer?
            if git_commit_lookup(&commit, pointer, &oid) == 0, let commit {
                summary = git_commit_summary(commit).map { String(cString: $0) }
                git_commit_free(commit)
            }
        }
        let position = (current < 0 || current >= total) ? 0 : current + 1
        return RebaseProgress(current: position, total: total, currentSummary: summary)
    }

    private func runRebase(_ rebase: OpaquePointer, identity: GitIdentity, commitCurrent: Bool) throws -> RebaseOutcome {
        try withSignature(identity) { (signature) -> RebaseOutcome in
            let total = git_rebase_operation_entrycount(rebase)
            var applied = 0

            func commitStep() throws {
                if try hasConflicts() {
                    let current = git_rebase_operation_current(rebase)
                    throw RebaseInterruption.conflicts(current: current + 1, total: total)
                }
                var oid = git_oid()
                let result = git_rebase_commit(&oid, rebase, nil, signature, nil, nil)
                if result == GIT_EAPPLIED.rawValue {
                    return // Commit war bereits enthalten – leer, überspringen.
                }
                try gitCheck(result, "Rebase-Commit")
                applied += 1
            }

            do {
                if commitCurrent {
                    try commitStep()
                }
                var operation: UnsafeMutablePointer<git_rebase_operation>?
                while true {
                    let result = git_rebase_next(&operation, rebase)
                    if result == GIT_ITEROVER.rawValue { break }
                    try gitCheck(result, "Rebase")
                    try commitStep()
                }
            } catch let interruption as RebaseInterruption {
                switch interruption {
                case .conflicts(let current, let total):
                    return .conflicts(current: current, total: total)
                }
            }

            try gitCheck(git_rebase_finish(rebase, signature), String(localized: "Rebase abschließen"))
            return .completed(applied)
        }
    }

    private enum RebaseInterruption: Error {
        case conflicts(current: Int, total: Int)
    }

    // MARK: - Cherry-Pick

    /// Übernimmt einen Commit auf den aktuellen Branch. Gibt false zurück, wenn Konflikte bestehen.
    func cherryPick(_ sha: String, identity: GitIdentity) throws -> Bool {
        if state != .none {
            throw GitError(String(localized: "Es läuft bereits ein Vorgang (\(state.label ?? "")). Bitte zuerst abschließen."))
        }
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }

        var options = git_cherrypick_options()
        try gitCheck(git_cherrypick_options_init(&options, UInt32(GIT_CHERRYPICK_OPTIONS_VERSION)), "Cherry-Pick")
        options.checkout_opts.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue) |
            UInt32(GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue)
        if git_commit_parentcount(commit) > 1 {
            options.mainline = 1
        }
        try gitCheck(git_cherrypick(pointer, commit, &options), "Cherry-Pick")

        if try hasConflicts() { return false }

        // Mit Original-Autor und -Nachricht committen.
        let message = git_commit_message(commit).map { String(cString: $0) } ?? "Cherry-Pick"
        try withSignature(identity) { committer in
            var treeOID = git_oid()
            var indexOut: OpaquePointer?
            try gitCheck(git_repository_index(&indexOut, pointer), "Index")
            defer { git_index_free(indexOut) }
            try gitCheck(git_index_write_tree(&treeOID, indexOut), "Tree")
            var tree: OpaquePointer?
            try gitCheck(git_tree_lookup(&tree, pointer, &treeOID), "Tree")
            defer { git_tree_free(tree) }
            let head = try headCommit()
            defer { if let head { git_commit_free(head) } }
            var parents: [OpaquePointer?] = []
            if let head { parents.append(head) }
            var newOID = git_oid()
            try gitCheck(git_commit_create(&newOID, pointer, "HEAD", git_commit_author(commit), committer, nil,
                                           message, tree, parents.count, &parents), "Commit")
        }
        git_repository_state_cleanup(pointer)
        return true
    }

    // MARK: - Squash

    /// Fasst alle Commits von `sha` (einschließlich) bis HEAD zusammen: Soft-Reset auf den Parent von `sha`.
    /// Gibt die kombinierte Nachricht zurück, damit sie im Commit-Dialog vorbelegt werden kann.
    func prepareSquash(from sha: String) throws -> String {
        guard let head = try headCommit() else { throw GitError(.unbornBranch, String(localized: "Keine Commits vorhanden.")) }
        defer { git_commit_free(head) }
        let target = try lookupCommit(sha)
        defer { git_commit_free(target) }

        let headID = git_commit_id(head)
        let targetID = git_commit_id(target)
        if git_oid_equal(headID, targetID) != 1 && git_graph_descendant_of(pointer, headID, targetID) != 1 {
            throw GitError(String(localized: "Der Commit liegt nicht im Verlauf des aktuellen Branches."))
        }
        guard git_commit_parentcount(target) > 0 else {
            throw GitError(String(localized: "Der erste Commit eines Repositories kann nicht zusammengefasst werden."))
        }

        // Nachrichten einsammeln (neueste zuerst), bis einschließlich Ziel.
        var messages: [String] = []
        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { throw GitError(String(localized: "Verlauf nicht lesbar.")) }
        defer { git_revwalk_free(walker) }
        git_revwalk_simplify_first_parent(walker)
        try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))
        var oid = git_oid()
        while git_revwalk_next(&oid, walker) == 0 {
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            messages.append(git_commit_message(commit).map { String(cString: $0) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            git_commit_free(commit)
            if git_oid_equal(&oid, targetID) == 1 { break }
            if messages.count > 500 { break }
        }

        var parent: OpaquePointer?
        try gitCheck(git_commit_parent(&parent, target, 0), "Parent")
        defer { git_commit_free(parent) }
        try gitCheck(git_reset(pointer, parent, GIT_RESET_SOFT, nil), String(localized: "Zusammenfassen"))

        return messages.reversed().joined(separator: "\n\n")
    }

    // MARK: - Blame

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

    // MARK: - Datei-Verlauf

    /// Commits, die die Datei verändert haben (ohne Umbenennungen zu verfolgen).
    func fileHistory(path: String, limit: Int = 200) throws -> [CommitInfo] {
        if isHeadUnborn { return [] }
        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { return [] }
        defer { git_revwalk_free(walker) }
        try gitCheck(git_revwalk_sorting(walker, UInt32(GIT_SORT_TIME.rawValue)), String(localized: "Verlauf"))
        try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))

        func entryID(_ commit: OpaquePointer) -> git_oid? {
            var tree: OpaquePointer?
            guard git_commit_tree(&tree, commit) == 0 else { return nil }
            defer { git_tree_free(tree) }
            var entry: OpaquePointer?
            guard git_tree_entry_bypath(&entry, tree, path) == 0, let entry else { return nil }
            defer { git_tree_entry_free(entry) }
            return git_tree_entry_id(entry)?.pointee
        }

        var result: [CommitInfo] = []
        var oid = git_oid()
        var scanned = 0
        while git_revwalk_next(&oid, walker) == 0 {
            scanned += 1
            if scanned > 20_000 || result.count >= limit { break }
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            defer { git_commit_free(commit) }

            let current = entryID(commit)
            var parentEntry: git_oid?
            if git_commit_parentcount(commit) > 0 {
                var parent: OpaquePointer?
                if git_commit_parent(&parent, commit, 0) == 0, let parent {
                    parentEntry = entryID(parent)
                    git_commit_free(parent)
                }
            }
            let changed: Bool
            switch (current, parentEntry) {
            case (nil, nil): changed = false
            case (.some, nil), (nil, .some): changed = true
            case (.some(var a), .some(var b)): changed = git_oid_equal(&a, &b) != 1
            }
            if changed { result.append(Self.makeCommitInfo(commit)) }
        }
        return result
    }

    /// Inhalt einer Datei in einem bestimmten Commit.
    func fileContent(path: String, at sha: String) throws -> Data? {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        var tree: OpaquePointer?
        try gitCheck(git_commit_tree(&tree, commit), "Tree")
        defer { git_tree_free(tree) }
        var entry: OpaquePointer?
        guard git_tree_entry_bypath(&entry, tree, path) == 0, let entry else { return nil }
        defer { git_tree_entry_free(entry) }
        var blob: OpaquePointer?
        try gitCheck(git_blob_lookup(&blob, pointer, git_tree_entry_id(entry)), String(localized: "Datei"))
        defer { git_blob_free(blob) }
        guard let raw = git_blob_rawcontent(blob) else { return Data() }
        return Data(bytes: raw, count: Int(git_blob_rawsize(blob)))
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

    // MARK: - Teil-Patches anwenden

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

    // MARK: - Konflikte

    /// Beide Fassungen einer Datei im Konflikt aus dem Index (Stufe 2 = unsere, 3 = ihre).
    /// `nil` heißt: Auf dieser Seite wurde die Datei gelöscht.
    func conflictVersions(path: String) throws -> ConflictVersions {
        var index: OpaquePointer?
        try gitCheck(git_repository_index(&index, pointer), "Index")
        defer { git_index_free(index) }
        var ancestor: UnsafePointer<git_index_entry>?
        var ours: UnsafePointer<git_index_entry>?
        var theirs: UnsafePointer<git_index_entry>?
        guard git_index_conflict_get(&ancestor, &ours, &theirs, index, path) == 0 else {
            return ConflictVersions(base: nil, ours: nil, theirs: nil, isConflicted: false)
        }
        func content(_ entry: UnsafePointer<git_index_entry>?) -> Data? {
            guard let entry else { return nil }
            var oid = entry.pointee.id
            var blob: OpaquePointer?
            guard git_blob_lookup(&blob, pointer, &oid) == 0, let blob else { return nil }
            defer { git_blob_free(blob) }
            guard let raw = git_blob_rawcontent(blob) else { return Data() }
            return Data(bytes: raw, count: Int(git_blob_rawsize(blob)))
        }
        return ConflictVersions(base: content(ancestor), ours: content(ours), theirs: content(theirs), isConflicted: true)
    }

    /// Löst einen Konflikt durch Löschen der Datei (z. B. bei „gelöscht vs. geändert“).
    func resolveByDeleting(path: String) throws {
        try? FileManager.default.removeItem(at: workingDirectory.appendingPathComponent(path))
        try stage(paths: [path])
    }

    // MARK: - Submodule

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
