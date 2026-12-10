import CryptoKit
import Foundation
import Security

/// Unterstützte OAuth-Anbieter.
enum OAuthKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case github, gitlab, gitea

    var id: String { rawValue }

    var label: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .gitea: "Codeberg / Forgejo / Gitea"
        }
    }

    var defaultHost: String {
        switch self {
        case .github: "github.com"
        case .gitlab: "gitlab.com"
        case .gitea: "codeberg.org"
        }
    }

    /// Wo man die OAuth-App registriert (Callback: gitwerk://oauth-callback).
    var registrationHint: String {
        switch self {
        case .github:
            "GitHub → Settings → Developer settings → OAuth Apps → New OAuth App. „Enable Device Flow“ aktivieren. Die Client-ID hier eintragen."
        case .gitlab:
            "GitLab → Preferences → Applications. Redirect-URI: gitwerk://oauth-callback, „Confidential“ deaktivieren, Scopes: api, read_repository, write_repository, read_user."
        case .gitea:
            "Codeberg/Forgejo/Gitea → Einstellungen → Anwendungen → OAuth2-Anwendung. Redirect-URI: gitwerk://oauth-callback, „Vertraulicher Client“ deaktivieren."
        }
    }
}

struct OAuthToken: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    let kind: OAuthKind
    let host: String
    let clientID: String

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow < 60
    }
}

struct DeviceCode: Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURL: URL
    let interval: Int
    let expiresIn: Int
}

enum OAuthService {
    static let redirectURI = "gitwerk://oauth-callback"
    static let callbackScheme = "gitwerk"

    // MARK: Client-IDs (in den Einstellungen änderbar)

    /// Eigene Client-ID (Erweitert) oder die in Gitwerk eingebaute.
    static func clientID(for kind: OAuthKind, host: String) -> String {
        let custom = UserDefaults.standard.string(forKey: "oauth.client.\(kind.rawValue).\(host.lowercased())") ?? ""
        if !custom.isEmpty { return custom }
        return OAuthDefaults.builtInClientID(for: kind, host: host.lowercased()) ?? ""
    }

    /// Nur die selbst eingetragene Client-ID.
    static func customClientID(for kind: OAuthKind, host: String) -> String {
        UserDefaults.standard.string(forKey: "oauth.client.\(kind.rawValue).\(host.lowercased())") ?? ""
    }

