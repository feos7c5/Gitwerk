import Foundation
import Security

/// Schlüsselbund-Zugriff für Tokens, SSH-Schlüssel und die Einstellungs-Sicherung.
///
/// Einträge werden wenn möglich **synchronisierbar** gespeichert: Mit aktivem iCloud-Schlüsselbund
/// erscheinen sie dann auf allen Geräten, auf denen Gitwerk mit demselben Apple-Account signiert ist.
/// Lässt das System das nicht zu, landet der Eintrag nur auf diesem Gerät – wie bisher.
enum Keychain {
    /// Ergebnis des letzten Versuchs, synchronisierbar zu speichern (für die Anzeige unter „Konten“).
    static let syncStatusKey = "keychain.syncStatus"

    static func read(service: String, account: String) -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// Speichert `data`. Mit `synchronizable` (Standard) über den iCloud-Schlüsselbund,
    /// sonst – oder wenn das scheitert – nur auf diesem Gerät.
    static func write(_ data: Data, service: String, account: String, synchronizable: Bool = true) {
        // Vorhandene Kopie (lokal oder synchronisiert) ersetzen, damit es nie zwei gibt.
        delete(service: service, account: account)
        var insert = baseQuery(service: service, account: account)
        insert[kSecValueData as String] = data
        if synchronizable {
            var synced = insert
            synced[kSecAttrSynchronizable as String] = true
            // Synchronisierte Einträge dürfen nicht „nur dieses Gerät“ sein.
            synced[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(synced as CFDictionary, nil)
            UserDefaults.standard.set(Int(status), forKey: syncStatusKey)
            if status == errSecSuccess { return }
        }
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(insert as CFDictionary, nil)
    }

    static func delete(service: String, account: String) {
        var query = baseQuery(service: service, account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(query as CFDictionary)
    }

    /// Einmalig: bisher nur lokal gespeicherte Einträge synchronisierbar neu speichern.
    static func migrateToSynchronizable(services: [String], keepLocal: Set<String> = []) {
        let flag = "keychain.migratedToSync"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        for service in services {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrSynchronizable as String: false,
                kSecReturnAttributes as String: true,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll,
            ]
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let items = result as? [[String: Any]] else { continue }
            for item in items {
                guard let account = item[kSecAttrAccount as String] as? String,
                      let data = item[kSecValueData as String] as? Data,
                      !keepLocal.contains("\(service)/\(account)") else { continue }
                write(data, service: service, account: account)
            }
        }
        UserDefaults.standard.set(true, forKey: flag)
    }

    /// Text für die Anzeige: Hat das synchronisierbare Speichern geklappt?
    static var syncDescription: (ok: Bool?, text: String) {
        guard let raw = UserDefaults.standard.object(forKey: syncStatusKey) as? Int else {
            return (nil, "Noch nichts gespeichert.")
        }
        let status = OSStatus(raw)
        if status == errSecSuccess {
            return (true, "Konten, Tokens, SSH-Schlüssel und Einstellungen werden über deinen iCloud-Schlüsselbund auf deine anderen Geräte übertragen – sofern dort Gitwerk mit demselben Apple-Account signiert ist und der iCloud-Schlüsselbund eingeschaltet ist.")
        }
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "Fehler \(status)"
        return (false, "iOS lässt das Synchronisieren für diese Signatur nicht zu (\(message), \(status)). Alles bleibt auf diesem Gerät gespeichert.")
    }

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
