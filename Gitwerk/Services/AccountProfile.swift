import Foundation

/// Die Dienste, mit denen man ein Konto verbinden kann.
enum AccountProvider: String, CaseIterable, Identifiable, Hashable {
    case github, gitlab, codeberg, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .codeberg: "Codeberg"
        case .custom: "Eigener Server"
        }
    }

    var subtitle: String {
        switch self {
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        case .codeberg: "codeberg.org"
        case .custom: "Forgejo, Gitea oder GitLab – selbst betrieben"
        }
    }

    /// Kurzzeichen für das runde Symbol (keine Markenlogos).
    var initial: String {
        switch self {
        case .github: "GH"
        case .gitlab: "GL"
        case .codeberg: "CB"
        case .custom: "…"
        }
    }

    var defaultHost: String? {
        switch self {
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        case .codeberg: "codeberg.org"
        case .custom: nil
        }
    }

    var defaultKind: OAuthKind {
        switch self {
        case .github: .github
        case .gitlab: .gitlab
        case .codeberg, .custom: .gitea
        }
    }

    /// Ordnet einen Hostnamen einem Dienst zu.
    static func detect(host: String) -> AccountProvider {
        switch CredentialStore.normalizeHost(host) {
        case "github.com": .github
        case "gitlab.com": .gitlab
        case "codeberg.org": .codeberg
        default: .custom
        }
    }
}

/// Name und E-Mail des angemeldeten Kontos – damit Commits automatisch den richtigen Autor bekommen.
struct AccountProfile: Sendable {
    let login: String
    let name: String?
    let email: String?

    /// Fragt das Profil beim Dienst ab.
    static func load(kind: OAuthKind, host: String, token: String) async throws -> AccountProfile {
        let urlString: String
        switch kind {
        case .github: urlString = "https://api.github.com/user"
        case .gitlab: urlString = "https://\(host)/api/v4/user"
        case .gitea: urlString = "https://\(host)/api/v1/user"
        }
        guard let url = URL(string: urlString) else { throw GitError("Ungültiger Server.") }

        var json = try await fetch(url, authorization: "Bearer \(token)")
        if json["login"] == nil && json["username"] == nil && kind == .gitea {
            // Ältere Gitea-Versionen erwarten „token …“
            json = try await fetch(url, authorization: "token \(token)")
        }
        let loginValue: String? = (json["login"] as? String) ?? (json["username"] as? String)
        guard let login = loginValue, !login.isEmpty else {
            throw GitError("Die Anmeldung wurde nicht akzeptiert.")
        }

        let rawName: String? = (json["name"] as? String) ?? (json["full_name"] as? String)
        let name = (rawName?.isEmpty == false) ? rawName : nil

        var email: String?
        switch kind {
        case .github:
            if let publicEmail = json["email"] as? String, !publicEmail.isEmpty {
                email = publicEmail
            } else if let id = json["id"] as? Int {
                // Von GitHub empfohlene private Adresse – Commits werden trotzdem dem Konto zugeordnet.
                email = "\(id)+\(login)@users.noreply.github.com"
            }
        case .gitlab:
            let commitEmail: String? = json["commit_email"] as? String
            let mainEmail: String? = json["email"] as? String
            email = [commitEmail, mainEmail].compactMap { $0 }.first { !$0.isEmpty }
        case .gitea:
            let mainEmail: String? = json["email"] as? String
            email = (mainEmail?.isEmpty == false) ? mainEmail : "\(login)@noreply.\(host)"
        }
        return AccountProfile(login: login, name: name, email: email)
    }

    private static func fetch(_ url: URL, authorization: String) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Gitwerk", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        let object = try? JSONSerialization.jsonObject(with: data)
        let json: [String: Any] = (object as? [String: Any]) ?? [:]
        return json
    }

    /// Trägt Name und E-Mail als Commit-Autor ein, falls noch nichts eingetragen ist.
    @MainActor
    func fillIdentityIfEmpty(_ settings: AppSettings) {
        if settings.authorName.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.authorName = name ?? login
        }
        if settings.authorEmail.trimmingCharacters(in: .whitespaces).isEmpty, let email {
            settings.authorEmail = email
        }
    }
}
