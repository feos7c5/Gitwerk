import Foundation
import libgit2

/// Dünne, eigene Swift-Hülle um ein libgit2-Repository.
/// Instanzen sind nicht thread-sicher und sollten nur innerhalb eines `GitWorker`-Jobs leben.
final class GitRepository {
    let pointer: OpaquePointer
    let workingDirectory: URL

    init(at url: URL) throws {
        GitRuntime.ensureInitialized()
        var repoOut: OpaquePointer?
        try gitCheck(git_repository_open(&repoOut, url.path), String(localized: "Repository öffnen"))
        guard let repo = repoOut else { throw GitError(String(localized: "Repository konnte nicht geöffnet werden.")) }
        pointer = repo
        if let workdir = git_repository_workdir(repo) {
            workingDirectory = URL(fileURLWithPath: String(cString: workdir), isDirectory: true)
        } else {
            workingDirectory = url
        }
    }

    deinit {
        git_repository_free(pointer)
    }

    /// Legt ein neues Repository mit dem gewünschten Start-Branch an.
    static func create(at url: URL, initialBranch: String) throws {
        GitRuntime.ensureInitialized()
        var options = git_repository_init_options()
        try gitCheck(git_repository_init_options_init(&options, UInt32(GIT_REPOSITORY_INIT_OPTIONS_VERSION)), "Init")
        options.flags = UInt32(GIT_REPOSITORY_INIT_MKPATH.rawValue)
        var repo: OpaquePointer?
        try initialBranch.withCString { branch in
            options.initial_head = branch
            try gitCheck(git_repository_init_ext(&repo, url.path, &options), String(localized: "Repository anlegen"))
        }
        git_repository_free(repo)
    }

    static func isRepository(_ url: URL) -> Bool {
        GitRuntime.ensureInitialized()
        var repo: OpaquePointer?
        let result = git_repository_open_ext(&repo, url.path, UInt32(GIT_REPOSITORY_OPEN_NO_SEARCH.rawValue), nil)
        git_repository_free(repo)
        return result == 0
    }

    /// Das .git-Verzeichnis.
    var gitDirectory: URL {
        URL(fileURLWithPath: String(cString: git_repository_path(pointer)), isDirectory: true)
    }

    var isHeadUnborn: Bool { git_repository_head_unborn(pointer) == 1 }

    var state: RepositoryState {
        let raw = Int(git_repository_state(pointer))
        switch raw {
        case Int(GIT_REPOSITORY_STATE_NONE.rawValue): return .none
        case Int(GIT_REPOSITORY_STATE_MERGE.rawValue): return .merge
        case Int(GIT_REPOSITORY_STATE_REVERT.rawValue), Int(GIT_REPOSITORY_STATE_REVERT_SEQUENCE.rawValue): return .revert
        case Int(GIT_REPOSITORY_STATE_CHERRYPICK.rawValue), Int(GIT_REPOSITORY_STATE_CHERRYPICK_SEQUENCE.rawValue): return .cherryPick
        case Int(GIT_REPOSITORY_STATE_REBASE.rawValue), Int(GIT_REPOSITORY_STATE_REBASE_INTERACTIVE.rawValue),
             Int(GIT_REPOSITORY_STATE_REBASE_MERGE.rawValue): return .rebase
        default: return .other
        }
    }

    /// Name des Branches, auf den HEAD symbolisch zeigt (funktioniert auch ohne Commits).
    func symbolicHeadBranch() -> String? {
        var refOut: OpaquePointer?
        guard git_reference_lookup(&refOut, pointer, "HEAD") == 0, let ref = refOut else { return nil }
        defer { git_reference_free(ref) }
        guard let target = git_reference_symbolic_target(ref) else { return nil }
        let full = String(cString: target)
        return full.hasPrefix("refs/heads/") ? String(full.dropFirst("refs/heads/".count)) : full
    }

    func headInfo() -> HeadInfo {
        var info = HeadInfo.empty
        info.state = state
        info.isUnborn = isHeadUnborn
        info.isDetached = git_repository_head_detached(pointer) == 1

        if info.isUnborn {
            info.branchName = symbolicHeadBranch()
            return info
        }

        var headOut: OpaquePointer?
        guard git_repository_head(&headOut, pointer) == 0, let head = headOut else { return info }
        defer { git_reference_free(head) }

        if let oid = git_reference_target(head) {
            info.shortSHA = String(oid.pointee.hexString.prefix(7))
        }

        guard !info.isDetached else { return info }

        if let name = git_reference_shorthand(head) {
            info.branchName = String(cString: name)
        }

        var upstream: OpaquePointer?
        if git_branch_upstream(&upstream, head) == 0, let upstream {
            defer { git_reference_free(upstream) }
            var upName: UnsafePointer<CChar>?
            if git_branch_name(&upName, upstream) == 0, let upName {
                info.upstream = String(cString: upName)
            }
            if let local = git_reference_target(head), let remote = git_reference_target(upstream) {
                var ahead = 0
                var behind = 0
                if git_graph_ahead_behind(&ahead, &behind, pointer, local, remote) == 0 {
                    info.ahead = ahead
                    info.behind = behind
                }
            }
        }
        return info
    }

