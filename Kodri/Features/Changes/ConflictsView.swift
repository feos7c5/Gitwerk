import SwiftUI
import UIKit

/// Konflikte lösen – alle betroffenen Dateien auf einem Bildschirm.
/// Pro Konflikt zwei Karten (unsere / ihre Fassung): Antippen übernimmt eine Seite,
/// beide angetippt behält beide in der getippten Reihenfolge. Bilder und andere Dateien
/// werden als Ganzes gewählt, „gelöscht vs. geändert“ ebenso.
struct ConflictsView: View {
    let model: RepositoryModel
    /// Diese Datei wird beim Öffnen angezeigt (z. B. aus dem Editor).
    var focusPath: String? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var files: [ConflictFile] = []
    @State private var isLoading = true
    @State private var isSaving = false
    /// Gewählte Seiten pro Datei und Konflikt, in Tipp-Reihenfolge.
    @State private var picks: [String: [Int: [ConflictSide]]] = [:]
    /// Gewählte Fassung bei Dateien, die nur als Ganzes gelöst werden können.
    @State private var wholePicks: [String: ConflictSide] = [:]
    @State private var suggestions: [String: [Int: [String]]] = [:]
    @State private var suggesting: Set<String> = []

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if !isLoading && files.isEmpty {
                    ContentUnavailableView("Keine Konflikte", systemImage: "checkmark.seal",
                                           description: Text("Alle Dateien sind gelöst."))
                }
                ForEach(files) { file in
                    fileSection(file)
                }
            }
            .overlay { if isLoading { ProgressView() } }
            .task {
                await load()
                if let focusPath { proxy.scrollTo(focusPath, anchor: .top) }
            }
        }
        .navigationTitle("Konflikte")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { saveBar }
    }

    // MARK: Datei

    @ViewBuilder
    private func fileSection(_ file: ConflictFile) -> some View {
        Section {
            fileHeader(file)
                .id(file.path)
            // Die Fassungen sind selbst Karten – ohne den Kasten der Liste darum.
            Group {
                switch file.content {
                case .text(let segments):
                    if segments.contains(where: \.isConflict) {
                        ForEach(segments) { segment in
                            segmentRow(segment, in: file)
                        }
                    } else {
                        Label("Keine Konfliktmarker mehr – die Datei kann so übernommen werden.", systemImage: "checkmark.circle")
                            .font(.note)
                            .foregroundStyle(.secondary)
                    }
                case .whole(let ours, let theirs, let isImage):
                    WholeFilePicker(ours: ours, theirs: theirs, isImage: isImage,
                                    oursLabel: file.oursLabel, theirsLabel: file.theirsLabel,
                                    selection: wholeBinding(file.path))
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            .listRowSeparator(.hidden)
        }
    }

    private func fileHeader(_ file: ConflictFile) -> some View {
        HStack(spacing: 12) {
            StatusBadge(kind: .conflicted)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.fileName)
                Text(progressText(file))
                    .font(.rowDetail)
                    .foregroundStyle(isResolved(file) ? Theme.added : .secondary)
            }
            Spacer()
            Menu {
                Button("Alles von \(file.oursLabel)", systemImage: "arrow.left.square") { takeAll(.ours, in: file) }
                Button("Alles von \(file.theirsLabel)", systemImage: "arrow.right.square") { takeAll(.theirs, in: file) }
                Button("Auswahl zurücksetzen", systemImage: "arrow.counterclockwise") { reset(file) }
            } label: {
                Label("Ganze Datei", systemImage: "square.stack")
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private func segmentRow(_ segment: ConflictSegment, in file: ConflictFile) -> some View {
        switch segment {
        case .text(_, let lines):
            let count = lines.count
            Text(count == 1 ? String(localized: "1 Zeile ohne Konflikt") : String(localized: "\(count) Zeilen ohne Konflikt"))
                .font(.rowMeta)
                .foregroundStyle(.tertiary)
        case .conflict(let id, let ours, let base, let theirs, _, _):
            ConflictPairView(
                ours: ours, theirs: theirs,
                oursLabel: file.oursLabel, theirsLabel: file.theirsLabel,
                suggestion: suggestions[file.path]?[id],
                picked: picks[file.path]?[id] ?? [],
                onTap: { side in toggle(side, conflict: id, in: file.path) },
                onSuggest: AIAssistant.isAvailable ? {
                    Task { await suggest(file: file, conflict: id, ours: ours, theirs: theirs, base: base) }
                } : nil,
                isSuggesting: suggesting.contains("\(file.path)#\(id)"))
        }
    }

    // MARK: Leisten

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Überall unsere Fassung", systemImage: "arrow.left.square") {
                    for file in files { takeAll(.ours, in: file) }
                }
                Button("Überall ihre Fassung", systemImage: "arrow.right.square") {
                    for file in files { takeAll(.theirs, in: file) }
                }
            } label: {
                Label("Alle Dateien", systemImage: "ellipsis")
            }
            .disabled(files.isEmpty)
        }
    }

    private var resolvedFiles: [ConflictFile] { files.filter(isResolved) }

    private var saveBar: some View {
        VStack(spacing: 6) {
            Button {
                Task { await save() }
            } label: {
                HStack {
                    if isSaving { ProgressView() }
                    Text(saveTitle).frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(resolvedFiles.isEmpty || isSaving)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .opacity(files.isEmpty ? 0 : 1)
    }

    private var saveTitle: String {
        let count = resolvedFiles.count
        if count == 0 {
            let open = files.reduce(0) { $0 + openCount($1) }
            return open == 1 ? String(localized: "1 Stelle offen") : String(localized: "\(open) Stellen offen")
        }
        return count == 1 ? String(localized: "1 Datei als gelöst markieren") : String(localized: "\(count) Dateien als gelöst markieren")
    }

    // MARK: Zustand

    private func wholeBinding(_ path: String) -> Binding<ConflictSide?> {
        Binding(get: { wholePicks[path] }, set: { wholePicks[path] = $0 })
    }

    private func toggle(_ side: ConflictSide, conflict id: Int, in path: String) {
        var current = picks[path]?[id] ?? []
        if side == .suggestion {
            current = current == [.suggestion] ? [] : [.suggestion]
        } else if let index = current.firstIndex(of: side) {
            current.remove(at: index)
        } else {
            current.removeAll { $0 == .suggestion }
            current.append(side)
        }
        picks[path, default: [:]][id] = current
    }

    private func takeAll(_ side: ConflictSide, in file: ConflictFile) {
        switch file.content {
        case .text(let segments):
            for id in segments.compactMap(\.conflictID) { picks[file.path, default: [:]][id] = [side] }
        case .whole:
            wholePicks[file.path] = side
        }
    }

    private func reset(_ file: ConflictFile) {
        picks[file.path] = [:]
        wholePicks[file.path] = nil
    }

    private func openCount(_ file: ConflictFile) -> Int {
        switch file.content {
        case .text(let segments):
            return segments.compactMap(\.conflictID).filter { (picks[file.path]?[$0] ?? []).isEmpty }.count
        case .whole:
            return wholePicks[file.path] == nil ? 1 : 0
        }
    }

    private func isResolved(_ file: ConflictFile) -> Bool { openCount(file) == 0 }

    private func progressText(_ file: ConflictFile) -> String {
        switch file.content {
        case .text(let segments):
            let total = segments.compactMap(\.conflictID).count
            if total == 0 { return String(localized: "Bereit") }
            let done = total - openCount(file)
            return String(localized: "\(done) von \(total) gelöst")
        case .whole:
            return wholePicks[file.path] == nil ? String(localized: "Fassung wählen") : String(localized: "Gewählt")
        }
    }

    // MARK: Laden & Speichern

    private func load() async {
        isLoading = true
        var loaded: [ConflictFile] = []
        for entry in model.conflicted {
            if let file = await ConflictFile.load(path: entry.path, model: model) {
                loaded.append(file)
            }
        }
        files = loaded
        isLoading = false
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        for file in resolvedFiles {
            switch file.content {
            case .text(let segments):
                let choices = (picks[file.path] ?? [:]).compactMapValues(\.choice)
                let text = ConflictParser.resolve(segments, choices: choices, custom: suggestions[file.path] ?? [:])
                _ = await model.resolveConflict(path: file.path, content: text)
            case .whole(let ours, let theirs, _):
                guard let side = wholePicks[file.path] else { continue }
                let data = side == .ours ? ours : theirs
                if let data {
                    _ = await model.resolveConflict(path: file.path, data: data)
                } else {
                    await model.resolveByDeleting(path: file.path)
                }
            }
        }
        await model.refreshStatus()
        let remaining = Set(model.conflicted.map(\.path))
        if remaining.isEmpty {
            dismiss()
        } else {
            files.removeAll { !remaining.contains($0.path) }
        }
    }

    private func suggest(file: ConflictFile, conflict id: Int, ours: [String], theirs: [String], base: [String]?) async {
        let key = "\(file.path)#\(id)"
        suggesting.insert(key)
        defer { suggesting.remove(key) }
        do {
            let text = try await AIAssistant.resolveConflict(fileName: file.fileName, ours: ours, theirs: theirs, base: base)
            suggestions[file.path, default: [:]][id] = text.components(separatedBy: "\n")
            picks[file.path, default: [:]][id] = [.suggestion]
        } catch {
            model.show(error)
        }
    }
}

// MARK: - Modell

enum ConflictSide: Hashable {
    case ours, theirs, suggestion
}

private extension Array where Element == ConflictSide {
    /// Übersetzt die getippte Auswahl in die Entscheidung für den Parser.
    var choice: ConflictChoice? {
        switch self {
        case [.ours]: .ours
        case [.theirs]: .theirs
        case [.ours, .theirs]: .oursThenTheirs
        case [.theirs, .ours]: .theirsThenOurs
        case [.suggestion]: .custom
        default: nil
        }
    }
}

private extension ConflictSegment {
    var conflictID: Int? {
        if case .conflict(let id, _, _, _, _, _) = self { return id }
        return nil
    }

    var isConflict: Bool { conflictID != nil }
}

struct ConflictFile: Identifiable {
    enum Content {
        case text([ConflictSegment])
        /// Nur als Ganzes wählbar; `nil` = auf dieser Seite gelöscht.
        case whole(ours: Data?, theirs: Data?, isImage: Bool)
    }

    let path: String
    let content: Content
    let oursLabel: String
    let theirsLabel: String

    var id: String { path }
    var fileName: String { (path as NSString).lastPathComponent }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "bmp", "ico"]

    @MainActor
    static func load(path: String, model: RepositoryModel) async -> ConflictFile? {
        let fileURL = model.url.appendingPathComponent(path)
        let versions = await model.conflictVersions(path: path)
        let isImage = imageExtensions.contains((path as NSString).pathExtension.lowercased())
        let mergingFrom = String(localized: "Eingehend")

        // Gelöscht auf einer Seite, Bild oder Binärdatei: als Ganzes wählen.
        if let versions, versions.isConflicted,
           versions.ours == nil || versions.theirs == nil || isImage || Self.isBinary(versions.ours) || Self.isBinary(versions.theirs) {
            return ConflictFile(path: path, content: .whole(ours: versions.ours, theirs: versions.theirs, isImage: isImage),
                                oursLabel: "HEAD", theirsLabel: mergingFrom)
        }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let segments = ConflictParser.parse(text)
        var oursLabel = "HEAD"
        var theirsLabel = mergingFrom
        for segment in segments {
            if case .conflict(_, _, _, _, let ours, let theirs) = segment {
                if !ours.isEmpty { oursLabel = ours }
                if !theirs.isEmpty { theirsLabel = theirs }
                break
            }
        }
        return ConflictFile(path: path, content: .text(segments),
                            oursLabel: shortLabel(oursLabel), theirsLabel: shortLabel(theirsLabel))
    }

    private static func isBinary(_ data: Data?) -> Bool {
        guard let data else { return false }
        return data.prefix(8000).contains(0)
    }

    /// Markierungen wie „refs/heads/feature“ oder „a1b2c3d (Nachricht)“ kurz halten.
    private static func shortLabel(_ label: String) -> String {
        var value = label.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("refs/heads/") { value = String(value.dropFirst("refs/heads/".count)) }
        if let space = value.firstIndex(of: " "), value.count > 24 { value = String(value[..<space]) }
        return value.isEmpty ? "?" : value
    }
}

// MARK: - Karten

/// Zwei Fassungen einer Konfliktstelle als antippbare Karten (iPhone untereinander, iPad/Mac nebeneinander).
private struct ConflictPairView: View {
    let ours: [String]
    let theirs: [String]
    let oursLabel: String
    let theirsLabel: String
    let suggestion: [String]?
    let picked: [ConflictSide]
    let onTap: (ConflictSide) -> Void
    let onSuggest: (() -> Void)?
    let isSuggesting: Bool

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            cards
            if let suggestion {
                card(.suggestion, title: String(localized: "Vorschlag"), lines: suggestion, color: Theme.added)
            }
            footer
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var cards: some View {
        if sizeClass == .regular {
            HStack(alignment: .top, spacing: 10) {
                card(.ours, title: oursLabel, lines: ours, color: Theme.renamed)
                card(.theirs, title: theirsLabel, lines: theirs, color: Theme.typeChange)
            }
        } else {
            card(.ours, title: oursLabel, lines: ours, color: Theme.renamed)
            card(.theirs, title: theirsLabel, lines: theirs, color: Theme.typeChange)
        }
    }

    private var footer: some View {
        HStack {
            Text(hint)
                .font(.rowMeta)
                .foregroundStyle(.secondary)
            Spacer()
            if let onSuggest {
                Button(action: onSuggest) {
                    if isSuggesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Vorschlag", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderless)
                .font(.rowDetail)
                .disabled(isSuggesting)
            }
        }
    }

    private var hint: String {
        switch picked {
        case []: String(localized: "Tippe auf die Fassung, die bleiben soll – oder auf beide.")
        case [.ours, .theirs], [.theirs, .ours]: String(localized: "Beide bleiben, in dieser Reihenfolge.")
        default: String(localized: "Übernommen.")
        }
    }

    private func card(_ side: ConflictSide, title: String, lines: [String], color: Color) -> some View {
        let order = picked.firstIndex(of: side)
        let isPicked = order != nil
        return Button {
            onTap(side)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.badge)
                        .foregroundStyle(color)
                        .lineLimit(1)
                    Spacer()
                    if let order {
                        if picked.count > 1 {
                            Text("\(order + 1)")
                                .font(.badge)
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(color, in: .circle)
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(color)
                        }
                    }
                }
                Text(lines.isEmpty ? String(localized: "(leer)") : lines.map(\.withoutCarriageReturn).joined(separator: "\n"))
                    .font(.code)
                    .foregroundStyle(lines.isEmpty ? .secondary : .primary)
                    .lineLimit(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(isPicked ? 0.16 : 0.06), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isPicked ? color : Color.secondary.opacity(0.25), lineWidth: isPicked ? 2 : 1)
            }
            .opacity(picked.isEmpty || isPicked ? 1 : 0.55)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(isPicked ? String(localized: "übernommen") : String(localized: "nicht übernommen"))")
    }
}

