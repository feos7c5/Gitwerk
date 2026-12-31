import Foundation
import libgit2

// MARK: - Modelle

/// Was ein Pull oder Merge bringen würde – berechnet, ohne am Projekt etwas zu ändern.
struct MergePreview: Hashable, Sendable {
    /// Woher die Änderungen kommen, z. B. „origin/main“.
    var source: String
    var commits: [CommitInfo]
    var files: [FileDiff]
    /// Dateien, in denen es Konflikte geben würde.
    var conflicts: [String]
    /// Eigene, noch nicht committete Dateien, die auch in den neuen Commits geändert wurden.
    var overlaps: [String]

    var isEmpty: Bool { commits.isEmpty }
    var needsWarning: Bool { !conflicts.isEmpty || !overlaps.isEmpty }
}

/// Automatische Sicherung der nicht committeten Arbeit.
struct SnapshotInfo: Identifiable, Hashable, Sendable {
    var id: String { sha }
    let sha: String
    let reference: String
    let reason: String
    let date: Date
}

struct LargeFile: Identifiable, Hashable, Sendable {
    var id: String { sha }
    let sha: String
    let size: Int
    let path: String?
}

struct DatedStash: Identifiable, Hashable, Sendable {
    var id: Int { stash.index }
    let stash: StashInfo
    let date: Date?
}

struct CleanupReport: Sendable {
    var mergedBranches: [BranchInfo] = []
    var stashes: [DatedStash] = []
    var largeFiles: [LargeFile] = []
}

// MARK: - Vorschau

extension GitRepository {
    /// Vorschau für den Upstream des aktuellen Branches; `nil` ohne Upstream.
    func previewUpstream() throws -> MergePreview? {
        guard let upstream = headInfo().upstream else { return nil }
        return try previewMerge(reference: "refs/remotes/\(upstream)", name: upstream)
    }

    func previewMerge(reference: String, name: String) throws -> MergePreview {
        var preview = MergePreview(source: name, commits: [], files: [], conflicts: [], overlaps: [])
        guard let ours = try headCommit() else { return preview }
        defer { git_commit_free(ours) }
        var theirID = git_oid()
        try gitCheck(git_reference_name_to_id(&theirID, pointer, reference), "Branch \(name)")
        let theirs = try lookupCommit(theirID.hexString)
        defer { git_commit_free(theirs) }

        preview.commits = try commits(of: reference)
        guard !preview.commits.isEmpty else { return preview }

        guard var ourID = git_commit_id(ours)?.pointee else { return preview }
        var baseID = git_oid()
        if git_merge_base(&baseID, pointer, &ourID, &theirID) == 0 {
            preview.files = try diff(from: baseID.hexString, to: theirID.hexString)
            if git_oid_cmp(&baseID, &ourID) != 0 { preview.conflicts = try conflicts(ours, theirs) }
        }
        let changed = Set(preview.files.flatMap { [$0.newPath, $0.oldPath] })
        preview.overlaps = try status().map(\.path).filter(changed.contains)
        return preview
    }

    private func conflicts(_ ours: OpaquePointer, _ theirs: OpaquePointer) throws -> [String] {
        var options = git_merge_options()
        try gitCheck(git_merge_options_init(&options, UInt32(GIT_MERGE_OPTIONS_VERSION)), String(localized: "Merge prüfen"))
        var indexOut: OpaquePointer?
        try gitCheck(git_merge_commits(&indexOut, pointer, ours, theirs, &options), String(localized: "Merge prüfen"))
        guard let index = indexOut else { return [] }
        defer { git_index_free(index) }
        guard git_index_has_conflicts(index) == 1 else { return [] }
        var iteratorOut: OpaquePointer?
        guard git_index_conflict_iterator_new(&iteratorOut, index) == 0, let iterator = iteratorOut else { return [] }
        defer { git_index_conflict_iterator_free(iterator) }
        var paths: [String] = []
        var ancestor: UnsafePointer<git_index_entry>?
        var our: UnsafePointer<git_index_entry>?
        var their: UnsafePointer<git_index_entry>?
        while git_index_conflict_next(&ancestor, &our, &their, iterator) == 0 {
            if let path = (our ?? their ?? ancestor)?.pointee.path { paths.append(String(cString: path)) }
        }
        return paths
    }

