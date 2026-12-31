import SwiftUI

/// Gemeinsame Objekte der App. Als Environment-Werte ohne Weiterreichen: So hat jede Ansicht – auch in Blättern
/// und weiteren Fenstern auf Mac und iPad – immer Zugriff.
extension AppSettings {
    static let shared = AppSettings()
}

extension CredentialStore {
    static let shared = CredentialStore()
}

extension RepositoryStore {
    static let shared = RepositoryStore()
}

extension EnvironmentValues {
    var appSettings: AppSettings { MainActor.assumeIsolated { .shared } }
    var credentialStore: CredentialStore { MainActor.assumeIsolated { .shared } }
    var repositoryStore: RepositoryStore { MainActor.assumeIsolated { .shared } }
}
