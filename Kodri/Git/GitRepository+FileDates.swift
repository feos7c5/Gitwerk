import Foundation
import libgit2

extension GitRepository {
    /// Datum des letzten Commits, der die jeweilige Datei geändert hat – wie auf GitHub.
    /// Das Dateidatum taugt dafür nicht: Klonen, Pull und Branch-Wechsel schreiben Dateien neu.
    /// Läuft abseits des Hauptthreads und bricht ab, wenn der aufrufende Task beendet wird.
    static func lastCommitDates(repository url: URL, directory: String, names: [String]) async -> [String: Date] {
        guard !names.isEmpty, let repo = try? GitRepository(at: url) else { return [:] }
        return repo.lastCommitDates(directory: directory, names: Set(names))
    }

    private func lastCommitDates(directory: String, names: Set<String>) -> [String: Date] {
        guard !isHeadUnborn else { return [:] }
        var walkerOut: OpaquePointer?
        guard git_revwalk_new(&walkerOut, pointer) == 0, let walker = walkerOut else { return [:] }
        defer { git_revwalk_free(walker) }
        git_revwalk_sorting(walker, UInt32(GIT_SORT_TIME.rawValue))
        guard git_revwalk_push_head(walker) == 0 else { return [:] }

        var pending = names
        var result: [String: Date] = [:]
        var visited = 0
        var oid = git_oid()
        while !pending.isEmpty, visited < 20_000, !Task.isCancelled, git_revwalk_next(&oid, walker) == 0 {
            visited += 1
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            defer { git_commit_free(commit) }

            // Ordner in diesem Commit nicht vorhanden: Dann kann er auch keine Datei darin geändert haben.
            guard let folder = folderID(directory, in: commit) else { continue }
            var parentFolders: [git_oid?] = []
            for index in 0..<git_commit_parentcount(commit) {
                var parentOut: OpaquePointer?
                // Bei flachen Klonen fehlen ältere Commits.
                guard git_commit_parent(&parentOut, commit, index) == 0, let parent = parentOut else { continue }
                parentFolders.append(folderID(directory, in: parent))
                git_commit_free(parent)
            }
            // Gleicher Ordnerinhalt wie bei einem Elternteil: hier wurde nichts geändert.
            if parentFolders.contains(where: { Self.isSame($0, folder) }) { continue }

            let current = entryIDs(of: folder, names: pending)
            let parents = parentFolders.map { parent in
                parent.map { entryIDs(of: $0, names: pending) } ?? [:]
            }
            let date = Self.makeCommitInfo(commit).date
            for (name, id) in current {
                let unchanged = parents.contains { Self.isSame($0[name], id) }
                if !unchanged {
                    result[name] = date
                    pending.remove(name)
                }
            }
        }
        return result
    }

    private static func isSame(_ lhs: git_oid?, _ rhs: git_oid) -> Bool {
        guard var left = lhs else { return false }
        var right = rhs
        return git_oid_cmp(&left, &right) == 0
    }

    private func folderID(_ directory: String, in commit: OpaquePointer) -> git_oid? {
        var treeOut: OpaquePointer?
        guard git_commit_tree(&treeOut, commit) == 0, let tree = treeOut else { return nil }
        defer { git_tree_free(tree) }
        if directory.isEmpty { return git_tree_id(tree)?.pointee }
        var entryOut: OpaquePointer?
        guard git_tree_entry_bypath(&entryOut, tree, directory) == 0, let entry = entryOut else { return nil }
        defer { git_tree_entry_free(entry) }
        return git_tree_entry_id(entry)?.pointee
    }

    private func entryIDs(of folder: git_oid, names: Set<String>) -> [String: git_oid] {
        var id = folder
        var treeOut: OpaquePointer?
        guard git_tree_lookup(&treeOut, pointer, &id) == 0, let tree = treeOut else { return [:] }
        defer { git_tree_free(tree) }
        var result: [String: git_oid] = [:]
        for name in names {
            if let entry = git_tree_entry_byname(tree, name), let entryID = git_tree_entry_id(entry) {
                result[name] = entryID.pointee
            }
        }
        return result
    }
}
