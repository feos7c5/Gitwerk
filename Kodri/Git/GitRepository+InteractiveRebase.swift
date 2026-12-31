import Foundation
import libgit2

/// Aktion je Commit im interaktiven Rebase (wie `git rebase -i`).
enum RebaseAction: String, CaseIterable, Identifiable, Hashable, Sendable, Codable {
    case pick, reword, squash, fixup, drop

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pick: String(localized: "Behalten")
        case .reword: String(localized: "Nachricht ändern")
        case .squash: String(localized: "Zusammenfassen")
        case .fixup: String(localized: "Einfließen lassen")
        case .drop: String(localized: "Entfernen")
        }
    }

    /// Kurze, verständliche Erklärung für Einsteiger.
    var explanation: String {
        switch self {
        case .pick: String(localized: "Der Commit bleibt unverändert.")
        case .reword: String(localized: "Inhalt bleibt, nur die Beschreibung wird neu geschrieben.")
        case .squash: String(localized: "Wird mit dem Commit darüber zu einem einzigen verschmolzen. Beide Beschreibungen werden kombiniert.")
        case .fixup: String(localized: "Wie Zusammenfassen, aber die Beschreibung dieses Commits wird verworfen.")
        case .drop: String(localized: "Der Commit und seine Änderungen verschwinden aus dem Verlauf.")
        }
    }

    var symbol: String {
        switch self {
        case .pick: "checkmark.circle"
        case .reword: "pencil.circle"
        case .squash: "arrow.up.and.down.and.arrow.left.and.right"
        case .fixup: "arrow.up.circle"
        case .drop: "trash.circle"
        }
    }

    /// Für Merge-Commits sinnvolle Aktionen.
    static let forMerges: [RebaseAction] = [.pick, .reword, .drop]
}

struct RebaseTodoItem: Identifiable, Hashable, Sendable {
    var id: String { commit.id }
    let commit: CommitInfo
    var action: RebaseAction = .pick
    /// Neue Nachricht für „reword“ bzw. die zusammengefasste Nachricht bei „squash“.
    var message: String

    init(commit: CommitInfo) {
        self.commit = commit
        self.message = commit.message.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct InteractiveRebaseResult: Sendable {
    enum Kind: Sendable { case finished, paused }
    let kind: Kind
    let rewritten: Int
    let dropped: Int
    /// Bei Pause: Position und betroffener Commit.
    let step: Int
    let total: Int
    let summary: String
}

/// Fortschritt eines pausierten interaktiven Rebase (für die Oberfläche).
struct InteractiveRebaseProgress: Sendable, Equatable {
    let step: Int
    let total: Int
    let summary: String
    let isMerge: Bool
}

/// Auf der Festplatte gespeicherter Zustand, damit ein pausierter Rebase fortgesetzt werden kann.
private struct InteractiveRebaseState: Codable {
    struct Item: Codable {
        let sha: String
        let action: RebaseAction
        let message: String
        let summary: String
    }

    var base: String
    var originalHead: String
    var branchRef: String
    var items: [Item]
    var index: Int
    var rewritten: Int
    var dropped: Int
    var tipIsBase: Bool
}

extension GitRepository {
    static let rebaseBackupReference = "refs/kodri/rebase-backup"

    private var interactiveStateURL: URL { gitDirectory.appendingPathComponent("kodri-rebase.json") }

    private func loadInteractiveState() -> InteractiveRebaseState? {
        guard let data = try? Data(contentsOf: interactiveStateURL) else { return nil }
        return try? JSONDecoder().decode(InteractiveRebaseState.self, from: data)
    }

    private func saveInteractiveState(_ state: InteractiveRebaseState) throws {
        try JSONEncoder().encode(state).write(to: interactiveStateURL, options: .atomic)
    }

    private func clearInteractiveState() {
        try? FileManager.default.removeItem(at: interactiveStateURL)
    }

    var isInteractiveRebasePaused: Bool { loadInteractiveState() != nil }

    func interactiveRebaseProgress() -> InteractiveRebaseProgress? {
        guard let state = loadInteractiveState(), state.index < state.items.count else { return nil }
        let item = state.items[state.index]
        let isMerge = (try? lookupCommit(item.sha)).map { commit -> Bool in
            defer { git_commit_free(commit) }
            return git_commit_parentcount(commit) > 1
        } ?? false
        return InteractiveRebaseProgress(step: state.index + 1, total: state.items.count, summary: item.summary, isMerge: isMerge)
    }

    /// Commits von `base` (exklusiv) bis HEAD entlang des ersten Parents, älteste zuerst.
    func commits(after base: String) throws -> [CommitInfo] {
        guard let head = try headCommit() else { return [] }
        defer { git_commit_free(head) }
        var baseOID = try makeOID(base)

        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { return [] }
        defer { git_revwalk_free(walker) }
        git_revwalk_simplify_first_parent(walker)
        try gitCheck(git_revwalk_sorting(walker, UInt32(GIT_SORT_TOPOLOGICAL.rawValue) | UInt32(GIT_SORT_REVERSE.rawValue)), String(localized: "Verlauf"))
        try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))
        try gitCheck(git_revwalk_hide(walker, &baseOID), String(localized: "Verlauf"))

        var result: [CommitInfo] = []
        var oid = git_oid()
        while git_revwalk_next(&oid, walker) == 0 {
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            result.append(Self.makeCommitInfo(commit))
            git_commit_free(commit)
            if result.count > 500 { throw GitError(String(localized: "Zu viele Commits für einen interaktiven Rebase (max. 500).")) }
        }
        return result
    }

