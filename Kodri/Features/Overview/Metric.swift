import SwiftUI

/// Kennzahl auf der Startseite. Jede führt zu ihrer Aufteilung.
enum Metric: String, CaseIterable, Identifiable, Hashable {
    case issues, pulls, builds, commits, changes, sync
    var id: String { rawValue }

    var title: String {
        switch self {
        case .issues: "Issues"
        case .pulls: "Pull Requests"
        case .builds: "Builds"
        case .commits: "Commits"
        case .changes: String(localized: "Änderungen")
        case .sync: "Sync"
        }
    }

    var systemImage: String {
        switch self {
        case .issues: "smallcircle.filled.circle"
        case .pulls: "arrow.triangle.pull"
        case .builds: "hammer"
        case .commits: "clock.arrow.circlepath"
        case .changes: "plusminus.circle"
        case .sync: "arrow.up.arrow.down"
        }
    }

    /// Diese Zahlen kommen vom Server und brauchen ein verbundenes Konto.
    var needsAccount: Bool { [.issues, .pulls, .builds].contains(self) }
}

/// Review-Stand eines Pull Requests aus eigener Sicht. Jeder zählt genau einmal.
enum PullGroup: String, CaseIterable, Identifiable, Hashable {
    case waiting, mine, draft, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .waiting: String(localized: "Dein Review ist gefragt")
        case .mine: String(localized: "Von dir")
        case .draft: String(localized: "Entwürfe")
        case .other: String(localized: "Von anderen")
        }
    }

    var systemImage: String {
        switch self {
        case .waiting: "eye"
        case .mine: "person"
        case .draft: "pencil"
        case .other: "person.2"
        }
    }

    init(_ item: Located<ForgePullRequest>) {
        let pull = item.value
        if !item.me.isEmpty, pull.reviewers.contains(where: { $0.lowercased() == item.me }) {
            self = .waiting
        } else if !item.me.isEmpty, pull.author.lowercased() == item.me {
            self = .mine
        } else {
            self = pull.isDraft ? .draft : .other
        }
    }
}

/// Eintrag zusammen mit dem Projekt, zu dem er gehört.
struct Located<Value: Identifiable>: Identifiable {
    let repository: RepositorySummary
    let kind: ForgeKind
    /// Eigener Benutzername in Kleinbuchstaben.
    let me: String
    let value: Value
    var id: String { "\(repository.url.path)#\(value.id)" }
}

extension ProjectFeed {
    func pulls(in repositories: [RepositorySummary]) -> [Located<ForgePullRequest>] {
        located(repositories) { $0.pulls }
            .sorted { ($0.value.updatedAt ?? .distantPast) > ($1.value.updatedAt ?? .distantPast) }
    }

    func issues(in repositories: [RepositorySummary]) -> [Located<ForgeIssue>] {
        located(repositories) { $0.issues }
            .sorted { ($0.value.createdAt ?? .distantPast) > ($1.value.createdAt ?? .distantPast) }
    }

    private func located<Value: Identifiable>(_ repositories: [RepositorySummary],
                                              _ values: (Entry) -> [Value]) -> [Located<Value>] {
        repositories.flatMap { repository -> [Located<Value>] in
            guard let entry = self.entry(for: repository) else { return [] }
            let kind = repository.remoteURL.flatMap { ForgeRepo.parse(remoteURL: $0)?.kind } ?? .github
            let me = entry.me.lowercased()
            return values(entry).map { Located(repository: repository, kind: kind, me: me, value: $0) }
        }
    }

    /// Commits eines Projekts an einem Tag (`WidgetSnapshot.day`).
    func commitCount(_ repository: RepositorySummary, on day: Int) -> Int {
        guard let activity = activities[repository.url.path] else { return 0 }
        return activity.value(activity.all, on: day)
    }

    /// Die letzten sieben Tage, heute zuletzt.
    static var week: [Int] {
        let today = WidgetSnapshot.day(.now)
        return Array((today - 6)...today)
    }
}

/// Zeile einer Aufteilung: Name, Balken im Verhältnis zum größten Wert, Zahl.
struct BreakdownRow: View {
    let title: String
    var detail: String?
    var systemImage: String?
    let count: Int
    let maximum: Int
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(color).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if let detail {
                    Text(detail).font(.rowDetail).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Capsule()
                .fill(color)
                .frame(width: max(6, 80 * CGFloat(count) / CGFloat(max(maximum, 1))), height: 6)
            Text("\(count)")
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(count)")
    }
}
