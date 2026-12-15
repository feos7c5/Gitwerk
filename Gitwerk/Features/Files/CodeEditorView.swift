import SwiftUI
import WebKit

/// Code-Editor für Dateien: CodeMirror 6 in einer Web-Ansicht (läuft komplett offline).
/// Über 140 Sprachen mit Syntaxfarben, Autovervollständigung, Suchen & Ersetzen, Einklappen,
/// Klammer-Ergänzung und eine Tastenzeile mit Tab und Sonderzeichen über der iPhone-Tastatur.
/// Fehlt das Editor-Paket, fällt die Ansicht auf den einfachen Text-Editor zurück.
struct CodeEditor: View {
    @Binding var text: String
    var fileName: String
    var isEditable = true

    @Environment(\.appSettings) private var settings

    var body: some View {
        if CodeEditorView.isAvailable {
            CodeEditorView(text: $text,
                           fileName: settings.syntaxHighlighting ? fileName : "",
                           fontSize: settings.editorFontSize,
                           wrapLines: settings.wrapLines,
                           isEditable: isEditable)
        } else {
            CodeTextView(text: $text, fontSize: settings.editorFontSize, wrapLines: settings.wrapLines,
                         language: settings.syntaxHighlighting ? SyntaxLanguage.detect(fileName: fileName) : nil,
                         isEditable: isEditable)
        }
    }
}

struct CodeEditorView: UIViewRepresentable {
    @Binding var text: String
    var fileName: String
    var fontSize: Double
    var wrapLines: Bool
    var isEditable = true

    @Environment(\.colorScheme) private var colorScheme

    static let resourceURL = Bundle.main.url(forResource: "code-editor", withExtension: "html")
    static var isAvailable: Bool { resourceURL != nil }

    /// Alles, was der Editor außer dem Text wissen muss.
    struct Options: Equatable {
        var fileName: String
        var fontSize: Double
        var wrapLines: Bool
        var isDark: Bool
        var isEditable: Bool
    }

    private var options: Options {
        Options(fileName: fileName, fontSize: fontSize, wrapLines: wrapLines,
                isDark: colorScheme == .dark, isEditable: isEditable)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(WeakScriptHandler(context.coordinator), name: "gitwerk")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        // CodeMirror scrollt selbst; die Web-Ansicht selbst bleibt stehen.
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        webView.isInspectable = true
        #endif
        context.coordinator.webView = webView
        context.coordinator.update(text: text, options: options)
        if let url = Self.resourceURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.update(text: text, options: options)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "gitwerk")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var text: Binding<String>
        weak var webView: WKWebView?
        private var isReady = false
        /// Text, den der Editor gerade zeigt (verhindert Ping-Pong beim Tippen).
        private var editorText: String?
        private var sentOptions: Options?
        private var wantedText = ""
        private var wantedOptions: Options?

        init(text: Binding<String>) { self.text = text }

        func update(text: String, options: Options) {
            wantedText = text
            wantedOptions = options
            guard isReady else { return }
            push()
        }

        private func push() {
            guard let webView, let options = wantedOptions else { return }
            if options != sentOptions {
                let languageChanged = options.fileName != sentOptions?.fileName
                sentOptions = options
                webView.callAsyncJavaScript(
                    "window.gitwerk.setOptions({fontSize, wrap, dark, readOnly})",
                    arguments: ["fontSize": options.fontSize, "wrap": options.wrapLines,
                                "dark": options.isDark, "readOnly": !options.isEditable],
                    in: nil, in: .page, completionHandler: nil)
                if languageChanged {
                    webView.callAsyncJavaScript("await window.gitwerk.setLanguage(name)",
                                                arguments: ["name": options.fileName],
                                                in: nil, in: .page, completionHandler: nil)
                }
            }
            if wantedText != editorText {
                editorText = wantedText
                webView.callAsyncJavaScript("window.gitwerk.setDoc(text)", arguments: ["text": wantedText],
                                            in: nil, in: .page, completionHandler: nil)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                isReady = true
                editorText = nil
                sentOptions = nil
                push()
            case "change":
                guard let newText = body["text"] as? String else { return }
                editorText = newText
                wantedText = newText
                if text.wrappedValue != newText { text.wrappedValue = newText }
            default:
                break
            }
        }
    }
}

/// Die Web-Ansicht hält ihre Nachrichten-Empfänger fest – über diesen Umweg entsteht kein Kreis.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
