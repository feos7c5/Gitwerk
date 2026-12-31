import Foundation

/// Art des Hosting-Dienstes.
enum ForgeKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case github, gitlab, bitbucket, gitea

    var id: String { rawValue }

    var label: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .bitbucket: "Bitbucket"
        case .gitea: "Codeberg / Forgejo / Gitea"
        }
    }

    /// Wie der Dienst Änderungsvorschläge nennt.
    var pullRequestName: String { self == .gitlab ? "Merge Request" : "Pull Request" }
    var pullRequestShort: String { self == .gitlab ? "MR" : "PR" }
    var numberPrefix: String { self == .gitlab ? "!" : "#" }

    /// Bitbucket hat seine Issues 2026 abgeschafft.
    var hasIssues: Bool { self != .bitbucket }
    var hasReleases: Bool { self != .bitbucket }
    /// Eine Pipeline je Projekt statt einzeln startbarer Workflows.
    var hasSinglePipeline: Bool { self == .gitlab || self == .bitbucket }
    /// Geschlossene Pull Requests lassen sich wieder öffnen.
    var canReopen: Bool { self != .bitbucket }
}

/// Ein Repository auf einem Hosting-Dienst.
struct ForgeRepo: Hashable, Sendable {
    let kind: ForgeKind
    let host: String
    /// Besitzer bzw. bei GitLab der komplette Namensraum (z. B. „gruppe/untergruppe“).
    let owner: String
    let name: String

    var fullName: String { owner + "/" + name }

    var apiBase: URL {
        switch kind {
        case .github:
            // Enterprise Cloud mit eigener Adresse (firma.ghe.com) hat wie github.com einen eigenen API-Server.
            host == "github.com" || host.hasSuffix(".ghe.com")
                ? URL(string: "https://api.\(host)")! : URL(string: "https://\(host)/api/v3")!
        case .gitlab:
            URL(string: "https://\(host)/api/v4")!
        case .bitbucket:
            URL(string: "https://api.bitbucket.org/2.0")!
        case .gitea:
            URL(string: "https://\(host)/api/v1")!
        }
    }

    var webURL: URL { URL(string: "https://\(host)/\(fullName)")! }

    /// Liest Host, Besitzer und Name aus einer Remote-URL (HTTPS oder SSH).
    static func parse(remoteURL: String, override: ForgeKind? = nil) -> ForgeRepo? {
        var host: String
        var path: String
        if let ssh = SSHURL(remoteURL) {
            host = ssh.host
            path = ssh.path
        } else if let components = URLComponents(string: remoteURL), let componentHost = components.host {
            host = componentHost
            path = components.path
        } else {
            return nil
        }
        host = host.lowercased()
        // GitHub-SSH über Port 443 und ähnliche Spezialfälle
        if host == "ssh.github.com" { host = "github.com" }
        if host.hasPrefix("altssh.") { host = String(host.dropFirst("altssh.".count)) }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, let name = parts.last else { return nil }
        let owner = parts.dropLast().joined(separator: "/")
        guard let kind = override ?? detectKind(host: host) else { return nil }
        return ForgeRepo(kind: kind, host: host, owner: owner, name: name)
    }

    /// Erkennt den Dienst am Hostnamen, an einem gespeicherten OAuth-Zugang oder an einer manuellen Auswahl.
    static func detectKind(host: String) -> ForgeKind? {
        if let saved = UserDefaults.standard.string(forKey: "forgeKind." + host), let kind = ForgeKind(rawValue: saved) {
            return kind
        }
        if host == "github.com" || host.contains("github") || host.hasSuffix(".ghe.com") { return .github }
        if host == "bitbucket.org" { return .bitbucket }
        if host.contains("gitlab") || host == "framagit.org" || host == "salsa.debian.org" { return .gitlab }
        if host.contains("codeberg") || host.contains("gitea") || host.contains("forgejo") || host == "git.disroot.org" {
            return .gitea
        }
        if let account = CredentialStore.loadAccounts().first(where: { CredentialStore.normalizeHost($0.host) == host }),
           let oauth = account.oauthKind {
            switch oauth {
            case .github: return .github
            case .gitlab: return .gitlab
            case .bitbucket: return .bitbucket
            case .gitea: return .gitea
            }
        }
        return nil
    }

    static func setKind(_ kind: ForgeKind?, forHost host: String) {
        UserDefaults.standard.set(kind?.rawValue, forKey: "forgeKind." + host)
    }

    /// Hostname aus einer Remote-URL (für die manuelle Auswahl des Dienstes).
    static func host(of remoteURL: String) -> String? {
        if let ssh = SSHURL(remoteURL) { return ssh.host.lowercased() }
        return URLComponents(string: remoteURL)?.host?.lowercased()
    }
}

enum ForgeItemState: String, Codable, Hashable, Sendable {
    case open, closed, merged

    var label: String {
        switch self {
        case .open: String(localized: "Offen")
        case .closed: String(localized: "Geschlossen")
        case .merged: String(localized: "Gemergt")
        }
    }

    var systemImage: String {
        switch self {
        case .open: "circle.circle"
        case .closed: "xmark.circle"
        case .merged: "arrow.triangle.merge"
        }
    }
}

/// Filter für Listen.
enum ForgeStateFilter: String, CaseIterable, Identifiable, Sendable {
    case open, closed, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .open: String(localized: "Offen")
        case .closed: String(localized: "Geschlossen")
        case .all: String(localized: "Alle")
        }
    }
}

