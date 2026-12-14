import CryptoKit
import Foundation
import LocalAuthentication
import NIOSSH
import Security

// MARK: - SSH-URLs

/// Zerlegt `ssh://user@host:port/pfad` und die scp-Form `user@host:pfad`.
struct SSHURL: Hashable, Sendable {
    let user: String?
    let host: String
    let port: Int
    let path: String

    init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if let prefix = ["ssh://", "ssh+git://", "git+ssh://"].first(where: { lower.hasPrefix($0) }) {
            guard let components = URLComponents(string: "ssh://" + trimmed.dropFirst(prefix.count)),
                  let host = components.host, !host.isEmpty else { return nil }
            self.user = components.user
            self.host = host
            self.port = components.port ?? 22
            var path = components.percentEncodedPath.removingPercentEncoding ?? components.path
            if path.hasPrefix("/~") { path.removeFirst() }
            self.path = path
            return
        }
        // scp-Form: [user@]host:pfad (kein "://", Doppelpunkt vor dem ersten "/")
        guard !trimmed.contains("://"), let colon = trimmed.firstIndex(of: ":") else { return nil }
        let left = String(trimmed[..<colon])
        let right = String(trimmed[trimmed.index(after: colon)...])
        guard !left.isEmpty, !right.isEmpty, !left.contains("/") else { return nil }
        if let at = left.lastIndex(of: "@") {
            user = String(left[..<at])
            host = String(left[left.index(after: at)...])
        } else {
            user = nil
            host = left
        }
        guard !host.isEmpty else { return nil }
        port = 22
        path = right
    }

    /// Kennung für Known Hosts, wie bei OpenSSH.
    var hostID: String { port == 22 ? host : "[\(host)]:\(port)" }

    static func isSSH(_ string: String) -> Bool { SSHURL(string) != nil }

    /// Dieselbe Adresse über HTTPS, z. B. git@codeberg.org:nutzer/projekt.git → https://codeberg.org/nutzer/projekt.git.
    /// So reicht ein verbundenes Konto (Token), ein SSH-Schlüssel ist nicht nötig.
    var httpsURL: String {
        var cleanPath = path
        while cleanPath.hasPrefix("/") { cleanPath.removeFirst() }
        return "https://\(host)/\(cleanPath)"
    }

    /// HTTPS statt SSH verwenden, wenn für den Server ein Konto verbunden ist und kein SSH-Schlüssel existiert –
    /// oder generell, wenn `preferAccount` gesetzt ist.
    static func preferredURL(for string: String, preferAccount: Bool) -> String {
        guard let ssh = SSHURL(string), CredentialStore.hasAccount(forHost: ssh.host) else { return string }
        if preferAccount || SSHKeyStore.all().isEmpty { return ssh.httpsURL }
        return string
    }
}

// MARK: - Schlüssel

enum SSHKeyType: String, Codable, Sendable, CaseIterable, Identifiable {
    case ed25519
    case ecdsaP256
    case ecdsaP384
    case ecdsaP521
    case rsa
    /// P-256-Schlüssel im Sicherheitschip; Nutzung nur mit Face ID/Touch ID/Code.
    case secureEnclave

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ed25519: "Ed25519"
        case .ecdsaP256: "ECDSA P-256"
        case .ecdsaP384: "ECDSA P-384"
        case .ecdsaP521: "ECDSA P-521"
        case .rsa: "RSA"
        case .secureEnclave: "Secure Enclave (Face ID)"
        }
    }

    /// Typen, die in der App neu erzeugt werden können.
    static var generatable: [SSHKeyType] {
        (SecureEnclave.isAvailable ? [.secureEnclave] : []) + [.ed25519, .ecdsaP256, .rsa]
    }
}

