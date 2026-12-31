import Foundation
import libgit2

extension GitRepository {
    // MARK: Branches

    func branches() throws -> [BranchInfo] {
        var iteratorOut: OpaquePointer?
        try gitCheck(git_branch_iterator_new(&iteratorOut, pointer, GIT_BRANCH_ALL), String(localized: "Branches lesen"))
        guard let iterator = iteratorOut else { return [] }
        defer { git_branch_iterator_free(iterator) }

        var result: [BranchInfo] = []
        var reference: OpaquePointer?
        var type = GIT_BRANCH_LOCAL
        while git_branch_next(&reference, &type, iterator) == 0 {
            guard let ref = reference else { continue }
            defer { git_reference_free(ref) }

            var nameOut: UnsafePointer<CChar>?
            guard git_branch_name(&nameOut, ref) == 0, let namePointer = nameOut else { continue }
            let name = String(cString: namePointer)
            let isRemote = type == GIT_BRANCH_REMOTE

            // Symbolische Referenzen wie "origin/HEAD" überspringen.
            if isRemote && name.hasSuffix("/HEAD") { continue }
            guard let target = git_reference_target(ref) else { continue }

            var upstreamName: String?
            var ahead = 0
            var behind = 0
            if !isRemote {
                var upstream: OpaquePointer?
                if git_branch_upstream(&upstream, ref) == 0, let upstream {
                    var upPointer: UnsafePointer<CChar>?
                    if git_branch_name(&upPointer, upstream) == 0, let upPointer {
                        upstreamName = String(cString: upPointer)
                    }
                    if let upTarget = git_reference_target(upstream) {
                        _ = git_graph_ahead_behind(&ahead, &behind, pointer, target, upTarget)
                    }
                    git_reference_free(upstream)
                }
            }

            var summary: String?
            var date: Date?
            var commit: OpaquePointer?
            if git_commit_lookup(&commit, pointer, target) == 0, let commit {
                summary = git_commit_summary(commit).map { String(cString: $0) }
                date = Date(timeIntervalSince1970: TimeInterval(git_commit_time(commit)))
                git_commit_free(commit)
            }

            result.append(BranchInfo(name: name, isRemote: isRemote, isHead: git_branch_is_head(ref) == 1,
                                     upstream: upstreamName, targetID: target.pointee.hexString,
                                     ahead: ahead, behind: behind, lastSummary: summary, lastDate: date))
        }
        return result.sorted { lhs, rhs in
            if lhs.isHead != rhs.isHead { return lhs.isHead }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func checkoutTree(of commit: OpaquePointer) throws {
        var options = git_checkout_options()
        try gitCheck(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)), "Checkout")
        options.checkout_strategy = UInt32(GIT_CHECKOUT_SAFE.rawValue)
        try gitCheck(git_checkout_tree(pointer, commit, &options), "Checkout")
    }

    func checkout(localBranch name: String) throws {
        var reference: OpaquePointer?
        try gitCheck(git_branch_lookup(&reference, pointer, name, GIT_BRANCH_LOCAL), "Branch \(name)")
        defer { git_reference_free(reference) }

        var commit: OpaquePointer?
        try gitCheck(git_reference_peel(&commit, reference, GIT_OBJECT_COMMIT), "Branch \(name)")
        defer { git_object_free(commit) }

        if let commit { try checkoutTree(of: commit) }
        guard let refName = git_reference_name(reference) else { throw GitError(String(localized: "Ungültiger Branch.")) }
        try gitCheck(git_repository_set_head(pointer, refName), String(localized: "HEAD setzen"))
    }

    /// Checkt einen Remote-Branch aus, indem ein lokaler Tracking-Branch angelegt wird.
    func checkout(remoteBranch remoteName: String) throws {
        guard let slash = remoteName.firstIndex(of: "/") else { throw GitError(String(localized: "Ungültiger Remote-Branch.")) }
        let localName = String(remoteName[remoteName.index(after: slash)...])

        var existing: OpaquePointer?
        if git_branch_lookup(&existing, pointer, localName, GIT_BRANCH_LOCAL) == 0 {
            git_reference_free(existing)
            try checkout(localBranch: localName)
            return
        }

        var remoteRef: OpaquePointer?
        try gitCheck(git_branch_lookup(&remoteRef, pointer, remoteName, GIT_BRANCH_REMOTE), "Branch \(remoteName)")
        defer { git_reference_free(remoteRef) }

        var object: OpaquePointer?
        try gitCheck(git_reference_peel(&object, remoteRef, GIT_OBJECT_COMMIT), "Branch \(remoteName)")
        defer { git_object_free(object) }

        var local: OpaquePointer?
        try gitCheck(git_branch_create(&local, pointer, localName, object, 0), String(localized: "Branch anlegen"))
        defer { git_reference_free(local) }
        try gitCheck(git_branch_set_upstream(local, remoteName), String(localized: "Upstream setzen"))

        try checkout(localBranch: localName)
    }