struct ForgePullRequest: Identifiable, Codable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    let title: String
    let body: String
    let author: String
    let state: ForgeItemState
    let isDraft: Bool
    let sourceBranch: String
    let targetBranch: String
    let headSHA: String?
    let createdAt: Date?
    let updatedAt: Date?
    let webURL: URL?
    var commentCount: Int
    /// Stammt der Branch aus einem Fork? Dann kann er nicht direkt über „origin“ ausgecheckt werden.
    let isFromFork: Bool
    /// Wer um ein Review gebeten wurde.
    var reviewers: [String] = []
}

struct ForgeIssue: Identifiable, Codable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    let title: String
    let body: String
    let author: String
    var state: ForgeItemState
    let labels: [String]
    let createdAt: Date?
    let webURL: URL?
    let commentCount: Int
    var assignees: [String] = []
    var milestone: String? = nil
}

struct ForgeComment: Identifiable, Hashable, Sendable {
    let id: String
    let author: String
    let body: String
    let createdAt: Date?
}

/// Status eines CI-Laufs oder eines einzelnen Jobs.
enum CheckStatus: String, Hashable, Sendable, Codable {
    case pending, running, success, failure, cancelled, skipped, neutral

    var label: String {
        switch self {
        case .pending: String(localized: "Wartet")
        case .running: String(localized: "Läuft")
        case .success: String(localized: "Erfolgreich")
        case .failure: String(localized: "Fehlgeschlagen")
        case .cancelled: String(localized: "Abgebrochen")
        case .skipped: String(localized: "Übersprungen")
        case .neutral: "Neutral"
        }
    }

    var systemImage: String {
        switch self {
        case .pending: "clock"
        case .running: "arrow.triangle.2.circlepath"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .cancelled: "stop.circle"
        case .skipped: "forward.circle"
        case .neutral: "minus.circle"
        }
    }

    var isFinished: Bool { self != .pending && self != .running }

    /// Fasst mehrere Status zu einem Gesamtstatus zusammen.
    static func combine(_ statuses: [CheckStatus]) -> CheckStatus? {
        guard !statuses.isEmpty else { return nil }
        if statuses.contains(.failure) { return .failure }
        if statuses.contains(.running) { return .running }
        if statuses.contains(.pending) { return .pending }
        if statuses.contains(.cancelled) { return .cancelled }
        if statuses.allSatisfy({ $0 == .skipped }) { return .skipped }
        return .success
    }
}

struct ForgeCheck: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let status: CheckStatus
    let url: URL?
    let startedAt: Date?
    let finishedAt: Date?

    var duration: TimeInterval? {
        guard let startedAt else { return nil }
        return (finishedAt ?? Date()).timeIntervalSince(startedAt)
    }
}

struct ForgeCIStatus: Codable, Hashable, Sendable {
    let sha: String
    let checks: [ForgeCheck]
    /// Gesetzt, wenn nach einem Branch statt nach einem Commit gefragt wurde.
    var branch: String? = nil
    var overall: CheckStatus? { CheckStatus.combine(checks.map(\.status)) }
    var finishedCount: Int { checks.filter(\.status.isFinished).count }
}

enum MergeMethod: String, CaseIterable, Identifiable, Sendable {
    case merge, squash, rebase
    var id: String { rawValue }
    var label: String {
        switch self {
        case .merge: String(localized: "Merge-Commit erstellen")
        case .squash: String(localized: "Zusammenfassen (Squash)")
        case .rebase: String(localized: "Rebase und Fast-Forward")
        }
    }
}

enum ReviewVerdict: String, CaseIterable, Identifiable, Sendable {
    case comment, approve, requestChanges
    var id: String { rawValue }

    var label: String {
        switch self {
        case .comment: String(localized: "Nur kommentieren")
        case .approve: String(localized: "Genehmigen")
        case .requestChanges: String(localized: "Änderungen anfordern")
        }
    }

    var systemImage: String {
        switch self {
        case .comment: "text.bubble"
        case .approve: "checkmark.circle"
        case .requestChanges: "exclamationmark.bubble"
        }
    }
}

/// Abgegebenes Review einer Person (nur das jeweils letzte).
struct ForgeReview: Identifiable, Hashable, Sendable {
    var id: String { author }
    let author: String
    let verdict: ReviewVerdict
    let date: Date?
}

/// Stelle in einem Diff. `isOld` meint die linke, gelöschte Seite.
struct ReviewAnchor: Codable, Hashable, Sendable {
    var path: String
    var oldPath: String
    var line: Int
    var isOld: Bool
    /// Nummer auf der anderen Seite, wenn die Zeile unverändert ist (GitLab braucht beide).
    var otherLine: Int?
}

/// Unterhaltung an einer Codezeile.
struct ReviewThread: Identifiable, Hashable, Sendable {
    let id: String
    let path: String
    /// `nil`: Die Zeile gibt es im aktuellen Stand nicht mehr.
    let line: Int?
    let isOld: Bool
    var isResolved: Bool
    var comments: [ForgeComment]
    /// Erste Zeile, wenn sich der Kommentar auf mehrere bezieht.
    var startLine: Int? = nil
    /// Kennung zum Abschließen (nur GitHub).
    var nodeID: String? = nil
}

/// Noch nicht abgeschickter Kommentar.
struct ReviewDraft: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var anchor: ReviewAnchor
    var body: String
}

struct ForgeRelease: Hashable, Sendable {
    let name: String
    let url: URL?
}
