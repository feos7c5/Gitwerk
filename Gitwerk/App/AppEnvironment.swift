import SwiftUI

/// Gemeinsame Objekte der App. Sie sind über eigene Environment-Schlüssel mit Standardwert erreichbar:
/// So hat jede Ansicht – auch in Blättern, Dialogen und weiteren Fenstern auf Mac und iPad – immer Zugriff,
/// selbst wenn das System die Umgebung nicht weiterreicht (sonst stürzt SwiftUI ab).
extension AppSettings {
    static let shared = AppSettings()
}

extension CredentialStore {
    static let shared = CredentialStore()
}

extension RepositoryStore {
    static let shared = RepositoryStore()
}

private struct AppSettingsKey: EnvironmentKey {
    static var defaultValue: AppSettings { MainActor.assumeIsolated { AppSettings.shared } }
}

private struct CredentialStoreKey: EnvironmentKey {
    static var defaultValue: CredentialStore { MainActor.assumeIsolated { CredentialStore.shared } }
}

private struct RepositoryStoreKey: EnvironmentKey {
    static var defaultValue: RepositoryStore { MainActor.assumeIsolated { RepositoryStore.shared } }
}

extension EnvironmentValues {
    var appSettings: AppSettings {
        get { self[AppSettingsKey.self] }
        set { self[AppSettingsKey.self] = newValue }
    }

    var credentialStore: CredentialStore {
        get { self[CredentialStoreKey.self] }
        set { self[CredentialStoreKey.self] = newValue }
    }

    var repositoryStore: RepositoryStore {
        get { self[RepositoryStoreKey.self] }
        set { self[RepositoryStoreKey.self] = newValue }
    }
}
