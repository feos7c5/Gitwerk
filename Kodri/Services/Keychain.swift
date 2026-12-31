import Foundation
import Security

/// Schlüsselbund-Zugriff für Tokens, SSH-Schlüssel und die Einstellungs-Sicherung.
///
/// Einträge werden wenn möglich **synchronisierbar** gespeichert: Mit aktivem iCloud-Schlüsselbund
/// erscheinen sie dann auf allen Geräten, auf denen Kodri mit demselben Apple-Account signiert ist.
/// Lässt das System das nicht zu, landet der Eintrag nur auf diesem Gerät.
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
    /// sonst – oder wenn das scheitert – nur auf diesem Gerät. Der alte Wert geht erst weg, wenn der neue sicher liegt.
    static func write(_ data: Data, service: String, account: String, synchronizable: Bool = true) {
        for isSynced in synchronizable ? [true, false] : [false] {
            let status = put(data, service: service, account: account, isSynced: isSynced)
            if isSynced { UserDefaults.standard.set(Int(status), forKey: syncStatusKey) }
            guard status == errSecSuccess else { continue }
            var other = baseQuery(service: service, account: account)
            other[kSecAttrSynchronizable as String] = !isSynced
            SecItemDelete(other as CFDictionary)
            return
        }
    }

    private static func put(_ data: Data, service: String, account: String, isSynced: Bool) -> OSStatus {
        var item = baseQuery(service: service, account: account)
        item[kSecAttrSynchronizable as String] = isSynced
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = isSynced ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(service: String, account: String) {
        var query = baseQuery(service: service, account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(query as CFDictionary)
    }

    /// Hat das synchronisierbare Speichern geklappt? `nil`: noch nichts gespeichert.
    static var isSynced: Bool? {
        (UserDefaults.standard.object(forKey: syncStatusKey) as? Int).map { OSStatus($0) == errSecSuccess }
    }

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