    static func setClientID(_ value: String, for kind: OAuthKind, host: String) {
        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespacesAndNewlines),
                                  forKey: "oauth.client.\(kind.rawValue).\(host.lowercased())")
    }

    // MARK: Token-Speicher

    private static let service = "de.gitwerk.oauth"

    static func loadToken(for accountID: UUID) -> OAuthToken? {
        guard let data = Keychain.read(service: service, account: accountID.uuidString) else { return nil }
        return try? JSONDecoder().decode(OAuthToken.self, from: data)
    }

    static func saveToken(_ token: OAuthToken, for accountID: UUID) {
        if let data = try? JSONEncoder().encode(token) {
            Keychain.write(data, service: service, account: accountID.uuidString)
        }
    }

    static func deleteToken(for accountID: UUID) {
        Keychain.delete(service: service, account: accountID.uuidString)
    }

    /// Liefert ein gültiges Token, erneuert es bei Bedarf (synchron, nicht auf dem Main-Thread aufrufen).
    static func validToken(for accountID: UUID) -> OAuthToken? {
        guard var token = loadToken(for: accountID) else { return nil }
        if token.isExpired, let refreshed = try? refreshSync(token) {
            token = refreshed
            saveToken(token, for: accountID)
        }
        return token
    }

    // MARK: GitHub Device Flow

    static func githubDeviceCode(clientID: String) async throws -> DeviceCode {
        let json = try await postForm("https://github.com/login/device/code",
                                      ["client_id": clientID, "scope": "repo read:user workflow"])
        guard let device = json["device_code"] as? String,
              let user = json["user_code"] as? String,
              let uri = (json["verification_uri"] as? String).flatMap(URL.init(string:)) else {
            throw GitError((json["error_description"] as? String) ?? "GitHub hat keinen Gerätecode geliefert.")
        }
        return DeviceCode(deviceCode: device, userCode: user, verificationURL: uri,
                          interval: (json["interval"] as? Int) ?? 5, expiresIn: (json["expires_in"] as? Int) ?? 900)
    }

    static func githubPoll(clientID: String, code: DeviceCode) async throws -> OAuthToken {
        var interval = code.interval
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            let json = try await postForm("https://github.com/login/oauth/access_token", [
                "client_id": clientID,
                "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])
            if let token = json["access_token"] as? String {
                return OAuthToken(accessToken: token, refreshToken: json["refresh_token"] as? String,
                                  expiresAt: (json["expires_in"] as? Int).map { Date().addingTimeInterval(TimeInterval($0)) },
                                  kind: .github, host: "github.com", clientID: clientID)
            }
            switch json["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            case "expired_token": throw GitError("Der Code ist abgelaufen. Bitte erneut versuchen.")
            case "access_denied": throw GitError("Anmeldung abgebrochen.")
            default: throw GitError((json["error_description"] as? String) ?? "GitHub-Anmeldung fehlgeschlagen.")
            }
        }
        throw GitError("Der Code ist abgelaufen. Bitte erneut versuchen.")
    }

    /// GitHub verlangt beim Code-Tausch das Client-Secret der eingebauten OAuth-App (wie z. B. auch die GitHub CLI).
    static func clientSecret(for kind: OAuthKind, clientID: String) -> String? {
        guard kind == .github, clientID == OAuthDefaults.githubClientID,
              !OAuthDefaults.githubClientSecret.isEmpty else { return nil }
        return OAuthDefaults.githubClientSecret
    }

    /// Kann sich der Nutzer mit einem Tipp im Browser anmelden (Seite „Gitwerk autorisieren“)?
    static func supportsBrowserLogin(kind: OAuthKind, clientID: String) -> Bool {
        guard !clientID.isEmpty else { return false }
        return kind != .github || clientSecret(for: kind, clientID: clientID) != nil
    }

    // MARK: Authorization Code + PKCE (GitHub, GitLab, Gitea/Forgejo/Codeberg)

    struct PKCERequest: Sendable {
        let url: URL
        let verifier: String
        let state: String
    }

    static func makeAuthorizationRequest(kind: OAuthKind, host: String, clientID: String) throws -> PKCERequest {
        let verifier = randomURLSafe(32)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let state = randomURLSafe(16)
        let path = kind == .gitlab ? "/oauth/authorize" : "/login/oauth/authorize"
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "allow_signup", value: "true"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        if kind == .gitlab {
            items.append(URLQueryItem(name: "scope", value: "api read_repository write_repository read_user"))
        } else if kind == .github {
            items.append(URLQueryItem(name: "scope", value: "repo read:user workflow"))
        }
        components.queryItems = items
        guard let url = components.url else { throw GitError("Ungültiger Server.") }
        return PKCERequest(url: url, verifier: verifier, state: state)
    }

    static func exchange(kind: OAuthKind, host: String, clientID: String, callback: URL, request: PKCERequest) async throws -> OAuthToken {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw GitError("Anmeldung abgelehnt: \(error)")
        }
        guard items.first(where: { $0.name == "state" })?.value == request.state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw GitError("Ungültige Antwort des Servers.")
        }
        var fields: [String: String] = [
            "client_id": clientID,
            "code": code,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI,
            "code_verifier": request.verifier,
        ]
        if let secret = clientSecret(for: kind, clientID: clientID) { fields["client_secret"] = secret }
        let json = try await postForm(tokenURL(kind: kind, host: host), fields)
        return try token(from: json, kind: kind, host: host, clientID: clientID)
    }

    static func refreshSync(_ token: OAuthToken) throws -> OAuthToken {
        guard let refresh = token.refreshToken else { throw GitError("Kein Refresh-Token.") }
        var request = URLRequest(url: URL(string: tokenURL(kind: token.kind, host: token.host))!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var fields: [String: String] = [
            "client_id": token.clientID,
            "refresh_token": refresh,
            "grant_type": "refresh_token",
            "redirect_uri": redirectURI,
        ]
        if let secret = clientSecret(for: token.kind, clientID: token.clientID) { fields["client_secret"] = secret }
        request.httpBody = formBody(fields)
        let (data, _) = try HTTP.send(request, timeout: 30)
        let json = ((try JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        var refreshed = try self.token(from: json, kind: token.kind, host: token.host, clientID: token.clientID)
        if refreshed.refreshToken == nil { refreshed.refreshToken = refresh }
        return refreshed
    }

    /// Ermittelt den Benutzernamen zum Token.
    static func username(kind: OAuthKind, host: String, accessToken: String) async throws -> String {
        let urlString: String
        switch kind {
        case .github: urlString = "https://api.github.com/user"
        case .gitlab: urlString = "https://\(host)/api/v4/user"
        case .gitea: urlString = "https://\(host)/api/v1/user"
        }
        var request = URLRequest(url: URL(string: urlString)!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = ((try JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        guard let name = (json["login"] as? String) ?? (json["username"] as? String) else {
            throw GitError("Benutzername konnte nicht ermittelt werden.")
        }
        return name
    }

    /// Benutzername für Git über HTTPS (GitLab erwartet "oauth2").
    static func gitUsername(for kind: OAuthKind, login: String) -> String {
        kind == .gitlab ? "oauth2" : login
    }

    // MARK: Helfer

    private static func tokenURL(kind: OAuthKind, host: String) -> String {
        switch kind {
        case .github: "https://github.com/login/oauth/access_token"
        case .gitlab: "https://\(host)/oauth/token"
        case .gitea: "https://\(host)/login/oauth/access_token"
        }
    }

    private static func token(from json: [String: Any], kind: OAuthKind, host: String, clientID: String) throws -> OAuthToken {
        guard let access = json["access_token"] as? String else {
            throw GitError((json["error_description"] as? String) ?? (json["error"] as? String) ?? "Kein Token erhalten.")
        }
        let expires = (json["expires_in"] as? Int).map { Date().addingTimeInterval(TimeInterval($0)) }
        return OAuthToken(accessToken: access, refreshToken: json["refresh_token"] as? String, expiresAt: expires,
                          kind: kind, host: host, clientID: clientID)
    }

    private static func postForm(_ urlString: String, _ fields: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw GitError("Ungültige Adresse.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(fields)
        let (data, _) = try await URLSession.shared.data(for: request)
        return ((try JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    private static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    private static func randomURLSafe(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes).base64URLEncoded
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