    /// Commits aus `reference`, die HEAD noch nicht hat – neueste zuerst.
    func commits(of reference: String, limit: Int = 200) throws -> [CommitInfo] {
        try walk(limit: limit) { walker in
            try gitCheck(git_revwalk_push_ref(walker, reference), String(localized: "Verlauf"))
            if !isHeadUnborn { _ = git_revwalk_hide_head(walker) }
        }
    }

    /// Commits seit einem Tag (ohne Tag: alle bis `limit`).
    func commits(sinceTag tag: String?, limit: Int = 500) throws -> [CommitInfo] {
        guard !isHeadUnborn else { return [] }
        return try walk(limit: limit) { walker in
            try gitCheck(git_revwalk_push_head(walker), String(localized: "Verlauf"))
            if let tag { _ = git_revwalk_hide_ref(walker, "refs/tags/\(tag)") }
        }
    }

    private func walk(limit: Int, _ configure: (OpaquePointer) throws -> Void) throws -> [CommitInfo] {
        var walkerOut: OpaquePointer?
        try gitCheck(git_revwalk_new(&walkerOut, pointer), String(localized: "Verlauf"))
        guard let walker = walkerOut else { return [] }
        defer { git_revwalk_free(walker) }
        git_revwalk_sorting(walker, UInt32(GIT_SORT_TOPOLOGICAL.rawValue) | UInt32(GIT_SORT_TIME.rawValue))
        try configure(walker)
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

// MARK: - Automatische Sicherungen

extension GitRepository {
    private static let snapshotPrefix = "refs/kodri/snapshots/"
    private static let maxSnapshots = 40
    private static let maxSnapshotFile = 10_000_000

    /// Sicherung vor einer Aktion, die Dateien überschreibt. Darf die Aktion selbst nie verhindern.
    func protectWork(_ reason: String) {
        guard (UserDefaults.standard.object(forKey: "autoSnapshots") as? Bool) ?? true else { return }
        _ = try? createSnapshot(reason: reason)
    }

    /// Legt den Stand aller geänderten Dateien als unsichtbaren Commit ab. Index, Branch und Dateien bleiben unberührt.
    /// Liefert `false`, wenn es nichts Neues zu sichern gibt.
    @discardableResult
    func createSnapshot(reason: String) throws -> Bool {
        let entries = try status()
        guard !entries.isEmpty else { return false }

        var indexOut: OpaquePointer?
        try gitCheck(git_index_new(&indexOut), String(localized: "Sicherung"))
        guard let index = indexOut else { return false }
        defer { git_index_free(index) }

        let head = try headCommit()
        defer { if let head { git_commit_free(head) } }
        if let head {
            var headTree: OpaquePointer?
            try gitCheck(git_commit_tree(&headTree, head), String(localized: "Sicherung"))
            defer { git_tree_free(headTree) }
            try gitCheck(git_index_read_tree(index, headTree), String(localized: "Sicherung"))
        }

        let fm = FileManager.default
        for entry in entries {
            if let old = entry.oldPath, old != entry.path { _ = git_index_remove(index, old, 0) }
            let url = workingDirectory.appendingPathComponent(entry.path)
            guard let attributes = try? fm.attributesOfItem(atPath: url.path) else {
                _ = git_index_remove(index, entry.path, 0)
                continue
            }
            let type = attributes[.type] as? FileAttributeType
            guard type == .typeRegular || type == .typeSymbolicLink,
                  (attributes[.size] as? Int ?? 0) <= Self.maxSnapshotFile else { continue }
            var blob = git_oid()
            guard git_blob_create_from_workdir(&blob, pointer, entry.path) == 0 else { continue }
            let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
            var item = git_index_entry()
            item.id = blob
            item.mode = type == .typeSymbolicLink ? 0o120000 : permissions & 0o100 != 0 ? 0o100755 : 0o100644
            entry.path.withCString { path in
                item.path = path
                _ = git_index_add(index, &item)
            }
        }

        var treeID = git_oid()
        try gitCheck(git_index_write_tree_to(&treeID, index, pointer), String(localized: "Sicherung"))
        // Nichts Neues seit der letzten Sicherung?
        if let last = snapshots().first, let commit = try? lookupCommit(last.sha) {
            defer { git_commit_free(commit) }
            if let known = git_commit_tree_id(commit), git_oid_cmp(known, &treeID) == 0 { return false }
        }
        var treeOut: OpaquePointer?
        try gitCheck(git_tree_lookup(&treeOut, pointer, &treeID), String(localized: "Sicherung"))
        defer { git_tree_free(treeOut) }

        var signature: UnsafeMutablePointer<git_signature>?
        try gitCheck(git_signature_now(&signature, "Kodri", "sicherung@kodri.local"), String(localized: "Sicherung"))
        defer { git_signature_free(signature) }
        var commitID = git_oid()
        var parents: [OpaquePointer?] = head.map { [$0] } ?? []
        let count = parents.count
        try gitCheck(git_commit_create(&commitID, pointer, nil, signature, signature, "UTF-8", reason, treeOut, count, &parents), String(localized: "Sicherung"))

        let name = Self.snapshotPrefix + String(Int(Date().timeIntervalSince1970 * 1000))
        var reference: OpaquePointer?
        try gitCheck(git_reference_create(&reference, pointer, name, &commitID, 1, nil), String(localized: "Sicherung"))
        git_reference_free(reference)
        for old in snapshots().dropFirst(Self.maxSnapshots) { deleteSnapshot(old) }
        return true
    }

    private final class NameCollector {
        var names: [String] = []
    }

    /// Alle Sicherungen, neueste zuerst.
    func snapshots() -> [SnapshotInfo] {
        let collector = NameCollector()
        _ = git_reference_foreach_glob(pointer, Self.snapshotPrefix + "*", { name, payload in
            guard let name, let payload else { return 0 }
            Unmanaged<NameCollector>.fromOpaque(payload).takeUnretainedValue().names.append(String(cString: name))
            return 0
        }, Unmanaged.passUnretained(collector).toOpaque())
        let names = withExtendedLifetime(collector) { collector.names }
        var result: [SnapshotInfo] = []
        for name in names {
            var oid = git_oid()
            guard git_reference_name_to_id(&oid, pointer, name) == 0, let info = try? commitInfo(oid.hexString) else { continue }
            result.append(SnapshotInfo(sha: info.id, reference: name, reason: info.summary, date: info.commitDate))
        }
        return result.sorted { $0.reference > $1.reference }
    }

    func deleteSnapshot(_ snapshot: SnapshotInfo) {
        _ = git_reference_remove(pointer, snapshot.reference)
    }

    /// Holt Dateien aus einer Sicherung zurück. Der jetzige Stand wird vorher selbst gesichert.
    func restoreSnapshot(_ snapshot: SnapshotInfo, paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try createSnapshot(reason: String(localized: "Vor dem Wiederherstellen"))
        let commit = try lookupCommit(snapshot.sha)
        defer { git_commit_free(commit) }
        var options = git_checkout_options()
        try gitCheck(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), String(localized: "Wiederherstellen"))
        options.checkout_strategy = UInt32(GIT_CHECKOUT_FORCE.rawValue) | UInt32(GIT_CHECKOUT_DONT_UPDATE_INDEX.rawValue)
            | UInt32(GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH.rawValue)
        try withGitStrArray(paths) { spec in
            options.paths = spec
            try gitCheck(git_checkout_tree(pointer, commit, &options), String(localized: "Wiederherstellen"))
        }
    }
}

// MARK: - Aufräumen

extension GitRepository {
    /// Namen, die nie zum Löschen vorgeschlagen werden.
    private static let protectedBranches: Set<String> = ["main", "master", "develop", "development", "trunk", "staging", "production"]

