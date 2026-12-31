import SwiftUI
import UIKit

/// Konflikte lösen – alle betroffenen Dateien auf einem Bildschirm.
/// Pro Konflikt zwei Zeilen (unsere / ihre Fassung): Antippen übernimmt eine Seite,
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
        .navigationSubtitle(summary)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
    }

    @ViewBuilder
    private func fileSection(_ file: ConflictFile) -> some View {
        Section {
            fileHeader(file).id(file.path)
            if case .whole(let ours, let theirs, let isImage) = file.content {
                WholeFileRow(title: file.oursLabel, data: ours, isImage: isImage, isPicked: wholePicks[file.path] == .ours) { pickWhole(.ours, file) }
                WholeFileRow(title: file.theirsLabel, data: theirs, isImage: isImage, isPicked: wholePicks[file.path] == .theirs) { pickWhole(.theirs, file) }
            }
        } footer: {
            if case .text(let segments) = file.content {
                Text(segments.contains(where: \.isConflict) ? "Tippe auf die Fassung, die bleiben soll – oder auf beide."
                     : "Keine Konfliktmarker mehr – die Datei kann so übernommen werden.")
            }
        }
        ForEach(file.spots) { spotSection($0, in: file) }
    }

    /// Eine Konfliktstelle: beide Fassungen untereinander, wie eine normale Auswahlliste.
    private func spotSection(_ spot: ConflictSpot, in file: ConflictFile) -> some View {
        let picked = picks[file.path]?[spot.id] ?? []
        let suggestion = suggestions[file.path]?[spot.id]
        return Section {
            ConflictRow(title: file.oursLabel, lines: spot.ours, order: picked.order(of: .ours)) { toggle(.ours, conflict: spot.id, in: file.path) }
            ConflictRow(title: file.theirsLabel, lines: spot.theirs, order: picked.order(of: .theirs)) { toggle(.theirs, conflict: spot.id, in: file.path) }
            if let suggestion {
                ConflictRow(title: String(localized: "Vorschlag"), lines: suggestion, order: picked.order(of: .suggestion)) {
                    toggle(.suggestion, conflict: spot.id, in: file.path)
                }
            } else if AIAssistant.isAvailable {
                let isSuggesting = suggesting.contains("\(file.path)#\(spot.id)")
                Button {
                    Task { await suggest(file: file, spot: spot) }
                } label: {
                    HStack {
                        Label("Vorschlag", systemImage: "sparkles")
                        Spacer()
                        if isSuggesting { ProgressView() }
                    }
                }
                .disabled(isSuggesting)
            }
        } header: {
            Text("Stelle \(spot.number) von \(file.spots.count), ab Zeile \(spot.line)").textCase(nil)
        } footer: {
            if picked.count > 1 { Text("Beide bleiben, in dieser Reihenfolge.") }
        }
    }

    private func pickWhole(_ side: ConflictSide, _ file: ConflictFile) {
        wholePicks[file.path] = wholePicks[file.path] == side ? nil : side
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
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            if isSaving {
                ProgressView()
            } else {
                Button("Als gelöst markieren", systemImage: "checkmark") { Task { await save() } }
                    .disabled(resolvedFiles.isEmpty)
            }
        }
    }

    private var resolvedFiles: [ConflictFile] { files.filter(isResolved) }

    /// Fortschritt über alle Dateien.
    private var summary: String {
        let total = files.reduce(0) { $0 + $1.spotCount }
        let open = files.reduce(0) { $0 + openCount($1) }
        return total == 0 ? "" : String(localized: "\(total - open) von \(total) gelöst")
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

    private func suggest(file: ConflictFile, spot: ConflictSpot) async {
        let key = "\(file.path)#\(spot.id)"
        suggesting.insert(key)
        defer { suggesting.remove(key) }
        do {
            let text = try await AIAssistant.resolveConflict(fileName: file.fileName, ours: spot.ours, theirs: spot.theirs, base: spot.base)
            suggestions[file.path, default: [:]][spot.id] = text.components(separatedBy: "\n")
            picks[file.path, default: [:]][spot.id] = [.suggestion]
        } catch {
            model.show(error)
        }
    }
}

enum ConflictSide: Hashable {
    case ours, theirs, suggestion
}

