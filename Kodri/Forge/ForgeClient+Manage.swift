import Foundation

/// Auswählbarer Eintrag für Labels, Personen und Meilensteine.
struct ForgeOption: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    /// Farbe eines Labels als Hex-Wert.
    var color: UInt32?
}

/// Issues und Pull Requests verwalten.
extension ForgeClient {
    private var base: String { repo.kind == .gitlab ? gitlabProject : "repos/\(repo.fullName)" }

    // MARK: Auswahl

    func labels() async throws -> [ForgeOption] {
        guard repo.kind.hasIssues else { return [] }
        return try await list("\(base)/labels?per_page=100&limit=50").map { json in
            let hex = json.string("color").replacingOccurrences(of: "#", with: "")
            return ForgeOption(id: json.int("id"), name: json.string("name"), color: UInt32(hex, radix: 16))
        }
    }

    /// Personen, die man zuweisen oder um ein Review bitten kann.
    func members() async throws -> [ForgeOption] {
        if repo.kind == .bitbucket { return try await bitbucketMembers().enumerated().map { ForgeOption(id: $0.offset, name: Bitbucket.name($0.element)) } }
        if repo.kind == .gitlab {
            return try await list("\(base)/members/all?per_page=100").map { ForgeOption(id: $0.int("id"), name: $0.string("username")) }
        }
        return try await list("\(base)/assignees?per_page=100").map { ForgeOption(id: $0.int("id"), name: $0.string("login")) }
    }

    func milestones() async throws -> [ForgeOption] {
        guard repo.kind.hasIssues else { return [] }
        let state = repo.kind == .gitlab ? "active" : "open"
        return try await list("\(base)/milestones?state=\(state)&per_page=100").map { json in
            // GitHub erwartet beim Setzen die laufende Nummer, die anderen die Kennung.
            ForgeOption(id: repo.kind == .github ? json.int("number") : json.int("id"), name: json.string("title"))
        }
    }

    // MARK: Issue ändern

