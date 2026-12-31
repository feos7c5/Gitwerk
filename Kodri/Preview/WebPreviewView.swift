import SwiftUI
import WebKit

/// Live-Vorschau einer Website oder Markdown-Datei aus dem Repository.
/// Speichern im Editor lädt die Vorschau automatisch neu.
struct WebPreviewView: View {
    let model: RepositoryModel
    let path: String

    @State private var server: WebPreviewServer?
    @State private var address: URL?
    @State private var error: String?
    @State private var reloadToken = 0
    @State private var width: PreviewWidth = .fit

    enum PreviewWidth: String, CaseIterable, Identifiable {
        case fit, phone, tablet
        var id: String { rawValue }
        var label: String {
            switch self {
            case .fit: String(localized: "Passend")
            case .phone: String(localized: "Handy")
            case .tablet: "Tablet"
            }
        }
        var value: CGFloat? {
            switch self {
            case .fit: nil
            case .phone: 390
            case .tablet: 820
            }
        }
    }

    var body: some View {
        Group {
            if let address {
                WebView(url: address, reloadToken: reloadToken)
                    .frame(maxWidth: width.value ?? .infinity)
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground))
            } else if let error {
                ContentUnavailableView("Vorschau nicht möglich", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                ProgressView("Starte Vorschau …")
            }
        }
        .navigationTitle(path.isEmpty ? "Website" : (path as NSString).lastPathComponent)
        .navigationSubtitle("Live-Vorschau")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Breite", selection: $width) {
                        ForEach(PreviewWidth.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label("Breite", systemImage: "rectangle.portrait.and.arrow.right")
                }
                Button {
                    reloadToken += 1
                } label: {
                    Label("Neu laden", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .task {
            let server = WebPreviewServer(root: model.url)
            self.server = server
            do {
                let base = try await server.start()
                let encoded = path.split(separator: "/").map {
                    String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
                }.joined(separator: "/")
                address = URL(string: encoded, relativeTo: base)?.absoluteURL ?? base
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onDisappear {
            server?.stop()
        }
    }
}

private struct WebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastToken = 0

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Externe Links in Safari öffnen
            if let target = navigationAction.request.url, target.host != "127.0.0.1",
               navigationAction.navigationType == .linkActivated {
                _ = await UIApplication.shared.open(target)
                return .cancel
            }
            return .allow
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.isInspectable = true
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.lastToken != reloadToken {
            context.coordinator.lastToken = reloadToken
            view.reload()
        }
    }
}
