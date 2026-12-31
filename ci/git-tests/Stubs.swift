// Stand-ins for the parts that need Apple frameworks. Only used by the tests.
import Foundation
import libgit2

enum GitLFS {
    static func registerFilter() {}
    static func allLocalObjects(gitDirectory: URL) -> [String] { [] }
    static func uploadPending(gitDirectory: URL, remoteURL: String, configuredEndpoint: String?) throws {}
}

enum SSHTransport {
    static func register() {}
}

enum OAuthKind: String, Codable { case github, gitlab, bitbucket, gitea }

struct HostAccount {
    var host: String
    var oauthKind: OAuthKind?
}

enum CredentialStore {
    static func loadAccounts() -> [HostAccount] { [] }
    static func normalizeHost(_ host: String) -> String { host.lowercased() }
}

struct SSHURL {
    let host: String
    let path: String

    init?(_ string: String) {
        guard !string.contains("://"), let at = string.firstIndex(of: "@"), let colon = string.firstIndex(of: ":") else { return nil }
        host = String(string[string.index(after: at)..<colon])
        path = String(string[string.index(after: colon)...])
    }

    static func preferredURL(for string: String, preferAccount: Bool) -> String { string }
    static func isSSH(_ string: String) -> Bool { SSHURL(string) != nil }
}

struct WidgetSnapshot {
    struct Activity {
        static let length = 26 * 7
        static let lineDays = 30
        var lastDay: Int
        var all: [Int]
        var mine: [Int]
        var added: [Int]
        var removed: [Int]
    }

    static func day(_ date: Date) -> Int {
        let calendar = Calendar.current
        let reference = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        return calendar.dateComponents([.day], from: reference, to: calendar.startOfDay(for: date)).day ?? 0
    }
}

enum LocalRemoteAccess {
    static func isLocal(_ remoteURL: String) -> Bool { remoteURL.hasPrefix("/") }
    static func path(of remoteURL: String) -> String { remoteURL }
    static func withAccess<T>(to remoteURL: String, _ work: (String) throws -> T) throws -> T { try work(remoteURL) }
}

/// The tests create unsigned commits.
enum CommitSigning {
    static func activeKey() -> String? { nil }
    static func armoredSignature(for content: Data, key: String) throws -> String { "" }
}

#if !canImport(Darwin)
extension String {
    /// Translations only exist on Apple platforms; tests see the source text.
    init(localized key: String) { self = key }
}
#endif
