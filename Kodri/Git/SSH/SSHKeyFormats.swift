import CommonCrypto
import CryptoKit
import Foundation
import NIOCore
import NIOSSH
import Security

// MARK: - Fehler

enum SSHKeyError: LocalizedError, Equatable {
    case passphraseRequired
    case wrongPassphrase
    case unsupported(String)
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .passphraseRequired: String(localized: "Dieser Schlüssel ist mit einer Passphrase geschützt.")
        case .wrongPassphrase: String(localized: "Die Passphrase ist falsch.")
        case .unsupported(let detail): String(localized: "Nicht unterstützt: \(detail)")
        case .malformed(let detail): String(localized: "Schlüssel ist beschädigt: \(detail)")
        }
    }
}

// MARK: - DER (ASN.1) minimal

struct DERNode {
    let tag: UInt8
    let content: [UInt8]

    var isSequence: Bool { tag == 0x30 }

    func children() throws -> [DERNode] {
        var reader = DERReader(content)
        var result: [DERNode] = []
        while !reader.isAtEnd { result.append(try reader.next()) }
        return result
    }

    /// INTEGER ohne führende Null-Bytes.
    var unsignedInteger: [UInt8] {
        var bytes = content
        while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
        return bytes
    }

    var intValue: Int {
        content.reduce(0) { ($0 << 8) | Int($1) }
    }

    var oid: String {
        guard tag == 0x06, let first = content.first else { return "" }
        var parts = [Int(first) / 40, Int(first) % 40]
        var value = 0
        for byte in content.dropFirst() {
            value = (value << 7) | Int(byte & 0x7f)
            if byte & 0x80 == 0 {
                parts.append(value)
                value = 0
            }
        }
        return parts.map(String.init).joined(separator: ".")
    }
}

struct DERReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var isAtEnd: Bool { offset >= bytes.count }

    mutating func next() throws -> DERNode {
        guard offset + 2 <= bytes.count else { throw SSHKeyError.malformed(String(localized: "DER zu kurz")) }
        let tag = bytes[offset]
        var length = Int(bytes[offset + 1])
        offset += 2
        if length & 0x80 != 0 {
            let count = length & 0x7f
            guard count > 0, count <= 4, offset + count <= bytes.count else { throw SSHKeyError.malformed(String(localized: "DER-Länge")) }
            length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[offset])
                offset += 1
            }
        }
        guard offset + length <= bytes.count else { throw SSHKeyError.malformed(String(localized: "DER-Inhalt")) }
        let content = Array(bytes[offset..<(offset + length)])
        offset += length
        return DERNode(tag: tag, content: content)
    }

    static func parse(_ bytes: [UInt8]) throws -> DERNode {
        var reader = DERReader(bytes)
        return try reader.next()
    }
}

enum DERWriter {
    static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var value = count
        var out: [UInt8] = []
        while value > 0 {
            out.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return [0x80 | UInt8(out.count)] + out
    }

    static func integer(_ magnitude: [UInt8]) -> [UInt8] {
        var bytes = magnitude
        while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return [0x02] + length(bytes.count) + bytes
    }

    static func sequence(_ items: [[UInt8]]) -> [UInt8] {
        let body = items.flatMap { $0 }
        return [0x30] + length(body.count) + body
    }
}

// MARK: - Große Zahlen (nur Modulo, für RSA-CRT-Parameter)

enum BigMath {
    /// Liefert `value mod modulus` für vorzeichenlose Big-Endian-Zahlen (binäre Langdivision).
    static func mod(_ value: [UInt8], _ modulus: [UInt8]) -> [UInt8] {
        let m = trim(modulus)
        var remainder: [UInt8] = [0]
        for byte in value {
            for bit in stride(from: 7, through: 0, by: -1) {
                remainder = shiftLeftOne(remainder, carryIn: (byte >> UInt8(bit)) & 1)
                if compare(remainder, m) >= 0 {
                    remainder = subtract(remainder, m)
                }
            }
        }
        return trim(remainder)
    }

    static func subtractOne(_ value: [UInt8]) -> [UInt8] {
        subtract(value, [1])
    }

    private static func trim(_ value: [UInt8]) -> [UInt8] {
        var bytes = value
        while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
        return bytes.isEmpty ? [0] : bytes
    }

