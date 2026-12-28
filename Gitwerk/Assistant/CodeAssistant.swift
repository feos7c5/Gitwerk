import SwiftUI
import UIKit
import WebKit

/// Datei in einem Projekt – daraus weiß der Assistent, welche anderen Dateien dazugehören.
struct CodeLocation: Equatable {
    var root: URL
    var path: String
}

/// Vorschläge beim Tippen. Jeder Motor läuft in einer eigenen unsichtbaren Web-Ansicht (eigener Prozess):
/// So bleibt der Editor flüssig, und ein Absturz oder Speichermangel dort trifft weder ihn noch die App.
@MainActor
final class CodeAssistant: NSObject {
    static let shared = CodeAssistant()

    enum Engine: String {
        case csharp, typescript, python, general

        init(path: String) {
            switch (path as NSString).pathExtension.lowercased() {
            case "cs", "csx": self = .csharp
            case "ts", "tsx", "js", "jsx", "mts", "cts", "mjs", "cjs": self = .typescript
            case "py", "pyi": self = .python
            default: self = .general
            }
        }

        /// Echte Sprachmotoren antworten allein; der allgemeine ergänzt die Schlüsselwörter des Editors.
        var mode: String { self == .general ? "general" : "full" }
    }

    private static let packURL = Bundle.main.url(forResource: "assistant", withExtension: "pack")
    private lazy var pack: AssistantPack? = Self.packURL.flatMap(AssistantPack.init(url:))
    private var hosts: [Engine: EngineHost] = [:]
    /// Zuletzt benutzte Motoren; höchstens zwei bleiben gleichzeitig geladen.
    private var recent: [Engine] = []
    private var crashes: [Engine: Int] = [:]

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(freeMemory),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    /// Texte und Daten ohne eigene Bezeichner – dort genügen die Wörter der Datei.
    private static let plainFormats: Set<String> = ["", "md", "markdown", "txt", "json", "xml", "yaml", "yml", "csv", "log", "plist", "svg"]

    /// Lädt Motor und Projekt. Liefert den Motor, der danach bereitsteht, oder `nil`.
    func prepare(_ location: CodeLocation, text: String) async -> Engine? {
        guard !Self.plainFormats.contains((location.path as NSString).pathExtension.lowercased()) else { return nil }
        let engine = Engine(path: location.path)
        if await load(engine, location, text: text) { return engine }
        guard engine != .general, !Task.isCancelled else { return nil }
        return await load(.general, location, text: text) ? .general : nil
    }

    private func load(_ engine: Engine, _ location: CodeLocation, text: String) async -> Bool {
        guard let host = host(for: engine), await host.waitUntilReady() else {
            hosts[engine] = nil
            return false
        }
        let files = await Task.detached(priority: .userInitiated) {
            ProjectFiles.json(for: location, engine: engine)
        }.value
        guard !Task.isCancelled else { return false }
        guard await host.call("await window.assistant.setFiles(json); return true", ["json": files]) != nil else { return false }
        // Der erste Aufruf dauert am längsten (Bibliotheken einlesen) – besser jetzt als beim ersten Buchstaben.
        return await host.call("return await window.assistant.complete(path, text, 0, true)",
                               ["path": location.path, "text": text]) != nil
    }

    private func host(for engine: Engine) -> EngineHost? {
        recent.removeAll { $0 == engine }
        recent.insert(engine, at: 0)
        for old in recent.dropFirst(2) { hosts.removeValue(forKey: old)?.close() }
        recent = Array(recent.prefix(2))
        if let host = hosts[engine] { return host }
        guard crashes[engine, default: 0] < 2, let pack else { return nil }
        let host = EngineHost(engine: engine, pack: pack) { [weak self] in
            self?.hosts[engine] = nil
            self?.crashes[engine, default: 0] += 1
        }
        hosts[engine] = host
        return host
    }

    /// Antwort des Motors als JSON (siehe assistant/web/shared.js) oder `nil`.
    func answer(_ engine: Engine, path: String, request: [String: Any]) async -> String? {
        guard let host = hosts[engine] else { return nil }
        switch request["call"] as? String {
        case "complete":
            guard let text = request["text"] as? String, let position = request["position"] as? Int else { return nil }
            return await host.call("return await window.assistant.complete(path, text, position, explicit)",
                                   ["path": path, "text": text, "position": position,
                                    "explicit": request["explicit"] as? Bool ?? false]) as? String
        case "describe":
            return await host.call("return await window.assistant.describe(index)",
                                   ["index": request["index"] as? Int ?? 0]) as? String
        case "change":
            return await host.call("return await window.assistant.change(index)",
                                   ["index": request["index"] as? Int ?? 0]) as? String
        default:
            return nil
        }
    }

    func isLoaded(_ engine: Engine) -> Bool { hosts[engine] != nil }

    @objc private func freeMemory() {
        // Den gerade benutzten Motor behalten; reicht auch das nicht, beendet iOS nur dessen Prozess.
        for engine in recent.dropFirst() { hosts.removeValue(forKey: engine)?.close() }
        recent = Array(recent.prefix(1))
    }
}

/// Eine unsichtbare Web-Ansicht mit einem Motor.
@MainActor
private final class EngineHost: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private enum State { case starting, ready, failed }

    private let webView: WKWebView
    private let onCrash: () -> Void
    private var state = State.starting
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    init(engine: CodeAssistant.Engine, pack: AssistantPack, onCrash: @escaping () -> Void) {
        self.onCrash = onCrash
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(pack, forURLScheme: AssistantPack.scheme)
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakMessageHandler(self), name: "assistant")
        webView.navigationDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.01
        // Nur Web-Ansichten in einem Fenster rechnen mit voller Geschwindigkeit.
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        (windows.first(where: \.isKeyWindow) ?? windows.first)?.insertSubview(webView, at: 0)
        if let url = URL(string: "\(AssistantPack.scheme)://app/\(engine.rawValue)/index.html") {
            webView.load(URLRequest(url: url))
        } else {
            finish(.failed)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            if self?.state == .starting { self?.finish(.failed) }
        }
    }

    func waitUntilReady() async -> Bool {
        switch state {
        case .ready: return true
        case .failed: return false
        case .starting: return await withCheckedContinuation { waiting.append($0) }
        }
    }

    private func finish(_ newState: State) {
        state = newState
        waiting.forEach { $0.resume(returning: newState == .ready) }
        waiting = []
        if newState == .failed { webView.removeFromSuperview() }
    }

    func close() {
        finish(.failed)
        webView.stopLoading()
    }

    /// `nil` bei einem Fehler, sonst das Ergebnis (`NSNull` ohne Rückgabewert).
    func call(_ script: String, _ arguments: [String: Any]) async -> Any? {
        guard state == .ready else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Any?, Never>) in
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure: continuation.resume(returning: nil)
                }
            }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], state == .starting else { return }
        finish(body["type"] as? String == "ready" ? .ready : .failed)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error) {
        finish(.failed)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failed)
        onCrash()
    }
}

/// Die Web-Ansicht hält ihre Empfänger fest – über diesen Umweg entsteht kein Kreis.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
