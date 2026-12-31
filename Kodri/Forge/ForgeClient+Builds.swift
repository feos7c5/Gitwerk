import Foundation

/// Datei, die ein Build erzeugt hat oder die an einem Release hängt.
struct BuildFile: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        /// Pfad in der Schnittstelle des Servers.
        case api(String)
        case link(URL)
    }

    let id: String
    let name: String
    let size: Int?
    let date: Date?
    /// Release oder Branch, zu dem die Datei gehört.
    let origin: String
    let isRelease: Bool
    let source: Source
}

/// Builds starten und ihre Dateien laden.
extension ForgeClient {
    private var base: String { repo.kind == .gitlab ? gitlabProject : "repos/\(repo.fullName)" }

    /// Workflows mit Startknopf. GitLab und Bitbucket haben genau eine Pipeline, dort ist die Liste leer.
    func startableWorkflows() async throws -> [WorkflowFile] {
        guard !repo.kind.hasSinglePipeline else { return [] }
        let folders = repo.kind == .github ? [".github/workflows"] : [".forgejo/workflows", ".gitea/workflows", ".github/workflows"]
        for folder in folders {
            guard let files = try? await list("\(base)/contents/\(folder)") else { continue }
            var result: [WorkflowFile] = []
            for file in files where file.string("name").hasSuffix(".yml") || file.string("name").hasSuffix(".yaml") {
                let name = file.string("name")
                let content = try await object("\(base)/contents/\(folder)/\(name)")
                guard let data = Data(base64Encoded: content.string("content"), options: .ignoreUnknownCharacters) else { continue }
                if let workflow = WorkflowFile(fileName: name, yaml: String(decoding: data, as: UTF8.self)) { result.append(workflow) }
            }
            return result.sorted { $0.name < $1.name }
        }
        return []
    }

    func branchNames() async throws -> [String] {
        if repo.kind == .bitbucket { return try await bitbucketList("\(bitbucketRepo)/refs/branches?pagelen=100").map { $0.string("name") } }
        let path = repo.kind == .gitlab ? "\(base)/repository/branches?per_page=100" : "\(base)/branches?per_page=100&limit=50"
        return try await list(path).map { $0.string("name") }
    }

    func startBuild(_ workflow: WorkflowFile?, branch: String, inputs: [String: String]) async throws {
        if repo.kind == .bitbucket {
            try await bitbucketStart(["type": "pipeline_ref_target", "ref_type": "branch", "ref_name": branch])
        } else if repo.kind == .gitlab {
            try await send("\(base)/pipeline", method: "POST", json: ["ref": branch])
        } else if let workflow {
            var json: [String: Any] = ["ref": branch]
            if !inputs.isEmpty { json["inputs"] = inputs }
            try await send("\(base)/actions/workflows/\(workflow.fileName)/dispatches", method: "POST", json: json)
        }
    }

    // MARK: Dateien

    /// Neueste Dateien zuerst: Releases, danach Ergebnisse einzelner Builds.
    func buildFiles() async throws -> [BuildFile] {
        if repo.kind == .bitbucket { return try await bitbucketFiles() }
        var files: [BuildFile] = []
        for release in try await list("\(base)/releases?per_page=5&limit=5") {
            let title = release.optionalString("name").flatMap { $0.isEmpty ? nil : $0 } ?? release.string("tag_name")
            let assets = repo.kind == .gitlab ? release.object("assets").array("links") : release.array("assets")
            for asset in assets {
                let source: BuildFile.Source
                if repo.kind == .github {
                    source = .api("\(base)/releases/assets/\(asset.int("id"))")
                } else {
                    guard let url = asset.url(repo.kind == .gitlab ? "url" : "browser_download_url") else { continue }
                    source = .link(url)
                }
                let size = asset.int("size")
                files.append(BuildFile(id: "release-\(asset.int("id"))", name: asset.string("name"), size: size > 0 ? size : nil,
                                       date: asset.date("updated_at") ?? asset.date("created_at") ?? release.date("created_at"),
                                       origin: title, isRelease: true, source: source))
            }
        }
        // Nicht jeder Server bietet Build-Ergebnisse an.
        if repo.kind == .gitlab {
            for job in (try? await list("\(base)/jobs?per_page=20&scope[]=success")) ?? [] {
                let file = job.object("artifacts_file")
                guard !file.string("filename").isEmpty else { continue }
                files.append(BuildFile(id: "job-\(job.int("id"))", name: "\(job.string("name")).zip", size: file.int("size"), date: job.date("finished_at"),
                                       origin: job.string("ref"), isRelease: false, source: .api("\(base)/jobs/\(job.int("id"))/artifacts")))
            }
        } else {
            for artifact in (try? await object("\(base)/actions/artifacts?per_page=20&limit=20"))?.array("artifacts") ?? [] where !artifact.bool("expired") {
                files.append(BuildFile(id: "artifact-\(artifact.int("id"))", name: "\(artifact.string("name")).zip", size: artifact.int("size_in_bytes"),
                                       date: artifact.date("created_at"), origin: artifact.object("workflow_run").string("head_branch"), isRelease: false,
                                       source: .api("\(base)/actions/artifacts/\(artifact.int("id"))/zip")))
            }
        }
        return files
    }

    /// Lädt die Datei in einen Zwischenordner und meldet den Fortschritt (0…1).
    func download(_ file: BuildFile, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var request: URLRequest
        switch file.source {
        case .api(let path):
            request = try self.request(path, accept: file.isRelease ? "application/octet-stream" : "*/*")
        case .link(let url):
            request = URLRequest(url: url)
            // Das Token geht nur an den eigenen Server.
            if url.host == repo.host, let token { request.setValue((repo.kind == .gitea ? "token " : "Bearer ") + token, forHTTPHeaderField: "Authorization") }
        }
        request.timeoutInterval = 120
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (location, response) = try await URLSession.shared.download(for: request, delegate: DownloadDelegate(progress))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw ForgeError(status: code, body: (try? Data(contentsOf: location)) ?? Data(), kind: repo.kind, isAuthenticated: isAuthenticated)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.name.replacingOccurrences(of: "/", with: "-"))
        try FileManager.default.moveItem(at: location, to: target)
        return target
    }
}

/// Fortschritt eines Downloads; Weiterleitungen behandelt `RedirectGuard`.
private final class DownloadDelegate: RedirectGuard, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    @objc(URLSession:didCreateTask:)
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [progress] value, _ in progress(value.fractionCompleted) }
    }
}
