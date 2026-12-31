import Foundation
import libgit2

extension GitRepository {
    /// Erstellt ein Commit-Objekt – signiert, falls aktiviert – und verschiebt optional HEAD.
    func createCommitObject(author: UnsafePointer<git_signature>, committer: UnsafePointer<git_signature>,
                            message: String, tree: OpaquePointer, parents: [OpaquePointer?],
                            updateHead: Bool, reflogMessage: String) throws -> git_oid {
        var parentPointers = parents
        var oid = git_oid()
        guard let key = CommitSigning.activeKey() else {
            // Ohne "HEAD" als Ziel: libgit2 lehnt sonst Commits ab, die nicht auf der Spitze sitzen (Amend).
            try gitCheck(git_commit_create(&oid, pointer, nil, author, committer, nil, message,
                                           tree, parentPointers.count, &parentPointers), String(localized: "Commit erstellen"))
            if updateHead { try moveHead(to: &oid, reflogMessage: reflogMessage) }
            return oid
        }

        var buffer = git_buf()
        try gitCheck(git_commit_create_buffer(&buffer, pointer, author, committer, nil, message, tree,
                                              parentPointers.count, &parentPointers), String(localized: "Commit vorbereiten"))
        defer { git_buf_dispose(&buffer) }
        guard let content = buffer.ptr else { throw GitError(String(localized: "Commit-Inhalt fehlt.")) }
        let signature = try CommitSigning.armoredSignature(for: Data(bytes: content, count: buffer.size), key: key)
        try gitCheck(git_commit_create_with_signature(&oid, pointer, content, signature, "gpgsig"), String(localized: "Signierter Commit"))
        if updateHead {
            try moveHead(to: &oid, reflogMessage: reflogMessage)
        }
        return oid
    }

    /// Setzt HEAD bzw. den aktuellen Branch auf `oid` (auch beim ersten Commit).
    func moveHead(to oid: inout git_oid, reflogMessage: String) throws {
        if isHeadUnborn {
            let branch = "refs/heads/" + (symbolicHeadBranch() ?? "main")
            var ref: OpaquePointer?
            try gitCheck(git_reference_create(&ref, pointer, branch, &oid, 1, reflogMessage), "Branch")
            git_reference_free(ref)
        } else if git_repository_head_detached(pointer) == 1 {
            try gitCheck(git_repository_set_head_detached(pointer, &oid), "HEAD")
        } else {
            var head: OpaquePointer?
            try gitCheck(git_repository_head(&head, pointer), "HEAD")
            defer { git_reference_free(head) }
            var updated: OpaquePointer?
            try gitCheck(git_reference_set_target(&updated, head, &oid, reflogMessage), "HEAD")
            git_reference_free(updated)
        }
    }
}