    func cleanupReport() throws -> CleanupReport {
        var report = CleanupReport()
        report.mergedBranches = try mergedBranches()
        report.stashes = stashes().map { DatedStash(stash: $0, date: stashDate($0.index)) }
        report.largeFiles = largeFiles()
        return report
    }

    /// Lokale Branches, deren Commits alle schon in HEAD oder im Hauptbranch stecken.
    private func mergedBranches() throws -> [BranchInfo] {
        let all = try branches()
        let targets = all.filter { $0.isHead || (!$0.isRemote && ["main", "master"].contains($0.name)) || ($0.isRemote && ["main", "master"].contains($0.shortName)) }
            .compactMap(\.targetID)
        return all.filter { branch in
            guard !branch.isRemote, !branch.isHead, !Self.protectedBranches.contains(branch.name), let id = branch.targetID,
                  var tip = try? makeOID(id) else { return false }
            return targets.contains { target in
                guard var targetID = try? makeOID(target) else { return false }
                return target == id || git_graph_descendant_of(pointer, &targetID, &tip) == 1
            }
        }
    }

    private func stashDate(_ index: Int) -> Date? {
        var logOut: OpaquePointer?
        guard git_reflog_read(&logOut, pointer, "refs/stash") == 0, let log = logOut else { return nil }
        defer { git_reflog_free(log) }
        guard let entry = git_reflog_entry_byindex(log, index), let id = git_reflog_entry_id_new(entry) else { return nil }
        return try? commitInfo(id.pointee.hexString).commitDate
    }

