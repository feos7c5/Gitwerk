import Foundation
import libgit2

extension GitRepository {
    private static let maxLinesPerFile = 4000

    /// Diff einer einzelnen Datei: gestaged (HEAD → Index) oder ungestaged (Index → Arbeitsverzeichnis).
    func workingDiff(path: String, staged: Bool) throws -> FileDiff? {
        try withGitStrArray([path]) { spec in
            try workingDiffs(staged: staged) { options in
                options.flags |= UInt32(GIT_DIFF_DISABLE_PATHSPEC_MATCH.rawValue)
                options.pathspec = spec
            }.first
        }
    }

    /// Alle gestagten bzw. ungestagten Änderungen (für KI-Vorschläge und den Geheimnis-Scanner).
    func workingDiffs(staged: Bool, configure: (inout git_diff_options) -> Void = { _ in }) throws -> [FileDiff] {
        var headTree: OpaquePointer?
        defer { git_tree_free(headTree) }
        if staged, let head = try headCommit() {
            defer { git_commit_free(head) }
            headTree = try tree(of: head)
        }
        return try diffs { diff, options in
            if !staged {
                options.flags = UInt32(GIT_DIFF_INCLUDE_UNTRACKED.rawValue) | UInt32(GIT_DIFF_RECURSE_UNTRACKED_DIRS.rawValue)
                    | UInt32(GIT_DIFF_SHOW_UNTRACKED_CONTENT.rawValue)
            }
            configure(&options)
            return staged ? git_diff_tree_to_index(&diff, pointer, headTree, nil, &options)
                : git_diff_index_to_workdir(&diff, pointer, nil, &options)
        }
    }

    /// Alle Dateiänderungen eines Commits gegenüber seinem ersten Parent.
    func diff(forCommit sha: String) throws -> [FileDiff] {
        let commit = try lookupCommit(sha)
        defer { git_commit_free(commit) }
        let tree = try tree(of: commit)
        defer { git_tree_free(tree) }
        let parentTree = parentTree(of: commit)
        defer { git_tree_free(parentTree) }
        return try diffs(findingRenames: true) { git_diff_tree_to_tree(&$0, pointer, parentTree, tree, &$1) }
    }

    /// Alle Dateiänderungen zwischen zwei Commits.
    func diff(from old: String, to new: String) throws -> [FileDiff] {
        let oldCommit = try lookupCommit(old)
        defer { git_commit_free(oldCommit) }
        let newCommit = try lookupCommit(new)
        defer { git_commit_free(newCommit) }
        let oldTree = try tree(of: oldCommit)
        defer { git_tree_free(oldTree) }
        let newTree = try tree(of: newCommit)
        defer { git_tree_free(newTree) }
        return try diffs { git_diff_tree_to_tree(&$0, pointer, oldTree, newTree, &$1) }
    }

    private func diffs(findingRenames: Bool = false,
                       _ create: (inout OpaquePointer?, inout git_diff_options) -> Int32) throws -> [FileDiff] {
        var options = git_diff_options()
        try gitCheck(git_diff_options_init(&options, UInt32(GIT_DIFF_OPTIONS_VERSION)), "Diff")
        var diffOut: OpaquePointer?
        try gitCheck(create(&diffOut, &options), "Diff")
        guard let diff = diffOut else { return [] }
        defer { git_diff_free(diff) }
        var findOptions = git_diff_find_options()
        if findingRenames, git_diff_find_options_init(&findOptions, UInt32(GIT_DIFF_FIND_OPTIONS_VERSION)) == 0 {
            findOptions.flags = UInt32(GIT_DIFF_FIND_RENAMES.rawValue)
            _ = git_diff_find_similar(diff, &findOptions)
        }
        return fileDiffs(from: diff)
    }

