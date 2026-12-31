import Foundation

// MARK: - Rebase

enum RebaseOutcome: Sendable, Equatable {
    case upToDate
    case completed(Int)
    case conflicts(current: Int, total: Int)

    var message: String {
        switch self {
        case .upToDate: String(localized: "Bereits aktuell.")
        case .completed(let count): count == 0 ? String(localized: "Rebase abgeschlossen.") : String(localized: "Rebase abgeschlossen (\(count) Commits neu angewendet).")
        case .conflicts(let current, let total): String(localized: "Konflikt bei Commit \(current) von \(total). Bitte lösen, stagen und „Fortsetzen“ wählen.")
        }
    }

    var hasConflicts: Bool {
        if case .conflicts = self { return true }
        return false
    }
}

struct RebaseProgress: Sendable, Equatable {
    let current: Int
    let total: Int
    let currentSummary: String?
}

// MARK: - Blame

struct BlameLine: Identifiable, Hashable, Sendable {
    let id: Int
    let lineNumber: Int
    let content: String
    let commitID: String
    let author: String
    let date: Date
    /// true für die erste Zeile eines zusammenhängenden Blocks desselben Commits.
    let startsHunk: Bool
}

// MARK: - Submodule

struct SubmoduleInfo: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let path: String
    let url: String
    let isInitialized: Bool
    let isModified: Bool
    let headID: String?
}

// MARK: - Konflikte

/// Abschnitt einer Datei mit Konfliktmarkern.
enum ConflictSegment: Identifiable, Hashable, Sendable {
    case text(id: Int, lines: [String])
    case conflict(id: Int, ours: [String], base: [String]?, theirs: [String], oursLabel: String, theirsLabel: String)

    var id: Int {
        switch self {
        case .text(let id, _): id
        case .conflict(let id, _, _, _, _, _): id
        }
    }
}

enum ConflictChoice: String, CaseIterable, Identifiable, Sendable {
    case ours, theirs, oursThenTheirs, theirsThenOurs, custom
    var id: String { rawValue }

    /// Auswahlmöglichkeiten im Menü (die KI-Variante wird separat angeboten).
    static let manual: [ConflictChoice] = [.ours, .theirs, .oursThenTheirs, .theirsThenOurs]
    var label: String {
        switch self {
        case .ours: String(localized: "Unsere")
        case .theirs: String(localized: "Ihre")
        case .oursThenTheirs: String(localized: "Beide (unsere zuerst)")
        case .theirsThenOurs: String(localized: "Beide (ihre zuerst)")
        case .custom: String(localized: "KI-Vorschlag")
        }
    }
}

/// Beide Fassungen einer Datei im Konflikt; `nil` = auf dieser Seite gelöscht.
struct ConflictVersions: Sendable {
    var base: Data?
    var ours: Data?
    var theirs: Data?
    var isConflicted: Bool
}

enum ConflictParser {
    /// Zerlegt Text mit `<<<<<<<`, `|||||||`, `=======`, `>>>>>>>` in Abschnitte.
    static func parse(_ text: String) -> [ConflictSegment] {
        var segments: [ConflictSegment] = []
        var buffer: [String] = []
        var ours: [String] = []
        var base: [String]? = nil
        var theirs: [String] = []
        var oursLabel = ""
        enum State { case normal, ours, base, theirs }
        var state = State.normal

        let lines = text.components(separatedBy: "\n")
        for line in lines {
            switch state {
            case .normal:
                if line.hasPrefix("<<<<<<<") {
                    if !buffer.isEmpty {
                        segments.append(.text(id: segments.count, lines: buffer))
                        buffer = []
                    }
                    oursLabel = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
                    ours = []; base = nil; theirs = []
                    state = .ours
                } else {
                    buffer.append(line)
                }
            case .ours:
                if line.hasPrefix("|||||||") { base = []; state = .base }
                else if line.hasPrefix("=======") { state = .theirs }
                else { ours.append(line) }
            case .base:
                if line.hasPrefix("=======") { state = .theirs } else { base?.append(line) }
            case .theirs:
                if line.hasPrefix(">>>>>>>") {
                    let theirsLabel = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
                    segments.append(.conflict(id: segments.count, ours: ours, base: base, theirs: theirs,
                                              oursLabel: oursLabel, theirsLabel: theirsLabel))
                    state = .normal
                } else {
                    theirs.append(line)
                }
            }
        }
        // Unvollständiger Konflikt: unverändert als Text behalten.
        if state != .normal {
            buffer.append("<<<<<<< " + oursLabel)
            buffer.append(contentsOf: ours)
            buffer.append("=======")
            buffer.append(contentsOf: theirs)
        }
        if !buffer.isEmpty { segments.append(.text(id: segments.count, lines: buffer)) }
        return segments
    }