    private static func shiftLeftOne(_ value: [UInt8], carryIn: UInt8) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: value.count + 1)
        var carry = carryIn
        for index in stride(from: value.count - 1, through: 0, by: -1) {
            let byte = value[index]
            result[index + 1] = (byte << 1) | carry
            carry = byte >> 7
        }
        result[0] = carry
        return trim(result)
    }

    private static func compare(_ a: [UInt8], _ b: [UInt8]) -> Int {
        let x = trim(a), y = trim(b)
        if x.count != y.count { return x.count < y.count ? -1 : 1 }
        for (l, r) in zip(x, y) where l != r { return l < r ? -1 : 1 }
        return 0
    }

    private static func subtract(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var result = a
        var borrow = 0
        var bi = b.count - 1
        for ai in stride(from: a.count - 1, through: 0, by: -1) {
            var diff = Int(a[ai]) - borrow - (bi >= 0 ? Int(b[bi]) : 0)
            if diff < 0 { diff += 256; borrow = 1 } else { borrow = 0 }
            result[ai] = UInt8(diff)
            bi -= 1
        }
        return trim(result)
    }
}

// MARK: - Symmetrische Entschlüsselung

enum SymmetricDecryptor {
    static func aesCTR(key: [UInt8], iv: [UInt8], data: [UInt8]) throws -> [UInt8] {
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(CCOperation(kCCDecrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                                             CCPadding(ccNoPadding), iv, key, key.count, nil, 0, 0,
                                             CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        guard Int(status) == kCCSuccess, let cryptor else { throw SSHKeyError.unsupported("AES-CTR") }
        defer { CCCryptorRelease(cryptor) }
        var output = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        status = CCCryptorUpdate(cryptor, data, data.count, &output, output.count, &moved)
        guard Int(status) == kCCSuccess else { throw SSHKeyError.wrongPassphrase }
        return Array(output.prefix(moved))
    }

    static func cbc(algorithm: CCAlgorithm, key: [UInt8], iv: [UInt8], data: [UInt8], padding: Bool) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: data.count + 32)
        var moved = 0
        let options = CCOptions(padding ? kCCOptionPKCS7Padding : 0)
        let status = CCCrypt(CCOperation(kCCDecrypt), algorithm, options, key, key.count, iv,
                             data, data.count, &output, output.count, &moved)
        guard Int(status) == kCCSuccess else { throw SSHKeyError.wrongPassphrase }
        return Array(output.prefix(moved))
    }

    static func aesGCM(key: [UInt8], iv: [UInt8], ciphertext: [UInt8], tag: [UInt8]) throws -> [UInt8] {
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: ciphertext, tag: tag)
            return Array(try AES.GCM.open(box, using: SymmetricKey(data: key)))
        } catch {
            throw SSHKeyError.wrongPassphrase
        }
    }

    static func pbkdf2(password: String, salt: [UInt8], iterations: Int, keyLength: Int, prf: CCPseudoRandomAlgorithm) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: keyLength)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                                          salt, salt.count, prf, UInt32(iterations), &output, keyLength)
        guard Int(status) == kCCSuccess else { throw SSHKeyError.unsupported("PBKDF2") }
        return output
    }

    /// OpenSSL-EVP_BytesToKey (MD5, eine Iteration) für alte PEM-Verschlüsselung.
    static func evpBytesToKey(password: String, salt: [UInt8], keyLength: Int) -> [UInt8] {
        var derived: [UInt8] = []
        var previous: [UInt8] = []
        let pass = Array(password.utf8)
        while derived.count < keyLength {
            previous = Array(Insecure.MD5.hash(data: previous + pass + salt))
            derived += previous
        }
        return Array(derived.prefix(keyLength))
    }
}

// MARK: - RSA mit SHA-2 für NIOSSH

/// RSA-Schlüssel (PKCS#1) für die SSH-Anmeldung mit rsa-sha2-512 (RFC 8332).
struct KodriRSAPrivateKey: NIOSSHPrivateKeyProtocol {
    static let keyPrefix = "ssh-rsa"

    let secKey: SecKey
    let modulus: [UInt8]
    let exponent: [UInt8]

    init(pkcs1: Data) throws {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, &error) else {
            throw SSHKeyError.malformed(String(localized: "RSA-Schlüssel wird vom System nicht akzeptiert"))
        }
        let parts = try DERReader.parse(Array(pkcs1)).children()
        guard parts.count >= 3 else { throw SSHKeyError.malformed(String(localized: "RSA-Struktur")) }
        secKey = key
        modulus = parts[1].unsignedInteger
        exponent = parts[2].unsignedInteger
    }

    var publicKey: NIOSSHPublicKeyProtocol {
        KodriRSAPublicKey(modulus: modulus, exponent: exponent)
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(secKey, .rsaSignatureMessagePKCS1v15SHA512,
                                                    Data(data) as CFData, &error) as Data? else {
            throw SSHKeyError.unsupported(String(localized: "RSA-Signatur"))
        }
        return KodriRSASignature(rawRepresentation: signature)
    }
}

