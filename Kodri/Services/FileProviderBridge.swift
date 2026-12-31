#if !targetEnvironment(macCatalyst)
import FileProvider
#endif
import Foundation

#if targetEnvironment(macCatalyst)
/// Auf dem Mac gibt es den Speicherort über „Im Finder zeigen“; File Provider steht in Mac Catalyst nicht zur Verfügung.
enum FileProviderBridge {
    static func register() {}
    static func signalChanges() {}
}
#else

/// Registriert den Kodri-Speicherort für die Dateien-App und meldet Änderungen an die Erweiterung.
enum FileProviderBridge {
    static let domain = NSFileProviderDomain(identifier: NSFileProviderDomainIdentifier(rawValue: "kodri"),
                                             displayName: "Kodri")

    static func register() {
        guard RepositoryLocator.usesSharedContainer else { return }
        NSFileProviderManager.add(domain) { error in
            if let error { print(String(localized: "File Provider konnte nicht registriert werden: \(error)")) }
        }
    }

    /// Nach Git-Operationen aufrufen, damit die Dateien-App neue Stände anzeigt.
    static func signalChanges() {
        guard RepositoryLocator.usesSharedContainer, let manager = NSFileProviderManager(for: domain) else { return }
        manager.signalEnumerator(for: .workingSet) { _ in }
    }
}
#endif
