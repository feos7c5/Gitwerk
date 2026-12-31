import Foundation
import Observation
import Security

/// Ein gespeicherter HTTPS-Zugang (z. B. GitHub-Benutzer + Personal Access Token).
struct HostAccount: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var host: String
    var username: String
    /// Gesetzt, wenn der Zugang per OAuth angemeldet wurde (Token in der Keychain, wird erneuert).
    var oauthKind: OAuthKind?

    /// „server/name“ – in Übersicht und Widgets verwendet.
    var feedID: String { "\(CredentialStore.normalizeHost(host))/\(username)" }

    var isOAuth: Bool { oauthKind != nil }
}

/// Verwaltet Zugänge. Metadaten liegen in UserDefaults, Tokens ausschließlich in der Keychain.
@MainActor
@Observable
final class CredentialStore {
    nonisolated private static let defaultsKey = "kodri.accounts"
    nonisolated static let keychainService = "de.kodri.tokens"

    private(set) var accounts: [HostAccount] = []
    /// Konten, deren Anmeldung der Server nicht mehr annimmt.
    private(set) var rejected: Set<UUID> = []

    init() {
        SettingsVault.restoreIfNeeded()
        accounts = Self.loadAccounts()
    }

    /// Ein Konto ist dasselbe, wenn Server und Benutzername übereinstimmen.
    nonisolated static func isSameAccount(_ lhs: HostAccount, _ rhs: HostAccount) -> Bool {
        normalizeHost(lhs.host) == normalizeHost(rhs.host)
            && lhs.username.lowercased() == rhs.username.lowercased()
    }

    func save(account: HostAccount, token: String?) {
        var normalized = account
        normalized.host = Self.normalizeHost(account.host)
        let replaced = accounts.filter { $0.id != normalized.id && Self.isSameAccount($0, normalized) }
        for old in replaced {
            Self.deleteToken(for: old.id)
            OAuthService.deleteToken(for: old.id)
        }
        accounts.removeAll { old in replaced.contains { $0.id == old.id } }
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = normalized
        } else {
            accounts.append(normalized)
        }
        rejected.remove(normalized.id)
        if let token, !token.isEmpty {
            Self.writeToken(token, for: normalized.id)
        }
        persist()
    }

    func delete(_ account: HostAccount) {
        accounts.removeAll { $0.id == account.id }
        Self.deleteToken(for: account.id)
        OAuthService.deleteToken(for: account.id)
        persist()
    }

    /// Fragt bei jedem Server nach, ob die Anmeldung noch gilt. Ohne Netz bleibt alles, wie es war.
    func check() async {
        for account in accounts {
            let isRejected = await Task.detached { () -> Bool? in
                guard let client = ForgeClient(account: account) else { return nil }
                do {
                    _ = try await client.currentUser()
                    return false
                } catch let error as ForgeError {
                    return error.status == 401 ? true : nil
                } catch {
                    return nil
                }
            }.value
            guard let isRejected else { continue }
            if isRejected { rejected.insert(account.id) } else { rejected.remove(account.id) }
        }
    }

    func needsLogin(_ account: HostAccount) -> Bool { !Self.hasToken(account) || rejected.contains(account.id) }

    nonisolated static func hasToken(_ account: HostAccount) -> Bool {
        account.isOAuth ? OAuthService.loadToken(for: account.id) != nil : readToken(for: account.id) != nil
    }

    /// Speichert einen per OAuth angemeldeten Zugang.
    func saveOAuth(kind: OAuthKind, host: String, login: String, token: OAuthToken) {
        let normalizedHost = Self.normalizeHost(host)
        let existing = accounts.first {
            Self.normalizeHost($0.host) == normalizedHost && $0.username.lowercased() == login.lowercased() && $0.isOAuth
        }
        let account = HostAccount(id: existing?.id ?? UUID(), host: normalizedHost, username: login, oauthKind: kind)
        OAuthService.saveToken(token, for: account.id)
        save(account: account, token: nil)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        SettingsVault.backup()
    }

    nonisolated static func loadAccounts() -> [HostAccount] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([HostAccount].self, from: data) else { return [] }
        return decoded
    }

    /// Sucht passende Zugangsdaten für eine Remote-URL und erneuert sie bei Bedarf übers Netz. Nicht auf dem Hauptthread aufrufen.
    nonisolated static func credential(forRemoteURL urlString: String) -> GitCredential? {
        guard let account = account(forRemoteURL: urlString, in: loadAccounts()) else { return nil }
        if let kind = account.oauthKind {
            guard let token = OAuthService.validToken(for: account.id) else { return nil }
            return GitCredential(username: OAuthService.gitUsername(for: kind, login: account.username), secret: token.accessToken)
        }
        guard let token = readToken(for: account.id) else { return nil }
        let username = normalizeHost(account.host) == "bitbucket.org" ? "x-bitbucket-api-token-auth" : account.username
        return GitCredential(username: username, secret: token)
    }

    /// Gibt es für diesen Server ein Konto mit gespeichertem Token? Fragt nicht im Netz nach.
    nonisolated static func hasCredential(forHost host: String) -> Bool {
        account(forRemoteURL: "https://\(host)/", in: loadAccounts()).map(hasToken) ?? false
    }

    /// Account, über den ein Projekt läuft: der Benutzer aus der Adresse, sonst der erste für diesen Server.
    nonisolated static func account(forRemoteURL urlString: String, in accounts: [HostAccount]) -> HostAccount? {
        guard let host = ForgeRepo.host(of: urlString) else { return nil }
        let candidates = accounts.filter { normalizeHost($0.host) == host }
        let user = URLComponents(string: urlString)?.user
        return candidates.first { $0.username == user } ?? candidates.first
    }

    /// Gibt es für diesen Server ein verbundenes Konto? Darf von jedem Thread aufgerufen werden.
    nonisolated static func hasAccount(forHost host: String) -> Bool {
        let normalized = normalizeHost(host)
        return loadAccounts().contains { normalizeHost($0.host) == normalized }
    }

    nonisolated static func normalizeHost(_ input: String) -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let components = URLComponents(string: value), let host = components.host {
            value = host
        }
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        return value
    }

    nonisolated static func readToken(for id: UUID) -> String? {
        Keychain.read(service: keychainService, account: id.uuidString).flatMap { String(data: $0, encoding: .utf8) }
    }

    nonisolated static func writeToken(_ token: String, for id: UUID) {
        Keychain.write(Data(token.utf8), service: keychainService, account: id.uuidString)
    }

    nonisolated static func deleteToken(for id: UUID) {
        Keychain.delete(service: keychainService, account: id.uuidString)
    }
}
