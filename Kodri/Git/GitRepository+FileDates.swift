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
        var pending = names
        var result: [String: Date] = [:]
        var visited = 0
        try? walk { commit in
            visited += 1
            guard visited < 20_000, !Task.isCancelled else { return false }
            let tree = try tree(of: commit)
            defer { git_tree_free(tree) }
            guard let folder = entryID(directory, in: tree) else { return true }
            let parentFolders = try parents(of: commit).map { parent -> git_oid? in
                defer { git_commit_free(parent) }
                let tree = try self.tree(of: parent)
                defer { git_tree_free(tree) }
                return entryID(directory, in: tree)
            }
            if parentFolders.contains(folder) { return true }

            let current = entryIDs(of: folder, names: pending)
            let parents = parentFolders.map { parent in parent.map { entryIDs(of: $0, names: pending) } ?? [:] }
            let date = Self.makeCommitInfo(commit).date
            for (name, id) in current where !parents.contains(where: { $0[name] == id }) {
                result[name] = date
                pending.remove(name)
            }
            return !pending.isEmpty
        }
        return result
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
