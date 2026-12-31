import Foundation
import libgit2

extension GitRepository {
    /// Commits von HEAD, die in `reference` (z. B. „refs/remotes/origin/main“) fehlen – neueste zuerst.
    func commitsAhead(of reference: String, limit: Int = 100) throws -> [CommitInfo] {
        if isHeadUnborn { return [] }
        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { return [] }
        defer { git_revwalk_free(walker) }
        try gitCheck(git_revwalk_sorting(walker, UInt32(GIT_SORT_TOPOLOGICAL.rawValue) | UInt32(GIT_SORT_TIME.rawValue)), String(localized: "Verlauf"))
        try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))
        _ = git_revwalk_hide_ref(walker, reference)

        var result: [CommitInfo] = []
        var oid = git_oid()
        while result.count < limit, git_revwalk_next(&oid, walker) == 0 {
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            result.append(Self.makeCommitInfo(commit))
            git_commit_free(commit)
        }
        return result
    }
}
