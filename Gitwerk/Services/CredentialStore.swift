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

    var isOAuth: Bool { oauthKind != nil }
}

/// Verwaltet Zugänge. Metadaten liegen in UserDefaults, Tokens ausschließlich in der Keychain.
@MainActor
@Observable
final class CredentialStore {
    nonisolated private static let defaultsKey = "gitwerk.accounts"
    nonisolated private static let keychainService = "de.gitwerk.tokens"

    private(set) var accounts: [HostAccount] = []

    init() {
        SettingsVault.restoreIfNeeded()
        accounts = Self.loadAccounts()
        removeDuplicates()
    }

    /// Ein Konto ist dasselbe, wenn Server und Benutzername übereinstimmen.
    nonisolated static func isSameAccount(_ lhs: HostAccount, _ rhs: HostAccount) -> Bool {
        normalizeHost(lhs.host) == normalizeHost(rhs.host)
            && lhs.username.lowercased() == rhs.username.lowercased()
    }

    /// Ältere Versionen haben bei jedem erneuten Verbinden einen weiteren Eintrag angelegt.
    /// Behalten wird jeweils der neueste.
    private func removeDuplicates() {
        var kept: [HostAccount] = []
        var removed: [HostAccount] = []
        for account in accounts.reversed() {
            if kept.contains(where: { Self.isSameAccount($0, account) }) {
                removed.append(account)
            } else {
                kept.insert(account, at: 0)
            }
        }
        guard !removed.isEmpty else { return }
        for account in removed {
            Self.deleteToken(for: account.id)
            OAuthService.deleteToken(for: account.id)
        }
        accounts = kept
        persist()
    }

    func save(account: HostAccount, token: String?) {
        var normalized = account
        normalized.host = Self.normalizeHost(account.host)
        // Dasselbe Konto erneut verbunden: den alten Eintrag ersetzen statt einen weiteren anzulegen.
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

    func hasToken(_ account: HostAccount) -> Bool {
        if account.isOAuth { return OAuthService.loadToken(for: account.id) != nil }
        return Self.readToken(for: account.id) != nil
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
        // Konten sofort sichern, damit sie auch eine Neuinstallation überstehen.
        SettingsVault.backup()
    }

    // MARK: Thread-sicherer Zugriff für Git-Callbacks

    nonisolated static func loadAccounts() -> [HostAccount] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([HostAccount].self, from: data) else { return [] }
        return decoded
    }

    /// Sucht passende Zugangsdaten für eine Remote-URL. Darf von jedem Thread aufgerufen werden.
    nonisolated static func credential(forRemoteURL urlString: String) -> GitCredential? {
        guard let components = URLComponents(string: urlString), let host = components.host?.lowercased() else {
            return nil
        }
        let embeddedUser = components.user
        let candidates = loadAccounts().filter { normalizeHost($0.host) == host }
        let account = candidates.first { $0.username == embeddedUser } ?? candidates.first
        guard let account else { return nil }
        if let kind = account.oauthKind {
            guard let token = OAuthService.validToken(for: account.id) else { return nil }
            return GitCredential(username: OAuthService.gitUsername(for: kind, login: account.username),
                                 secret: token.accessToken)
        }
        guard let token = readToken(for: account.id) else { return nil }
        return GitCredential(username: account.username, secret: token)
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

    // MARK: Keychain

    private nonisolated static func baseQuery(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: id.uuidString,
        ]
    }

    nonisolated static func readToken(for id: UUID) -> String? {
        var query = baseQuery(for: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func writeToken(_ token: String, for id: UUID) {
        let data = Data(token.utf8)
        let query = baseQuery(for: id)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    nonisolated static func deleteToken(for id: UUID) {
        SecItemDelete(baseQuery(for: id) as CFDictionary)
    }
}
