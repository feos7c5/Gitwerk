import Foundation

/// Code-Review, Build-Protokolle und Releases.
extension ForgeClient {
    /// Benutzername des verbundenen Kontos.
    func currentUser() async throws -> String {
        let user = try await object("user")
        if repo.kind == .bitbucket { return Bitbucket.name(user) }
        return user.optionalString("login") ?? user.string("username")
    }

    // MARK: Reviews

    /// Das jeweils letzte Urteil jeder Person.
    func reviews(_ number: Int) async throws -> [ForgeReview] {
        if repo.kind == .bitbucket { return Bitbucket.reviews(try await object("\(bitbucketPull)/\(number)")) }
        if repo.kind == .gitlab {
            let approvals = try await object("\(gitlabProject)/merge_requests/\(number)/approvals")
            return approvals.array("approved_by").map {
                ForgeReview(author: $0.object("user").string("username"), verdict: .approve, date: nil)
            }
        }
        var latest: [String: ForgeReview] = [:]
        for review in try await list("repos/\(repo.fullName)/pulls/\(number)/reviews") {
            let verdict: ReviewVerdict
            switch review.string("state") {
            case "APPROVED": verdict = .approve
            case "CHANGES_REQUESTED", "REQUEST_CHANGES": verdict = .requestChanges
            case "COMMENTED", "COMMENT": verdict = .comment
            default: continue
            }
            let author = review.object("user").string("login")
            // Ein Kommentar hebt ein früheres Urteil nicht auf.
            if verdict == .comment, latest[author] != nil { continue }
            latest[author] = ForgeReview(author: author, verdict: verdict,
                                         date: review.date("submitted_at"))
        }
        return latest.values.sorted { $0.author < $1.author }
    }