struct KodriRSAPublicKey: NIOSSHPublicKeyProtocol {
    static let publicKeyPrefix = "ssh-rsa"
    static let userAuthAlgorithmName = "rsa-sha2-512"

    let modulus: [UInt8]
    let exponent: [UInt8]

    var rawRepresentation: Data {
        var buffer = ByteBuffer()
        _ = write(to: &buffer)
        return Data(buffer.readableBytesView)
    }

    func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool {
        false // Wird nur für Server-Host-Schlüssel benötigt, nicht für die Anmeldung.
    }

    func write(to buffer: inout ByteBuffer) -> Int {
        SSHWire.writeMPInt(exponent, to: &buffer) + SSHWire.writeMPInt(modulus, to: &buffer)
    }

    static func read(from buffer: inout ByteBuffer) throws -> KodriRSAPublicKey {
        throw SSHKeyError.unsupported(String(localized: "RSA-Host-Schlüssel"))
    }

    /// Öffentlicher Schlüssel im OpenSSH-Format.
    var openSSHBlob: Data {
        var buffer = ByteBuffer()
        _ = SSHWire.writeString(Array(Self.publicKeyPrefix.utf8), to: &buffer)
        _ = write(to: &buffer)
        return Data(buffer.readableBytesView)
    }
}

struct KodriRSASignature: NIOSSHSignatureProtocol {
    static let signaturePrefix = "rsa-sha2-512"
    let rawRepresentation: Data

    func write(to buffer: inout ByteBuffer) -> Int {
        SSHWire.writeString(Array(rawRepresentation), to: &buffer)
    }

    static func read(from buffer: inout ByteBuffer) throws -> KodriRSASignature {
        guard let length = buffer.readInteger(as: UInt32.self),
              let bytes = buffer.readBytes(length: Int(length)) else {
            throw SSHKeyError.malformed(String(localized: "Signatur"))
        }
        return KodriRSASignature(rawRepresentation: Data(bytes))
    }
}

enum SSHWire {
    @discardableResult
    static func writeString(_ bytes: [UInt8], to buffer: inout ByteBuffer) -> Int {
        buffer.writeInteger(UInt32(bytes.count)) + buffer.writeBytes(bytes)
    }

    @discardableResult
    static func writeMPInt(_ magnitude: [UInt8], to buffer: inout ByteBuffer) -> Int {
        var bytes = magnitude
        while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return writeString(bytes, to: &buffer)
    }
}

// MARK: - Schlüssel-Parser

enum SSHKeyParser {
    /// Erkennt das Format und liefert einen Datensatz zum Speichern.
    static func parse(_ text: String, passphrase: String?) throws -> SSHKeyRecord {
        let pem = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = decodePEM(pem) else {
            throw SSHKeyError.unsupported(String(localized: "unbekanntes Format – erwartet wird ein privater Schlüssel im PEM-/OpenSSH-Format"))
        }
        let (label, headers, body) = decoded
        switch label {
        case "OPENSSH PRIVATE KEY":
            return try parseOpenSSH(body, passphrase: passphrase)
        case "RSA PRIVATE KEY":
            let der = try decryptLegacyPEM(body, headers: headers, passphrase: passphrase)
            return try rsaRecord(pkcs1: der, comment: "importiert")
        case "EC PRIVATE KEY":
            let der = try decryptLegacyPEM(body, headers: headers, passphrase: passphrase)
            return try ecRecord(der: der, comment: "importiert")
        case "PRIVATE KEY":
            return try parsePKCS8(body)
        case "ENCRYPTED PRIVATE KEY":
            guard let passphrase, !passphrase.isEmpty else { throw SSHKeyError.passphraseRequired }
            return try parsePKCS8(try decryptPKCS8(body, passphrase: passphrase))
        case "DSA PRIVATE KEY":
            throw SSHKeyError.unsupported(String(localized: "DSA-Schlüssel sind veraltet und werden von Servern nicht mehr akzeptiert"))
        default:
            throw SSHKeyError.unsupported(label)
        }
    }

