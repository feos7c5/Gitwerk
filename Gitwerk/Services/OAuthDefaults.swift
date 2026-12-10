import Foundation

/// Fest eingebaute OAuth-Apps von Gitwerk. Ist hier eine Client-ID hinterlegt, müssen Nutzer nichts einrichten:
/// Sie tippen auf „Anmelden“, bestätigen im Browser – fertig.
///
/// Client-IDs sind öffentlich und kein Geheimnis (GitHub Device Flow und PKCE brauchen kein Client-Secret).
/// Einmalig als Entwickler registrieren und hier eintragen:
/// - GitHub:   github.com → Settings → Developer settings → OAuth Apps → New OAuth App,
///             Authorization callback URL: gitwerk://oauth-callback, danach „Generate a new client secret“
/// - GitLab:   gitlab.com → Preferences → Applications, Redirect-URI gitwerk://oauth-callback,
///             „Confidential“ AUS, Scopes: api read_repository write_repository read_user
/// - Codeberg: codeberg.org → Einstellungen → Anwendungen → OAuth2-Anwendung,
///             Redirect-URI gitwerk://oauth-callback, „Vertraulicher Client“ AUS
enum OAuthDefaults {
    static let githubClientID = ""
    /// GitHub verlangt auch bei Apps auf dem Gerät ein Client-Secret. Es lässt sich in einer App nicht geheim halten
    /// (GitHub weist selbst darauf hin); PKCE schützt den Ablauf zusätzlich. Die GitHub CLI macht es genauso.
    static let githubClientSecret = ""
    static let gitlabClientID = ""      // gilt für gitlab.com
    static let codebergClientID = ""    // gilt für codeberg.org

    /// Eingebaute Client-ID für einen Anbieter/Server oder nil.
    static func builtInClientID(for kind: OAuthKind, host: String) -> String? {
        let value: String
        switch (kind, host.lowercased()) {
        case (.github, _): value = githubClientID
        case (.gitlab, "gitlab.com"): value = gitlabClientID
        case (.gitea, "codeberg.org"): value = codebergClientID
        default: value = ""
        }
        return value.isEmpty ? nil : value
    }

    /// Seite beim Anbieter, auf der man einen Zugangsschlüssel (Token) erstellt – mit vorausgefüllten Rechten, wo möglich.
    static func tokenCreationURL(for kind: OAuthKind, host: String) -> URL? {
        switch kind {
        case .github:
            return URL(string: "https://github.com/settings/tokens/new?scopes=repo,workflow,read:user&description=Gitwerk")
        case .gitlab:
            return URL(string: "https://\(host)/-/user_settings/personal_access_tokens?name=Gitwerk&scopes=api,read_repository,write_repository,read_user")
        case .gitea:
            return URL(string: "https://\(host)/user/settings/applications")
        }
    }

    /// Kurzanleitung für die Token-Seite.
    static func tokenHint(for kind: OAuthKind) -> String {
        switch kind {
        case .github:
            "Auf der GitHub-Seite sind die nötigen Rechte schon angehakt. Ganz unten „Generate token“ tippen, den Schlüssel kopieren und hier einfügen."
        case .gitlab:
            "Auf der GitLab-Seite sind Name und Rechte schon ausgefüllt. „Create token“ tippen, den Schlüssel kopieren und hier einfügen."
        case .gitea:
            "Unter „Zugriffstoken generieren“ einen Namen eingeben, bei „repository“ und „issue“ Lesen und Schreiben wählen, „Token generieren“ tippen, kopieren und hier einfügen."
        }
    }
}
