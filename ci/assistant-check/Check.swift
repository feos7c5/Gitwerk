// Loads each completion engine from assistant.pack in a real WKWebView and asks one question.
import AppKit
import WebKit

@main
@MainActor
final class Check: NSObject, WKScriptMessageHandler {
    struct Question { var engine, path, files, text, expected: String }
    static let questions = [
        Question(engine: "general", path: "b.swift", files: #"{"a.swift":"class Store { func load() {} }"}"#, text: "let s = Store()\ns.", expected: "load"),
        Question(engine: "typescript", path: "a.ts", files: "{}", text: "document.query", expected: "querySelector"),
        Question(engine: "python", path: "a.py", files: "{}", text: "import os\nos.path.jo", expected: "join"),
        Question(engine: "csharp", path: "P.cs", files: "{}", text: "Console.Wri", expected: "WriteLine"),
    ]
    var ready: CheckedContinuation<String, Never>?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            var failures = 0
            guard let pack = AssistantPack(url: URL(fileURLWithPath: CommandLine.arguments[1])) else { print("no pack"); exit(1) }
            for question in questions where await !Check().run(question, pack) { failures += 1 }
            exit(failures == 0 ? 0 : 1)
        }
        app.run()
    }

    func run(_ question: Question, _ pack: AssistantPack) async -> Bool {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(pack, forURLScheme: AssistantPack.scheme)
        configuration.userContentController.add(self, name: "assistant")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [], backing: .buffered, defer: false)
        window.contentView = webView
        window.orderFrontRegardless()
        let begin = Date()
        let state = await withCheckedContinuation { continuation in
            ready = continuation
            webView.load(URLRequest(url: URL(string: "\(AssistantPack.scheme)://app/\(question.engine)/index.html")!))
            Task { try? await Task.sleep(for: .seconds(40)); finish("timeout") }
        }
        guard state == "ready" else { print("- \(question.engine): FAILED \(state)"); return false }
        let answer: String = await withCheckedContinuation { continuation in
            var isDone = false
            let done = { (text: String) in if !isDone { isDone = true; continuation.resume(returning: text) } }
            webView.callAsyncJavaScript("await assistant.setFiles(files); return await assistant.complete(path, text, text.length, false)",
                                        arguments: ["files": question.files, "path": question.path, "text": question.text], in: nil, in: .page) { result in
                switch result {
                case .success(let value): done(value as? String ?? "no text")
                case .failure(let error): done("error \(error)")
                }
            }
            Task { try? await Task.sleep(for: .seconds(60)); done("timeout") }
        }
        let isRight = answer.contains("\"\(question.expected)\"")
        print("- \(question.engine): \(isRight ? "ok" : "FAILED \(answer.prefix(300))"), \(String(format: "%.1f", Date().timeIntervalSince(begin))) s")
        return isRight
    }

    func finish(_ text: String) { ready?.resume(returning: text); ready = nil }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any]
        finish(body?["type"] as? String == "ready" ? "ready" : "\(body ?? [:])")
    }
}
