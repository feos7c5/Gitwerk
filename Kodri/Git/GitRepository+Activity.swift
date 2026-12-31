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
        let email = identity.email.lowercased()
        let name = identity.name.lowercased()
        var visited = 0, measured = 0, tooOld = 0
        try? walk { commit in
            visited += 1
            let info = Self.makeCommitInfo(commit)
            let age = today - WidgetSnapshot.day(info.date)
            guard age < length else { tooOld += 1; return tooOld < 50 }
            guard age >= 0, !info.isMerge else { return true }
            result.all[length - 1 - age] += 1
            let isMine = (email.isEmpty && name.isEmpty)
                || (!email.isEmpty && info.authorEmail.lowercased() == email)
                || (!name.isEmpty && info.authorName.lowercased() == name)
            guard isMine else { return true }
            result.mine[length - 1 - age] += 1
            if age < lineDays, measured < 200, let lines = changedLines(commit) {
                measured += 1
                result.added[lineDays - 1 - age] += lines.added
                result.removed[lineDays - 1 - age] += lines.removed
            }
            return visited < 10_000
        }
        return result
    }

    private func changedLines(_ commit: OpaquePointer) -> (added: Int, removed: Int)? {
        guard let tree = try? tree(of: commit) else { return nil }
        defer { git_tree_free(tree) }
        let parentTree = parentTree(of: commit)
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