    // MARK: Start

    func interactiveRebase(base: String, todo: [RebaseTodoItem], identity: GitIdentity) throws -> InteractiveRebaseResult {
        guard self.state == .none, !isInteractiveRebasePaused else {
            throw GitError(String(localized: "Es läuft bereits ein Vorgang. Bitte zuerst abschließen oder abbrechen."))
        }
        let head = headInfo()
        guard let branch = head.branchName, !head.isDetached, !head.isUnborn else {
            throw GitError(String(localized: "Interaktiver Rebase ist nur auf einem Branch mit Commits möglich."))
        }
        let tracked = try status().filter { !$0.isUntracked }
        guard tracked.isEmpty else {
            throw GitError(.uncommitted, String(localized: "Bitte zuerst alle Änderungen committen oder beiseitelegen (Stash)."))
        }
        if let first = todo.first(where: { $0.action != .drop }), first.action == .squash || first.action == .fixup {
            throw GitError(String(localized: "Der oberste Commit kann nicht mit einem darüber zusammengefasst werden – darüber gibt es nichts. Bitte „Behalten“ wählen."))
        }
        if let merge = todo.first(where: { $0.commit.isMerge && ($0.action == .squash || $0.action == .fixup) }) {
            throw GitError(String(localized: "Der Merge-Commit „\(merge.commit.summary)“ kann behalten, umbenannt oder entfernt werden, aber nicht zusammengefasst."))
        }
        if let octopus = todo.first(where: { $0.commit.parentIDs.count > 2 }) {
            throw GitError(String(localized: "„\(octopus.commit.summary)“ führt mehr als zwei Branches zusammen. Solche Merges werden nicht unterstützt."))
        }

        var originalHead = git_oid()
        try gitCheck(git_reference_name_to_id(&originalHead, pointer, "HEAD"), "HEAD")

        // Sicherung des alten Stands für „Rückgängig“ und „Abbrechen“.
        var backup: OpaquePointer?
        try gitCheck(git_reference_create(&backup, pointer, Self.rebaseBackupReference, &originalHead, 1,
                                          "kodri: before interactive rebase"), String(localized: "Sicherung"))
        git_reference_free(backup)

        let stateItems: [InteractiveRebaseState.Item] = todo.map { item in
            InteractiveRebaseState.Item(sha: item.commit.id, action: item.action, message: item.message,
                                        summary: item.commit.summary)
        }
        var rebaseState = InteractiveRebaseState(
            base: base, originalHead: originalHead.hexString, branchRef: "refs/heads/\(branch)",
            items: stateItems, index: 0, rewritten: 0, dropped: 0, tipIsBase: true)

        return try withSignature(identity) { (committer) -> InteractiveRebaseResult in
            let tip = try lookupCommit(base)
            return try runSequence(state: &rebaseState, from: 0, tip: tip, committer: committer)
        }
    }

    // MARK: Fortsetzen / Überspringen / Abbrechen

