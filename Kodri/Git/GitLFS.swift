import CryptoKit
import Foundation
import libgit2

/// Git LFS: Pointer-Dateien, lokaler Objektspeicher, Batch-API und libgit2-Filter ("filter=lfs").
enum GitLFS {
    struct Pointer: Hashable, Sendable {
        let oid: String
        let size: Int

        var text: String {
            "version https://git-lfs.github.com/spec/v1\noid sha256:\(oid)\nsize \(size)\n"
        }

        static func parse(_ data: Data) -> Pointer? {
            guard data.count < 1024, let text = String(data: data, encoding: .utf8),
                  text.hasPrefix("version https://git-lfs.github.com/spec/") else { return nil }
            var oid: String?
            var size: Int?
            for line in text.split(separator: "\n") {
                if line.hasPrefix("oid sha256:") { oid = String(line.dropFirst("oid sha256:".count)) }
                if line.hasPrefix("size ") { size = Int(line.dropFirst(5)) }
            }
            guard let oid, oid.count == 64, let size else { return nil }
            return Pointer(oid: oid, size: size)
        }
    }

    static func objectURL(gitDirectory: URL, oid: String) -> URL {
        let first = String(oid.prefix(2))
        let second = String(oid.dropFirst(2).prefix(2))
        return gitDirectory.appendingPathComponent("lfs/objects/\(first)/\(second)/\(oid)")
    }

    static func store(_ data: Data, gitDirectory: URL) throws -> Pointer {
        let oid = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let url = objectURL(gitDirectory: gitDirectory, oid: oid)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        return Pointer(oid: oid, size: data.count)
    }