    static func resolve(_ segments: [ConflictSegment], choices: [Int: ConflictChoice],
                        custom: [Int: [String]] = [:]) -> String {
        var output: [String] = []
        for segment in segments {
            switch segment {
            case .text(_, let lines):
                output.append(contentsOf: lines)
            case .conflict(let id, let ours, _, let theirs, let oursLabel, let theirsLabel):
                switch choices[id] {
                case .ours: output.append(contentsOf: ours)
                case .theirs: output.append(contentsOf: theirs)
                case .oursThenTheirs: output.append(contentsOf: ours + theirs)
                case .theirsThenOurs: output.append(contentsOf: theirs + ours)
                case .custom: output.append(contentsOf: custom[id] ?? ours)
                case nil:
                    output.append("<<<<<<< " + oursLabel)
                    output.append(contentsOf: ours)
                    output.append("=======")
                    output.append(contentsOf: theirs)
                    output.append(">>>>>>> " + theirsLabel)
                }
            }
        }
        return output.joined(separator: "\n")
    }
}

// MARK: - Teil-Patches (Hunk-/Zeilen-Staging)

enum PatchDirection {
    /// Ungestagte Änderungen in den Index übernehmen.
    case stage
    /// Gestagte Änderungen aus dem Index entfernen.
    case unstage
    /// Ungestagte Änderungen im Arbeitsverzeichnis verwerfen.
    case discard
}

enum PatchBuilder {
    /// Erzeugt einen Unified-Diff, der nur die ausgewählten Zeilen enthält.
    /// - stage: Patch Index → Arbeitsverzeichnis vorwärts, angewendet auf den Index.
    /// - unstage/discard: Patch rückwärts, angewendet auf Index bzw. Arbeitsverzeichnis.
    static func patch(for diff: FileDiff, selectedLineIDs: Set<Int>, direction: PatchDirection) -> String? {
        let reverse = direction != .stage
        var body = ""
        var offset = 0
        var hasChanges = false

        for hunk in diff.hunks {
            var lines: [String] = []
            var oldCount = 0
            var newCount = 0
            var included = false
            var lastEmitted = false

            for line in hunk.lines {
                let selected = selectedLineIDs.contains(line.id)
                let text = line.content
                switch (line.kind, reverse) {
                case (.context, _):
                    lines.append(" " + text); oldCount += 1; newCount += 1; lastEmitted = true
                case (.addition, false):
                    if selected { lines.append("+" + text); newCount += 1; included = true; lastEmitted = true }
                    else { lastEmitted = false }
                case (.deletion, false):
                    if selected { lines.append("-" + text); oldCount += 1; included = true }
                    else { lines.append(" " + text); oldCount += 1; newCount += 1 }
                    lastEmitted = true
                case (.addition, true):
                    // Rückwärts: hinzugefügte Zeilen entfernen.
                    if selected { lines.append("-" + text); oldCount += 1; included = true }
                    else { lines.append(" " + text); oldCount += 1; newCount += 1 }
                    lastEmitted = true
                case (.deletion, true):
                    // Rückwärts: gelöschte Zeilen wiederherstellen.
                    if selected { lines.append("+" + text); newCount += 1; included = true; lastEmitted = true }
                    else { lastEmitted = false }
                case (.noNewline, _):
                    if lastEmitted { lines.append("\\ No newline at end of file") }
                }
            }
            guard included else { continue }
            hasChanges = true
            let oldStart = reverse ? hunk.newStart : hunk.oldStart
            let newStart = max(oldStart + offset, 0)
            offset += newCount - oldCount
            body += "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\n"
            body += lines.joined(separator: "\n") + "\n"
        }
        guard hasChanges else { return nil }
        let path = diff.newPath
        return "diff --git a/\(path) b/\(path)\n--- a/\(path)\n+++ b/\(path)\n" + body
    }

    /// IDs aller Änderungszeilen eines Hunks.
    static func changeLineIDs(in hunk: DiffHunk) -> Set<Int> {
        Set(hunk.lines.filter(\.isChange).map(\.id))
    }
}