    /// Gibt den HEAD-Commit zurück (Aufrufer muss `git_commit_free` aufrufen) oder nil bei leerem Repo.
    func headCommit() throws -> OpaquePointer? {
        if isHeadUnborn { return nil }
        var oid = git_oid()
        try gitCheck(git_reference_name_to_id(&oid, pointer, "HEAD"), String(localized: "HEAD lesen"))
        var commit: OpaquePointer?
        try gitCheck(git_commit_lookup(&commit, pointer, &oid), "HEAD-Commit")
        return commit
    }

    func lookupCommit(_ sha: String) throws -> OpaquePointer {
        var oid = try makeOID(sha)
        var commitOut: OpaquePointer?
        try gitCheck(git_commit_lookup(&commitOut, pointer, &oid), "Commit \(sha.prefix(7))")
        guard let commit = commitOut else { throw GitError(.notFound, String(localized: "Commit nicht gefunden.")) }
        return commit
    }

    func status() throws -> [StatusEntry] {
        var options = git_status_options()
        try gitCheck(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)), "Status")
        options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR
        var statusFlags: UInt32 = UInt32(GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue)
        statusFlags |= UInt32(GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS.rawValue)
        statusFlags |= UInt32(GIT_STATUS_OPT_RENAMES_HEAD_TO_INDEX.rawValue)
        statusFlags |= UInt32(GIT_STATUS_OPT_SORT_CASE_INSENSITIVELY.rawValue)
        options.flags = statusFlags

        var listOut: OpaquePointer?
        options.flags |= UInt32(GIT_STATUS_OPT_UPDATE_INDEX.rawValue)
        var result = git_status_list_new(&listOut, pointer, &options)
        if result == GIT_ELOCKED.rawValue {
            options.flags &= ~UInt32(GIT_STATUS_OPT_UPDATE_INDEX.rawValue)
            result = git_status_list_new(&listOut, pointer, &options)
        }
        try gitCheck(result, String(localized: "Status lesen"))
        guard let list = listOut else { return [] }
        defer { git_status_list_free(list) }

        var entries: [StatusEntry] = []
        let count = git_status_list_entrycount(list)
        for index in 0..<count {
            guard let entry = git_status_byindex(list, index)?.pointee else { continue }
            let flags = UInt32(entry.status.rawValue)
            if flags & UInt32(GIT_STATUS_IGNORED.rawValue) != 0 { continue }

            func has(_ flag: git_status_t) -> Bool { flags & UInt32(flag.rawValue) != 0 }

            var indexKind: ChangeKind?
            if has(GIT_STATUS_INDEX_NEW) { indexKind = .added }
            else if has(GIT_STATUS_INDEX_MODIFIED) { indexKind = .modified }
            else if has(GIT_STATUS_INDEX_DELETED) { indexKind = .deleted }
            else if has(GIT_STATUS_INDEX_RENAMED) { indexKind = .renamed }
            else if has(GIT_STATUS_INDEX_TYPECHANGE) { indexKind = .typeChange }

            var workKind: ChangeKind?
            if has(GIT_STATUS_WT_NEW) { workKind = .untracked }
            else if has(GIT_STATUS_WT_MODIFIED) { workKind = .modified }
            else if has(GIT_STATUS_WT_DELETED) { workKind = .deleted }
            else if has(GIT_STATUS_WT_RENAMED) { workKind = .renamed }
            else if has(GIT_STATUS_WT_TYPECHANGE) { workKind = .typeChange }

            let conflicted = has(GIT_STATUS_CONFLICTED)

            var path = ""
            var oldPath: String?
            if let delta = entry.index_to_workdir?.pointee {
                path = delta.new_file.path.map { String(cString: $0) } ?? ""
            }
            if path.isEmpty, let delta = entry.head_to_index?.pointee {
                path = delta.new_file.path.map { String(cString: $0) } ?? ""
            }
            if let delta = entry.head_to_index?.pointee, indexKind == .renamed {
                oldPath = delta.old_file.path.map { String(cString: $0) }
            }
            guard !path.isEmpty else { continue }

            entries.append(StatusEntry(path: path, oldPath: oldPath, indexStatus: indexKind,
                                       workTreeStatus: workKind, isConflicted: conflicted))
        }
        return entries
    }

    func withIndex<R>(_ body: (OpaquePointer) throws -> R) throws -> R {
        var indexOut: OpaquePointer?
        try gitCheck(git_repository_index(&indexOut, pointer), String(localized: "Index öffnen"))
        guard let index = indexOut else { throw GitError(String(localized: "Index nicht verfügbar.")) }
        defer { git_index_free(index) }
        return try body(index)
    }

    func stage(paths: [String]) throws {
        try withIndex { index in
            for path in paths {
                let exists = FileManager.default.fileExists(atPath: workingDirectory.appendingPathComponent(path).path)
                try gitCheck(exists ? git_index_add_bypath(index, path) : git_index_remove_bypath(index, path),
                             String(localized: "Stagen von \(path)"))
            }
            try gitCheck(git_index_write(index), String(localized: "Index schreiben"))
        }
    }

    func stageAll() throws {
        try withIndex { index in
            try withGitStrArray(["*"]) { spec in
                try gitCheck(git_index_add_all(index, &spec, UInt32(GIT_INDEX_ADD_DEFAULT.rawValue), nil, nil), String(localized: "Alles stagen"))
                try gitCheck(git_index_update_all(index, &spec, nil, nil), String(localized: "Alles stagen"))
            }
            try gitCheck(git_index_write(index), String(localized: "Index schreiben"))
        }
    }

    func unstage(paths: [String]) throws {
        if let head = try headCommit() {
            defer { git_commit_free(head) }
            try withGitStrArray(paths) { spec in
                try gitCheck(git_reset_default(pointer, head, &spec), "Unstagen")
            }
        } else {
            try withIndex { index in
                for path in paths {
                    try gitCheck(git_index_remove_bypath(index, path), String(localized: "Unstagen von \(path)"))
                }
                try gitCheck(git_index_write(index), String(localized: "Index schreiben"))
            }
        }
    }

    /// Verwirft Änderungen im Arbeitsverzeichnis (Stand des Index wird wiederhergestellt).
    /// Neue, nicht versionierte Dateien werden gelöscht.
    func discard(entries: [StatusEntry]) throws {
        let untracked = entries.filter(\.isUntracked)
        let tracked = entries.filter { !$0.isUntracked }

        for entry in untracked {
            try? FileManager.default.removeItem(at: workingDirectory.appendingPathComponent(entry.path))
        }

        guard !tracked.isEmpty else { return }
        var options = try checkoutOptions(GIT_CHECKOUT_FORCE, GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH)
        try withGitStrArray(tracked.map(\.path)) { spec in
            options.paths = spec
            try gitCheck(git_checkout_index(pointer, nil, &options), String(localized: "Änderungen verwerfen"))
        }
    }

    func hasConflicts() throws -> Bool {
        try withIndex { git_index_has_conflicts($0) == 1 }
    }

    private final class OIDCollector {
        var oids: [git_oid] = []
    }

    private func mergeHeads() -> [git_oid] {
        let collector = OIDCollector()
        let payload = Unmanaged.passUnretained(collector).toOpaque()
        _ = git_repository_mergehead_foreach(pointer, { oid, payload in
            guard let oid, let payload else { return 0 }
            let collector = Unmanaged<OIDCollector>.fromOpaque(payload).takeUnretainedValue()
            collector.oids.append(oid.pointee)
            return 0
        }, payload)
        return withExtendedLifetime(collector) { collector.oids }
    }

    @discardableResult
    func commit(message: String, identity: GitIdentity, amend: Bool = false) throws -> String {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw GitError(.general, String(localized: "Bitte eine Commit-Nachricht eingeben.")) }

        return try withSignature(identity) { signature in
            let tree = try withIndex { index in
                guard git_index_has_conflicts(index) == 0 else {
                    throw GitError(.mergeConflicts, String(localized: "Es gibt noch ungelöste Konflikte. Bitte die Dateien bearbeiten und stagen."))
                }
                return try writeTree(index)
            }
            defer { git_tree_free(tree) }
            let head = try headCommit()
            defer { git_commit_free(head) }

            var author = UnsafePointer(signature)
            var parents: [OpaquePointer] = []
            defer { parents.forEach { git_commit_free($0) } }
            var kind = "commit"
            if amend {
                guard let head else { throw GitError(.unbornBranch, String(localized: "Es gibt noch keinen Commit zum Ändern.")) }
                author = git_commit_author(head) ?? author
                parents = try self.parents(of: head)
                kind = "commit (amend)"
            } else {
                parents = try mergeHeads().map { try lookupCommit($0.hexString) }
                if !parents.isEmpty { kind = "commit (merge)" }
                if let head {
                    if parents.isEmpty, git_commit_tree_id(head)?.pointee == git_tree_id(tree)?.pointee {
                        throw GitError(.nothingToCommit, String(localized: "Keine gestagten Änderungen zum Committen."))
                    }
                    parents.insert(try lookupCommit(git_commit_id(head).pointee.hexString), at: 0)
                } else {
                    guard git_tree_entrycount(tree) > 0 else {
                        throw GitError(.nothingToCommit, String(localized: "Keine gestagten Änderungen zum Committen."))
                    }
                    kind = "commit (initial)"
                }
            }
            let summary = cleaned.prefix { !$0.isNewline }
            let oid = try createCommitObject(author: author, committer: signature, message: cleaned + "\n", tree: tree,
                                             parents: parents, reflogMessage: "\(kind): \(summary)")
            if state != .none { git_repository_state_cleanup(pointer) }
            return oid.hexString
        }
    }

    /// Schreibt den Index als Ordner. Der Aufrufer gibt ihn frei.
    func writeTree(_ index: OpaquePointer) throws -> OpaquePointer {
        var treeID = git_oid()
        try gitCheck(git_index_write_tree_to(&treeID, index, pointer), String(localized: "Tree schreiben"))
        var tree: OpaquePointer?
        try gitCheck(git_tree_lookup(&tree, pointer, &treeID), String(localized: "Tree lesen"))
        guard let tree else { throw GitError(String(localized: "Tree fehlt.")) }
        return tree
    }

    /// Eltern eines Commits. Der Aufrufer gibt sie frei.
    func parents(of commit: OpaquePointer) throws -> [OpaquePointer] {
        try (0..<git_commit_parentcount(commit)).compactMap { index in
            var parent: OpaquePointer?
            try gitCheck(git_commit_parent(&parent, commit, index), "Parent")
            return parent
        }
    }

    /// Verlauf ab HEAD; mit `allBranches` zusätzlich aller lokalen und Remote-Branches (für den Graphen).
    func log(limit: Int, skip: Int = 0, allBranches: Bool = false) throws -> [CommitInfo] {
        guard allBranches else { return try commits(limit: limit, skip: skip) }
        return try commits(.topological, limit: limit, skip: skip) { walker in
            try Self.fromHead(walker)
            _ = git_revwalk_push_glob(walker, "refs/heads/*")
            _ = git_revwalk_push_glob(walker, "refs/remotes/*")
        }
    }

    func commitInfo(_ sha: String) throws -> CommitInfo {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        return Self.makeCommitInfo(commit)
    }

    static func makeCommitInfo(_ commit: OpaquePointer) -> CommitInfo {
        let id = git_commit_id(commit).pointee.hexString
        let message = git_commit_message(commit).map { String(cString: $0) } ?? ""
        let summary = git_commit_summary(commit).map { String(cString: $0) } ?? ""
        var authorName = "", authorEmail = "", committerName = ""
        var authorDate = Date(), commitDate = Date()
        if let author = git_commit_author(commit)?.pointee {
            authorName = author.name.map { String(cString: $0) } ?? ""
            authorEmail = author.email.map { String(cString: $0) } ?? ""
            authorDate = dateFrom(author.when)
        }
        if let committer = git_commit_committer(commit)?.pointee {
            committerName = committer.name.map { String(cString: $0) } ?? ""
            commitDate = dateFrom(committer.when)
        }
        var parents: [String] = []
        let count = git_commit_parentcount(commit)
        for index in 0..<count {
            if let parent = git_commit_parent_id(commit, index) {
                parents.append(parent.pointee.hexString)
            }
        }
        return CommitInfo(id: id, summary: summary, message: message, authorName: authorName,
                          authorEmail: authorEmail, date: authorDate, committerName: committerName,
                          commitDate: commitDate, parentIDs: parents)
    }

    func reset(to sha: String, mode: ResetMode) throws {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        let type = switch mode {
        case .soft: GIT_RESET_SOFT
        case .mixed: GIT_RESET_MIXED
        case .hard: GIT_RESET_HARD
        }
        try reset(to: commit, type, "Reset")
    }

    /// Setzt den Branch auf `commit`. Bei `GIT_RESET_HARD` werden auch die Dateien ersetzt.
    func reset(to commit: OpaquePointer, _ type: git_reset_t, _ context: @autoclosure () -> String) throws {
        var options = try checkoutOptions(GIT_CHECKOUT_FORCE)
        try gitCheck(git_reset(pointer, commit, type, &options), context())
    }

    func checkoutOptions(_ strategy: git_checkout_strategy_t...) throws -> git_checkout_options {
        var options = git_checkout_options()
        try gitCheck(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Checkout")
        options.checkout_strategy = strategy.reduce(0) { $0 | UInt32($1.rawValue) }
        return options
    }

    /// Ersetzt die Dateien durch den Stand von `commit`, ohne offene Änderungen zu überschreiben.
    func checkoutTree(of commit: OpaquePointer) throws {
        var options = try checkoutOptions(GIT_CHECKOUT_SAFE)
        try gitCheck(git_checkout_tree(pointer, commit, &options), "Checkout")
    }

    /// Merge, Rebase und Co. brauchen einen Stand, in dem nichts anderes läuft.
    func requireIdle() throws {
        guard state == .none else {
            throw GitError(String(localized: "Es läuft bereits ein Vorgang (\(state.label ?? "")). Bitte zuerst abschließen."))
        }
    }

    /// Macht einen Commit rückgängig. Bei einem Merge zählt der Branch, in den gemergt wurde.
    func revert(_ sha: String) throws {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        var options = git_revert_options()
        try gitCheck(git_revert_options_init(&options, UInt32(GIT_REVERT_OPTIONS_VERSION)), "Revert")
        if git_commit_parentcount(commit) > 1 { options.mainline = 1 }
        try gitCheck(git_revert(pointer, commit, &options), "Revert")
    }

    func checkoutDetached(_ sha: String) throws {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        try checkoutTree(of: commit)
        try gitCheck(git_repository_set_head_detached(pointer, git_commit_id(commit)), String(localized: "HEAD setzen"))
    }

    func stashSave(message: String, identity: GitIdentity, includeUntracked: Bool) throws {
        try withSignature(identity) { signature in
            var oid = git_oid()
            let flags = includeUntracked ? GIT_STASH_INCLUDE_UNTRACKED : GIT_STASH_DEFAULT
            let result = git_stash_save(&oid, pointer, signature, message.isEmpty ? nil : message, UInt32(flags.rawValue))
            if result == GIT_ENOTFOUND.rawValue {
                throw GitError(.nothingToCommit, String(localized: "Keine Änderungen zum Stashen."))
            }
            try gitCheck(result, "Stash")
        }
    }

    private final class StashCollector {
        var items: [StashInfo] = []
    }

    func stashes() -> [StashInfo] {
        let collector = StashCollector()
        _ = git_stash_foreach(pointer, { index, message, _, payload in
            guard let payload else { return 0 }
            let collector = Unmanaged<StashCollector>.fromOpaque(payload).takeUnretainedValue()
            collector.items.append(StashInfo(index: index, message: message.map { String(cString: $0) } ?? "Stash"))
            return 0
        }, Unmanaged.passUnretained(collector).toOpaque())
        return withExtendedLifetime(collector) { collector.items }
    }

    func stashPop(index: Int) throws {
        let result = git_stash_pop(pointer, index, nil)
        if result == GIT_ECONFLICT.rawValue || result == GIT_EMERGECONFLICT.rawValue {
            throw GitError(.conflict, String(localized: "Stash konnte nicht angewendet werden: Konflikte mit lokalen Änderungen."))
        }
        try gitCheck(result, String(localized: "Stash anwenden"))
    }

    func stashDrop(index: Int) throws {
        try gitCheck(git_stash_drop(pointer, index), String(localized: "Stash löschen"))
    }

    func configString(_ key: String) -> String? {
        var config: OpaquePointer?
        guard git_repository_config_snapshot(&config, pointer) == 0, let config else { return nil }
        defer { git_config_free(config) }
        var value: UnsafePointer<CChar>?
        guard git_config_get_string(&value, config, key) == 0, let value else { return nil }
        return String(cString: value)
    }

    func setConfigString(_ key: String, _ value: String?) throws {
        var config: OpaquePointer?
        try gitCheck(git_repository_config(&config, pointer), String(localized: "Konfiguration"))
        defer { git_config_free(config) }
        if let value, !value.isEmpty {
            try gitCheck(git_config_set_string(config, key, value), String(localized: "Konfiguration schreiben"))
        } else {
            _ = git_config_delete_entry(config, key)
        }
    }
}