    func createBranch(name: String, from sha: String?, checkout shouldCheckout: Bool) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var valid: Int32 = 0
        _ = git_reference_name_is_valid(&valid, "refs/heads/\(trimmed)")
        guard valid == 1 else {
            throw GitError(String(localized: "„\(trimmed)“ ist kein gültiger Branch-Name."))
        }
        let commit: OpaquePointer
        if let sha {
            commit = try lookupCommit(sha)
        } else if let head = try headCommit() {
            commit = head
        } else {
            throw GitError(.unbornBranch, String(localized: "Für einen neuen Branch wird mindestens ein Commit benötigt."))
        }
        defer { git_commit_free(commit) }

        var reference: OpaquePointer?
        try gitCheck(git_branch_create(&reference, pointer, trimmed, commit, 0), String(localized: "Branch anlegen"))
        git_reference_free(reference)

        if shouldCheckout {
            try checkout(localBranch: trimmed)
        }
    }

    func deleteBranch(name: String, isRemote: Bool) throws {
        if isRemote {
            throw GitError(String(localized: "Remote-Branches können hier nicht gelöscht werden."))
        }
        var reference: OpaquePointer?
        try gitCheck(git_branch_lookup(&reference, pointer, name, GIT_BRANCH_LOCAL), "Branch \(name)")
        defer { git_reference_free(reference) }
        if git_branch_is_head(reference) == 1 {
            throw GitError(String(localized: "Der aktuell ausgecheckte Branch kann nicht gelöscht werden."))
        }
        try gitCheck(git_branch_delete(reference), String(localized: "Branch löschen"))
    }

    func renameBranch(from oldName: String, to newName: String) throws {
        var reference: OpaquePointer?
        try gitCheck(git_branch_lookup(&reference, pointer, oldName, GIT_BRANCH_LOCAL), "Branch \(oldName)")
        defer { git_reference_free(reference) }
        var renamed: OpaquePointer?
        try gitCheck(git_branch_move(&renamed, reference, newName, 0), String(localized: "Branch umbenennen"))
        git_reference_free(renamed)
    }

    func setUpstream(branch: String, upstream: String?) throws {
        var reference: OpaquePointer?
        try gitCheck(git_branch_lookup(&reference, pointer, branch, GIT_BRANCH_LOCAL), "Branch \(branch)")
        defer { git_reference_free(reference) }
        try gitCheck(git_branch_set_upstream(reference, upstream), String(localized: "Upstream setzen"))
    }

    // MARK: Tags

    func tags() -> [TagInfo] {
        var list = git_strarray()
        guard git_tag_list(&list, pointer) == 0 else { return [] }
        let names = consumeGitStrArray(&list)
        return names.map { name in
            var oid = git_oid()
            var target: String?
            if git_reference_name_to_id(&oid, pointer, "refs/tags/\(name)") == 0 {
                // Annotierte Tags auf den Commit auflösen.
                var object: OpaquePointer?
                if git_object_lookup(&object, pointer, &oid, GIT_OBJECT_ANY) == 0, let object {
                    var peeled: OpaquePointer?
                    if git_object_peel(&peeled, object, GIT_OBJECT_COMMIT) == 0, let peeled {
                        target = git_object_id(peeled).pointee.hexString
                        git_object_free(peeled)
                    }
                    git_object_free(object)
                }
            }
            return TagInfo(name: name, targetID: target)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
    }

    func createTag(name: String, sha: String?, message: String?, identity: GitIdentity) throws {
        let commit: OpaquePointer
        if let sha {
            commit = try lookupCommit(sha)
        } else if let head = try headCommit() {
            commit = head
        } else {
            throw GitError(.unbornBranch, String(localized: "Für einen Tag wird mindestens ein Commit benötigt."))
        }
        defer { git_commit_free(commit) }

        var oid = git_oid()
        if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard identity.isValid else { throw GitError(String(localized: "Bitte Name und E-Mail in den Einstellungen hinterlegen.")) }
            var signature: UnsafeMutablePointer<git_signature>?
            try gitCheck(git_signature_now(&signature, identity.name, identity.email), String(localized: "Signatur"))
            defer { git_signature_free(signature) }
            try gitCheck(git_tag_create(&oid, pointer, name, commit, signature, message, 0), String(localized: "Tag anlegen"))
        } else {
            try gitCheck(git_tag_create_lightweight(&oid, pointer, name, commit, 0), String(localized: "Tag anlegen"))
        }
    }

    func deleteTag(name: String) throws {
        try gitCheck(git_tag_delete(pointer, name), String(localized: "Tag löschen"))
    }
}
