import SwiftUI
import WebKit

/// Code-Editor für Dateien: CodeMirror 6 in einer Web-Ansicht (läuft komplett offline).
/// Über 140 Sprachen mit Syntaxfarben, Autovervollständigung, Suchen & Ersetzen, Einklappen,
/// Klammer-Ergänzung und eine Tastenzeile mit Tab und Sonderzeichen über der iPhone-Tastatur.
/// Zeitreise, Blame und Vergleich zeigen ihren Code mit demselben Editor.
/// Fehlt das Editor-Paket, fällt die Ansicht auf den einfachen Text-Editor zurück.
struct CodeEditor: View {
    @Binding var text: String
    var fileName: String
    var isEditable = true
    var annotations = CodeAnnotations()
    var comparison: CodeComparison? = nil
    var proxy: CodeEditorProxy? = nil
    /// Mit Ort kennen die Vorschläge das ganze Projekt.
    var location: CodeLocation? = nil
    var onLineTap: ((Int) -> Void)? = nil

    @Environment(\.appSettings) private var settings

    var body: some View {
        if CodeEditorView.isAvailable {
            CodeEditorView(text: $text,
                           fileName: fileName,
                           showsColors: settings.syntaxColors,
                           fontSize: settings.editorFontSize,
                           wrapLines: settings.wrapLines,
                           isEditable: isEditable,
                           annotations: annotations,
                           comparison: comparison,
                           proxy: proxy,
                           location: location,
                           onLineTap: onLineTap)
        } else {
            CodeTextView(text: $text, fontSize: settings.editorFontSize, wrapLines: settings.wrapLines,
                         language: settings.syntaxColors ? SyntaxLanguage.detect(fileName: fileName) : nil,
                         isEditable: isEditable)
        }
    }
}

/// Markierungen neben und hinter dem Code.
struct CodeAnnotations: Equatable {
    /// Zeilenblock eines Commits für Blame (Zeilen ab 1).
    struct BlameHunk: Equatable {
        var from: Int
        var to: Int
        var label: String
        var color: String
    }

    /// Neue Zeilen (ab 1) – grün hinterlegt.
    var addedLines: [Int] = []
    var blame: [BlameHunk]?
    /// Zur ersten neuen Zeile springen, wenn gerade keine zu sehen ist.
    var revealsChange = false
}

/// Vergleich mit einer älteren Fassung.
struct CodeComparison: Equatable {
    var original: String
    /// Zwei Spalten (alt links, neu rechts) statt Änderungen im Code.
    var isSplit: Bool
}

/// Steuert den Editor von außen, z. B. über Knöpfe in der Navigationsleiste.
@MainActor
final class CodeEditorProxy {
    fileprivate weak var webView: WKWebView?

    func nextChange() { webView?.evaluateJavaScript("window.gitwerk.nextChange()") }
    func previousChange() { webView?.evaluateJavaScript("window.gitwerk.previousChange()") }
}

struct CodeEditorView: UIViewRepresentable {
    @Binding var text: String
    var fileName: String
    /// Nur die Farben: Die Sprache bleibt auch ohne sie geladen, sonst fehlten die Vorschläge.
    var showsColors = true
    var fontSize: Double
    var wrapLines: Bool
    var isEditable = true
    var annotations = CodeAnnotations()
    var comparison: CodeComparison?
    var proxy: CodeEditorProxy?
    var location: CodeLocation?
    var onLineTap: ((Int) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    static let resourceURL = Bundle.main.url(forResource: "code-editor", withExtension: "html")
    static var isAvailable: Bool { resourceURL != nil }

    /// Alles, was der Editor außer dem Text wissen muss.
    struct Options: Equatable {
        var fileName: String
        var showsColors: Bool
        var fontSize: Double
        var wrapLines: Bool
        var isDark: Bool
        var isEditable: Bool
    }

    struct Content: Equatable {
        var text = ""
        var annotations = CodeAnnotations()
        var comparison: CodeComparison?
    }

    private var options: Options {
        Options(fileName: fileName, showsColors: showsColors, fontSize: fontSize, wrapLines: wrapLines,
                isDark: colorScheme == .dark, isEditable: isEditable)
    }

    private var content: Content {
        Content(text: text, annotations: annotations, comparison: comparison)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(WeakScriptHandler(context.coordinator), name: "gitwerk")
        configuration.userContentController.addScriptMessageHandler(
            AssistantRequestHandler(context.coordinator), contentWorld: .page, name: "assistant")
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
        proxy?.webView = webView
        context.coordinator.onLineTap = onLineTap
        context.coordinator.location = location
        context.coordinator.update(content: content, options: options)
        if let url = Self.resourceURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onLineTap = onLineTap
        context.coordinator.update(content: content, options: options)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "gitwerk")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "assistant", contentWorld: .page)
        coordinator.stopAssistant()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var text: Binding<String>
        var onLineTap: ((Int) -> Void)?
        weak var webView: WKWebView?
        private var isReady = false
        /// Was der Editor gerade zeigt (verhindert Ping-Pong beim Tippen).
        private var sentContent: Content?
        private var sentOptions: Options?
        private var wantedContent = Content()
        private var wantedOptions: Options?
        /// Derselbe Text mit einfachen Zeilenenden – so rechnet der Editor intern.
        private var plainText = ""
        private var usesWindowsLineEndings = false
        var location: CodeLocation?
        private var engine: CodeAssistant.Engine?
        private var assistantTask: Task<Void, Never>?

        init(text: Binding<String>) { self.text = text }