    private final class LargeObjects {
        let database: OpaquePointer
        var items: [(oid: git_oid, size: Int)] = []
        init(_ database: OpaquePointer) { self.database = database }
    }

    /// Die größten Dateien im ganzen Verlauf (ab 1 MB) – auch längst gelöschte machen das Projekt groß.
    private func largeFiles(limit: Int = 15) -> [LargeFile] {
        var databaseOut: OpaquePointer?
        guard git_repository_odb(&databaseOut, pointer) == 0, let database = databaseOut else { return [] }
        defer { git_odb_free(database) }
        let collector = LargeObjects(database)
        _ = git_odb_foreach(database, { oid, payload in
            guard let oid, let payload else { return 0 }
            let collector = Unmanaged<LargeObjects>.fromOpaque(payload).takeUnretainedValue()
            var size = 0
            var type = GIT_OBJECT_INVALID
            if git_odb_read_header(&size, &type, collector.database, oid) == 0, type == GIT_OBJECT_BLOB, size > 1_000_000 {
                collector.items.append((oid.pointee, size))
            }
            return 0
        }, Unmanaged.passUnretained(collector).toOpaque())
        let largest = withExtendedLifetime(collector) { collector.items }.sorted { $0.size > $1.size }.prefix(limit)
        let names = paths(of: Set(largest.map { $0.oid.hexString }))
        return largest.map { LargeFile(sha: $0.oid.hexString, size: $0.size, path: names[$0.oid.hexString]) }
    }

    /// Sucht die Pfade zu Blob-IDs im Verlauf. Jeder Ordnerstand wird nur einmal gelesen.
    private func paths(of wanted: Set<String>) -> [String: String] {
        var found: [String: String] = [:]
        guard !wanted.isEmpty, !isHeadUnborn else { return found }
        var seen = Set<String>()

        func visit(_ id: UnsafePointer<git_oid>, _ prefix: String) {
            guard found.count < wanted.count, seen.count < 100_000, seen.insert(id.pointee.hexString).inserted else { return }
            var treeOut: OpaquePointer?
            guard git_tree_lookup(&treeOut, pointer, id) == 0, let tree = treeOut else { return }
            defer { git_tree_free(tree) }
            for index in 0..<git_tree_entrycount(tree) {
                guard let entry = git_tree_entry_byindex(tree, index), let entryID = git_tree_entry_id(entry),
                      let rawName = git_tree_entry_name(entry) else { continue }
                let path = prefix + String(cString: rawName)
                switch git_tree_entry_type(entry) {
                case GIT_OBJECT_TREE: visit(entryID, path + "/")
                case GIT_OBJECT_BLOB:
                    let sha = entryID.pointee.hexString
                    if wanted.contains(sha) { found[sha] = path }
                default: break
                }
            }
        }

        var walkerOut: OpaquePointer?
        guard git_revwalk_new(&walkerOut, pointer) == 0, let walker = walkerOut else { return found }
        defer { git_revwalk_free(walker) }
        _ = git_revwalk_push_glob(walker, "refs/*")
        var oid = git_oid()
        while found.count < wanted.count, seen.count < 100_000, git_revwalk_next(&oid, walker) == 0 {
            var commitOut: OpaquePointer?
            guard git_commit_lookup(&commitOut, pointer, &oid) == 0, let commit = commitOut else { continue }
            if let tree = git_commit_tree_id(commit) { visit(tree, "") }
            git_commit_free(commit)
        }
        return found
    }
}