    /// Unterhaltungen an Codezeilen.
    func reviewThreads(_ number: Int) async throws -> [ReviewThread] {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.threads(try await bitbucketList("\(bitbucketPull)/\(number)/comments?pagelen=100"))
        case .github:
            var threads: [ReviewThread] = []
            var positions: [Int: Int] = [:]
            let states = isAuthenticated ? (try? await githubThreadStates(number)) ?? [:] : [:]
            for page in 1...5 {
                let entries = try await list("repos/\(repo.fullName)/pulls/\(number)/comments?per_page=100&page=\(page)")
                for entry in entries {
                    if let index = positions[entry.int("in_reply_to_id")] {
                        threads[index].comments.append(comment(entry))
                        continue
                    }
                    let line = entry.int("line")
                    positions[entry.int("id")] = threads.count
                    threads.append(ReviewThread(id: String(entry.int("id")), path: entry.string("path"), line: line > 0 ? line : nil,
                                                isOld: entry.string("side") == "LEFT", isResolved: states[entry.int("id")]?.isResolved ?? false,
                                                comments: [comment(entry)], startLine: entry.int("start_line") > 0 ? entry.int("start_line") : nil,
                                                nodeID: states[entry.int("id")]?.id))
                }
                if entries.count < 100 { break }
            }
            return threads
        case .gitea:
            var threads: [ReviewThread] = []
            for review in try await list("repos/\(repo.fullName)/pulls/\(number)/reviews") where review.int("comments_count") > 0 {
                for entry in try await list("repos/\(repo.fullName)/pulls/\(number)/reviews/\(review.int("id"))/comments") {
                    let new = entry.int("position"), old = entry.int("original_position")
                    let line = new > 0 ? new : old
                    let isOld = new == 0
                    // Gitea kennt keine Threads: Kommentare an derselben Zeile gehören zusammen.
                    if let index = threads.firstIndex(where: { $0.path == entry.string("path") && $0.line == line && $0.isOld == isOld && line > 0 }) {
                        threads[index].comments.append(comment(entry))
                    } else {
                        threads.append(ReviewThread(id: String(entry.int("id")), path: entry.string("path"), line: line > 0 ? line : nil,
                                                    isOld: isOld, isResolved: !entry.object("resolver").values.isEmpty, comments: [comment(entry)]))
                    }
                }
            }
            return threads
        case .gitlab:
            return try await list("\(gitlabProject)/merge_requests/\(number)/discussions?per_page=100").compactMap { discussion in
                let notes = discussion.array("notes").filter { !$0.bool("system") }
                guard let first = notes.first else { return nil }
                let position = first.object("position")
                guard !position.values.isEmpty else { return nil }
                let new = position.int("new_line"), old = position.int("old_line")
                return ReviewThread(id: discussion.string("id"), path: position.string(new > 0 ? "new_path" : "old_path"),
                                    line: new > 0 ? new : old > 0 ? old : nil, isOld: new == 0,
                                    isResolved: first.bool("resolvable") && first.bool("resolved"), comments: notes.map(gitlabNote))
            }
        }
    }

    func reply(to thread: ReviewThread, pull: ForgePullRequest, body: String) async throws {
        switch repo.kind {
        case .bitbucket:
            try await send("\(bitbucketPull)/\(pull.number)/comments", method: "POST",
                           json: ["content": ["raw": body], "parent": ["id": Int(thread.id) ?? 0]])
        case .github:
            try await send("repos/\(repo.fullName)/pulls/\(pull.number)/comments/\(thread.id)/replies", method: "POST", json: ["body": body])
        case .gitea:
            let anchor = ReviewAnchor(path: thread.path, oldPath: thread.path, line: thread.line ?? 0, isOld: thread.isOld)
            try await submitReview(pull, verdict: .comment, body: "", drafts: [ReviewDraft(anchor: anchor, body: body)])
        case .gitlab:
            try await send("\(gitlabProject)/merge_requests/\(pull.number)/discussions/\(thread.id)/notes", method: "POST", json: ["body": body])
        }
    }

    /// Schickt alle gesammelten Kommentare zusammen mit dem Urteil ab.
    func submitReview(_ pull: ForgePullRequest, verdict: ReviewVerdict, body: String, drafts: [ReviewDraft]) async throws {
        switch repo.kind {
        case .bitbucket:
            let path = "\(bitbucketPull)/\(pull.number)"
            for draft in drafts {
                let inline: [String: Any] = ["path": draft.anchor.path, draft.anchor.isOld ? "from" : "to": draft.anchor.line]
                try await send("\(path)/comments", method: "POST", json: ["content": ["raw": draft.body], "inline": inline])
            }
            if !body.isEmpty { try await send("\(path)/comments", method: "POST", json: ["content": ["raw": body]]) }
            switch verdict {
            case .approve: try await send("\(path)/approve", method: "POST", json: [:])
            case .requestChanges: try await send("\(path)/request-changes", method: "POST", json: [:])
            case .comment: break
            }
        case .github:
            let event = switch verdict {
            case .approve: "APPROVE"
            case .requestChanges: "REQUEST_CHANGES"
            case .comment: "COMMENT"
            }
            var json: [String: Any] = ["event": event, "comments": drafts.map { draft -> [String: Any] in
                ["path": draft.anchor.path, "line": draft.anchor.line, "side": draft.anchor.isOld ? "LEFT" : "RIGHT", "body": draft.body]
            }]
            if !body.isEmpty { json["body"] = body }
            if let sha = pull.headSHA { json["commit_id"] = sha }
            try await send("repos/\(repo.fullName)/pulls/\(pull.number)/reviews", method: "POST", json: json)
        case .gitea:
            let event = switch verdict {
            case .approve: "APPROVED"
            case .requestChanges: "REQUEST_CHANGES"
            case .comment: "COMMENT"
            }
            var json: [String: Any] = ["event": event, "body": body, "comments": drafts.map { draft -> [String: Any] in
                ["path": draft.anchor.path, "body": draft.body,
                 "new_position": draft.anchor.isOld ? 0 : draft.anchor.line, "old_position": draft.anchor.isOld ? draft.anchor.line : 0]
            }]
            if let sha = pull.headSHA { json["commit_id"] = sha }
            try await send("repos/\(repo.fullName)/pulls/\(pull.number)/reviews", method: "POST", json: json)
        case .gitlab:
            let path = "\(gitlabProject)/merge_requests/\(pull.number)"
            if !drafts.isEmpty {
                let refs = try await object(path).object("diff_refs")
                for draft in drafts {
                    let anchor = draft.anchor
                    var position: [String: Any] = ["position_type": "text", "base_sha": refs.string("base_sha"), "start_sha": refs.string("start_sha"),
                                                   "head_sha": refs.string("head_sha"), "new_path": anchor.path, "old_path": anchor.oldPath]
                    position[anchor.isOld ? "old_line" : "new_line"] = anchor.line
                    if let other = anchor.otherLine { position[anchor.isOld ? "new_line" : "old_line"] = other }
                    try await send("\(path)/discussions", method: "POST", json: ["body": draft.body, "position": position])
                }
            }
            if verdict == .approve { try await send("\(path)/approve", method: "POST", json: [:]) }
            // GitLab kennt kein „Änderungen anfordern“ – das steht dann im Text.
            let text = verdict == .requestChanges ? [String(localized: "**Änderungen angefordert**"), body].filter { !$0.isEmpty }.joined(separator: "\n\n") : body
            if !text.isEmpty { try await send("\(path)/notes", method: "POST", json: ["body": text]) }
        }
    }

    // MARK: Builds

    /// Nummer des Jobs, wenn der Dienst Protokoll und Neustart anbietet.
    func jobID(_ check: ForgeCheck) -> String? {
        switch repo.kind {
        case .github where check.id.hasPrefix("run-") && (check.url?.path.contains("/actions/runs/") ?? false): return String(check.id.dropFirst(4))
        case .gitlab where check.id.hasPrefix("job-"): return String(check.id.dropFirst(4))
        case .bitbucket where check.id.hasPrefix("step-"): return String(check.id.dropFirst(5))
        default: return nil
        }
    }

    func log(job: String) async throws -> String {
        if repo.kind == .bitbucket { return try await bitbucketLog(job) }
        let path = repo.kind == .gitlab ? "\(gitlabProject)/jobs/\(job)/trace" : "repos/\(repo.fullName)/actions/jobs/\(job)/logs"
        return String(decoding: try await send(path, accept: "*/*"), as: UTF8.self)
    }

    func rerun(job: String) async throws {
        if repo.kind == .bitbucket { return try await bitbucketRerun(job) }
        let path = repo.kind == .gitlab ? "\(gitlabProject)/jobs/\(job)/retry" : "repos/\(repo.fullName)/actions/jobs/\(job)/rerun"
        try await send(path, method: "POST", json: [:])
    }

    // MARK: Releases

    /// Erstellt ein Release zu einem Tag, den es auf dem Server schon gibt.
    func createRelease(tag: String, title: String, notes: String, isPrerelease: Bool) async throws -> ForgeRelease {
        guard repo.kind.hasReleases else { throw GitError(String(localized: "Bitbucket kennt keine Release-Seiten.")) }
        if repo.kind == .gitlab {
            let json = try await sendObject("\(gitlabProject)/releases", method: "POST",
                                            json: ["tag_name": tag, "name": title, "description": notes])
            return ForgeRelease(name: title, url: json.object("_links").url("self"))
        }
        let json = try await sendObject("repos/\(repo.fullName)/releases", method: "POST",
                                        json: ["tag_name": tag, "name": title, "body": notes, "draft": false, "prerelease": isPrerelease])
        return ForgeRelease(name: title, url: json.url("html_url"))
    }
}
