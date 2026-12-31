import Foundation

enum ChangeKind: String, Hashable, Sendable {
    case added, modified, deleted, renamed, typeChange, untracked, conflicted

    var letter: String {
        switch self {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .typeChange: "T"
        case .untracked: "?"
        case .conflicted: "!"
        }
    }

    var label: String {
        switch self {
        case .added: String(localized: "Hinzugefügt")
        case .modified: String(localized: "Geändert")
        case .deleted: String(localized: "Gelöscht")
        case .renamed: String(localized: "Umbenannt")
        case .typeChange: String(localized: "Typ geändert")
        case .untracked: String(localized: "Neu")
        case .conflicted: String(localized: "Konflikt")
        }
    }
}

struct StatusEntry: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let oldPath: String?
    let indexStatus: ChangeKind?
    let workTreeStatus: ChangeKind?
    let isConflicted: Bool

    var isStaged: Bool { indexStatus != nil && !isConflicted }
    var hasUnstagedChanges: Bool { workTreeStatus != nil && workTreeStatus != .untracked && !isConflicted }
    var isUntracked: Bool { workTreeStatus == .untracked }

    /// Der "wichtigste" Status für Badges im Dateibrowser.
    var displayKind: ChangeKind {
        if isConflicted { return .conflicted }
        return workTreeStatus ?? indexStatus ?? .modified
    }

    var fileName: String { (path as NSString).lastPathComponent }
    var directory: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir
    }
}

struct HeadInfo: Hashable, Sendable {
    var branchName: String?
    var isDetached: Bool
    var isUnborn: Bool
    var shortSHA: String?
    var upstream: String?
    var ahead: Int
    var behind: Int
    var state: RepositoryState

    static let empty = HeadInfo(branchName: nil, isDetached: false, isUnborn: true, shortSHA: nil,
                                upstream: nil, ahead: 0, behind: 0, state: .none)

    var displayName: String {
        if let branchName { return branchName }
        if let shortSHA { return "(\(shortSHA))" }
        return "–"
    }
}

enum RepositoryState: String, Hashable, Sendable {
    case none, merge, revert, cherryPick, rebase, other

    /// Für Rebase gibt es eigene Steuerung (Fortsetzen/Überspringen/Abbrechen).
    var isRebase: Bool { self == .rebase }

    var label: String? {
        switch self {
        case .none: nil
        case .merge: String(localized: "Merge läuft")
        case .revert: String(localized: "Revert läuft")
        case .cherryPick: String(localized: "Cherry-Pick läuft")
        case .rebase: String(localized: "Rebase läuft")
        case .other: String(localized: "Vorgang läuft")
        }
    }
}

struct CommitInfo: Identifiable, Hashable, Sendable {
    let id: String
    let summary: String
    let message: String
    let authorName: String
    let authorEmail: String
    let date: Date
    let committerName: String
    let commitDate: Date
    let parentIDs: [String]

    var shortID: String { String(id.prefix(7)) }
    var body: String {
        let lines = message.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 1 else { return "" }
        return lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var isMerge: Bool { parentIDs.count > 1 }
}

struct BranchInfo: Identifiable, Hashable, Sendable {
    var id: String { (isRemote ? "remote/" : "local/") + name }
    let name: String
    let isRemote: Bool
    let isHead: Bool
    let upstream: String?
    let targetID: String?
    let ahead: Int
    let behind: Int
    let lastSummary: String?
    let lastDate: Date?

    var fullReferenceName: String {
        isRemote ? "refs/remotes/\(name)" : "refs/heads/\(name)"
    }

    /// Bei Remote-Branches: Name ohne Remote-Präfix ("origin/main" → "main").
    var shortName: String {
        guard isRemote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }

    var remoteName: String? {
        guard isRemote, let slash = name.firstIndex(of: "/") else { return nil }
        return String(name[..<slash])
    }
}

struct TagInfo: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let targetID: String?
}

struct RemoteInfo: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let url: String
    let pushURL: String?
}

struct StashInfo: Identifiable, Hashable, Sendable {
    var id: Int { index }
    let index: Int
    let message: String
}

enum DiffLineKind: Hashable, Sendable {
    case context, addition, deletion, noNewline
}

struct DiffLine: Identifiable, Hashable, Sendable {
    let id: Int
    let kind: DiffLineKind
    let oldLineNumber: Int?
    let newLineNumber: Int?
    let content: String

    var isChange: Bool { kind == .addition || kind == .deletion }
}

struct DiffHunk: Identifiable, Hashable, Sendable {
    let id: Int
    let header: String
    let lines: [DiffLine]
    var oldStart: Int = 0
    var oldLines: Int = 0
    var newStart: Int = 0
    var newLines: Int = 0
}

struct FileDiff: Identifiable, Hashable, Sendable {
    var id: String { newPath + "|" + oldPath }
    let oldPath: String
    let newPath: String
    let kind: ChangeKind
    let isBinary: Bool
    let hunks: [DiffHunk]
    let additions: Int
    let deletions: Int
    let isTruncated: Bool

    var displayPath: String {
        oldPath != newPath && !oldPath.isEmpty ? "\(oldPath) → \(newPath)" : newPath
    }
}

struct TransferStats: Sendable, Equatable {
    var receivedObjects: Int = 0
    var totalObjects: Int = 0
    var indexedDeltas: Int = 0
    var totalDeltas: Int = 0
    var receivedBytes: Int = 0

    var summary: String {
        let bytes = Int64(receivedBytes).formatted(.byteCount(style: .file))
        return String(localized: "\(receivedObjects) von \(totalObjects) Objekten · \(bytes)")
    }

    var fraction: Double {
        if totalObjects == 0 { return 0 }
        if receivedObjects < totalObjects {
            return Double(receivedObjects) / Double(totalObjects) * 0.8
        }
        if totalDeltas == 0 { return 0.9 }
        return 0.8 + Double(indexedDeltas) / Double(totalDeltas) * 0.2
    }
}

struct GitCredential: Sendable, Hashable {
    let username: String
    let secret: String
}

struct GitIdentity: Sendable, Hashable {
    let name: String
    let email: String

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && email.contains("@")
    }
}

enum MergeOutcome: Sendable, Equatable {
    case upToDate
    case fastForward
    case merged
    case conflicts

    var message: String {
        switch self {
        case .upToDate: String(localized: "Bereits aktuell.")
        case .fastForward: String(localized: "Fast-Forward durchgeführt.")
        case .merged: String(localized: "Merge-Commit erstellt.")
        case .conflicts: String(localized: "Merge-Konflikte. Bitte unter „Änderungen“ lösen und committen.")
        }
    }
}

enum ResetMode: String, CaseIterable, Identifiable, Sendable {
    case soft, mixed, hard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .soft: String(localized: "Soft – Änderungen bleiben gestaged")
        case .mixed: String(localized: "Mixed – Änderungen bleiben im Arbeitsverzeichnis")
        case .hard: String(localized: "Hard – alle Änderungen verwerfen")
        }
    }
}
