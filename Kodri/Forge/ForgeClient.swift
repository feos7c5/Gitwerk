import Foundation

/// Zugriff auf Pull Requests, Issues und CI von GitHub, GitLab, Bitbucket und Gitea/Forgejo (Codeberg).
struct ForgeClient: Sendable {
    let repo: ForgeRepo
    /// Token einer Anmeldung, die noch kein gespeichertes Konto hat oder zu einem bestimmten gehört.
    private let givenToken: String?

    init(repo: ForgeRepo, token: String? = nil) {
        self.repo = repo
        givenToken = token
    }

    var isAuthenticated: Bool { givenToken != nil || CredentialStore.hasCredential(forHost: repo.host) }

    /// Abseits des Hauptthreads: Ein abgelaufenes Token wird dabei übers Netz erneuert.
    func authorization() async -> String? {
        var token = givenToken
        if token == nil {
            let host = repo.host
            token = await Task.detached { CredentialStore.credential(forRemoteURL: "https://\(host)/")?.secret }.value
        }
        return token.map { (repo.kind == .gitea ? "token " : "Bearer ") + $0 }
    }

    /// Adresse des Projekts in der Schnittstelle des Servers.
    var base: String {
        switch repo.kind {
        case .github, .gitea: "repos/\(repo.fullName)"
        case .gitlab: "projects/" + (repo.fullName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? repo.fullName)
        case .bitbucket: "repositories/\(repo.fullName)"
        }
    }

    func pullRequests(state: ForgeStateFilter) async throws -> [ForgePullRequest] {
        switch repo.kind {
        case .bitbucket:
            return try await bitbucketPulls(state: state)
        case .github:
            return try await list(allPages: state == .open, "\(base)/pulls?state=\(state.rawValue)&per_page=50&sort=updated&direction=desc")
                .map(githubPull)
        case .gitea:
            return try await list(allPages: state == .open, "\(base)/pulls?state=\(state.rawValue)&limit=50&sort=recentupdate")
                .map(giteaPull)
        case .gitlab:
            var result = try await list(allPages: state == .open, "\(base)/merge_requests?state=\(state == .open ? "opened" : state.rawValue)&per_page=50&order_by=updated_at")
                .map(gitlabMR)
            if state == .closed {
                result += try await list("\(base)/merge_requests?state=merged&per_page=50&order_by=updated_at")
                    .map(gitlabMR)
            }
            return result
        }
    }

