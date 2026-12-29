import Foundation
import WebKit

/// Liest die Vorschlags-Motoren aus der Datei `assistant.pack` und liefert sie Web-Ansichten unter einer eigenen Adresse.
/// Aufbau: 8 Byte Länge des Verzeichnisses, Verzeichnis als JSON { Pfad: [Beginn, Länge] }, danach die Inhalte.
final class AssistantPack: NSObject, WKURLSchemeHandler {
    static let scheme = "gitwerk-assistant"

    private let data: Data
    private let index: [String: [Int]]
    private let start: Int

    init?(url: URL) {
        // Nur eingeblendet, nicht in den Speicher geladen: Die Datei ist rund 90 MB groß.
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 8 else { return nil }
        let length = data.prefix(8).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length < data.count - 8,
              let index = try? JSONSerialization.jsonObject(with: data.subdata(in: 8..<(8 + length))) as? [String: [Int]]
        else { return nil }
        self.data = data
        self.index = index
        start = 8 + length
    }

    func file(_ path: String) -> Data? {
        guard let entry = index[path], entry.count == 2, start + entry[0] + entry[1] <= data.count else { return nil }
        return data.subdata(in: (start + entry[0])..<(start + entry[0] + entry[1]))
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path.drop { $0 == "/" })
        let content = file(path)
        let headers = ["Content-Type": Self.mimeType(path), "Content-Length": String(content?.count ?? 0),
                       "Cache-Control": "no-store"]
        guard let response = HTTPURLResponse(url: url, statusCode: content == nil ? 404 : 200,
                                             httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(response)
        task.didReceive(content ?? Data())
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private static func mimeType(_ path: String) -> String {
        switch (path as NSString).pathExtension {
        case "html": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        case "wasm": "application/wasm"
        default: "application/octet-stream"
        }
    }
}
