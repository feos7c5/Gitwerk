import Foundation

/// Beiträge je Tag eines verbundenen Accounts – die Zahlen hinter der Heatmap.
extension ForgeClient {
    /// Zugriff auf den Server eines Accounts, ohne ein bestimmtes Projekt.
    init?(account: HostAccount) {
        let host = CredentialStore.normalizeHost(account.host)
        let kind: ForgeKind
        switch account.oauthKind {
        case .github: kind = .github
        case .gitlab: kind = .gitlab
        case .bitbucket: kind = .bitbucket
        case .gitea: kind = .gitea
        case nil:
            guard let detected = ForgeRepo.detectKind(host: host) else { return nil }
            kind = detected
        }
        let secret = account.isOAuth ? OAuthService.validToken(for: account.id)?.accessToken : CredentialStore.readToken(for: account.id)
        guard let secret else { return nil }
        self.init(repo: ForgeRepo(kind: kind, host: host, owner: "", name: ""), token: secret)
    }

    /// Schlüssel ist die Tagesnummer (`WidgetSnapshot.day`).
    func contributions(since start: Date) async throws -> [Int: Int] {
        var result: [Int: Int] = [:]
        switch repo.kind {
        case .github:
            let query = "query { viewer { contributionsCollection { contributionCalendar { weeks { contributionDays { date contributionCount } } } } } }"
            let answer = try await sendObject("graphql", method: "POST", json: ["query": query])
            let weeks = answer.object("data").object("viewer").object("contributionsCollection").object("contributionCalendar").array("weeks")
            guard !weeks.isEmpty else { throw GitError(String(localized: "Unerwartete Antwort vom Server.")) }
            for entry in weeks.flatMap({ $0.array("contributionDays") }) {
                let parts = entry.string("date").split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3,
                      let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
                else { continue }
                result[WidgetSnapshot.day(date), default: 0] += entry.int("contributionCount")
            }
        case .bitbucket:
            // Bitbucket nennt keine Beiträge; gezählt werden die Commits auf dem Gerät.
            throw GitError(String(localized: "Nicht unterstützt."))
        case .gitea:
            let name = try await currentUser()
            for entry in try await list("users/\(name)/heatmap") {
                let date = Date(timeIntervalSince1970: TimeInterval(entry.int("timestamp")))
                if date >= start { result[WidgetSnapshot.day(date), default: 0] += entry.int("contributions") }
            }
        case .gitlab:
            let day = start.formatted(.iso8601.year().month().day())
            for page in 1...20 {
                let events = try await list("events?after=\(day)&per_page=100&page=\(page)")
                for event in events {
                    guard let date = event.date("created_at") else { continue }
                    result[WidgetSnapshot.day(date), default: 0] += 1
                }
                if events.count < 100 { break }
            }
        }
        return result
    }
}