    static func allLocalObjects(gitDirectory: URL) -> [Pointer] {
        let root = gitDirectory.appendingPathComponent("lfs/objects")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return [] }
        var result: [Pointer] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name.count == 64,
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            result.append(Pointer(oid: name, size: size))
        }
        return result
    }

    /// Leitet die LFS-URL aus der Remote-URL ab (HTTPS oder SSH → HTTPS).
    static func endpoint(forRemote remote: String, configured: String?) -> URL? {
        if let configured, let url = URL(string: configured) { return url }
        var base = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ssh = SSHURL(base) {
            let sshPath: String = ssh.path.hasPrefix("/") ? String(ssh.path.dropFirst()) : ssh.path
            base = "https://" + ssh.host + "/" + sshPath
        }
        guard var components = URLComponents(string: base), components.scheme?.hasPrefix("http") == true else { return nil }
        components.user = nil
        components.password = nil
        if !components.path.hasSuffix(".git") { components.path += ".git" }
        components.path += "/info/lfs"
        return components.url
    }

    struct BatchAction: Decodable {
        let href: String
        let header: [String: String]?
    }

    struct BatchObject: Decodable {
        let oid: String
        let size: Int
        let actions: [String: BatchAction]?
        let error: BatchError?
    }

    struct BatchError: Decodable {
        let code: Int
        let message: String
    }

    struct BatchResponse: Decodable {
        let objects: [BatchObject]
    }

    static func batch(endpoint: URL, operation: String, objects: [Pointer]) throws -> [BatchObject] {
        var request = URLRequest(url: endpoint.appendingPathComponent("objects/batch"))
        request.httpMethod = "POST"
        request.setValue("application/vnd.git-lfs+json", forHTTPHeaderField: "Accept")
        request.setValue("application/vnd.git-lfs+json", forHTTPHeaderField: "Content-Type")
        authorize(&request, endpoint: endpoint)
        let body: [String: Any] = [
            "operation": operation,
            "transfers": ["basic"],
            "objects": objects.map { object -> [String: Any] in ["oid": object.oid, "size": object.size] },
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, status) = try HTTP.send(request)
        guard (200..<300).contains(status) else {
            if status == 401 || status == 403 {
                throw GitError(.authentication, String(localized: "LFS: Zugriff verweigert. Bitte Zugang für \(endpoint.host ?? String(localized: "den Server")) prüfen."))
            }
            throw GitError(String(localized: "LFS-Server antwortete mit Status \(status)."))
        }
        return try JSONDecoder().decode(BatchResponse.self, from: data).objects
    }

    static func authorize(_ request: inout URLRequest, endpoint: URL) {
        guard let credential = CredentialStore.credential(forRemoteURL: endpoint.absoluteString) else { return }
        let token = Data("\(credential.username):\(credential.secret)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
    }

    static func download(_ pointer: Pointer, endpoint: URL, gitDirectory: URL) throws -> Data {
        guard let object = try batch(endpoint: endpoint, operation: "download", objects: [pointer]).first else {
            throw GitError(String(localized: "LFS: Objekt nicht gefunden."))
        }
        if let error = object.error { throw GitError("LFS: \(error.message)") }
        guard let request = request(object.actions?["download"], endpoint: endpoint) else {
            throw GitError(String(localized: "LFS: Kein Download-Link erhalten."))
        }
        let (data, status) = try HTTP.send(request)
        guard (200..<300).contains(status) else { throw GitError(String(localized: "LFS-Download fehlgeschlagen (\(status)).")) }
        let stored = try store(data, gitDirectory: gitDirectory)
        guard stored.oid == pointer.oid else { throw GitError(String(localized: "LFS: Prüfsumme stimmt nicht.")) }
        return data
    }

    /// Lädt alle lokalen LFS-Objekte hoch, die dieser Server noch nicht hat.
    static func uploadPending(gitDirectory: URL, remoteURL: String, configuredEndpoint: String?) throws {
        let objects = allLocalObjects(gitDirectory: gitDirectory)
        guard !objects.isEmpty, let endpoint = endpoint(forRemote: remoteURL, configured: configuredEndpoint) else { return }

        let uploadedFile = gitDirectory.appendingPathComponent("lfs/kodri-uploaded")
        var uploaded = Set(((try? String(contentsOf: uploadedFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        func key(_ oid: String) -> String { "\(oid) \(endpoint.absoluteString)" }
        let pending = objects.filter { !uploaded.contains(key($0.oid)) }

        for start in stride(from: 0, to: pending.count, by: 100) {
            for object in try batch(endpoint: endpoint, operation: "upload", objects: Array(pending[start..<min(start + 100, pending.count)])) {
                try upload(object, endpoint: endpoint, gitDirectory: gitDirectory)
                uploaded.insert(key(object.oid))
            }
            try uploaded.sorted().joined(separator: "\n").write(to: uploadedFile, atomically: true, encoding: .utf8)
        }
    }

    private static func upload(_ object: BatchObject, endpoint: URL, gitDirectory: URL) throws {
        if let error = object.error { throw GitError("LFS-Upload: \(error.message)") }
        if var request = request(object.actions?["upload"], endpoint: endpoint) {
            request.httpMethod = "PUT"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Data(contentsOf: objectURL(gitDirectory: gitDirectory, oid: object.oid), options: .mappedIfSafe)
            let (_, status) = try HTTP.send(request)
            guard (200..<300).contains(status) else { throw GitError(String(localized: "LFS-Upload fehlgeschlagen (\(status)).")) }
        }
        if var request = request(object.actions?["verify"], endpoint: endpoint) {
            request.httpMethod = "POST"
            request.setValue("application/vnd.git-lfs+json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["oid": object.oid, "size": object.size] as [String: Any])
            _ = try HTTP.send(request)
        }
    }

    /// Anfrage für einen Schritt, den der Server vorgibt. Das eigene Token geht nur an den LFS-Server selbst.
    private static func request(_ action: BatchAction?, endpoint: URL) -> URLRequest? {
        guard let action, let url = URL(string: action.href) else { return nil }
        var request = URLRequest(url: url)
        action.header?.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        if action.header?["Authorization"] == nil, url.host == endpoint.host { authorize(&request, endpoint: endpoint) }
        return request
    }

    static func trackedPatterns(workingDirectory: URL) -> [String] {
        let url = workingDirectory.appendingPathComponent(".gitattributes")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: " ")
            guard parts.count > 1, parts.dropFirst().contains("filter=lfs") else { return nil }
            return String(parts[0])
        }
    }

    static func track(pattern: String, workingDirectory: URL) throws {
        let url = workingDirectory.appendingPathComponent(".gitattributes")
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        guard !trackedPatterns(workingDirectory: workingDirectory).contains(pattern) else { return }
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += "\(pattern) filter=lfs diff=lfs merge=lfs -text\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func untrack(pattern: String, workingDirectory: URL) throws {
        let url = workingDirectory.appendingPathComponent(".gitattributes")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let parts = line.split(separator: " ")
            return !(parts.first.map { String($0) } == pattern && parts.contains("filter=lfs"))
        }
        try kept.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func registerFilter() {
        let filter = UnsafeMutablePointer<git_filter>.allocate(capacity: 1)
        filter.initialize(to: git_filter())
        _ = git_filter_init(filter, UInt32(GIT_FILTER_VERSION))
        filter.pointee.attributes = UnsafePointer(strdup("filter=lfs"))
        filter.pointee.apply = lfsApplyCallback
        _ = git_filter_register("lfs", filter, Int32(GIT_FILTER_DRIVER_PRIORITY))
    }

    /// Daten für den Filter: .git-Verzeichnis, Remote-URL und optional konfigurierte LFS-URL.
    fileprivate static func context(for repo: OpaquePointer) -> (gitDirectory: URL, remote: String?, configured: String?) {
        let gitDirectory = URL(fileURLWithPath: String(cString: git_repository_path(repo)), isDirectory: true)
        var names = git_strarray()
        let remotes = git_remote_list(&names, repo) == 0 ? consumeGitStrArray(&names) : []
        var remoteURL: String?
        var remote: OpaquePointer?
        if let name = remotes.first(where: { $0 == "origin" }) ?? remotes.first, git_remote_lookup(&remote, repo, name) == 0 {
            remoteURL = git_remote_url(remote).map { String(cString: $0) }
            git_remote_free(remote)
        }
        var configured: String?
        var config: OpaquePointer?
        if git_repository_config_snapshot(&config, repo) == 0, let config {
            var value: UnsafePointer<CChar>?
            if git_config_get_string(&value, config, "lfs.url") == 0, let value {
                configured = String(cString: value)
            }
            git_config_free(config)
        }
        return (gitDirectory, remoteURL, configured)
    }
}

private let lfsApplyCallback: git_filter_apply_fn = { _, _, to, from, source in
    guard let to, let from, let source, let repo = git_filter_source_repo(source) else {
        return GIT_PASSTHROUGH.rawValue
    }
    let input: Data
    if let pointer = from.pointee.ptr, from.pointee.size > 0 {
        input = Data(bytes: pointer, count: from.pointee.size)
    } else {
        input = Data()
    }
    let context = GitLFS.context(for: repo)

    func output(_ data: Data) -> Int32 {
        data.withUnsafeBytes { buffer in
            git_buf_set(to, buffer.baseAddress, buffer.count)
        }
    }

    if git_filter_source_mode(source) == GIT_FILTER_TO_WORKTREE {
        guard let pointer = GitLFS.Pointer.parse(input) else { return GIT_PASSTHROUGH.rawValue }
        let local = GitLFS.objectURL(gitDirectory: context.gitDirectory, oid: pointer.oid)
        if let data = try? Data(contentsOf: local, options: .mappedIfSafe) {
            return output(data)
        }
        guard let remote = context.remote,
              let endpoint = GitLFS.endpoint(forRemote: remote, configured: context.configured),
              let data = try? GitLFS.download(pointer, endpoint: endpoint, gitDirectory: context.gitDirectory) else {
            return GIT_PASSTHROUGH.rawValue
        }
        return output(data)
    } else {
        if GitLFS.Pointer.parse(input) != nil { return GIT_PASSTHROUGH.rawValue }
        guard let pointer = try? GitLFS.store(input, gitDirectory: context.gitDirectory) else {
            return GIT_PASSTHROUGH.rawValue
        }
        return output(Data(pointer.text.utf8))
    }
}

enum HTTP {
    private final class ResultBox: @unchecked Sendable {
        var result: Result<(Data, Int), Error> = .failure(GitError(String(localized: "Zeitüberschreitung.")))
    }

    static func send(_ request: URLRequest, timeout: TimeInterval = 120) throws -> (Data, Int) {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox()
        var request = request
        request.timeoutInterval = timeout
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.result = .failure(error)
            } else {
                let statusCode: Int = (response as? HTTPURLResponse)?.statusCode ?? 0
                box.result = .success((data ?? Data(), statusCode))
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 5)
        return try box.result.get()
    }
}
