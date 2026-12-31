import Foundation
import Network

/// Kleiner Webserver nur für dieses Gerät (127.0.0.1). Liefert die Dateien eines Repositories aus,
/// rendert Markdown (inklusive Mermaid-Diagrammen) und lädt die Seite bei Änderungen automatisch neu.
final class WebPreviewServer: @unchecked Sendable {
    let root: URL
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "de.kodri.preview")
    private var cachedVersion: (date: Date, value: Int)?

    init(root: URL) {
        self.root = root.resolvingSymlinksInPath()
    }

    deinit { stop() }

    static func isPreviewable(_ path: String) -> Bool {
        ["html", "htm", "md", "markdown", "svg"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Startet den Server und liefert die Basisadresse.
    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        let resumeFlag = ResumeFlag()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            listener.stateUpdateHandler = { state in
                guard !resumeFlag.resumed else { return }
                switch state {
                case .ready:
                    resumeFlag.resumed = true
                    let port = listener.port?.rawValue ?? 0
                    continuation.resume(returning: URL(string: "http://127.0.0.1:\(port)/")!)
                case .failed(let error):
                    resumeFlag.resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private final class ResumeFlag: @unchecked Sendable {
        var resumed = false
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.respond(to: header, on: connection)
            } else if isComplete || error != nil || buffer.count > 64 * 1024 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to header: String, on connection: NWConnection) {
        let requestLine = header.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
            send(status: "405 Method Not Allowed", type: "text/plain", body: Data("GET only".utf8), on: connection)
            return
        }
        let rawPath = String(parts[1]).components(separatedBy: "?").first ?? "/"
        let path = rawPath.removingPercentEncoding ?? rawPath

        if path == "/__kodri/version" {
            send(status: "200 OK", type: "text/plain", body: Data(String(version()).utf8), on: connection)
            return
        }

        var relative = path
        while relative.hasPrefix("/") { relative.removeFirst() }
        var fileURL = root.appendingPathComponent(relative).standardizedFileURL
        guard isInside(fileURL) || !FileManager.default.fileExists(atPath: fileURL.path) else {
            send(status: "403 Forbidden", type: "text/plain", body: Data(String(localized: "Kein Zugriff").utf8), on: connection)
            return
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            if let index = ["index.html", "index.htm", "README.md", "readme.md"]
                .map({ fileURL.appendingPathComponent($0) })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                fileURL = index
            } else {
                send(status: "200 OK", type: "text/html; charset=utf-8", body: Data(listing(for: fileURL, relative: relative).utf8),
                     on: connection)
                return
            }
        }

        guard isInside(fileURL), let data = try? Data(contentsOf: fileURL) else {
            let title = String(localized: "Nicht gefunden")
            let page = "<!doctype html><meta charset=utf-8><title>\(title)</title><body style=\"font:17px -apple-system;padding:2em\"><h1>\(title)</h1><p>\(MarkdownHTML.escape(relative))</p>\(Self.reloadScript)</body>"
            send(status: "404 Not Found", type: "text/html; charset=utf-8", body: Data(page.utf8), on: connection)
            return
        }

        let ext = fileURL.pathExtension.lowercased()
        if ext == "md" || ext == "markdown" {
            let markdown = String(decoding: data, as: UTF8.self)
            let html = MarkdownHTML.page(title: fileURL.lastPathComponent, markdown: markdown, liveReload: true)
            send(status: "200 OK", type: "text/html; charset=utf-8", body: Data(html.utf8), on: connection)
        } else if ext == "html" || ext == "htm" {
            var html = String(decoding: data, as: UTF8.self)
            if let range = html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
                html.insert(contentsOf: Self.reloadScript, at: range.lowerBound)
            } else {
                html += Self.reloadScript
            }
            send(status: "200 OK", type: "text/html; charset=utf-8", body: Data(html.utf8), on: connection)
        } else {
            send(status: "200 OK", type: Self.mimeType(for: ext), body: data, on: connection)
        }
    }

    /// Fremde Projekte können Verknüpfungen enthalten, die hinausführen. Die Seite darin darf nur das Projekt selbst lesen, ohne `.git`.
    private func isInside(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        guard path != root.path else { return true }
        return path.hasPrefix(root.path + "/")
            && !path.dropFirst(root.path.count).split(separator: "/").contains { $0.lowercased() == ".git" }
    }

    private func send(status: String, type: String, body: Data, on connection: NWConnection) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(type)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Ändert sich, sobald eine Datei im Repository gespeichert wird.
    private func version() -> Int {
        if let cached = cachedVersion, Date().timeIntervalSince(cached.date) < 0.8 { return cached.value }
        var newest = 0.0
        var count = 0
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                if name == "node_modules" || name == "Pods" || name == "build" || name == ".build" {
                    enumerator.skipDescendants()
                    continue
                }
                if let date = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate {
                    newest = max(newest, date.timeIntervalSince1970)
                }
                count += 1
                if count > 5000 { break }
            }
        }
        let value = Int(newest * 1000) &+ count
        cachedVersion = (Date(), value)
        return value
    }

    static let reloadScript = """
    <script>
    (function () {
      let known = null;
      async function check() {
        try {
          const response = await fetch('/__kodri/version', { cache: 'no-store' });
          const value = await response.text();
          if (known !== null && value !== known) { location.reload(); return; }
          known = value;
        } catch (e) {}
        setTimeout(check, 1000);
      }
      check();
    })();
    </script>
    """

    private func listing(for directory: URL, relative: String) -> String {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                                   options: [.skipsHiddenFiles])) ?? []
        let rows = items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { item -> String in
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                let name = item.lastPathComponent + (isDir ? "/" : "")
                let prefix: String = relative.isEmpty ? "" : "/" + relative
                let encodedName: String = item.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                let href: String = prefix + "/" + encodedName
                return "<li><a href=\"\(href)\">\(MarkdownHTML.escape(name))</a></li>"
            }
            .joined()
        return "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><style>\(MarkdownHTML.css)</style><body><article><h1>/\(MarkdownHTML.escape(relative))</h1><ul>\(rows)</ul></article>\(Self.reloadScript)</body>"
    }

    static func mimeType(for ext: String) -> String {
        switch ext {
        case "css": "text/css; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "json", "map": "application/json"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "ico": "image/x-icon"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "ttf": "font/ttf"
        case "txt": "text/plain; charset=utf-8"
        case "xml": "application/xml"
        case "pdf": "application/pdf"
        case "mp4": "video/mp4"
        case "wasm": "application/wasm"
        default: "application/octet-stream"
        }
    }
}