    private func fileDiffs(from diff: OpaquePointer) -> [FileDiff] {
        var result: [FileDiff] = []
        let count = git_diff_num_deltas(diff)
        for index in 0..<count {
            guard let delta = git_diff_get_delta(diff, index)?.pointee else { continue }
            let oldPath = delta.old_file.path.map { String(cString: $0) } ?? ""
            let newPath = delta.new_file.path.map { String(cString: $0) } ?? oldPath
            let kind = Self.changeKind(delta.status)

            var patchOut: OpaquePointer?
            let patchResult = git_patch_from_diff(&patchOut, diff, index)
            defer { git_patch_free(patchOut) }

            let binaryFlag = UInt32(delta.flags) & UInt32(GIT_DIFF_FLAG_BINARY.rawValue) != 0
            guard patchResult == 0, let patch = patchOut, !binaryFlag else {
                result.append(FileDiff(oldPath: oldPath, newPath: newPath, kind: kind, isBinary: true,
                                       hunks: [], additions: 0, deletions: 0, isTruncated: false))
                continue
            }

            var hunks: [DiffHunk] = []
            var additions = 0
            var deletions = 0
            var lineCounter = 0
            var truncated = false

            let hunkCount = git_patch_num_hunks(patch)
            for hunkIndex in 0..<hunkCount where !truncated {
                var hunkPointer: UnsafePointer<git_diff_hunk>?
                var linesInHunk = 0
                guard git_patch_get_hunk(&hunkPointer, &linesInHunk, patch, hunkIndex) == 0,
                      let rawHunk = hunkPointer?.pointee else { continue }

                let header = Self.hunkHeader(rawHunk)
                var lines: [DiffLine] = []
                for lineIndex in 0..<linesInHunk {
                    var linePointer: UnsafePointer<git_diff_line>?
                    guard git_patch_get_line_in_hunk(&linePointer, patch, hunkIndex, lineIndex) == 0,
                          let raw = linePointer?.pointee else { continue }

                    let origin = Character(UnicodeScalar(UInt8(bitPattern: raw.origin)))
                    let kind: DiffLineKind
                    switch origin {
                    case "+": kind = .addition; additions += 1
                    case "-": kind = .deletion; deletions += 1
                    case "=", ">", "<": kind = .noNewline
                    default: kind = .context
                    }

                    var content = ""
                    if let bytes = raw.content, raw.content_len > 0 {
                        let buffer = UnsafeRawBufferPointer(start: bytes, count: Int(raw.content_len))
                        content = String(decoding: buffer, as: UTF8.self)
                    }
                    if content.hasSuffix("\n") { content.removeLast() }
                    if kind == .noNewline { content = String(localized: "Kein Zeilenumbruch am Dateiende") }

                    lines.append(DiffLine(id: lineCounter, kind: kind,
                                          oldLineNumber: raw.old_lineno >= 0 ? Int(raw.old_lineno) : nil,
                                          newLineNumber: raw.new_lineno >= 0 ? Int(raw.new_lineno) : nil,
                                          content: content))
                    lineCounter += 1
                    if lineCounter >= Self.maxLinesPerFile {
                        truncated = true
                        break
                    }
                }
                hunks.append(DiffHunk(id: hunks.count, header: header, lines: lines,
                                      oldStart: Int(rawHunk.old_start), oldLines: Int(rawHunk.old_lines),
                                      newStart: Int(rawHunk.new_start), newLines: Int(rawHunk.new_lines)))
            }

            result.append(FileDiff(oldPath: oldPath, newPath: newPath, kind: kind, isBinary: false,
                                   hunks: hunks, additions: additions, deletions: deletions, isTruncated: truncated))
        }
        return result
    }

    private static func hunkHeader(_ hunk: git_diff_hunk) -> String {
        var copy = hunk
        let length = min(Int(hunk.header_len), 128)
        let text = withUnsafeBytes(of: &copy.header) { buffer in
            String(decoding: buffer.prefix(length), as: UTF8.self)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func changeKind(_ status: git_delta_t) -> ChangeKind {
        switch status {
        case GIT_DELTA_ADDED: .added
        case GIT_DELTA_DELETED: .deleted
        case GIT_DELTA_RENAMED, GIT_DELTA_COPIED: .renamed
        case GIT_DELTA_TYPECHANGE: .typeChange
        case GIT_DELTA_UNTRACKED: .untracked
        case GIT_DELTA_CONFLICTED: .conflicted
        default: .modified
        }
    }
}
