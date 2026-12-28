import Foundation
import Security

/// Gemeinsamer Speicher von App und Widget.
///
/// Signier-Werkzeuge benennen die App Group um: Quill, AltStore und SideStore hängen die Team-ID an.
/// Deshalb werden alle Namen geprüft, die für diese Signatur infrage kommen. Gibt es gar keine App Group,
/// dient eine gemeinsame Schlüsselbund-Gruppe als Ersatz.
enum SharedContainer {
    static let originalGroup = "group.de.gitwerk.app"
    private static let keychainService = "de.gitwerk.widget"

    enum Access { case appGroup, keychain, none }

    /// Bundle-ID der App – auch dann, wenn dieser Code im Widget läuft.
    private static var appBundleID: String {
        let id = Bundle.main.bundleIdentifier ?? "de.gitwerk.app"
        guard Bundle.main.bundleURL.pathExtension == "appex", let dot = id.lastIndex(of: ".") else { return id }
        return String(id[..<dot])
    }

    /// Rechte aus dem Profil, mit dem signiert wurde.
    private static let profileEntitlements: [String: Any] = {
        let bundle = Bundle.main.bundleURL
        let candidates = [bundle, bundle.deletingLastPathComponent().deletingLastPathComponent()]
        for folder in candidates {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("embedded.mobileprovision")),
                  let start = data.range(of: Data("<?xml".utf8)),
                  let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
                  let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil),
                  let entitlements = (plist as? [String: Any])?["Entitlements"] as? [String: Any] else { continue }
            return entitlements
        }
        return [:]
    }()

    private static let containers: [URL] = {
        var groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        groups += profileEntitlements["com.apple.security.application-groups"] as? [String] ?? []
        groups += ["group." + appBundleID, originalGroup]
        var seen = Set<String>()
        return groups.filter { seen.insert($0).inserted }.compactMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    }()

    static var access: Access {
        if !containers.isEmpty { return .appGroup }
        return keychainGroup != nil && canUseKeychain ? .keychain : .none
    }

    // MARK: Lesen und Schreiben

    /// Schreibt in jeden erreichbaren Speicher, damit App und Widget nie aneinander vorbeireden.
    @discardableResult
    static func write(_ data: Data, name: String) -> Bool {
        var succeeded = false
        for container in containers {
            if (try? data.write(to: container.appendingPathComponent(name), options: .atomic)) != nil { succeeded = true }
        }
        return succeeded || writeKeychain(data, name: name)
    }

    static func read(name: String) -> Data? {
        let files = containers.map { $0.appendingPathComponent(name) }
        let newest = files.max { modified($0) < modified($1) }
        if let newest, let data = try? Data(contentsOf: newest) { return data }
        return containers.isEmpty ? readKeychain(name: name) : nil
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    // MARK: Schlüsselbund

    /// Entwicklerprofile erlauben alle Gruppen, die mit der Team-ID beginnen („TEAMID.*“).
    private static var keychainGroup: String? {
        let allowed = profileEntitlements["keychain-access-groups"] as? [String] ?? []
        guard let wildcard = allowed.first(where: { $0.hasSuffix(".*") && $0 != "com.apple.*" }) else { return nil }
        return String(wildcard.dropLast(1)) + keychainService
    }

    private static let canUseKeychain: Bool = writeKeychain(Data([1]), name: "probe")

    private static func query(_ name: String, group: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: name,
            kSecAttrAccessGroup as String: group,
        ]
    }

    private static func writeKeychain(_ data: Data, name: String) -> Bool {
        guard let group = keychainGroup else { return false }
        let base = query(name, group: group)
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        var insert = base
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    private static func readKeychain(name: String) -> Data? {
        guard let group = keychainGroup else { return nil }
        var search = query(name, group: group)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
}