struct SSHKeyRecord: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    let type: SSHKeyType
    /// Ed25519/ECDSA: Rohschlüssel; RSA: PKCS#1-DER.
    let rawPrivateKey: Data
    var comment: String
    let created: Date

    init(type: SSHKeyType, rawPrivateKey: Data, comment: String, created: Date) {
        self.type = type
        self.rawPrivateKey = rawPrivateKey
        self.comment = comment
        self.created = created
    }

    enum CodingKeys: String, CodingKey { case id, type, rawPrivateKey, comment, created }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try container.decode(SSHKeyType.self, forKey: .type)
        rawPrivateKey = try container.decode(Data.self, forKey: .rawPrivateKey)
        comment = try container.decode(String.self, forKey: .comment)
        created = try container.decode(Date.self, forKey: .created)
    }

    func nioPrivateKey() throws -> NIOSSHPrivateKey {
        switch type {
        case .ed25519:
            return NIOSSHPrivateKey(ed25519Key: try Curve25519.Signing.PrivateKey(rawRepresentation: rawPrivateKey))
        case .ecdsaP256:
            return NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: rawPrivateKey))
        case .ecdsaP384:
            return NIOSSHPrivateKey(p384Key: try P384.Signing.PrivateKey(rawRepresentation: rawPrivateKey))
        case .ecdsaP521:
            return NIOSSHPrivateKey(p521Key: try P521.Signing.PrivateKey(rawRepresentation: rawPrivateKey))
        case .rsa:
            return NIOSSHPrivateKey(custom: try GitwerkRSAPrivateKey(pkcs1: rawPrivateKey))
        case .secureEnclave:
            return NIOSSHPrivateKey(secureEnclaveP256Key: try secureEnclaveKey(reason: "Anmeldung beim Git-Server"))
        }
    }

    /// Lädt den Secure-Enclave-Schlüssel; beim Signieren fragt das System nach Face ID.
    func secureEnclaveKey(reason: String) throws -> SecureEnclave.P256.Signing.PrivateKey {
        let context = LAContext()
        context.localizedReason = reason
        context.touchIDAuthenticationAllowableReuseDuration = 10
        return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: rawPrivateKey, authenticationContext: context)
    }

    /// Öffentlicher Schlüssel als SSH-Blob (Typ + Schlüsseldaten).
    var publicKeyBlob: Data? {
        let parts = publicKeyString.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return Data(base64Encoded: String(parts[1]))
    }

    /// Öffentlicher Schlüssel im OpenSSH-Format (zum Eintragen bei GitHub, GitLab, Codeberg …).
    var publicKeyString: String {
        let base: String
        if type == .rsa {
            guard let key = try? GitwerkRSAPrivateKey(pkcs1: rawPrivateKey) else { return "" }
            let publicKey = GitwerkRSAPublicKey(modulus: key.modulus, exponent: key.exponent)
            base = "ssh-rsa " + publicKey.openSSHBlob.base64EncodedString()
        } else {
            guard let key = try? nioPrivateKey() else { return "" }
            base = String(openSSHPublicKey: key.publicKey)
        }
        return comment.isEmpty ? base : base + " " + comment
    }

    /// SHA256-Fingerprint wie `ssh-keygen -lf`.
    var fingerprint: String {
        let parts = publicKeyString.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return "" }
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    var displayName: String {
        comment.isEmpty ? type.label : "\(type.label) · \(comment)"
    }
}

/// Mehrere SSH-Schlüssel; bei der Anmeldung werden alle nacheinander angeboten.
enum SSHKeyStore {
    private static let service = "de.gitwerk.ssh"
    private static let legacyAccount = "default"
    /// Übertragbare Schlüssel – synchronisiert über den iCloud-Schlüsselbund.
    private static let account = "keys"
    /// Secure-Enclave-Schlüssel funktionieren nur auf ihrem eigenen Gerät und bleiben deshalb lokal.
    static let localAccount = "keys.local"

    private static func decode(_ account: String) -> [SSHKeyRecord] {
        guard let data = Keychain.read(service: service, account: account),
              let records = try? JSONDecoder().decode([SSHKeyRecord].self, from: data) else { return [] }
        return records
    }

    static func all() -> [SSHKeyRecord] {
        // Secure-Enclave-Schlüssel eines anderen Geräts (aus einer älteren Sicherung) ausblenden.
        let records = decode(account).filter { $0.type != .secureEnclave } + decode(localAccount)
        if !records.isEmpty { return records }
        // Migration vom früheren Einzelschlüssel.
        if let data = Keychain.read(service: service, account: legacyAccount),
           let record = try? JSONDecoder().decode(SSHKeyRecord.self, from: data) {
            saveAll([record])
            Keychain.delete(service: service, account: legacyAccount)
            return [record]
        }
        return []
    }

    /// Erster Schlüssel (für Anzeigen, die nur einen brauchen).
    static func load() -> SSHKeyRecord? { all().first }