    func setLabels(_ labels: [ForgeOption], issue number: Int) async throws -> ForgeIssue {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github:
            return githubIssue(try await sendObject("\(base)/issues/\(number)", method: "PATCH", json: ["labels": labels.map(\.name)]))
        case .gitea:
            try await send("\(base)/issues/\(number)/labels", method: "PUT", json: ["labels": labels.map(\.id)])
            return githubIssue(try await object("\(base)/issues/\(number)"))
        case .gitlab:
            return gitlabIssue(try await sendObject("\(base)/issues/\(number)", method: "PUT", json: ["labels": labels.map(\.name).joined(separator: ",")]))
        }
    }

    func setAssignees(_ people: [ForgeOption], issue number: Int) async throws -> ForgeIssue {
        guard repo.kind.hasIssues else { throw Bitbucket.noIssues }
        if repo.kind == .gitlab {
            return gitlabIssue(try await sendObject("\(base)/issues/\(number)", method: "PUT", json: ["assignee_ids": people.isEmpty ? [0] : people.map(\.id)]))
        }
        return githubIssue(try await sendObject("\(base)/issues/\(number)", method: "PATCH", json: ["assignees": people.map(\.name)]))
    }

    func setMilestone(_ milestone: ForgeOption?, issue number: Int) async throws -> ForgeIssue {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github:
            let value: Any = milestone.map { $0.id as Any } ?? NSNull()
            return githubIssue(try await sendObject("\(base)/issues/\(number)", method: "PATCH", json: ["milestone": value]))
        case .gitea:
            return githubIssue(try await sendObject("\(base)/issues/\(number)", method: "PATCH", json: ["milestone": milestone?.id ?? 0]))
        case .gitlab:
            return gitlabIssue(try await sendObject("\(base)/issues/\(number)", method: "PUT", json: ["milestone_id": milestone?.id ?? 0]))
        }
    }

    // MARK: Reviewer

    func setReviewers(_ people: [ForgeOption], pull: ForgePullRequest) async throws {
        if repo.kind == .bitbucket { return try await bitbucketSetReviewers(people.map(\.name), pull: pull) }
        if repo.kind == .gitlab {
            try await send("\(base)/merge_requests/\(pull.number)", method: "PUT", json: ["reviewer_ids": people.isEmpty ? [0] : people.map(\.id)])
            return
        }
        let wanted = Set(people.map(\.name)), current = Set(pull.reviewers)
        let path = "\(base)/pulls/\(pull.number)/requested_reviewers"
        let added = wanted.subtracting(current).sorted(), removed = current.subtracting(wanted).sorted()
        if !added.isEmpty { try await send(path, method: "POST", json: ["reviewers": added]) }
        if !removed.isEmpty { try await send(path, method: "DELETE", json: ["reviewers": removed]) }
    }

    // MARK: Unterhaltungen

    /// GitHub kennt „erledigt“ nur in seiner GraphQL-Schnittstelle. Liefert: Kommentar-Nummer → (Kennung, erledigt).
    func githubThreadStates(_ number: Int) async throws -> [Int: (id: String, isResolved: Bool)] {
        let query = """
            query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { \
            reviewThreads(first: 100) { nodes { id isResolved comments(first: 1) { nodes { databaseId } } } } } } }
            """
        let answer = try await sendObject("graphql", method: "POST",
                                          json: ["query": query, "variables": ["owner": repo.owner, "name": repo.name, "number": number] as [String: Any]])
        let nodes = answer.object("data").object("repository").object("pullRequest").object("reviewThreads").array("nodes")
        var result: [Int: (id: String, isResolved: Bool)] = [:]
        for node in nodes {
            guard let comment = node.object("comments").array("nodes").first else { continue }
            result[comment.int("databaseId")] = (node.string("id"), node.bool("isResolved"))
        }
        return result
    }

    func setResolved(_ resolved: Bool, thread: ReviewThread, pull: ForgePullRequest) async throws {
        switch repo.kind {
        case .bitbucket:
            try await send("\(bitbucketPull)/\(pull.number)/comments/\(thread.id)/resolve", method: resolved ? "POST" : "DELETE")
        case .github:
            guard let id = thread.nodeID else { throw GitError(String(localized: "Diese Unterhaltung lässt sich nicht abschließen.")) }
            let name = resolved ? "resolveReviewThread" : "unresolveReviewThread"
            let answer = try await sendObject("graphql", method: "POST", json: [
                "query": "mutation($id: ID!) { \(name)(input: { threadId: $id }) { thread { id } } }", "variables": ["id": id],
            ])
            if let message = answer.array("errors").first?.string("message") { throw GitError(message) }
        case .gitlab:
            try await send("\(base)/merge_requests/\(pull.number)/discussions/\(thread.id)", method: "PUT", json: ["resolved": resolved])
        case .gitea:
            throw GitError(String(localized: "Dieser Server kann das nicht."))
        }
    }

    // MARK: Vorschlag übernehmen

    /// Schreibt den Vorschlag als Commit in den Branch des Pull Requests.
    func apply(_ suggestion: Suggestion, thread: ReviewThread, expected: String?, pull: ForgePullRequest) async throws {
        guard let line = thread.line, !thread.isOld else { throw GitError(String(localized: "Die Stelle gibt es im aktuellen Stand nicht mehr.")) }
        let message = "Apply suggestion from code review"
        func encoded(_ text: String, slashes: Bool) -> String {
            text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: slashes ? "-._~/" : "-._~"))) ?? text
        }
        func change(_ data: Data) throws -> String {
            guard let text = String(data: data, encoding: .utf8) else { throw GitError(String(localized: "Die Datei ist kein Text.")) }
            return try suggestion.apply(to: text, first: thread.startLine ?? line, last: line, expected: expected)
        }
        let branch = encoded(pull.sourceBranch, slashes: false)
        if repo.kind == .bitbucket {
            let path = "\(bitbucketRepo)/src/\(pull.headSHA ?? branch)/\(encoded(thread.path, slashes: true))"
            let text = try change(try await send(path, accept: "*/*"))
            try await bitbucketCommit(path: thread.path, text: text, message: message, branch: pull.sourceBranch)
        } else if repo.kind == .gitlab {
            let path = "\(base)/repository/files/\(encoded(thread.path, slashes: false))"
            let text = try change(try await send("\(path)/raw?ref=\(branch)", accept: "*/*"))
            try await send(path, method: "PUT", json: ["branch": pull.sourceBranch, "content": text, "commit_message": message])
        } else {
            let path = "\(base)/contents/\(encoded(thread.path, slashes: true))"
            let file = try await object("\(path)?ref=\(branch)")
            guard let data = Data(base64Encoded: file.string("content"), options: .ignoreUnknownCharacters) else { throw GitError(String(localized: "Die Datei konnte nicht gelesen werden.")) }
            let text = try change(data)
            try await send(path, method: "PUT", json: ["message": message, "content": Data(text.utf8).base64EncodedString(),
                                                       "sha": file.string("sha"), "branch": pull.sourceBranch])
        }
    }
}
