import Foundation

/// Zugriff auf Pull Requests, Issues und CI von GitHub, GitLab, Bitbucket und Gitea/Forgejo (Codeberg).
struct ForgeClient: Sendable {
    let repo: ForgeRepo
    let token: String?

    init(repo: ForgeRepo) {
        self.repo = repo
        token = CredentialStore.credential(forRemoteURL: "https://\(repo.host)/")?.secret
    }

    init(repo: ForgeRepo, token: String) {
        self.repo = repo
        self.token = token
    }

    var isAuthenticated: Bool { token != nil }

    // MARK: - Pull Requests

    func pullRequests(state: ForgeStateFilter) async throws -> [ForgePullRequest] {
        switch repo.kind {
        case .bitbucket:
            return try await bitbucketPulls(state: state)
        case .github:
            let value = state == .all ? "all" : state.rawValue
            return try await list(allPages: state == .open, "repos/\(repo.fullName)/pulls?state=\(value)&per_page=50&sort=updated&direction=desc")
                .map(githubPull)
        case .gitea:
            let value = state == .all ? "all" : state.rawValue
            return try await list(allPages: state == .open, "repos/\(repo.fullName)/pulls?state=\(value)&limit=50&sort=recentupdate")
                .map(giteaPull)
        case .gitlab:
            let value: String
            switch state {
            case .open: value = "opened"
            case .closed: value = "closed"
            case .all: value = "all"
            }
            var result = try await list(allPages: state == .open, "\(gitlabProject)/merge_requests?state=\(value)&per_page=50&order_by=updated_at")
                .map(gitlabMR)
            if state == .closed {
                result += try await list("\(gitlabProject)/merge_requests?state=merged&per_page=50&order_by=updated_at")
                    .map(gitlabMR)
            }
            return result
        }
    }