    // MARK: PEM

    private static func decodePEM(_ text: String) -> (String, [String: String], [UInt8])? {
        let lines = text.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map(String.init)
        guard let begin = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") }),
              let end = lines.lastIndex(where: { $0.hasPrefix("-----END ") }), end > begin else { return nil }
        let label = lines[begin].replacingOccurrences(of: "-----BEGIN ", with: "").replacingOccurrences(of: "-----", with: "")
        var headers: [String: String] = [:]
        var base64 = ""
        for line in lines[(begin + 1)..<end] {
            if let colon = line.firstIndex(of: ":"), !line.contains(" ") || line.hasPrefix("Proc-Type") || line.hasPrefix("DEK-Info") {
                headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            } else {
                base64 += line.trimmingCharacters(in: .whitespaces)
            }
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return (label, headers, Array(data))
    }

    private static func decryptLegacyPEM(_ body: [UInt8], headers: [String: String], passphrase: String?) throws -> [UInt8] {
        guard headers["Proc-Type"]?.contains("ENCRYPTED") == true, let info = headers["DEK-Info"] else { return body }
        guard let passphrase, !passphrase.isEmpty else { throw SSHKeyError.passphraseRequired }
        let parts = info.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let iv = hexBytes(parts[1]) else { throw SSHKeyError.malformed("DEK-Info") }
        let cipher = parts[0].uppercased()
        let algorithm: CCAlgorithm
        let keyLength: Int
        switch cipher {
        case "AES-128-CBC": algorithm = CCAlgorithm(kCCAlgorithmAES); keyLength = 16
        case "AES-192-CBC": algorithm = CCAlgorithm(kCCAlgorithmAES); keyLength = 24
        case "AES-256-CBC": algorithm = CCAlgorithm(kCCAlgorithmAES); keyLength = 32
        case "DES-EDE3-CBC": algorithm = CCAlgorithm(kCCAlgorithm3DES); keyLength = 24
        default: throw SSHKeyError.unsupported(String(localized: "Verschlüsselung \(cipher)"))
        }
        let key = SymmetricDecryptor.evpBytesToKey(password: passphrase, salt: Array(iv.prefix(8)), keyLength: keyLength)
        let plain = try SymmetricDecryptor.cbc(algorithm: algorithm, key: key, iv: iv, data: body, padding: true)
        guard (try? DERReader.parse(plain))?.isSequence == true else { throw SSHKeyError.wrongPassphrase }
        return plain
    }

    private static func hexBytes(_ hex: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    // MARK: PKCS#8

    private static let oidRSA = "1.2.840.113549.1.1.1"
    private static let oidEC = "1.2.840.10045.2.1"
    private static let oidEd25519 = "1.3.101.112"
    private static let oidPBES2 = "1.2.840.113549.1.5.13"
    private static let oidPBKDF2 = "1.2.840.113549.1.5.12"

    private static func parsePKCS8(_ der: [UInt8]) throws -> SSHKeyRecord {
        let parts = try DERReader.parse(der).children()
        guard parts.count >= 3 else { throw SSHKeyError.malformed("PKCS#8") }
        let algorithm = try parts[1].children()
        let oid = algorithm.first?.oid ?? ""
        let privateKey = parts[2].content
        switch oid {
        case oidRSA:
            return try rsaRecord(pkcs1: privateKey, comment: "importiert")
        case oidEC:
            return try ecRecord(der: der, comment: "importiert")
        case oidEd25519:
            let inner = try DERReader.parse(privateKey)
            guard inner.content.count == 32 else { throw SSHKeyError.malformed("Ed25519") }
            return SSHKeyRecord(type: .ed25519, rawPrivateKey: Data(inner.content), comment: "importiert", created: .now)
        default:
            throw SSHKeyError.unsupported(String(localized: "Schlüsseltyp \(oid)"))
        }
    }

    private static func decryptPKCS8(_ der: [UInt8], passphrase: String) throws -> [UInt8] {
        let top = try DERReader.parse(der).children()
        guard top.count == 2 else { throw SSHKeyError.malformed(String(localized: "verschlüsseltes PKCS#8")) }
        let algorithm = try top[0].children()
        guard algorithm.count == 2, algorithm[0].oid == oidPBES2 else {
            throw SSHKeyError.unsupported(String(localized: "nur PBES2-verschlüsselte PKCS#8-Schlüssel"))
        }
        let params = try algorithm[1].children()
        let kdf = try params[0].children()
        guard kdf.count == 2, kdf[0].oid == oidPBKDF2 else { throw SSHKeyError.unsupported(String(localized: "nur PBKDF2")) }
        let kdfParams = try kdf[1].children()
        let salt = kdfParams[0].content
        let iterations = kdfParams[1].intValue
        var prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)
        if let prfNode = kdfParams.last, prfNode.isSequence, let prfOID = try prfNode.children().first?.oid {
            switch prfOID {
            case "1.2.840.113549.2.9": prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256)
            case "1.2.840.113549.2.10": prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA384)
            case "1.2.840.113549.2.11": prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512)
            default: prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)
            }
        }
        let scheme = try params[1].children()
        let keyLength: Int
        switch scheme[0].oid {
        case "2.16.840.1.101.3.4.1.2": keyLength = 16 // aes-128-cbc
        case "2.16.840.1.101.3.4.1.22": keyLength = 24 // aes-192-cbc
        case "2.16.840.1.101.3.4.1.42": keyLength = 32 // aes-256-cbc
        default: throw SSHKeyError.unsupported(String(localized: "Verschlüsselung \(scheme[0].oid)"))
        }
        let iv = scheme[1].content
        let key = try SymmetricDecryptor.pbkdf2(password: passphrase, salt: salt, iterations: iterations,
                                                keyLength: keyLength, prf: prf)
        let plain = try SymmetricDecryptor.cbc(algorithm: CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv,
                                               data: top[1].content, padding: true)
        guard (try? DERReader.parse(plain))?.isSequence == true else { throw SSHKeyError.wrongPassphrase }
        return plain
    }

    // MARK: OpenSSH

    private static func parseOpenSSH(_ data: [UInt8], passphrase: String?) throws -> SSHKeyRecord {
        var reader = SSHBinaryReader(Data(data))
        let magic = Data("openssh-key-v1".utf8) + Data([0])
        guard try reader.readBytes(magic.count) == magic else { throw SSHKeyError.malformed(String(localized: "kein OpenSSH-Schlüssel")) }
        let cipher = String(decoding: try reader.readString(), as: UTF8.self)
        let kdfName = String(decoding: try reader.readString(), as: UTF8.self)
        let kdfOptions = try reader.readString()
        let count = try reader.readUInt32()
        guard count >= 1 else { throw SSHKeyError.malformed(String(localized: "keine Schlüssel")) }
        for _ in 0..<count { _ = try reader.readString() }
        let encrypted = Array(try reader.readString())

        var plain = encrypted
        if cipher != "none" {
            guard let passphrase, !passphrase.isEmpty else { throw SSHKeyError.passphraseRequired }
            guard kdfName == "bcrypt" else { throw SSHKeyError.unsupported(String(localized: "Schlüsselableitung \(kdfName)")) }
            var options = SSHBinaryReader(kdfOptions)
            let salt = Array(try options.readString())
            let rounds = Int(try options.readUInt32())

            let keyLength: Int
            let ivLength: Int
            switch cipher {
            case "aes128-ctr", "aes128-cbc": (keyLength, ivLength) = (16, 16)
            case "aes192-ctr", "aes192-cbc": (keyLength, ivLength) = (24, 16)
            case "aes256-ctr", "aes256-cbc": (keyLength, ivLength) = (32, 16)
            case "aes128-gcm@openssh.com": (keyLength, ivLength) = (16, 12)
            case "aes256-gcm@openssh.com": (keyLength, ivLength) = (32, 12)
            case "chacha20-poly1305@openssh.com": (keyLength, ivLength) = (64, 0)
            default:
                throw SSHKeyError.unsupported(String(localized: "Verschlüsselung \(cipher)"))
            }
            let material = try BcryptPBKDF.deriveKey(password: Array(passphrase.utf8), salt: salt, rounds: rounds,
                                                     keyLength: keyLength + ivLength)
            let key = Array(material.prefix(min(keyLength, 32)))
            let iv = Array(material.suffix(ivLength))
            if cipher == "chacha20-poly1305@openssh.com" {
                let tag = Array(try reader.readBytes(16))
                plain = try OpenSSHChaChaPoly.decrypt(keyMaterial: material, ciphertext: encrypted, tag: tag)
            } else if cipher.hasSuffix("-ctr") {
                plain = try SymmetricDecryptor.aesCTR(key: key, iv: iv, data: encrypted)
            } else if cipher.hasSuffix("-cbc") {
                plain = try SymmetricDecryptor.cbc(algorithm: CCAlgorithm(kCCAlgorithmAES), key: key, iv: iv,
                                                   data: encrypted, padding: false)
            } else {
                let tag = Array(try reader.readBytes(16))
                plain = try SymmetricDecryptor.aesGCM(key: key, iv: iv, ciphertext: encrypted, tag: tag)
            }
        }

        var priv = SSHBinaryReader(Data(plain))
        let check1 = try priv.readUInt32()
        let check2 = try priv.readUInt32()
        guard check1 == check2 else {
            throw cipher == "none" ? SSHKeyError.malformed(String(localized: "Prüfwerte")) : SSHKeyError.wrongPassphrase
        }
        let keyType = String(decoding: try priv.readString(), as: UTF8.self)
        switch keyType {
        case "ssh-ed25519":
            _ = try priv.readString()
            let secret = try priv.readString()
            let comment = String(decoding: try priv.readString(), as: UTF8.self)
            guard secret.count >= 32 else { throw SSHKeyError.malformed("Ed25519") }
            return SSHKeyRecord(type: .ed25519, rawPrivateKey: Data(secret.prefix(32)), comment: comment, created: .now)
        case "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521":
            _ = try priv.readString() // Kurve
            _ = try priv.readString() // Q
            var scalar = Array(try priv.readString())
            let comment = String(decoding: try priv.readString(), as: UTF8.self)
            let (type, size): (SSHKeyType, Int) = keyType.hasSuffix("256") ? (.ecdsaP256, 32)
                : keyType.hasSuffix("384") ? (.ecdsaP384, 48) : (.ecdsaP521, 66)
            while scalar.count > size && scalar.first == 0 { scalar.removeFirst() }
            if scalar.count < size { scalar = [UInt8](repeating: 0, count: size - scalar.count) + scalar }
            return SSHKeyRecord(type: type, rawPrivateKey: Data(scalar), comment: comment, created: .now)
        case "ssh-rsa":
            let n = Array(try priv.readString())
            let e = Array(try priv.readString())
            let d = Array(try priv.readString())
            let iqmp = Array(try priv.readString())
            let p = Array(try priv.readString())
            let q = Array(try priv.readString())
            let comment = String(decoding: try priv.readString(), as: UTF8.self)
            let dP = BigMath.mod(d, BigMath.subtractOne(p))
            let dQ = BigMath.mod(d, BigMath.subtractOne(q))
            let der = DERWriter.sequence([
                DERWriter.integer([0]), DERWriter.integer(n), DERWriter.integer(e), DERWriter.integer(d),
                DERWriter.integer(p), DERWriter.integer(q), DERWriter.integer(dP), DERWriter.integer(dQ),
                DERWriter.integer(iqmp),
            ])
            return try rsaRecord(pkcs1: der, comment: comment)
        default:
            throw SSHKeyError.unsupported(String(localized: "Schlüsseltyp \(keyType)"))
        }
    }

    // MARK: Einzeltypen

    static func rsaRecord(pkcs1: [UInt8], comment: String) throws -> SSHKeyRecord {
        let key = try KodriRSAPrivateKey(pkcs1: Data(pkcs1)) // validiert
        guard key.modulus.count * 8 >= 2000 else {
            throw SSHKeyError.unsupported(String(localized: "RSA-Schlüssel unter 2048 Bit"))
        }
        return SSHKeyRecord(type: .rsa, rawPrivateKey: Data(pkcs1), comment: comment, created: .now)
    }

    private static func ecRecord(der: [UInt8], comment: String) throws -> SSHKeyRecord {
        let data = Data(der)
        if let key = try? P256.Signing.PrivateKey(derRepresentation: data) {
            return SSHKeyRecord(type: .ecdsaP256, rawPrivateKey: key.rawRepresentation, comment: comment, created: .now)
        }
        if let key = try? P384.Signing.PrivateKey(derRepresentation: data) {
            return SSHKeyRecord(type: .ecdsaP384, rawPrivateKey: key.rawRepresentation, comment: comment, created: .now)
        }
        if let key = try? P521.Signing.PrivateKey(derRepresentation: data) {
            return SSHKeyRecord(type: .ecdsaP521, rawPrivateKey: key.rawRepresentation, comment: comment, created: .now)
        }
        throw SSHKeyError.unsupported(String(localized: "EC-Kurve (unterstützt: P-256, P-384, P-521)"))
    }
}