    func pullRequest(_ number: Int) async throws -> ForgePullRequest {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.pull(try await object("\(bitbucketPull)/\(number)"))
        case .github: return githubPull(try await object("\(base)/pulls/\(number)"))
        case .gitea: return giteaPull(try await object("\(base)/pulls/\(number)"))
        case .gitlab: return gitlabMR(try await object("\(base)/merge_requests/\(number)"))
        }
    }

    func pullRequestDiff(_ number: Int) async throws -> [FileDiff] {
        switch repo.kind {
        case .bitbucket:
            return UnifiedDiffParser.parse(String(decoding: try await send("\(bitbucketPull)/\(number)/diff", accept: "text/plain"), as: UTF8.self))
        case .github:
            let data = try await send("\(base)/pulls/\(number)", accept: "application/vnd.github.v3.diff")
            return UnifiedDiffParser.parse(String(decoding: data, as: UTF8.self))
        case .gitea:
            let data = try await send("\(base)/pulls/\(number).diff", accept: "text/plain")
            return UnifiedDiffParser.parse(String(decoding: data, as: UTF8.self))
        case .gitlab:
            let entries = try await list("\(base)/merge_requests/\(number)/diffs?per_page=100")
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
        if repo.kind == .bitbucket {
            return Bitbucket.conversation(try await bitbucketList("\(bitbucketPull)/\(number)/comments?pagelen=100"))
        }
        return try await comments(at: "merge_requests", number)
    }

    /// Auf GitHub und Gitea ist jeder Pull Request auch ein Issue; `gitlabKind` gilt nur für GitLab.
    private func comments(at gitlabKind: String, _ number: Int) async throws -> [ForgeComment] {
        guard repo.kind == .gitlab else {
            return try await list("\(base)/issues/\(number)/comments?per_page=100").map { comment($0) }
        }
        return try await list("\(base)/\(gitlabKind)/\(number)/notes?sort=asc&per_page=100").filter { !$0.bool("system") }.map(gitlabNote)
    }

    func comment(onPullRequest number: Int, body: String) async throws {
        switch repo.kind {
        case .bitbucket:
            try await send("\(bitbucketPull)/\(number)/comments", method: "POST", json: ["content": ["raw": body]])
        case .github, .gitea:
            try await send("\(base)/issues/\(number)/comments", method: "POST", json: ["body": body])
        case .gitlab:
            try await send("\(base)/merge_requests/\(number)/notes", method: "POST", json: ["body": body])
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
            try await send("\(bitbucketPull)/\(number)/merge", method: "POST", json: ["type": "pullrequest", "merge_strategy": strategy])
        case .github:
            try await send("\(base)/pulls/\(number)/merge", method: "PUT",
                               json: ["merge_method": method.rawValue])
        case .gitea:
            try await send("\(base)/pulls/\(number)/merge", method: "POST",
                               json: ["Do": method.rawValue])
        case .gitlab:
            if method == .rebase {
                try await send("\(base)/merge_requests/\(number)/rebase", method: "PUT", json: [:])
                try await Task.sleep(for: .seconds(2))
            }
            try await send("\(base)/merge_requests/\(number)/merge", method: "PUT",
                               json: ["squash": method == .squash])
        }
    }

    /// Schließt einen Pull Request, ohne ihn zu mergen.
    func close(_ number: Int) async throws {
        switch repo.kind {
        case .bitbucket: try await send("\(bitbucketPull)/\(number)/decline", method: "POST", json: [:])
        case .github, .gitea: try await send("\(base)/pulls/\(number)", method: "PATCH", json: ["state": "closed"])
        case .gitlab: try await send("\(base)/merge_requests/\(number)", method: "PUT", json: ["state_event": "close"])
        }
    }

    func createPullRequest(title: String, body: String, source: String, target: String, draft: Bool) async throws -> ForgePullRequest {
        switch repo.kind {
        case .bitbucket:
            return Bitbucket.pull(try await object(bitbucketPull, method: "POST", json: [
                "title": title, "description": body, "draft": draft,
                "source": ["branch": ["name": source]], "destination": ["branch": ["name": target]],
            ]))
        case .github:
            return githubPull(try await object("\(base)/pulls", method: "POST",
                                                   json: ["title": title, "body": body, "head": source,
                                                          "base": target, "draft": draft]))
        case .gitea:
            let finalTitle = draft && !title.hasPrefix("WIP:") ? "WIP: " + title : title
            return giteaPull(try await object("\(base)/pulls", method: "POST",
                                                  json: ["title": finalTitle, "body": body, "head": source, "base": target]))
        case .gitlab:
            let finalTitle = draft && !title.hasPrefix("Draft:") ? "Draft: " + title : title
            return gitlabMR(try await object("\(base)/merge_requests", method: "POST",
                                                 json: ["title": finalTitle, "description": body,
                                                        "source_branch": source, "target_branch": target]))
        }
    }

    func issues(state: ForgeStateFilter) async throws -> [ForgeIssue] {
        switch repo.kind {
        case .bitbucket:
            return []
        case .github:
            return try await list(allPages: state == .open, "\(base)/issues?state=\(state.rawValue)&per_page=50&sort=updated")
                .filter { $0["pull_request"] == nil }
                .map(githubIssue)
        case .gitea:
            return try await list(allPages: state == .open, "\(base)/issues?state=\(state.rawValue)&type=issues&limit=50")
                .map(githubIssue)
        case .gitlab:
            return try await list(allPages: state == .open, "\(base)/issues?state=\(state == .open ? "opened" : state.rawValue)&per_page=50&order_by=updated_at")
                .map(gitlabIssue)
        }
    }

    func issueComments(_ number: Int) async throws -> [ForgeComment] {
        repo.kind.hasIssues ? try await comments(at: "issues", number) : []
    }

    func comment(onIssue number: Int, body: String) async throws {
        guard repo.kind.hasIssues else { throw Bitbucket.noIssues }
        try await send("\(base)/issues/\(number)/\(repo.kind == .gitlab ? "notes" : "comments")", method: "POST", json: ["body": body])
    }

    func setIssue(_ number: Int, open: Bool) async throws {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github, .gitea:
            try await send("\(base)/issues/\(number)", method: "PATCH",
                               json: ["state": open ? "open" : "closed"])
        case .gitlab:
            try await send("\(base)/issues/\(number)", method: "PUT",
                               json: ["state_event": open ? "reopen" : "close"])
        }
    }

    /// Kommentarzahl offener Issues und Pull Requests. GitHub nennt sie in der PR-Liste nicht.
    func githubCommentCounts() async throws -> [Int: Int] {
        let entries = try await list("\(base)/issues?state=open&per_page=100&sort=updated")
        return Dictionary(entries.map { ($0.int("number"), $0.int("comments")) }, uniquingKeysWith: { first, _ in first })
    }

    func createIssue(title: String, body: String) async throws -> ForgeIssue {
        switch repo.kind {
        case .bitbucket:
            throw Bitbucket.noIssues
        case .github, .gitea:
            return githubIssue(try await object("\(base)/issues", method: "POST",
                                                    json: ["title": title, "body": body]))
        case .gitlab:
            return gitlabIssue(try await object("\(base)/issues", method: "POST",
                                                    json: ["title": title, "description": body]))
        }
    }

    func ciStatus(sha: String) async throws -> ForgeCIStatus {
        switch repo.kind {
        case .bitbucket:
            return try await bitbucketStatus(sha: sha)
        case .github:
            async let runs = object("\(base)/commits/\(sha)/check-runs?per_page=100")
            async let combined = try? object("\(base)/commits/\(sha)/status")
            let checks = try await runs.array("check_runs").map { run in
                ForgeCheck(id: "run-\(run.int("id"))", name: run.string("name"),
                           status: githubCheckStatus(status: run.string("status"), conclusion: run.optionalString("conclusion")),
                           url: run.url("html_url"), startedAt: run.date("started_at"), finishedAt: run.date("completed_at"))
            } + (await combined?.array("statuses") ?? []).map(commitStatusCheck)
            return ForgeCIStatus(sha: sha, checks: checks)
        case .gitea:
            let combined = try await object("\(base)/commits/\(sha)/status")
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
        let pipelines = try await list("\(base)/pipelines?\(query)&per_page=1")
        guard let pipeline = pipelines.first else { return ForgeCIStatus(sha: sha, checks: []) }
        let jobs = try await list("\(base)/pipelines/\(pipeline.int("id"))/jobs?per_page=100")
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
        case .github, .gitea: return try await object("\(base)").string("default_branch")
        case .gitlab: return try await object(base).string("default_branch")
        case .bitbucket: return try await object(base).object("mainbranch").string("name")
        }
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
        if pull.title.hasPrefix("WIP:") || pull.title.hasPrefix("[WIP]") { pull.isDraft = true }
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

    func object(_ path: String, method: String = "GET", json: [String: Any]? = nil) async throws -> JSONObject {
        guard let dictionary = try JSONSerialization.jsonObject(with: await send(path, method: method, json: json)) as? [String: Any] else {
            throw GitError(String(localized: "Unerwartete Antwort vom Server."))
        }
        return JSONObject(dictionary)
    }

    func request(_ path: String, method: String = "GET", json: [String: Any]? = nil, accept: String? = nil) async throws -> URLRequest {
        var base = repo.apiBase.absoluteString
        if path == "graphql", base.hasSuffix("/api/v3") { base = String(base.dropLast(3)) }
        guard let url = URL(string: base.hasSuffix("/") ? base + path : base + "/" + path) else {
            throw GitError(String(localized: "Ungültige Adresse."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Kodri", forHTTPHeaderField: "User-Agent")
        request.setValue(accept ?? (repo.kind == .github ? "application/vnd.github+json" : "application/json"), forHTTPHeaderField: "Accept")
        if repo.kind == .github { request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version") }
        request.setValue(await authorization(), forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    @discardableResult
    func send(_ path: String, method: String = "GET", json: [String: Any]? = nil, accept: String? = nil) async throws -> Data {
        try await send(request(path, method: method, json: json, accept: accept))
    }

    @discardableResult
    func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: RedirectGuard.shared)
        try check(response, body: data)
        return data
    }

    func check(_ response: URLResponse, body: @autoclosure () -> Data) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw ForgeError(status: code, body: body(), kind: repo.kind, isAuthenticated: isAuthenticated)
        }
    }
}

/// Build-Protokolle liegen auf fremden Servern. Bei einer Weiterleitung dorthin darf das Token nicht mitgehen.
class RedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = RedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        var next = request
        let original = task.originalRequest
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