    func pullRequest(_ number: Int) async throws -> ForgePullRequest {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.pull(try await object("\(bitbucketPull)/\(number)"))
        case .github: return githubPull(try await object("repos/\(repo.fullName)/pulls/\(number)"))
        case .gitea: return giteaPull(try await object("repos/\(repo.fullName)/pulls/\(number)"))
        case .gitlab: return gitlabMR(try await object("\(gitlabProject)/merge_requests/\(number)"))
        }
    }

    func pullRequestDiff(_ number: Int) async throws -> [FileDiff] {
        switch repo.kind {
        case .bitbucket:
            return UnifiedDiffParser.parse(String(decoding: try await send("\(bitbucketPull)/\(number)/diff", accept: "text/plain"), as: UTF8.self))
        case .github:
            let data = try await send("repos/\(repo.fullName)/pulls/\(number)", accept: "application/vnd.github.v3.diff")
            return UnifiedDiffParser.parse(String(decoding: data, as: UTF8.self))
        case .gitea:
            let data = try await send("repos/\(repo.fullName)/pulls/\(number).diff", accept: "text/plain")
            return UnifiedDiffParser.parse(String(decoding: data, as: UTF8.self))
        case .gitlab:
            let entries = try await list("\(gitlabProject)/merge_requests/\(number)/diffs?per_page=100")
            return entries.map { (entry: JSONObject) -> FileDiff in
                var kind: ChangeKind = .modified
                if entry.bool("new_file") {
                    kind = .added
                } else if entry.bool("deleted_file") {
                    kind = .deleted
                } else if entry.bool("renamed_file") {
                    kind = .renamed
                }
                let diff = entry.string("diff")
                return UnifiedDiffParser.makeFile(oldPath: entry.string("old_path"), newPath: entry.string("new_path"),
                                                  kind: kind, isBinary: diff.hasPrefix("Binary files"), hunkText: diff)
            }
        }
    }

    func pullRequestComments(_ number: Int) async throws -> [ForgeComment] {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.conversation(try await bitbucketList("\(bitbucketPull)/\(number)/comments?pagelen=100"))
        case .github, .gitea:
            let path = repo.kind == .github
                ? "repos/\(repo.fullName)/issues/\(number)/comments?per_page=100"
                : "repos/\(repo.fullName)/issues/\(number)/comments"
            return try await list(path).map { comment($0) }
        case .gitlab:
            return try await list("\(gitlabProject)/merge_requests/\(number)/notes?sort=asc&per_page=100")
                .filter { !$0.bool("system") }
                .map(gitlabNote)
        }
    }

    func comment(onPullRequest number: Int, body: String) async throws {
        switch repo.kind {
        case .bitbucket:
            _ = try await send("\(bitbucketPull)/\(number)/comments", method: "POST", json: ["content": ["raw": body]])
        case .github, .gitea:
            _ = try await send("repos/\(repo.fullName)/issues/\(number)/comments", method: "POST", json: ["body": body])
        case .gitlab:
            _ = try await send("\(gitlabProject)/merge_requests/\(number)/notes", method: "POST", json: ["body": body])
        }
    }

    func merge(_ number: Int, method: MergeMethod) async throws {
        switch repo.kind {
        case .bitbucket:
            let strategy = switch method {
            case .merge: "merge_commit"
            case .squash: "squash"
            case .rebase: "rebase_fast_forward"
            }
            _ = try await send("\(bitbucketPull)/\(number)/merge", method: "POST", json: ["type": "pullrequest", "merge_strategy": strategy])
        case .github:
            _ = try await send("repos/\(repo.fullName)/pulls/\(number)/merge", method: "PUT",
                               json: ["merge_method": method.rawValue])
        case .gitea:
            _ = try await send("repos/\(repo.fullName)/pulls/\(number)/merge", method: "POST",
                               json: ["Do": method.rawValue])
        case .gitlab:
            if method == .rebase {
                _ = try await send("\(gitlabProject)/merge_requests/\(number)/rebase", method: "PUT", json: [:])
                try await Task.sleep(for: .seconds(2))
            }
            _ = try await send("\(gitlabProject)/merge_requests/\(number)/merge", method: "PUT",
                               json: ["squash": method == .squash])
        }
    }

    func setPullRequest(_ number: Int, open: Bool) async throws {
        switch repo.kind {
        case .bitbucket:
            guard !open else { throw GitError(String(localized: "Bitbucket kann abgelehnte Pull Requests nicht wieder öffnen.")) }
            _ = try await send("\(bitbucketPull)/\(number)/decline", method: "POST", json: [:])
        case .github, .gitea:
            _ = try await send("repos/\(repo.fullName)/pulls/\(number)", method: "PATCH",
                               json: ["state": open ? "open" : "closed"])
        case .gitlab:
            _ = try await send("\(gitlabProject)/merge_requests/\(number)", method: "PUT",
                               json: ["state_event": open ? "reopen" : "close"])
        }
    }

    func createPullRequest(title: String, body: String, source: String, target: String, draft: Bool) async throws -> ForgePullRequest {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.pull(try await sendObject(bitbucketPull, method: "POST", json: [
                "title": title, "description": body, "draft": draft,
                "source": ["branch": ["name": source]], "destination": ["branch": ["name": target]],
            ]))
        case .github:
            return githubPull(try await sendObject("repos/\(repo.fullName)/pulls", method: "POST",
                                                   json: ["title": title, "body": body, "head": source,
                                                          "base": target, "draft": draft]))
        case .gitea:
            let finalTitle = draft && !title.hasPrefix("WIP:") ? "WIP: " + title : title
            return giteaPull(try await sendObject("repos/\(repo.fullName)/pulls", method: "POST",
                                                  json: ["title": finalTitle, "body": body, "head": source, "base": target]))
        case .gitlab:
            let finalTitle = draft && !title.hasPrefix("Draft:") ? "Draft: " + title : title
            return gitlabMR(try await sendObject("\(gitlabProject)/merge_requests", method: "POST",
                                                 json: ["title": finalTitle, "description": body,
                                                        "source_branch": source, "target_branch": target]))
        }
    }

    // MARK: - Issues

    func issues(state: ForgeStateFilter) async throws -> [ForgeIssue] {
        switch repo.kind {
        case .bitbucket:
            return []
        case .github:
            let value = state == .all ? "all" : state.rawValue
            return try await list(allPages: state == .open, "repos/\(repo.fullName)/issues?state=\(value)&per_page=50&sort=updated")
                .filter { $0["pull_request"] == nil }
                .map(githubIssue)
        case .gitea:
            let value = state == .all ? "all" : state.rawValue
            return try await list(allPages: state == .open, "repos/\(repo.fullName)/issues?state=\(value)&type=issues&limit=50")
                .map(githubIssue)
        case .gitlab:
            let value: String
            switch state {
            case .open: value = "opened"
            case .closed: value = "closed"
            case .all: value = "all"
            }
            return try await list(allPages: state == .open, "\(gitlabProject)/issues?state=\(value)&per_page=50&order_by=updated_at")
                .map(gitlabIssue)
        }
    }

    func issueComments(_ number: Int) async throws -> [ForgeComment] {
        switch repo.kind {
        case .bitbucket:
            return []
        case .github, .gitea:
            return try await list("repos/\(repo.fullName)/issues/\(number)/comments").map { comment($0) }
        case .gitlab:
            return try await list("\(gitlabProject)/issues/\(number)/notes?sort=asc&per_page=100")
                .filter { !$0.bool("system") }
                .map(gitlabNote)
        }
    }

    func comment(onIssue number: Int, body: String) async throws {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github, .gitea:
            _ = try await send("repos/\(repo.fullName)/issues/\(number)/comments", method: "POST", json: ["body": body])
        case .gitlab:
            _ = try await send("\(gitlabProject)/issues/\(number)/notes", method: "POST", json: ["body": body])
        }
    }

    func setIssue(_ number: Int, open: Bool) async throws {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github, .gitea:
            _ = try await send("repos/\(repo.fullName)/issues/\(number)", method: "PATCH",
                               json: ["state": open ? "open" : "closed"])
        case .gitlab:
            _ = try await send("\(gitlabProject)/issues/\(number)", method: "PUT",
                               json: ["state_event": open ? "reopen" : "close"])
        }
    }

    /// Kommentarzahl offener Issues und Pull Requests. GitHub nennt sie in der PR-Liste nicht.
    func githubCommentCounts() async throws -> [Int: Int] {
        let entries = try await list("repos/\(repo.fullName)/issues?state=open&per_page=100&sort=updated")
        return Dictionary(entries.map { ($0.int("number"), $0.int("comments")) }, uniquingKeysWith: { first, _ in first })
    }

    func createIssue(title: String, body: String) async throws -> ForgeIssue {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github, .gitea:
            return githubIssue(try await sendObject("repos/\(repo.fullName)/issues", method: "POST",
                                                    json: ["title": title, "body": body]))
        case .gitlab:
            return gitlabIssue(try await sendObject("\(gitlabProject)/issues", method: "POST",
                                                    json: ["title": title, "description": body]))
        }
    }

    // MARK: - CI

    func ciStatus(sha: String) async throws -> ForgeCIStatus {
        switch repo.kind {
        case .bitbucket:
            return try await bitbucketStatus(sha: sha)
        case .github:
            var checks: [ForgeCheck] = []
            let runs = try await object("repos/\(repo.fullName)/commits/\(sha)/check-runs?per_page=100")
            for run in runs.array("check_runs") {
                checks.append(ForgeCheck(id: "run-\(run.int("id"))", name: run.string("name"),
                                         status: githubCheckStatus(status: run.string("status"),
                                                                   conclusion: run.optionalString("conclusion")),
                                         url: run.url("html_url"), startedAt: run.date("started_at"),
                                         finishedAt: run.date("completed_at")))
            }
            let combined = try? await object("repos/\(repo.fullName)/commits/\(sha)/status")
            for status in combined?.array("statuses") ?? [] {
                checks.append(commitStatusCheck(status))
            }
            return ForgeCIStatus(sha: sha, checks: checks)
        case .gitea:
            let combined = try await object("repos/\(repo.fullName)/commits/\(sha)/status")
            // Gitea liefert pro Kontext mehrere Einträge – nur den neuesten behalten.
            var seen = Set<String>()
            var checks: [ForgeCheck] = []
            for status in combined.array("statuses") {
                let check = commitStatusCheck(status)
                if seen.insert(check.name).inserted { checks.append(check) }
            }
            return ForgeCIStatus(sha: sha, checks: checks)
        case .gitlab:
            return try await gitlabStatus(query: "sha=\(sha)", sha: sha)
        }
    }

    /// Prüfungen zum neuesten Commit eines Branches auf dem Server.
    func ciStatus(branch: String) async throws -> ForgeCIStatus {
        if repo.kind == .bitbucket {
            var status = try await bitbucketStatus(sha: try await bitbucketHead(of: branch))
            status.branch = branch
            return status
        }
        let name = branch.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? branch
        var status = repo.kind == .gitlab ? try await gitlabStatus(query: "ref=\(name)", sha: branch) : try await ciStatus(sha: name)
        status.branch = branch
        return status
    }

    private func gitlabStatus(query: String, sha: String) async throws -> ForgeCIStatus {
        let pipelines = try await list("\(gitlabProject)/pipelines?\(query)&per_page=1")
        guard let pipeline = pipelines.first else { return ForgeCIStatus(sha: sha, checks: []) }
        let jobs = try await list("\(gitlabProject)/pipelines/\(pipeline.int("id"))/jobs?per_page=100")
        let checks: [ForgeCheck] = jobs.map { (job: JSONObject) -> ForgeCheck in
            let stage = job.string("stage")
            return ForgeCheck(id: "job-\(job.int("id"))",
                              name: stage.isEmpty ? job.string("name") : "\(stage) · \(job.string("name"))",
                              status: gitlabStatus(job.string("status")), url: job.url("web_url"),
                              startedAt: job.date("started_at"), finishedAt: job.date("finished_at"))
        }
        return ForgeCIStatus(sha: sha, checks: Array(checks.reversed()))
    }

    func defaultBranch() async throws -> String {
        switch repo.kind {
        case .github, .gitea: return try await object("repos/\(repo.fullName)").string("default_branch")
        case .gitlab: return try await object(gitlabProject).string("default_branch")
        case .bitbucket: return try await object(bitbucketRepo).object("mainbranch").string("name")
        }
    }

    // MARK: - Umwandlung

    var gitlabProject: String {
        "projects/" + (repo.fullName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? repo.fullName)
    }

    private func githubPull(_ json: JSONObject) -> ForgePullRequest {
        let head = json.object("head")
        let base = json.object("base")
        let merged = json.optionalString("merged_at") != nil || json.bool("merged")
        let state: ForgeItemState = merged ? .merged : (json.string("state") == "open" ? .open : .closed)
        let headRepo = head.object("repo").string("full_name")
        let baseRepo = base.object("repo").string("full_name")
        return ForgePullRequest(number: json.int("number"), title: json.string("title"), body: json.string("body"),
                                author: json.object("user").string("login"), state: state, isDraft: json.bool("draft"),
                                sourceBranch: head.string("ref"), targetBranch: base.string("ref"),
                                headSHA: head.optionalString("sha"), createdAt: json.date("created_at"),
                                updatedAt: json.date("updated_at"), webURL: json.url("html_url"),
                                commentCount: json.int("comments"),
                                isFromFork: !headRepo.isEmpty && !baseRepo.isEmpty && headRepo != baseRepo,
                                reviewers: json.array("requested_reviewers").map { $0.string("login") })
    }

    private func giteaPull(_ json: JSONObject) -> ForgePullRequest {
        var pull = githubPull(json)
        let title = pull.title
        if !pull.isDraft && (title.hasPrefix("WIP:") || title.hasPrefix("[WIP]")) {
            pull = ForgePullRequest(number: pull.number, title: title, body: pull.body, author: pull.author,
                                    state: pull.state, isDraft: true, sourceBranch: pull.sourceBranch,
                                    targetBranch: pull.targetBranch, headSHA: pull.headSHA, createdAt: pull.createdAt,
                                    updatedAt: pull.updatedAt, webURL: pull.webURL, commentCount: pull.commentCount,
                                    isFromFork: pull.isFromFork, reviewers: pull.reviewers)
        }
        return pull
    }

    private func gitlabMR(_ json: JSONObject) -> ForgePullRequest {
        let state: ForgeItemState = switch json.string("state") {
        case "opened": .open
        case "merged": .merged
        default: .closed
        }
        return ForgePullRequest(number: json.int("iid"), title: json.string("title"), body: json.string("description"),
                                author: json.object("author").string("username"), state: state,
                                isDraft: json.bool("draft") || json.bool("work_in_progress"),
                                sourceBranch: json.string("source_branch"), targetBranch: json.string("target_branch"),
                                headSHA: json.optionalString("sha"), createdAt: json.date("created_at"),
                                updatedAt: json.date("updated_at"), webURL: json.url("web_url"),
                                commentCount: json.int("user_notes_count"),
                                isFromFork: json.int("source_project_id") != json.int("target_project_id"),
                                reviewers: json.array("reviewers").map { $0.string("username") })
    }

    func githubIssue(_ json: JSONObject) -> ForgeIssue {
        ForgeIssue(number: json.int("number"), title: json.string("title"), body: json.string("body"),
                   author: json.object("user").string("login"),
                   state: json.string("state") == "open" ? .open : .closed,
                   labels: json.array("labels").map { $0.string("name") }, createdAt: json.date("created_at"),
                   webURL: json.url("html_url"), commentCount: json.int("comments"),
                   assignees: json.array("assignees").map { $0.string("login") },
                   milestone: json.object("milestone").optionalString("title"))
    }

    func gitlabIssue(_ json: JSONObject) -> ForgeIssue {
        ForgeIssue(number: json.int("iid"), title: json.string("title"), body: json.string("description"),
                   author: json.object("author").string("username"),
                   state: json.string("state") == "opened" ? .open : .closed,
                   labels: (json["labels"] as? [String]) ?? [], createdAt: json.date("created_at"),
                   webURL: json.url("web_url"), commentCount: json.int("user_notes_count"),
                   assignees: json.array("assignees").map { $0.string("username") },
                   milestone: json.object("milestone").optionalString("title"))
    }

    func comment(_ json: JSONObject) -> ForgeComment {
        ForgeComment(id: String(json.int("id")), author: json.object("user").string("login"),
                     body: json.string("body"), createdAt: json.date("created_at"))
    }

    func gitlabNote(_ json: JSONObject) -> ForgeComment {
        ForgeComment(id: String(json.int("id")), author: json.object("author").string("username"),
                     body: json.string("body"), createdAt: json.date("created_at"))
    }

    private func commitStatusCheck(_ json: JSONObject) -> ForgeCheck {
        // GitHub: „state“, Gitea: „status“
        let raw = json.optionalString("state") ?? json.string("status")
        let status: CheckStatus = switch raw {
        case "success": .success
        case "failure", "error": .failure
        case "warning": .neutral
        default: .pending
        }
        let context = json.string("context")
        return ForgeCheck(id: "status-\(json.int("id"))-\(context)", name: context.isEmpty ? "Status" : context,
                          status: status, url: json.url("target_url"), startedAt: json.date("created_at"),
                          finishedAt: status.isFinished ? json.date("updated_at") : nil)
    }

    private func githubCheckStatus(status: String, conclusion: String?) -> CheckStatus {
        switch status {
        case "queued", "waiting", "requested", "pending": return .pending
        case "in_progress": return .running
        default:
            switch conclusion {
            case "success": return .success
            case "failure", "timed_out", "action_required", "startup_failure": return .failure
            case "cancelled": return .cancelled
            case "skipped": return .skipped
            case "neutral", "stale": return .neutral
            default: return .pending
            }
        }
    }

    private func gitlabStatus(_ raw: String) -> CheckStatus {
        switch raw {
        case "success": .success
        case "failed": .failure
        case "canceled", "canceling": .cancelled
        case "skipped": .skipped
        case "running": .running
        case "manual": .neutral
        default: .pending
        }
    }

    // MARK: - HTTP

    func list(_ path: String) async throws -> [JSONObject] {
        let data = try await send(path)
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw GitError(String(localized: "Unerwartete Antwort vom Server."))
        }
        return array.map(JSONObject.init)
    }

    /// Seitenweise (je 50), damit die Zahlen in der Übersicht stimmen. Nach 500 Einträgen ist Schluss.
    private func list(allPages: Bool, _ path: String) async throws -> [JSONObject] {
        var result = try await list(path)
        var last = result.count, page = 2
        while allPages, last == 50, page <= 10 {
            let next = try await list("\(path)&page=\(page)")
            result += next
            last = next.count
            page += 1
        }
        return result
    }

    func object(_ path: String) async throws -> JSONObject {
        let data = try await send(path)
        guard let dictionary = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GitError(String(localized: "Unerwartete Antwort vom Server."))
        }
        return JSONObject(dictionary)
    }

    func sendObject(_ path: String, method: String, json: [String: Any]) async throws -> JSONObject {
        let data = try await send(path, method: method, json: json)
        guard let dictionary = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GitError(String(localized: "Unerwartete Antwort vom Server."))
        }
        return JSONObject(dictionary)
    }

    func request(_ path: String, method: String = "GET", json: [String: Any]? = nil, accept: String? = nil) throws -> URLRequest {
        var base = repo.apiBase.absoluteString
        // Auf Enterprise-Servern liegt GraphQL neben der REST-Schnittstelle, nicht darunter.
        if path == "graphql", base.hasSuffix("/api/v3") { base = String(base.dropLast(3)) }
        guard let url = URL(string: base.hasSuffix("/") ? base + path : base + "/" + path) else {
            throw GitError(String(localized: "Ungültige Adresse."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        // Server erlauben Zwischenspeichern, dann bliebe hier Altes stehen.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Kodri", forHTTPHeaderField: "User-Agent")
        switch repo.kind {
        case .github:
            request.setValue(accept ?? "application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        case .gitlab, .bitbucket:
            request.setValue(accept ?? "application/json", forHTTPHeaderField: "Accept")
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        case .gitea:
            request.setValue(accept ?? "application/json", forHTTPHeaderField: "Accept")
            if let token { request.setValue("token " + token, forHTTPHeaderField: "Authorization") }
        }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    @discardableResult
    func send(_ path: String, method: String = "GET", json: [String: Any]? = nil,
              accept: String? = nil) async throws -> Data {
        let request = try self.request(path, method: method, json: json, accept: accept)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: RedirectGuard.shared)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw ForgeError(status: code, body: data, kind: repo.kind, isAuthenticated: token != nil)
        }
        return data
    }
}

/// Build-Protokolle liegen auf fremden Servern. Bei einer Weiterleitung dorthin darf das Token nicht mitgehen.
class RedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = RedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        var next = request
        let original = task.originalRequest
        // Auf demselben Server geht es angemeldet weiter (Bitbucket leitet Diffs so um), sonst nie.
        let isSameServer = request.url?.host == original?.url?.host && request.url?.scheme == "https"
        next.setValue(isSameServer ? original?.value(forHTTPHeaderField: "Authorization") : nil, forHTTPHeaderField: "Authorization")
        return next
    }
}