private extension Array where Element == ConflictSide {
    /// `nil`: nicht gewählt, 0: allein gewählt, sonst die Stelle in der Reihenfolge.
    func order(of side: ConflictSide) -> Int? {
        firstIndex(of: side).map { count == 1 ? 0 : $0 + 1 }
    }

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

/// Eine Konfliktstelle innerhalb einer Datei.
struct ConflictSpot: Identifiable {
    let id: Int
    /// Laufende Nummer in der Datei, ab 1.
    let number: Int
    /// Erste Zeile in unserer Fassung.
    let line: Int
    let ours: [String]
    let base: [String]?
    let theirs: [String]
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

    var spots: [ConflictSpot] {
        guard case .text(let segments) = content else { return [] }
        var line = 1
        var result: [ConflictSpot] = []
        for segment in segments {
            switch segment {
            case .text(_, let lines):
                line += lines.count
            case .conflict(let id, let ours, let base, let theirs, _, _):
                result.append(ConflictSpot(id: id, number: result.count + 1, line: line, ours: ours, base: base, theirs: theirs))
                line += ours.count
            }
        }
        return result
    }

    var spotCount: Int {
        if case .text = content { return spots.count }
        return 1
    }

    var id: String { path }
    var fileName: String { (path as NSString).lastPathComponent }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "bmp", "ico"]

    @MainActor
    static func load(path: String, model: RepositoryModel) async -> ConflictFile? {
        let fileURL = model.url.appendingPathComponent(path)
        let versions = await model.conflictVersions(path: path)
        let isImage = imageExtensions.contains((path as NSString).pathExtension.lowercased())
        let mergingFrom = String(localized: "Eingehend")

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

/// Kopf einer wählbaren Fassung: Kreis, Haken oder Nummer und der Name.
private struct PickHeader: View {
    let title: String
    let order: Int?
    let onTap: () -> Void

    private var symbol: String {
        guard let order else { return "circle" }
        return order == 0 ? "checkmark.circle.fill" : "\(order).circle.fill"
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(order == nil ? Color.secondary : Color.primary)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(order == nil ? [] : .isSelected)
    }
}

/// Eine Fassung einer Konfliktstelle. Der Code scrollt seitwärts statt umzubrechen.
private struct ConflictRow: View {
    let title: String
    let lines: [String]
    let order: Int?
    let onTap: () -> Void

    @State private var showsAll = false
    private static let preview = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PickHeader(title: title, order: order, onTap: onTap)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.code)
                    .foregroundStyle(lines.isEmpty ? .secondary : .primary)
                    .fixedSize()
                    .frame(minWidth: 260, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(perform: onTap)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            if !showsAll, lines.count > Self.preview {
                Button("Weitere \(lines.count - Self.preview) Zeilen zeigen") { showsAll = true }
                    .buttonStyle(.borderless)
                    .font(.rowDetail)
            }
        }
        .padding(.vertical, 4)
    }

    private var code: String {
        guard !lines.isEmpty else { return String(localized: "(leer)") }
        return lines.prefix(showsAll ? lines.count : Self.preview).map(\.withoutCarriageReturn).joined(separator: "\n")
    }
}

/// Bilder, Binärdateien und „gelöscht vs. geändert“: eine Fassung als Ganzes.
private struct WholeFileRow: View {
    let title: String
    /// `nil`: auf dieser Seite gelöscht.
    let data: Data?
    let isImage: Bool
    let isPicked: Bool
    let onTap: () -> Void

    var body: some View {
        let image = isImage ? data.flatMap(UIImage.init(data:)) : nil
        VStack(alignment: .leading, spacing: 8) {
            PickHeader(title: title, order: isPicked ? 0 : nil, onTap: onTap)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .onTapGesture(perform: onTap)
            }
            Text(detail(image)).font(.rowDetail).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func detail(_ image: UIImage?) -> String {
        guard let data else { return String(localized: "Gelöscht – Datei entfernen") }
        let size = Int64(data.count).formatted(.byteCount(style: .file))
        guard let image else { return size }
        return "\(Int(image.size.width * image.scale)) × \(Int(image.size.height * image.scale)) · \(size)"
    }
}