    /// Setzt nach dem Lösen eines Konflikts fort.
    func continueInteractiveRebase(identity: GitIdentity) throws -> InteractiveRebaseResult {
        guard var state = loadInteractiveState() else { throw GitError(String(localized: "Kein pausierter interaktiver Rebase gefunden.")) }
        if try hasConflicts() {
            throw GitError(.mergeConflicts, String(localized: "Es gibt noch ungelöste Konflikte. Öffne die markierten Dateien, löse sie und markiere sie als gelöst."))
        }
        let item = state.items[state.index]
        return try withSignature(identity) { (committer) -> InteractiveRebaseResult in
            let original = try lookupCommit(item.sha)
            defer { git_commit_free(original) }
            guard let head = try headCommit() else { throw GitError(String(localized: "HEAD fehlt.")) }
            defer { git_commit_free(head) }

            var treeOID = git_oid()
            var indexOut: OpaquePointer?
            try gitCheck(git_repository_index(&indexOut, pointer), "Index")
            defer { git_index_free(indexOut) }
            try gitCheck(git_index_write_tree(&treeOID, indexOut), "Tree")
            var treeOut: OpaquePointer?
            try gitCheck(git_tree_lookup(&treeOut, pointer, &treeOID), "Tree")
            defer { git_tree_free(treeOut) }

            var newOID = git_oid()
            let isMerge = git_commit_parentcount(original) > 1
            switch item.action {
            case .squash, .fixup:
                let previous = git_commit_message(head).map { String(cString: $0) } ?? ""
                let message = Self.combinedMessage(action: item.action, previous: previous, item: item, original: original)
                var parents = try parentsOf(head)
                defer { parents.forEach { git_commit_free($0) } }
                var parentPointers: [OpaquePointer?] = parents
                try gitCheck(git_commit_create(&newOID, pointer, nil, git_commit_author(head), committer, nil, message,
                                               treeOut, parentPointers.count, &parentPointers), "Commit")
            default:
                let message = Self.message(for: item, original: original)
                var parentPointers: [OpaquePointer?] = [head]
                var other: OpaquePointer?
                if isMerge {
                    try gitCheck(git_commit_parent(&other, original, 1), "Parent")
                    parentPointers.append(other)
                }
                defer { if let other { git_commit_free(other) } }
                try gitCheck(git_commit_create(&newOID, pointer, nil, git_commit_author(original), committer, nil, message,
                                               treeOut, parentPointers.count, &parentPointers), "Commit")
            }
            git_repository_state_cleanup(pointer)

            var tip: OpaquePointer?
            try gitCheck(git_commit_lookup(&tip, pointer, &newOID), "Commit")
            guard let tip else { throw GitError(String(localized: "Commit fehlt.")) }
            try moveBranch(state.branchRef, to: tip)
            state.rewritten += 1
            state.tipIsBase = false
            return try runSequence(state: &state, from: state.index + 1, tip: tip, committer: committer)
        }
    }