    private static func saveAll(_ records: [SSHKeyRecord]) {
        let portable = records.filter { $0.type != .secureEnclave }
        let enclave = records.filter { $0.type == .secureEnclave }
        save(portable, account: account, synchronizable: true)
        save(enclave, account: localAccount, synchronizable: false)
    }

    private static func save(_ records: [SSHKeyRecord], account: String, synchronizable: Bool) {
        guard !records.isEmpty else {
            Keychain.delete(service: service, account: account)
            return
        }
        if let data = try? JSONEncoder().encode(records) {
            Keychain.write(data, service: service, account: account, synchronizable: synchronizable)
        }
    }

    /// Einmalig beim Start: Secure-Enclave-Schlüssel vom übertragbaren Eintrag trennen.
    static func separateDeviceKeys() {
        let stored = decode(account)
        guard stored.contains(where: { $0.type == .secureEnclave }) else { return }
        saveAll(stored + decode(localAccount))
    }

    static func add(_ record: SSHKeyRecord) {
        var records = all()
        records.append(record)
        saveAll(records)
    }

    static func update(_ record: SSHKeyRecord) {
        var records = all()
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
            saveAll(records)
        }
    }

    static func delete(_ record: SSHKeyRecord) {
        saveAll(all().filter { $0.id != record.id })
    }

    static func deleteAll() {
        Keychain.delete(service: service, account: account)
        Keychain.delete(service: service, account: localAccount)
    }

    @discardableResult
    static func generate(type: SSHKeyType = .ed25519, comment: String, rsaBits: Int = 4096) throws -> SSHKeyRecord {
        let raw: Data
        switch type {
        case .ed25519: raw = Curve25519.Signing.PrivateKey().rawRepresentation
        case .ecdsaP256: raw = P256.Signing.PrivateKey().rawRepresentation
        case .ecdsaP384: raw = P384.Signing.PrivateKey().rawRepresentation
        case .ecdsaP521: raw = P521.Signing.PrivateKey().rawRepresentation
        case .secureEnclave:
            var error: Unmanaged<CFError>?
            guard SecureEnclave.isAvailable,
                  let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                               [.privateKeyUsage, .userPresence], &error) else {
                throw GitError("Der Sicherheitschip ist auf diesem Gerät nicht verfügbar.")
            }
            raw = try SecureEnclave.P256.Signing.PrivateKey(compactRepresentable: false, accessControl: access).dataRepresentation
        case .rsa:
            let attributes: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                kSecAttrKeySizeInBits as String: rsaBits,
            ]
            var error: Unmanaged<CFError>?
            guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
                  let data = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
                throw GitError("RSA-Schlüssel konnte nicht erzeugt werden.")
            }
            raw = data
        }
        let record = SSHKeyRecord(type: type, rawPrivateKey: raw, comment: comment, created: .now)
        add(record)
        return record
    }

    /// Importiert einen privaten Schlüssel: OpenSSH (auch mit Passphrase), PKCS#1, SEC1, PKCS#8 (auch verschlüsselt).
    /// Wirft `SSHKeyError.passphraseRequired`, wenn eine Passphrase benötigt wird.
    @discardableResult
    static func importKey(_ text: String, passphrase: String? = nil) throws -> SSHKeyRecord {
        let record = try SSHKeyParser.parse(text, passphrase: passphrase)
        add(record)
        return record
    }
}

struct SSHBinaryReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = Data(data) }

    mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else { throw GitError("Schlüssel ist unvollständig.") }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start..<(start + count))
    }

    mutating func readUInt32() throws -> UInt32 {
        let bytes = try readBytes(4)
        return bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    mutating func readString() throws -> Data {
        let length = Int(try readUInt32())
        return try readBytes(length)
    }
}

// MARK: - Known Hosts

/// Vertraut beim ersten Kontakt (TOFU) und meldet später geänderte Host-Schlüssel.
enum KnownHosts {
    private static let key = "gitwerk.knownHosts"

    static func all() -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
    }

    static func hostKey(for host: String) -> String? { all()[host] }

    static func trust(host: String, key hostKey: String) {
        var hosts = all()
        hosts[host] = hostKey
        UserDefaults.standard.set(hosts, forKey: key)
    }

    static func remove(host: String) {
        var hosts = all()
        hosts.removeValue(forKey: host)
        UserDefaults.standard.set(hosts, forKey: key)
    }
}
