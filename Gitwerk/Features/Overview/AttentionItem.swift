import SwiftUI

/// Etwas, das Aufmerksamkeit braucht – quer über alle Projekte.
struct AttentionItem: Identifiable {
    enum Kind: Int {
        // Reihenfolge = Dringlichkeit
        case conflict, buildFailed, review, incoming, assigned, outgoing, uncommitted
    }

    enum Target {
        case section(RepositorySection)
        case pull(ForgePullRequest)
        case issue(ForgeIssue)
        case builds
        case incoming
    }

    /// Enthält den Zustand: Ändert sich etwas, taucht ein abgehakter Eintrag wieder auf.
    let id: String
    let kind: Kind
    let repository: RepositorySummary
    let title: String
    let detail: String
    let target: Target

    var systemImage: String {
        switch kind {
        case .conflict: "exclamationmark.triangle.fill"
        case .buildFailed: "xmark.circle.fill"
        case .review: "eye.fill"
        case .incoming: "arrow.down.circle.fill"
        case .assigned: "smallcircle.filled.circle"
        case .outgoing: "arrow.up.circle.fill"
        case .uncommitted: "pencil.circle.fill"
        }
    }

    var color: Color {
        switch kind {
        case .conflict: Theme.conflicted
        case .buildFailed: Theme.deleted
        case .review: Theme.typeChange
        case .incoming: Theme.renamed
        case .assigned: Theme.added
        case .outgoing: Theme.renamed
        case .uncommitted: Theme.modified
        }
    }

    @MainActor
    static func collect(_ repositories: [RepositorySummary], feed: ProjectFeed) -> [AttentionItem] {
        var items: [AttentionItem] = []
        for repository in repositories {
            let head = repository.head, path = repository.url.path
            func add(_ kind: Kind, _ state: String, _ title: String, _ detail: String, _ target: Target) {
                items.append(AttentionItem(id: "\(path)|\(kind)|\(state)", kind: kind, repository: repository, title: title, detail: detail, target: target))
            }
            if let label = head.state.label {
                add(.conflict, head.state.rawValue, label, "Erst abschließen oder abbrechen", .section(.changes))
            }
            if head.behind > 0 {
                add(.incoming, "\(head.behind)-\(head.shortSHA ?? "")", head.behind == 1 ? "1 neuer Commit" : "\(head.behind) neue Commits",
                    "von \(head.upstream ?? "Server")", .incoming)
            }
            if head.ahead > 0 {
                add(.outgoing, "\(head.ahead)-\(head.shortSHA ?? "")", head.ahead == 1 ? "1 Commit nicht gepusht" : "\(head.ahead) Commits nicht gepusht",
                    head.displayName, .section(.history))
            }
            if repository.changeCount > 0 {
                add(.uncommitted, "\(repository.changeCount)", repository.changeCount == 1 ? "1 offene Änderung" : "\(repository.changeCount) offene Änderungen",
                    head.displayName, .section(.changes))
            }
            guard let entry = feed.entry(for: repository) else { continue }
            if entry.buildState == .failure {
                let failed = entry.builds?.checks.filter { $0.status == .failure } ?? []
                add(.buildFailed, failed.map(\.id).joined(separator: ","), "Build fehlgeschlagen", failed.map(\.name).joined(separator: ", "), .builds)
            }
            let me = entry.me.lowercased()
            guard !me.isEmpty else { continue }
            for pull in entry.pulls where pull.reviewers.contains(where: { $0.lowercased() == me }) {
                add(.review, "\(pull.number)-\(pull.headSHA ?? "")", pull.title, "Dein Review ist gefragt · \(pull.author)", .pull(pull))
            }
            for issue in entry.issues where issue.assignees.contains(where: { $0.lowercased() == me }) {
                add(.assigned, "\(issue.number)", issue.title, "Dir zugewiesen · #\(issue.number)", .issue(issue))
            }
        }
        return items.sorted {
            $0.kind.rawValue != $1.kind.rawValue ? $0.kind.rawValue < $1.kind.rawValue
                : $0.repository.name.localizedStandardCompare($1.repository.name) == .orderedAscending
        }
    }
}

struct AttentionRow: View {
    let item: AttentionItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.systemImage)
                .font(.title3)
                .foregroundStyle(item.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(2)
                Text("\(item.repository.name) · \(item.detail)")
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