    /// Lässt den Commit weg, bei dem der Konflikt auftrat, und macht weiter.
    func skipInteractiveRebaseStep(identity: GitIdentity) throws -> InteractiveRebaseResult {
        guard var state = loadInteractiveState() else { throw GitError(String(localized: "Kein pausierter interaktiver Rebase gefunden.")) }
        guard let head = try headCommit() else { throw GitError(String(localized: "HEAD fehlt.")) }
        var checkout = git_checkout_options()
        try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), String(localized: "Überspringen"))
        checkout.checkout_strategy = UInt32(GIT_CHECKOUT_FORCE.rawValue)
        try gitCheck(git_reset(pointer, head, GIT_RESET_HARD, &checkout), String(localized: "Überspringen"))
        git_repository_state_cleanup(pointer)
        state.dropped += 1
        return try withSignature(identity) { (committer) -> InteractiveRebaseResult in
            try runSequence(state: &state, from: state.index + 1, tip: head, committer: committer)
        }
    }

    /// Bricht ab und stellt den Stand vor dem Rebase wieder her.
    func abortInteractiveRebase() throws {
        guard let state = loadInteractiveState() else { return }
        try reset(to: state.originalHead, mode: .hard)
        git_repository_state_cleanup(pointer)
        clearInteractiveState()
    }

    // MARK: Kern

    /// Arbeitet die Liste ab `from` ab. Übernimmt den Besitz von `tip`.
    private func runSequence(state: inout InteractiveRebaseState, from start: Int, tip initialTip: OpaquePointer,
                             committer: UnsafeMutablePointer<git_signature>) throws -> InteractiveRebaseResult {
        var owned: [OpaquePointer] = [initialTip]
        defer { owned.forEach { git_commit_free($0) } }
        var tip = initialTip

        var mergeOptions = git_merge_options()
        try gitCheck(git_merge_options_init(&mergeOptions, UInt32(GIT_MERGE_OPTIONS_VERSION)), "Rebase")

        var index = start
        while index < state.items.count {
            let item = state.items[index]
            if item.action == .drop {
                state.dropped += 1
                index += 1
                continue
            }
            let commit = try lookupCommit(item.sha)
            owned.append(commit)
            let isMerge = git_commit_parentcount(commit) > 1

            // Unverändert übernehmen, wenn der Commit schon auf dem aktuellen Stand aufsetzt.
            if item.action == .pick, let firstParent = git_commit_parent_id(commit, 0),
               git_oid_equal(firstParent, git_commit_id(tip)) == 1 {
                tip = commit
                state.tipIsBase = false
                index += 1
                continue
            }

            // Ergebnis im Speicher berechnen.
            var resultIndex: OpaquePointer?
            var other: OpaquePointer?
            if isMerge {
                try gitCheck(git_commit_parent(&other, commit, 1), "Parent")
                if let other { owned.append(other) }
                try gitCheck(git_merge_commits(&resultIndex, pointer, tip, other, &mergeOptions), "Merge")
            } else {
                try gitCheck(git_cherrypick_commit(&resultIndex, pointer, commit, tip, 0, &mergeOptions), "Rebase")
            }
            guard let memoryIndex = resultIndex else { throw GitError(String(localized: "Rebase fehlgeschlagen.")) }
            defer { git_index_free(memoryIndex) }

            if git_index_has_conflicts(memoryIndex) == 1 {
                try pause(state: &state, at: index, tip: tip, commit: commit, otherParent: other)
                return InteractiveRebaseResult(kind: .paused, rewritten: state.rewritten, dropped: state.dropped,
                                               step: index + 1, total: state.items.count, summary: item.summary)
            }

            var treeOID = git_oid()
            try gitCheck(git_index_write_tree_to(&treeOID, memoryIndex, pointer), "Tree")
            var treeOut: OpaquePointer?
            try gitCheck(git_tree_lookup(&treeOut, pointer, &treeOID), "Tree")
            guard let tree = treeOut else { throw GitError(String(localized: "Tree fehlt.")) }
            defer { git_tree_free(tree) }

            var newOID = git_oid()
            switch item.action {
            case .squash, .fixup:
                guard !state.tipIsBase else { throw GitError(String(localized: "Über diesem Commit gibt es nichts zum Zusammenfassen.")) }
                let previous = git_commit_message(tip).map { String(cString: $0) } ?? ""
                let message = Self.combinedMessage(action: item.action, previous: previous, item: item, original: commit)
                let parents = try parentsOf(tip)
                owned.append(contentsOf: parents)
                var parentPointers: [OpaquePointer?] = parents
                try gitCheck(git_commit_create(&newOID, pointer, nil, git_commit_author(tip), committer, nil, message,
                                               tree, parentPointers.count, &parentPointers), "Commit")
            default:
                var parentPointers: [OpaquePointer?] = [tip]
                if isMerge { parentPointers.append(other) }
                try gitCheck(git_commit_create(&newOID, pointer, nil, git_commit_author(commit), committer, nil,
                                               Self.message(for: item, original: commit), tree,
                                               parentPointers.count, &parentPointers), "Commit")
            }
            var newCommit: OpaquePointer?
            try gitCheck(git_commit_lookup(&newCommit, pointer, &newOID), "Commit")
            guard let newCommit else { throw GitError(String(localized: "Commit fehlt.")) }
            owned.append(newCommit)
            tip = newCommit
            state.tipIsBase = false
            state.rewritten += 1
            index += 1
        }

        // Fertig: Arbeitsverzeichnis und Branch auf den neuen Stand bringen.
        var checkout = git_checkout_options()
        try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Checkout")
        checkout.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
        try gitCheck(git_checkout_tree(pointer, tip, &checkout), "Checkout")
        try moveBranch(state.branchRef, to: tip)
        clearInteractiveState()
        return InteractiveRebaseResult(kind: .finished, rewritten: state.rewritten, dropped: state.dropped,
                                       step: state.items.count, total: state.items.count, summary: "")
    }

    /// Hält bei einem Konflikt an: Zwischenstand auschecken und den Schritt mit Konfliktmarkern anwenden.
    private func pause(state: inout InteractiveRebaseState, at index: Int, tip: OpaquePointer,
                       commit: OpaquePointer, otherParent: OpaquePointer?) throws {
        var checkout = git_checkout_options()
        try gitCheck(git_checkout_options_init(&checkout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Checkout")
        checkout.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
        try gitCheck(git_checkout_tree(pointer, tip, &checkout), "Checkout")
        try moveBranch(state.branchRef, to: tip)

        if let otherParent {
            var annotated: OpaquePointer?
            try gitCheck(git_annotated_commit_lookup(&annotated, pointer, git_commit_id(otherParent)), "Merge")
            defer { git_annotated_commit_free(annotated) }
            var heads: [OpaquePointer?] = [annotated]
            var mergeOptions = git_merge_options()
            try gitCheck(git_merge_options_init(&mergeOptions, UInt32(GIT_MERGE_OPTIONS_VERSION)), "Merge")
            var mergeCheckout = git_checkout_options()
            try gitCheck(git_checkout_options_init(&mergeCheckout, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Merge")
            mergeCheckout.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue) | UInt32(GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue)
            try gitCheck(git_merge(pointer, &heads, 1, &mergeOptions, &mergeCheckout), "Merge")
        } else {
            var options = git_cherrypick_options()
            try gitCheck(git_cherrypick_options_init(&options, UInt32(GIT_CHERRYPICK_OPTIONS_VERSION)), "Rebase")
            options.checkout_opts.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue) |
                UInt32(GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue)
            try gitCheck(git_cherrypick(pointer, commit, &options), "Rebase")
        }
        state.index = index
        try saveInteractiveState(state)
    }

    private func moveBranch(_ reference: String, to commit: OpaquePointer) throws {
        var ref: OpaquePointer?
        try gitCheck(git_reference_lookup(&ref, pointer, reference), "Branch")
        defer { git_reference_free(ref) }
        var updated: OpaquePointer?
        try gitCheck(git_reference_set_target(&updated, ref, git_commit_id(commit), "rebase -i (Kodri)"), "Branch")
        git_reference_free(updated)
    }

    /// Eltern eines Commits (Aufrufer gibt sie frei).
    private func parentsOf(_ commit: OpaquePointer) throws -> [OpaquePointer] {
        var result: [OpaquePointer] = []
        for index in 0..<git_commit_parentcount(commit) {
            var parent: OpaquePointer?
            try gitCheck(git_commit_parent(&parent, commit, index), "Parent")
            if let parent { result.append(parent) }
        }
        return result
    }

    private static func message(for item: InteractiveRebaseState.Item, original: OpaquePointer) -> String {
        let text = item.action == .reword ? item.message : (git_commit_message(original).map { String(cString: $0) } ?? item.message)
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func combinedMessage(action: RebaseAction, previous: String, item: InteractiveRebaseState.Item,
                                        original: OpaquePointer) -> String {
        let previousText = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        if action == .fixup { return previousText + "\n" }
        let originalText = (git_commit_message(original).map { String(cString: $0) } ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let custom = item.message.trimmingCharacters(in: .whitespacesAndNewlines)
        // Eigene Nachricht im Editor? Dann genau diese verwenden, sonst beide kombinieren.
        if custom != originalText { return custom + "\n" }
        return previousText + "\n\n" + originalText + "\n"
    }

    // MARK: Rückgängig

    var hasRebaseBackup: Bool {
        var oid = git_oid()
        return git_reference_name_to_id(&oid, pointer, Self.rebaseBackupReference) == 0 && !isInteractiveRebasePaused
    }

    /// Stellt den Stand vor dem letzten interaktiven Rebase wieder her.
    func undoInteractiveRebase() throws {
        var oid = git_oid()
        try gitCheck(git_reference_name_to_id(&oid, pointer, Self.rebaseBackupReference), String(localized: "Sicherung"))
        try reset(to: oid.hexString, mode: .hard)
        var ref: OpaquePointer?
        if git_reference_lookup(&ref, pointer, Self.rebaseBackupReference) == 0, let ref {
            _ = git_reference_delete(ref)
            git_reference_free(ref)
        }
    }
}