/// Bilder, Binärdateien und „gelöscht vs. geändert“: eine der beiden Fassungen wählen.
private struct WholeFilePicker: View {
    let ours: Data?
    let theirs: Data?
    let isImage: Bool
    let oursLabel: String
    let theirsLabel: String
    @Binding var selection: ConflictSide?

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = sizeClass == .regular || isImage
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            : AnyLayout(VStackLayout(spacing: 10))
        layout {
            option(.ours, title: oursLabel, data: ours, color: Theme.renamed)
            option(.theirs, title: theirsLabel, data: theirs, color: Theme.typeChange)
        }
        .padding(.vertical, 4)
    }

    private func option(_ side: ConflictSide, title: String, data: Data?, color: Color) -> some View {
        let isPicked = selection == side
        return Button {
            selection = isPicked ? nil : side
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.badge).foregroundStyle(color).lineLimit(1)
                    Spacer()
                    if isPicked { Image(systemName: "checkmark.circle.fill").foregroundStyle(color) }
                }
                preview(data)
                Text(detail(data))
                    .font(.rowMeta)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(isPicked ? 0.16 : 0.06), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isPicked ? color : Color.secondary.opacity(0.25), lineWidth: isPicked ? 2 : 1)
            }
            .opacity(selection == nil || isPicked ? 1 : 0.55)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func preview(_ data: Data?) -> some View {
        if let data, isImage, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 180)
                .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 8))
        } else {
            Image(systemName: data == nil ? "trash" : "doc")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        }
    }

    private func detail(_ data: Data?) -> String {
        guard let data else { return String(localized: "Gelöscht – Datei entfernen") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        if isImage, let image = UIImage(data: data) {
            return "\(Int(image.size.width * image.scale)) × \(Int(image.size.height * image.scale)) · \(size)"
        }
        return size
    }
}
