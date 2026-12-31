import Foundation

/// Bekannte Dienste für „Konto verbinden“.
enum AccountProvider: String, CaseIterable, Identifiable, Hashable {
    case github, gitlab, bitbucket, codeberg, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .bitbucket: "Bitbucket"
        case .codeberg: "Codeberg"
        case .custom: String(localized: "Eigener Server")
        }
    }

    var subtitle: String? { self == .custom ? String(localized: "Forgejo oder Gitea") : nil }

    /// Kurzzeichen für das runde Symbol (keine Markenlogos).
    var initial: String {
        switch self {
        case .github: "GH"
        case .gitlab: "GL"
        case .bitbucket: "BB"
        case .codeberg: "CB"
        case .custom: "…"
        }
    }

    var defaultHost: String? {
        switch self {
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        case .bitbucket: "bitbucket.org"
        case .codeberg: "codeberg.org"
        case .custom: nil
        }
    }

    /// Name des Dienstes im Internet, wenn es daneben auch eigene Server gibt.
    var cloudTitle: String { self == .github ? "GitHub.com" : self == .gitlab ? "GitLab.com" : title }

    /// Diesen Dienst gibt es auch auf eigenen Servern.
    var ownServerTitle: String? {
        switch self {
        case .github: "Enterprise Server"
        case .gitlab, .custom: String(localized: "Eigener Server")
        case .bitbucket, .codeberg: nil
        }
    }

    var defaultKind: OAuthKind {
        switch self {
        case .github: .github
        case .gitlab: .gitlab
        case .bitbucket: .bitbucket
        case .codeberg, .custom: .gitea
        }
    }

    /// Software, die auf dem Server laufen kann. Bei „Eigener Server“ probiert Kodri alle durch.
    var possibleKinds: [OAuthKind] { self == .custom ? [.gitea, .gitlab, .github] : [defaultKind] }

    /// Ordnet einen Hostnamen einem Dienst zu.
    static func detect(host: String) -> AccountProvider {
        let host = CredentialStore.normalizeHost(host)
        switch ForgeRepo.detectKind(host: host) {
        case .github: return .github
        case .gitlab: return .gitlab
        case .bitbucket: return .bitbucket
        case .gitea: return host == "codeberg.org" ? .codeberg : .custom
        case nil: return .custom
        }
    }
}

/// Name und E-Mail des angemeldeten Kontos – damit Commits automatisch den richtigen Autor bekommen.
struct AccountProfile: Sendable {
    let kind: OAuthKind
    let login: String
    let name: String?
    let email: String?

    /// Fragt das Profil beim Dienst ab. Bei mehreren möglichen Diensten gewinnt der erste, der antwortet.
    static func load(kinds: [OAuthKind], host: String, token: String) async throws -> AccountProfile {
        var failure: Error = GitError(String(localized: "Die Anmeldung wurde nicht akzeptiert."))
        for kind in kinds {
            do {
                return try await load(kind: kind, host: host, token: token)
            } catch let error as URLError {
                // Server nicht erreichbar: Die anderen Dienste zu probieren hilft nicht.
                throw error
            } catch {
                failure = error
            }
        }
        throw failure
    }

    private static func load(kind: OAuthKind, host: String, token: String) async throws -> AccountProfile {
        let client = ForgeClient(repo: ForgeRepo(kind: kind.forge, host: host, owner: "", name: ""), token: token)
        let json = try await client.object("user")
        let login = kind == .bitbucket
            ? json.optionalString("username") ?? Bitbucket.name(json)
            : json.optionalString("login") ?? json.string("username")
        guard !login.isEmpty else { throw GitError(String(localized: "Die Anmeldung wurde nicht akzeptiert.")) }
        let name = [json.string("name"), json.string("full_name"), json.string("display_name")].first { !$0.isEmpty }

        let email: String?
        switch kind {
        case .github:
            // Von GitHub empfohlene private Adresse – Commits werden trotzdem dem Konto zugeordnet.
            let hidden = "\(json.int("id"))+\(login)@users.noreply.\(host)"
            email = [json.string("email"), hidden].first { !$0.isEmpty }
        case .gitlab:
            email = [json.string("commit_email"), json.string("email")].first { !$0.isEmpty }
        case .bitbucket:
            let addresses = (try? await client.bitbucketList("user/emails")) ?? []
            email = addresses.first { $0.bool("is_primary") }?.optionalString("email")
        case .gitea:
            email = [json.string("email"), "\(login)@noreply.\(host)"].first { !$0.isEmpty }
        }
        return AccountProfile(kind: kind, login: login, name: name, email: email)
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
