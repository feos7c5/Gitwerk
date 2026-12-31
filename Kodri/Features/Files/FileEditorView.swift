import SwiftUI

struct FileEditorView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.scenePhase) private var scenePhase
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
    @State private var file = TextFile()
    @State private var showPreview = false
    @State private var diffToShow: FileDiff?
    @State private var forceOpenLarge = false
    @State private var pushed: RepositoryRoute?
    @State private var diffMode: DiffMode = .readOnly

    private var fileURL: URL { model.url.appendingPathComponent(relativePath) }
    private var fileName: String { (relativePath as NSString).lastPathComponent }
    private var isMarkdown: Bool { ["md", "markdown"].contains((fileName as NSString).pathExtension.lowercased()) }
    private var status: StatusEntry? { model.statusFor(relativePath: relativePath) }
    private var hasConflictMarkers: Bool { file.text.contains("\n<<<<<<< ") || file.text.hasPrefix("<<<<<<< ") }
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
        size.formatted(.byteCount(style: .file))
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
                MarkdownPreview(text: file.text)
                    .padding()
            }
        } else {
            CodeEditor(text: $file.text, fileName: fileName,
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
            save()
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
        if isTextContent && file.isDirty {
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
                    save()
                    pushed = .webPreview(relativePath)
                } label: {
                    Label("Live-Vorschau", systemImage: "safari")
                }
            }
            if isTextContent {
                Button {
                    save()
                    pushed = .sideBySide(relativePath)
                } label: {
                    Label("Vergleichen", systemImage: "rectangle.split.2x1")
                }
                Toggle(isOn: Bindable(settings).wrapLines) {
                    Label("Zeilen umbrechen", systemImage: "text.word.spacing")
                }
                Toggle(isOn: Bindable(settings).syntaxColors) {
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
            Button { UIPasteboard.general.string = file.text } label: {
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
            .onReturnToApp { load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { save() }
            }
            .onDisappear(perform: save)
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
        guard let data = try? Data(contentsOf: fileURL), !data.prefix(8000).contains(0) else {
            content = .binary(size)
            return
        }
        file.read(data)
        content = .text
    }

    private func save() {
        do {
            if try file.save(to: fileURL) { model.filesChanged() }
        } catch {
            model.show(error)
        }
    }

    private func openDiff(_ status: StatusEntry) async {
        save()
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