        func update(content: Content, options: Options) {
            wantedContent = content
            wantedOptions = options
            guard isReady else { return }
            push()
        }

        private func call(_ script: String, _ arguments: [String: Any]) {
            webView?.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page, completionHandler: nil)
        }

        private func push() {
            guard let options = wantedOptions else { return }
            if options != sentOptions { push(options) }
            guard wantedContent != sentContent else { return }
            if wantedContent.comparison != sentContent?.comparison {
                let comparison = wantedContent.comparison
                var mode = "off"
                if let comparison { mode = comparison.isSplit ? "split" : "unified" }
                call("await window.gitwerk.setComparison(mode, original)",
                     ["mode": mode, "original": (comparison?.original ?? "").withPlainLineEndings])
            }
            if wantedContent.text != sentContent?.text {
                plainText = wantedContent.text.withPlainLineEndings
                usesWindowsLineEndings = wantedContent.text.utf8.count != plainText.utf8.count
            }
            let annotations = wantedContent.annotations
            var hunks: Any = NSNull()
            if let blame = annotations.blame {
                hunks = blame.map { hunk -> [String: Any] in
                    ["from": hunk.from, "to": hunk.to, "label": hunk.label, "color": hunk.color]
                }
            }
            call("window.gitwerk.show({text, added, blameHunks, reveal})",
                 ["text": plainText, "added": annotations.addedLines, "blameHunks": hunks,
                  "reveal": annotations.revealsChange])
            sentContent = wantedContent
            startAssistant()
        }

        // MARK: Vorschläge

        /// Lädt im Hintergrund den Motor für die Sprache; bis dahin genügen Schlüsselwörter und Wörter der Datei.
        private func startAssistant() {
            guard engine == nil, assistantTask == nil, let location, wantedOptions?.isEditable == true else { return }
            let text = plainText
            assistantTask = Task { [weak self] in
                let engine = await CodeAssistant.shared.prepare(location, text: text)
                guard let self, !Task.isCancelled else { return }
                self.engine = engine
                self.call("window.gitwerk.setAssistant(mode)", ["mode": engine?.mode ?? "none"])
                if engine != nil { self.assistantTask = nil }
            }
        }

        func stopAssistant() {
            assistantTask?.cancel()
            assistantTask = nil
        }

        fileprivate func answer(_ request: [String: Any]) async -> String? {
            guard let engine, let location else { return nil }
            if let answer = await CodeAssistant.shared.answer(engine, path: location.path, request: request) { return answer }
            // Motor wurde entladen (Speicher knapp oder andere Sprache geöffnet): neu laden.
            if !CodeAssistant.shared.isLoaded(engine), self.engine != nil {
                self.engine = nil
                call("window.gitwerk.setAssistant(mode)", ["mode": "none"])
                startAssistant()
            }
            return nil
        }

        private func push(_ options: Options) {
            let languageChanged = options.fileName != sentOptions?.fileName
            sentOptions = options
            call("window.gitwerk.setOptions({fontSize, wrap, dark, readOnly, page, colors, accent})",
                 ["fontSize": options.fontSize, "wrap": options.wrapLines, "dark": options.isDark,
                  "readOnly": !options.isEditable, "page": pageColor(isDark: options.isDark),
                  "colors": options.showsColors, "accent": Self.accentColor])
            if languageChanged {
                call("await window.gitwerk.setLanguage(name)", ["name": options.fileName])
            }
        }

        /// Markierung im Vorschlagsfenster: der kräftige Ton, auf dem weiße Schrift in Hell und Dunkel lesbar ist.
        private static var accentColor: String { String(format: "#%06X", AccentTheme.current.hex.light) }

        /// Hintergrund hinter den Zeilennummern: deckend, damit Code beim Scrollen darunter verschwindet.
        private func pageColor(isDark: Bool) -> String {
            let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            UIColor.systemBackground.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil)
            return String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                isReady = true
                sentContent = nil
                sentOptions = nil
                push()
            case "line":
                if let line = body["line"] as? Int { onLineTap?(line) }
            case "change":
                // Der Editor meldet sich auch ohne Änderung, etwa beim Verlassen des Textfelds.
                guard wantedOptions?.isEditable == true, let newText = body["text"] as? String,
                      newText != plainText else { return }
                plainText = newText
                // Windows-Zeilenenden bleiben erhalten – sonst gälte die ganze Datei als geändert.
                let restored = usesWindowsLineEndings
                    ? newText.replacingOccurrences(of: "\n", with: "\r\n") : newText
                wantedContent.text = restored
                sentContent?.text = restored
                text.wrappedValue = restored
            default:
                break
            }
        }
    }
}

extension String {
    /// Alle Zeilenenden als „\\n“ (Windows-Dateien nutzen „\\r\\n“).
    var withPlainLineEndings: String {
        guard utf8.contains(13) else { return self }
        return replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Zeile ohne Windows-Zeilenende – das Zeichen würde in der Anzeige eine zusätzliche Leerzeile erzeugen.
    var withoutCarriageReturn: String {
        utf8.last == 13 ? String(decoding: utf8.dropLast(), as: UTF8.self) : self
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

/// Beantwortet Anfragen des Editors nach Vorschlägen.
private final class AssistantRequestHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var coordinator: CodeEditorView.Coordinator?

    init(_ coordinator: CodeEditorView.Coordinator) { self.coordinator = coordinator }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let request = message.body as? [String: Any], let coordinator else { return (NSNull(), nil) }
        let answer = await coordinator.answer(request)
        return (answer ?? NSNull(), nil)
    }
}
