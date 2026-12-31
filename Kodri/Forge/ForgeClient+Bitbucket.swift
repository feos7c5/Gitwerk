import Foundation

/// Anfragen an Bitbucket Cloud.
extension ForgeClient {
    var bitbucketRepo: String { "repositories/\(repo.fullName)" }
    var bitbucketPull: String { "\(bitbucketRepo)/pullrequests" }

    /// Folgt den Seiten, bis alles da ist, höchstens zehn.
    func bitbucketList(_ path: String) async throws -> [JSONObject] {
        var result: [JSONObject] = []
        var next: String? = path
        for _ in 0..<10 {
            guard let current = next else { break }
            let page = try await object(current)
            result += page.array("values")
            let base = repo.apiBase.absoluteString + "/"
            next = page.optionalString("next").flatMap { $0.hasPrefix(base) ? String($0.dropFirst(base.count)) : nil }
        }
        return result
    }

    func bitbucketPulls(state: ForgeStateFilter) async throws -> [ForgePullRequest] {
        let closed = "state=MERGED&state=DECLINED&state=SUPERSEDED"
        let filter = switch state {
        case .open: "state=OPEN"
        case .closed: closed
        case .all: "state=OPEN&\(closed)"
        }
        let path = "\(bitbucketPull)?\(filter)&pagelen=50&sort=-updated_on"
        // Geschlossene können Tausende sein: dort genügt die erste Seite.
        let entries = state == .open ? try await bitbucketList(path) : try await object(path).array("values")
        return entries.map(Bitbucket.pull)
    }

    // MARK: Personen

    func bitbucketMembers() async throws -> [JSONObject] {
        try await bitbucketList("workspaces/\(repo.owner)/members?pagelen=100").map { $0.object("user") }
    }

    func bitbucketSetReviewers(_ names: [String], pull: ForgePullRequest) async throws {
        let current = try await object("\(bitbucketPull)/\(pull.number)")
        let known = current.array("reviewers") + (try await bitbucketMembers())
        let people = try names.map { name -> [String: Any] in
            guard let user = known.first(where: { Bitbucket.name($0) == name }) else { throw GitError(String(localized: "„\(name)“ wurde nicht gefunden.")) }
            return ["uuid": user.string("uuid")]
        }
        try await send("\(bitbucketPull)/\(pull.number)", method: "PUT", json: ["title": current.string("title"), "reviewers": people])
    }

    // MARK: Builds

    func bitbucketHead(of branch: String) async throws -> String {
        let name = branch.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_./"))) ?? branch
        return try await object("\(bitbucketRepo)/refs/branches/\(name)").object("target").string("hash")
    }

    /// Schritte der neuesten Pipeline und Meldungen anderer Dienste.
    func bitbucketStatus(sha: String) async throws -> ForgeCIStatus {
        var checks: [ForgeCheck] = []
        // Ohne Pipelines antwortet Bitbucket mit einem Fehler – das ist kein Problem.
        let runs = try? await object("\(bitbucketRepo)/pipelines?target.commit.hash=\(sha)&sort=-created_on&pagelen=1").array("values")
        if let pipeline = runs?.first {
            let steps = try await bitbucketList("\(bitbucketRepo)/pipelines/\(escaped(pipeline.string("uuid")))/steps?pagelen=100")
            checks = steps.map { Bitbucket.step($0, pipeline: pipeline, repository: repo.fullName) }
        }
        let hasSteps = !checks.isEmpty
        checks += try await bitbucketList("\(bitbucketRepo)/commit/\(sha)/statuses?pagelen=100").map(Bitbucket.commitStatus)
            .filter { !hasSteps || !($0.url?.path.contains("/pipelines/results/") ?? false) }
        return ForgeCIStatus(sha: sha, checks: checks)
    }

    func bitbucketStart(_ target: [String: Any]) async throws {
        try await send("\(bitbucketRepo)/pipelines", method: "POST", json: ["target": target])
    }

    func bitbucketLog(_ job: String) async throws -> String {
        let (pipeline, step) = try parts(of: job)
        let data = try await send("\(bitbucketRepo)/pipelines/\(pipeline)/steps/\(step)/log", accept: "*/*")
        return String(decoding: data, as: UTF8.self)
    }

    /// Einzelne Schritte lassen sich nicht wiederholen: Die Pipeline startet neu, auf demselben Commit.
    func bitbucketRerun(_ job: String) async throws {
        let (pipeline, _) = try parts(of: job)
        let target = try await object("\(bitbucketRepo)/pipelines/\(pipeline)").object("target")
        let commit: [String: Any] = ["type": "commit", "hash": target.object("commit").string("hash")]
        if let branch = target.optionalString("ref_name") {
            try await bitbucketStart(["type": "pipeline_ref_target", "ref_type": target.optionalString("ref_type") ?? "branch",
                                      "ref_name": branch, "commit": commit])
        } else {
            try await bitbucketStart(["type": "pipeline_commit_target", "commit": commit])
        }
    }

    func bitbucketFiles() async throws -> [BuildFile] {
        try await bitbucketList("\(bitbucketRepo)/downloads?pagelen=50").map { json in
            let name = json.string("name")
            return BuildFile(id: "download-\(name)", name: name, size: json.int("size"), date: json.date("created_on"), origin: "Downloads",
                             isRelease: true, source: .api("\(bitbucketRepo)/downloads/\(escaped(name))"))
        }
    }

    // MARK: Dateien

    /// Schreibt eine Datei als Commit. Bitbucket nimmt sie als Formularfeld, dessen Name der Pfad ist.
    func bitbucketCommit(path: String, text: String, message: String, branch: String) async throws {
        var request = try self.request("\(bitbucketRepo)/src", method: "POST")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let fields = [("/" + path, text), ("message", message), ("branch", branch)]
        request.httpBody = Data(fields.map { "\(escaped($0))=\(escaped($1))" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: RedirectGuard.shared)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw ForgeError(status: code, body: data, kind: repo.kind, isAuthenticated: isAuthenticated)
        }
    }

    private func parts(of job: String) throws -> (pipeline: String, step: String) {
        let parts = job.split(separator: "|").map { escaped(String($0)) }
        guard parts.count == 2 else { throw GitError(String(localized: "Dieser Build wurde nicht gefunden.")) }
        return (parts[0], parts[1])
    }

    private func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? text
    }
}
