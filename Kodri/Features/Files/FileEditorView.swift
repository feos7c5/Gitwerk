import SwiftUI
import UIKit

struct FileEditorView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel
    let relativePath: String

    private enum FileContent {
        case loading
        case text
        case image(UIImage)
        case binary(Int64)
        case tooLarge(Int64)
    }

    @State private var content: FileContent = .loading
    @State private var text = ""
    @State private var savedText = ""
    @State private var showPreview = false
    @State private var diffToShow: FileDiff?
    @State private var forceOpenLarge = false
    @State private var pushed: RepositoryRoute?
    @State private var diffMode: DiffMode = .readOnly

    private var fileURL: URL { model.url.appendingPathComponent(relativePath) }
    private var fileName: String { (relativePath as NSString).lastPathComponent }
    private var isMarkdown: Bool { ["md", "markdown"].contains((fileName as NSString).pathExtension.lowercased()) }
    private var isDirty: Bool { text != savedText }
    private var status: StatusEntry? { model.statusFor(relativePath: relativePath) }
    private var hasConflictMarkers: Bool { text.contains("\n<<<<<<< ") || text.hasPrefix("<<<<<<< ") }
    private var isTextContent: Bool {
        if case .text = content { return true }
        return false
    }

    var body: some View {
        withNavigation(withToolbar(mainContent))
    }

    private var showsConflictButton: Bool {
        hasConflictMarkers || status?.isConflicted == true
    }

    private var hasDiff: Bool {
        guard let status else { return false }
        return status.workTreeStatus != nil || status.indexStatus != nil
    }

    private func sizeText(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    @ViewBuilder
    private var mainContent: some View {
        switch content {
        case .loading:
            ProgressView()
        case .text:
            textContent
        case .image(let image):
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 800)
                    .padding()
            }
        case .binary(let size):
            binaryContent(size)
        case .tooLarge(let size):
            tooLargeContent(size)
        }
    }

    @ViewBuilder
    private var textContent: some View {
        if showPreview && isMarkdown {
            ScrollView {
                MarkdownPreview(text: text)
                    .padding()
            }
        } else {
            CodeEditor(text: $text, fileName: fileName,
                       location: CodeLocation(root: model.url, path: relativePath))
                .ignoresSafeArea(.container, edges: .bottom)
                .safeAreaInset(edge: .top) {
                    if showsConflictButton {
                        conflictButton
                    }
                }
        }
    }

    private var conflictButton: some View {
        Button {
            if isDirty { save() }
            pushed = .conflict(relativePath)
        } label: {
            Label("Konflikt lösen", systemImage: "arrow.triangle.merge")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Theme.conflicted)
        .padding(.horizontal)
        .padding(.top, 4)
    }

    private func binaryContent(_ size: Int64) -> some View {
        ContentUnavailableView {
            Label("Binärdatei", systemImage: "doc.zipper")
        } description: {
            Text(sizeText(size))
        } actions: {
            ShareLink(item: fileURL) { Label("Teilen", systemImage: "square.and.arrow.up") }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }

    private func tooLargeContent(_ size: Int64) -> some View {
        // Teilen gibt es zusätzlich im „Mehr“-Menü der Symbolleiste.
        ContentUnavailableView {
            Label("Große Datei", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text("\(sizeText(size)) – das Bearbeiten kann langsam sein.")
        } actions: {
            Button("Trotzdem öffnen") { forceOpenLarge = true; load() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle(fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if hasDiff, let status {
                Button {
                    Task { await openDiff(status) }
                } label: {
                    Label("Diff", systemImage: "plusminus")
                }
            }
            if isMarkdown && isTextContent {
                Button {
                    withAnimation { showPreview.toggle() }
                } label: {
                    Label(showPreview ? String(localized: "Bearbeiten") : String(localized: "Vorschau"), systemImage: showPreview ? "pencil" : "eye")
                }
            }
            moreMenu
        }
        if isTextContent && isDirty {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("Sichern", systemImage: "checkmark") { save() }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button { pushed = .fileHistory(relativePath) } label: {
                Label("Verlauf der Datei", systemImage: "clock.arrow.circlepath")
            }
            Button { pushed = .timeTravel(relativePath) } label: {
                Label("Zeitreise", systemImage: "slider.horizontal.below.rectangle")
            }
            Button { pushed = .blame(relativePath) } label: {
                Label("Blame", systemImage: "person.text.rectangle")
            }
            if WebPreviewServer.isPreviewable(relativePath) {
                Button {
                    if isDirty { save() }
                    pushed = .webPreview(relativePath)
                } label: {
                    Label("Live-Vorschau", systemImage: "safari")
                }
            }
            if isTextContent {
                Button {
                    if isDirty { save() }
                    pushed = .sideBySide(relativePath)
                } label: {
                    Label("Vergleichen", systemImage: "rectangle.split.2x1")
                }
                Toggle(isOn: Binding(get: { settings.wrapLines }, set: { settings.wrapLines = $0 })) {
                    Label("Zeilen umbrechen", systemImage: "text.word.spacing")
                }
                Toggle(isOn: Binding(get: { settings.syntaxColors }, set: { settings.syntaxColors = $0 })) {
                    Label("Syntaxfarben", systemImage: "paintpalette")
                }
            }
            if showsConflictButton {
                Button { pushed = .conflict(relativePath) } label: {
                    Label("Konflikt lösen", systemImage: "arrow.triangle.merge")
                }
            }
            Divider()
            ShareLink(item: fileURL) { Label("Teilen", systemImage: "square.and.arrow.up") }
            Button { UIPasteboard.general.string = text } label: {
                Label("Inhalt kopieren", systemImage: "doc.on.doc")
            }
            .disabled(!isTextContent)
        } label: {
            Label("Mehr", systemImage: "ellipsis")
        }
    }

    private func withNavigation(_ content: some View) -> some View {
        content
            .navigationDestination(item: $pushed) { route in
                RepositoryRouteView(model: model, route: route)
            }
            .sheet(item: $diffToShow) { diff in
                NavigationStack {
                    DiffView(diff: diff, title: fileName, model: model, mode: diffMode)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Schließen", role: .close) { diffToShow = nil }
                            }
                        }
                }
            }
            .onAppear(perform: load)
            .onDisappear {
                if isDirty { save() }
            }
    }

    private func load() {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let ext = (fileName as NSString).pathExtension.lowercased()

        if ["png", "jpg", "jpeg", "gif", "heic", "webp", "bmp", "tiff"].contains(ext),
           let image = UIImage(contentsOfFile: fileURL.path) {
            content = .image(image)
            return
        }
        if size > 2_000_000 && !forceOpenLarge {
            content = .tooLarge(size)
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            content = .binary(size)
            return
        }
        if data.prefix(8000).contains(0) {
            content = .binary(size)
            return
        }
        let decoded = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        // Nicht überschreiben, wenn der Nutzer gerade ungespeicherte Änderungen hat.
        if !isDirty || savedText.isEmpty {
            text = decoded
            savedText = decoded
        }
        content = .text
    }

    private func save() {
        do {
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
            savedText = text
            model.filesChanged()
        } catch {
            model.show(error)
        }
    }

    private func openDiff(_ status: StatusEntry) async {
        if isDirty { save() }
        await model.refreshStatus()
        let current = model.statusFor(relativePath: relativePath) ?? status
        let staged = !current.hasUnstagedChanges && !current.isUntracked
        diffMode = staged ? .staged : .unstaged
        diffToShow = await model.diff(for: current, staged: staged)
        if diffToShow == nil {
            model.show(message: String(localized: "Keine Unterschiede."))
        }
    }
}

// MARK: - Code-Editor

/// UITextView-basierter Editor ohne Autokorrektur, mit Syntax-Highlighting und automatischer Einrückung.
struct CodeTextView: UIViewRepresentable {
    @Binding var text: String
    var fontSize: Double
    var wrapLines: Bool
    var language: SyntaxLanguage? = nil
    var isEditable = true

    private var font: UIFont { UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.isEditable = isEditable
        view.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 120, right: 8)
        view.text = text
        context.coordinator.configure(language: language, font: font)
        apply(to: view)
        context.coordinator.highlightNow(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        var needsHighlight = false
        if view.text != text {
            view.text = text
            needsHighlight = true
        }
        if context.coordinator.configure(language: language, font: font) { needsHighlight = true }
        apply(to: view)
        if needsHighlight { context.coordinator.highlightNow(view) }
    }

    private func apply(to view: UITextView) {
        if view.font != font { view.font = font }
        view.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
        view.textContainer.lineBreakMode = wrapLines ? .byWordWrapping : .byClipping
        view.textContainer.widthTracksTextView = wrapLines
        if !wrapLines {
            view.textContainer.size = CGSize(width: 10_000, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        private var highlighter: SyntaxHighlighter?
        private var languageName: String?
        private var font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        private var pending: DispatchWorkItem?

        init(text: Binding<String>) { self.text = text }

        /// Gibt true zurück, wenn sich Sprache oder Schrift geändert haben.
        @discardableResult
        func configure(language: SyntaxLanguage?, font: UIFont) -> Bool {
            var changed = false
            if language?.name != languageName {
                languageName = language?.name
                highlighter = language.map { SyntaxHighlighter(language: $0) }
                changed = true
            }
            if font != self.font {
                self.font = font
                changed = true
            }
            return changed
        }

        func highlightNow(_ textView: UITextView) {
            guard let highlighter, textView.textStorage.length < 300_000 else { return }
            let selection = textView.selectedRange
            highlighter.highlight(textView.textStorage, font: font)
            textView.selectedRange = selection
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.highlightNow(textView)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }

        /// Enter übernimmt die Einrückung der aktuellen Zeile.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            guard replacement == "\n", let current = textView.text as NSString? else { return true }
            let lineRange = current.lineRange(for: NSRange(location: range.location, length: 0))
            let line = current.substring(with: lineRange)
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            guard !indent.isEmpty else { return true }
            textView.replace(textView.selectedTextRange ?? UITextRange(), withText: "\n" + indent)
            textViewDidChange(textView)
            return false
        }
    }
}

// MARK: - Markdown-Vorschau

/// Einfache, schnelle Markdown-Darstellung (Überschriften, Listen, Code-Blöcke, Inline-Formatierung).
struct MarkdownPreview: View {
    let text: String

    private enum Block: Identifiable {
        case heading(Int, String, Int)
        case paragraph(String, Int)
        case bullet(String, Int)
        case code(String, Int)
        case quote(String, Int)
        case rule(Int)

        var id: Int {
            switch self {
            case .heading(_, _, let id), .paragraph(_, let id), .bullet(_, let id),
                 .code(_, let id), .quote(_, let id): id
            case .rule(let id): id
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var inCode = false
        var codeBuffer: [String] = []
        var paragraph: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                result.append(.paragraph(paragraph.joined(separator: " "), result.count))
                paragraph = []
            }
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode {
                    result.append(.code(codeBuffer.joined(separator: "\n"), result.count))
                    codeBuffer = []
                } else {
                    flushParagraph()
                }
                inCode.toggle()
                continue
            }
            if inCode { codeBuffer.append(rawLine); continue }

            if line.isEmpty {
                flushParagraph()
            } else if line.hasPrefix("#") {
                flushParagraph()
                let level = line.prefix { $0 == "#" }.count
                result.append(.heading(min(level, 6), line.dropFirst(level).trimmingCharacters(in: .whitespaces), result.count))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                result.append(.bullet(String(line.dropFirst(2)), result.count))
            } else if line.hasPrefix(">") {
                flushParagraph()
                result.append(.quote(line.dropFirst().trimmingCharacters(in: .whitespaces), result.count))
            } else if line == "---" || line == "***" {
                flushParagraph()
                result.append(.rule(result.count))
            } else {
                paragraph.append(line)
            }
        }
        if inCode { result.append(.code(codeBuffer.joined(separator: "\n"), result.count)) }
        flushParagraph()
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .largeTitle.bold()
        case 2: .title2.bold()
        default: .headline
        }
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let value, _):
            inline(value)
                .font(headingFont(level))
                .padding(.top, level <= 2 ? 8 : 4)
        case .paragraph(let value, _):
            inline(value)
        case .bullet(let value, _):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                inline(value)
            }
        case .code(let value, _):
            ScrollView(.horizontal) {
                Text(value)
                    .font(.code)
                    .padding(12)
            }
            .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 12))
        case .quote(let value, _):
            inline(value)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tertiary).frame(width: 3)
                }
        case .rule:
            Divider()
        }
    }

    private func inline(_ value: String) -> Text {
        if let attributed = try? AttributedString(markdown: value,
                                                  options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(value)
    }
}
