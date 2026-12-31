import Foundation
import libgit2

extension GitRepository {
    /// Reihenfolge beim Lesen des Verlaufs.
    enum WalkOrder {
        /// Neueste zuerst, Schritt für Schritt gelesen. Auch bei riesigem Verlauf sofort da.
        case newest
        /// Kinder immer vor ihren Eltern. libgit2 liest dafür den ganzen Verlauf.
        case topological
        /// Älteste zuerst.
        case oldest

        fileprivate var flags: UInt32 {
            switch self {
            case .newest: GIT_SORT_NONE.rawValue
            case .topological: GIT_SORT_TOPOLOGICAL.rawValue | GIT_SORT_TIME.rawValue
            case .oldest: GIT_SORT_TOPOLOGICAL.rawValue | GIT_SORT_REVERSE.rawValue
            }
        }
    }

    /// Anfang bei HEAD. Ohne Commits bleibt der Verlauf leer.
    static func fromHead(_ walker: OpaquePointer) throws {
        guard git_repository_head_unborn(git_revwalk_repository(walker)) != 1 else { return }
        try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))
    }

    /// Geht den Verlauf durch, bis `visit` `false` liefert. `start` legt Anfang und Grenzen fest, ohne Angabe ab HEAD.
    func walk(_ order: WalkOrder = .newest, from start: (OpaquePointer) throws -> Void = fromHead,
              visit: (OpaquePointer) throws -> Bool) throws {
        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { return }
        defer { git_revwalk_free(walker) }
        try gitCheck(git_revwalk_sorting(walker, order.flags), String(localized: "Verlauf"))
        try start(walker)
        var oid = git_oid()
        while git_revwalk_next(&oid, walker) == 0 {
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            defer { git_commit_free(commit) }
            guard try visit(commit) else { return }
        }
    }

    /// Wie `walk`, sammelt höchstens `limit` Commits.
    func commits(_ order: WalkOrder = .newest, limit: Int, skip: Int = 0,
                 from start: (OpaquePointer) throws -> Void = fromHead) throws -> [CommitInfo] {
        var result: [CommitInfo] = []
        var skipped = 0
        try walk(order, from: start) { commit in
            guard skipped >= skip else { skipped += 1; return true }
            result.append(Self.makeCommitInfo(commit))
            return result.count < limit
        }
        return result
    }

    /// Ordner eines Commits. Der Aufrufer gibt ihn frei.
    func tree(of commit: OpaquePointer) throws -> OpaquePointer? {
        var tree: OpaquePointer?
        try gitCheck(git_commit_tree(&tree, commit), "Tree")
        return tree
    }

    /// Ordner des ersten Vorgängers; `nil` beim ersten Commit. Der Aufrufer gibt ihn frei.
    func parentTree(of commit: OpaquePointer) -> OpaquePointer? {
        var parent: OpaquePointer?
        guard git_commit_parentcount(commit) > 0, git_commit_parent(&parent, commit, 0) == 0, let parent else { return nil }
        defer { git_commit_free(parent) }
        return try? tree(of: parent)
    }

    /// ID der Datei oder des Ordners unter `path`.
    func entryID(_ path: String, in tree: OpaquePointer?) -> git_oid? {
        guard let tree else { return nil }
        if path.isEmpty { return git_tree_id(tree)?.pointee }
        var entry: OpaquePointer?
        guard git_tree_entry_bypath(&entry, tree, path) == 0, let entry else { return nil }
        defer { git_tree_entry_free(entry) }
        return git_tree_entry_id(entry)?.pointee
    }

    /// Inhalt eines Blobs.
    func blob(_ id: git_oid) -> Data? {
        var id = id
        var blob: OpaquePointer?
        guard git_blob_lookup(&blob, pointer, &id) == 0, let blob else { return nil }
        defer { git_blob_free(blob) }
        guard let raw = git_blob_rawcontent(blob) else { return Data() }
        return Data(bytes: raw, count: Int(git_blob_rawsize(blob)))
    }
}

extension git_oid: @retroactive Equatable {
    public static func == (lhs: git_oid, rhs: git_oid) -> Bool {
        var left = lhs, right = rhs
        return git_oid_cmp(&left, &right) == 0
    }
}