/// Verständliche Fehlermeldungen für API-Antworten.
struct ForgeError: LocalizedError {
    let status: Int
    let serverMessage: String?
    let kind: ForgeKind
    let isAuthenticated: Bool

    init(status: Int, body: Data, kind: ForgeKind, isAuthenticated: Bool) {
        self.status = status
        self.kind = kind
        self.isAuthenticated = isAuthenticated
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        serverMessage = (json?["message"] as? String) ?? (json?["error"] as? String)
            ?? ((json?["error"] as? [String: Any])?["message"] as? String)
    }

    var errorDescription: String? {
        switch status {
        case 401:
            return isAuthenticated
                ? String(localized: "Die Anmeldung bei \(kind.label) ist abgelaufen oder ungültig. Bitte unter Einstellungen → Konten neu verbinden.")
                : String(localized: "Dafür musst du bei \(kind.label) angemeldet sein (Einstellungen → Konten).")
        case 403:
            return String(localized: "Keine Berechtigung für diese Aktion.") + (serverMessage.map { " (\($0))" } ?? "")
        case 404:
            return isAuthenticated
                ? String(localized: "Nicht gefunden. Hat dein Zugang die nötigen Rechte (z. B. Scope „repo“ bzw. „api“)?")
                : String(localized: "Nicht gefunden. Für private Repositories wird ein Zugang benötigt (Einstellungen → Konten).")
        case 405, 409, 422:
            return String(localized: "Das ging nicht: ") + (serverMessage ?? String(localized: "Der Server hat die Aktion abgelehnt."))
        case 0:
            return String(localized: "Keine Verbindung zum Server.")
        default:
            return String(localized: "Fehler \(status)") + (serverMessage.map { ": \($0)" } ?? "")
        }
    }
}
