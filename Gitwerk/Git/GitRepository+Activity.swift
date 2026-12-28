import Foundation
import libgit2

extension GitRepository {
    /// Commits je Tag (ab HEAD) für die Widgets, dazu geänderte Zeilen der letzten Wochen.
    func activity(identity: GitIdentity, today: Int = WidgetSnapshot.day(.now)) -> WidgetSnapshot.Activity {
        let length = WidgetSnapshot.Activity.length
        let lineDays = WidgetSnapshot.Activity.lineDays
        var result = WidgetSnapshot.Activity(lastDay: today, all: Array(repeating: 0, count: length),
                                             mine: Array(repeating: 0, count: length),
                                             added: Array(repeating: 0, count: lineDays),
                                             removed: Array(repeating: 0, count: lineDays))
        guard !isHeadUnborn else { return result }
        var walkerOut: OpaquePointer?
        guard git_revwalk_new(&walkerOut, pointer) == 0, let walker = walkerOut else { return result }
        defer { git_revwalk_free(walker) }
        git_revwalk_sorting(walker, UInt32(GIT_SORT_TIME.rawValue))
        guard git_revwalk_push_head(walker) == 0 else { return result }

        let email = identity.email.lowercased()
        let name = identity.name.lowercased()
        var oid = git_oid()
        var visited = 0, measured = 0, tooOld = 0
        // Sortiert ist nach Commit-Datum; einzelne ältere Commits dazwischen beenden die Suche noch nicht.
        while visited < 10_000, tooOld < 50, git_revwalk_next(&oid, walker) == 0 {
            visited += 1
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            defer { git_commit_free(commit) }
            let info = Self.makeCommitInfo(commit)
            let age = today - WidgetSnapshot.day(info.date)
            guard age < length else { tooOld += 1; continue }
            guard age >= 0, !info.isMerge else { continue }
            result.all[length - 1 - age] += 1
            // Ohne hinterlegten Namen zählt alles als eigene Arbeit.
            let isMine = (email.isEmpty && name.isEmpty)
                || (!email.isEmpty && info.authorEmail.lowercased() == email)
                || (!name.isEmpty && info.authorName.lowercased() == name)
            guard isMine else { continue }
            result.mine[length - 1 - age] += 1
            if age < lineDays, measured < 200, let lines = changedLines(commit) {
                measured += 1
                result.added[lineDays - 1 - age] += lines.added
                result.removed[lineDays - 1 - age] += lines.removed
            }
        }
        return result
    }

    private func changedLines(_ commit: OpaquePointer) -> (added: Int, removed: Int)? {
        var tree: OpaquePointer?
        guard git_commit_tree(&tree, commit) == 0 else { return nil }
        defer { git_tree_free(tree) }
        var parentTree: OpaquePointer?
        if git_commit_parentcount(commit) > 0 {
            var parent: OpaquePointer?
            // Bei flachen Klonen fehlt der Vorgänger; der ganze Stand zählt dann nicht als neu.
            guard git_commit_parent(&parent, commit, 0) == 0, let parent else { return nil }
            _ = git_commit_tree(&parentTree, parent)
            git_commit_free(parent)
        }
        defer { git_tree_free(parentTree) }
        var options = git_diff_options()
        guard git_diff_options_init(&options, UInt32(GIT_DIFF_OPTIONS_VERSION)) == 0 else { return nil }
        options.context_lines = 0
        options.max_size = 1_000_000
        var diffOut: OpaquePointer?
        guard git_diff_tree_to_tree(&diffOut, pointer, parentTree, tree, &options) == 0, let diff = diffOut else { return nil }
        defer { git_diff_free(diff) }
        var stats: OpaquePointer?
        guard git_diff_get_stats(&stats, diff) == 0, let stats else { return nil }
        defer { git_diff_stats_free(stats) }
        return (Int(git_diff_stats_insertions(stats)), Int(git_diff_stats_deletions(stats)))
    }
}
