import Foundation
import libgit2

/// Ein Eintrag im „Rückgängig-Verlauf“ (Reflog von HEAD).
struct ReflogEntry: Identifiable, Hashable, Sendable {
    /// Position im Reflog (0 = neuester Eintrag).
    let id: Int
    let oldID: String
    let newID: String
    let message: String
    let date: Date
    let author: String

    /// Verständliche Beschreibung der Aktion.
    var title: String { ReflogDescriber.title(for: message) }
    var systemImage: String { ReflogDescriber.symbol(for: message) }
}

enum ReflogDescriber {
    static func title(for message: String) -> String {
        func rest(after prefix: String) -> String {
            String(message.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("commit (initial):") { return "Erster Commit „\(rest(after: "commit (initial):"))“" }
        if message.hasPrefix("commit (amend):") { return "Commit geändert: „\(rest(after: "commit (amend):"))“" }
        if message.hasPrefix("commit (merge):") { return "Merge abgeschlossen: „\(rest(after: "commit (merge):"))“" }
        if message.hasPrefix("commit:") { return "Commit „\(rest(after: "commit:"))“" }
        if message.hasPrefix("checkout: moving from ") {
            let parts = rest(after: "checkout: moving from ").components(separatedBy: " to ")
            if parts.count == 2 { return "Gewechselt von „\(shorten(parts[0]))“ zu „\(shorten(parts[1]))“" }
            return "Branch gewechselt"
        }
        if message.hasPrefix("reset: moving to ") { return "Zurückgesetzt auf \(shorten(rest(after: "reset: moving to ")))" }
        if message.hasPrefix("gitwerk: undo") { return "Rückgängig gemacht" }
        if message.hasPrefix("gitwerk: interactive rebase") || message.hasPrefix("rebase -i") { return "Verlauf bearbeitet (interaktiver Rebase)" }
        if message.hasPrefix("rebase") { return "Rebase" }
        if message.hasPrefix("pull") { return "Pull" }
        if message.hasPrefix("merge ") {
            let detail = rest(after: "merge ")
            if detail.contains("Fast-forward") { return "Übernommen (Fast-Forward): \(detail.components(separatedBy: ":").first ?? detail)" }
            return "Merge: \(detail)"
        }
        if message.hasPrefix("cherry-pick") { return "Cherry-Pick: \(rest(after: "cherry-pick:"))" }
        if message.hasPrefix("revert") { return "Revert" }
        if message.hasPrefix("clone") { return "Geklont" }
        if message.hasPrefix("branch: Created from") { return "Branch angelegt" }
        if message.hasPrefix("fetch") { return "Fetch" }
        return message.isEmpty ? "Änderung" : message
    }

    static func symbol(for message: String) -> String {
        if message.hasPrefix("commit (amend)") { return "pencil.circle" }
        if message.hasPrefix("commit (merge)") || message.hasPrefix("merge") { return "arrow.triangle.merge" }
        if message.hasPrefix("commit") { return "checkmark.circle" }
        if message.hasPrefix("checkout") { return "arrow.triangle.branch" }
        if message.hasPrefix("reset") || message.hasPrefix("gitwerk: undo") { return "arrow.uturn.backward.circle" }
        if message.contains("rebase") { return "arrow.up.and.down.text.horizontal" }
        if message.hasPrefix("pull") { return "arrow.down.circle" }
        if message.hasPrefix("cherry-pick") { return "arrow.right.circle" }
        if message.hasPrefix("clone") { return "square.and.arrow.down" }
        return "circle"
    }

    private static func shorten(_ value: String) -> String {
        value.count == 40 && value.allSatisfy(\.isHexDigit) ? String(value.prefix(7)) : value
    }
}

extension GitRepository {
    /// Liest den Reflog von HEAD (neueste zuerst).
    func reflog(limit: Int = 300) throws -> [ReflogEntry] {
        var reflogOut: OpaquePointer?
        try gitCheck(git_reflog_read(&reflogOut, pointer, "HEAD"), "Rückgängig-Verlauf")
        guard let reflog = reflogOut else { return [] }
        defer { git_reflog_free(reflog) }
        let count = min(git_reflog_entrycount(reflog), limit)
        var entries: [ReflogEntry] = []
        for index in 0..<count {
            guard let entry = git_reflog_entry_byindex(reflog, index) else { continue }
            let message = git_reflog_entry_message(entry).map { String(cString: $0) } ?? ""
            var date = Date()
            var author = ""
            if let committer = git_reflog_entry_committer(entry) {
                date = Date(timeIntervalSince1970: TimeInterval(committer.pointee.when.time))
                author = committer.pointee.name.map { String(cString: $0) } ?? ""
            }
            entries.append(ReflogEntry(id: index,
                                       oldID: git_reflog_entry_id_old(entry)?.pointee.hexString ?? "",
                                       newID: git_reflog_entry_id_new(entry)?.pointee.hexString ?? "",
                                       message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                                       date: date, author: author))
        }
        return entries
    }

    /// Springt zu einem früheren Stand. Lokale Änderungen werden vorher automatisch als Stash gesichert,
    /// der aktuelle Stand wird unter `refs/gitwerk/undo-backup` gemerkt – nichts geht verloren.
    /// - Returns: true, wenn lokale Änderungen gestasht wurden.
    @discardableResult
    func travel(to sha: String, identity: GitIdentity) throws -> Bool {
        var stashed = false
        if try !status().isEmpty {
            if identity.isValid {
                try stashSave(message: "Automatisch gesichert vor „Rückgängig“", identity: identity, includeUntracked: true)
                stashed = true
            } else {
                throw GitError("Es gibt ungespeicherte Änderungen. Bitte erst committen oder Name & E-Mail eintragen, damit Gitwerk sie sichern kann.")
            }
        }
        if !isHeadUnborn, let head = try headCommit() {
            var ref: OpaquePointer?
            _ = git_reference_create(&ref, pointer, "refs/gitwerk/undo-backup", git_commit_id(head), 1, "gitwerk: undo backup")
            git_reference_free(ref)
            git_commit_free(head)
        }
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        var options = git_checkout_options()
        try gitCheck(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Rückgängig")
        options.checkout_strategy = UInt32(GIT_CHECKOUT_FORCE.rawValue)
        try gitCheck(git_reset(pointer, commit, GIT_RESET_HARD, &options), "Rückgängig")
        git_repository_state_cleanup(pointer)
        return stashed
    }
}
