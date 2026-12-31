import Foundation

/// Stand eines Projekts auf dem Server, wie ihn Übersicht, Widgets und Mitteilungen nutzen.
struct ProjectFeedEntry: Codable {
    var date: Date
    /// Benutzername des verbundenen Kontos.
    var me: String
    var pulls: [ForgePullRequest]
    var issues: [ForgeIssue]
    /// Prüfungen des aktuellen Branches auf dem Server.
    var builds: ForgeCIStatus?
    var error: String?
    /// Urteile zu den eigenen Pull Requests: Nummer → „name:urteil“.
    var verdicts: [Int: [String]]?

    var buildState: CheckStatus? { builds?.overall }
}

/// Wofür es Mitteilungen gibt.
enum NotificationKind: String, CaseIterable, Identifiable {
    case buildFailed, buildFinished, reviewRequested, verdict, comment, issue, commits
    var id: String { rawValue }

    var label: String {
        switch self {
        case .buildFailed: String(localized: "Build fehlgeschlagen")
        case .buildFinished: String(localized: "Build erfolgreich")
        case .reviewRequested: String(localized: "Dein Review ist gefragt")
        case .verdict: String(localized: "Dein PR wurde geprüft")
        case .comment: String(localized: "Neue Kommentare")
        case .issue: String(localized: "Neue Issues")
        case .commits: String(localized: "Neue Commits")
        }
    }

    var systemImage: String {
        switch self {
        case .buildFailed: "xmark.circle"
        case .buildFinished: "checkmark.circle"
        case .reviewRequested: "eye"
        case .verdict: "checkmark.bubble"
        case .comment: "bubble.left"
        case .issue: "smallcircle.filled.circle"
        case .commits: "arrow.down.circle"
        }
    }
}

/// Etwas Neues seit dem letzten Abgleich.
struct FeedEvent: Equatable {
    let kind: NotificationKind
    /// Bleibt für dieselbe Sache gleich, damit eine neue Meldung die alte ersetzt.
    let key: String
    let title: String
    let body: String
    /// Nummer des Pull Requests oder Issues.
    var number: Int?
    /// Fehlgeschlagene Prüfung, die sich neu starten lässt.
    var check: ForgeCheck?

    /// Vergleicht zwei Stände desselben Projekts.
    static func changes(from old: ProjectFeedEntry, to new: ProjectFeedEntry) -> [FeedEvent] {
        var events: [FeedEvent] = []
        if let build = buildEvent(old.builds, new.builds) { events.append(build) }
        let me = new.me.lowercased()
        guard !me.isEmpty else { return events }

        for pull in new.pulls {
            let before = old.pulls.first { $0.number == pull.number }
            let asked = { (pull: ForgePullRequest) in pull.reviewers.contains { $0.lowercased() == me } }
            if asked(pull), !(before.map(asked) ?? false) {
                events.append(FeedEvent(kind: .reviewRequested, key: "review-\(pull.number)", title: String(localized: "\(pull.author) möchte dein Review"),
                                        body: pull.title, number: pull.number))
            }
            guard let before else { continue }
            let isMine = pull.author.lowercased() == me
            if isMine || asked(pull), pull.commentCount > before.commentCount {
                events.append(FeedEvent(kind: .comment, key: "comment-\(pull.number)", title: String(localized: "Neuer Kommentar"), body: pull.title, number: pull.number))
            }
            if isMine, let known = old.verdicts?[pull.number] {
                for entry in new.verdicts?[pull.number] ?? [] where !known.contains(entry) {
                    let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2, parts[0].lowercased() != me else { continue }
                    let text = parts[1] == "approve" ? String(localized: "hat genehmigt") : parts[1] == "requestChanges" ? String(localized: "möchte Änderungen") : String(localized: "hat kommentiert")
                    events.append(FeedEvent(kind: .verdict, key: "verdict-\(pull.number)", title: "\(parts[0]) \(text)", body: pull.title, number: pull.number))
                }
            }
        }
        for issue in new.issues {
            if let before = old.issues.first(where: { $0.number == issue.number }) {
                let involved = issue.author.lowercased() == me || issue.assignees.contains { $0.lowercased() == me }
                if involved, issue.commentCount > before.commentCount {
                    events.append(FeedEvent(kind: .comment, key: "comment-\(issue.number)", title: String(localized: "Neuer Kommentar"), body: issue.title, number: issue.number))
                }
            } else if let created = issue.createdAt, created > old.date, issue.author.lowercased() != me {
                events.append(FeedEvent(kind: .issue, key: "issue-\(issue.number)", title: String(localized: "Neues Issue von \(issue.author)"), body: issue.title, number: issue.number))
            }
        }
        return events
    }

    /// Nur melden, wenn seit dem letzten Mal wirklich etwas fertig geworden ist.
    private static func buildEvent(_ old: ForgeCIStatus?, _ new: ForgeCIStatus?) -> FeedEvent? {
        guard let old, let new, old.branch == new.branch, let state = new.overall, state.isFinished else { return nil }
        let known = Set(old.checks.filter(\.status.isFinished).map(\.id))
        guard new.checks.contains(where: { $0.status.isFinished && !known.contains($0.id) }) else { return nil }
        let place = new.branch.map { String(localized: " auf \($0)") } ?? ""
        switch state {
        case .failure:
            let failed = new.checks.filter { $0.status == .failure }
            return FeedEvent(kind: .buildFailed, key: "build", title: String(localized: "Build fehlgeschlagen"),
                             body: failed.prefix(3).map(\.name).joined(separator: ", ") + place, check: failed.first)
        case .success:
            return FeedEvent(kind: .buildFinished, key: "build", title: String(localized: "Build erfolgreich"),
                             body: (new.checks.count == 1 ? String(localized: "1 Prüfung") : String(localized: "\(new.checks.count) Prüfungen")) + place)
        default:
            return nil
        }
    }
}
