import CryptoKit
import Foundation

/// Blowfish in der für bcrypt benötigten Form (nur Verschlüsselung und Schlüsselaufbereitung).
struct Blowfish {
    private var p: [UInt32]
    private var s: [UInt32]

    init() {
        p = BlowfishConstants.p
        s = BlowfishConstants.s0 + BlowfishConstants.s1 + BlowfishConstants.s2 + BlowfishConstants.s3
    }

    @inline(__always)
    private func f(_ x: UInt32) -> UInt32 {
        let a = s[Int(x >> 24)]
        let b = s[256 + Int((x >> 16) & 0xff)]
        let c = s[512 + Int((x >> 8) & 0xff)]
        let d = s[768 + Int(x & 0xff)]
        return ((a &+ b) ^ c) &+ d
    }

    @inline(__always)
    func encrypt(_ l: inout UInt32, _ r: inout UInt32) {
        var xl = l ^ p[0]
        var xr = r
        var i = 1
        while i < 17 {
            xr ^= f(xl) ^ p[i]
            xl ^= f(xr) ^ p[i + 1]
            i += 2
        }
        xr ^= p[17]
        l = xr
        r = xl
    }

    private static func nextWord(_ bytes: [UInt8], _ position: inout Int) -> UInt32 {
        var word: UInt32 = 0
        for _ in 0..<4 {
            word = (word << 8) | UInt32(bytes[position])
            position += 1
            if position >= bytes.count { position = 0 }
        }
        return word
    }

    /// Schlüsselaufbereitung, optional mit Salt (EksBlowfish).
    mutating func expand(key: [UInt8], salt: [UInt8]?) {
        var j = 0
        for i in 0..<18 {
            p[i] ^= Self.nextWord(key, &j)
        }
        j = 0
        var l: UInt32 = 0
        var r: UInt32 = 0
        var i = 0
        while i < 18 {
            if let salt {
                l ^= Self.nextWord(salt, &j)
                r ^= Self.nextWord(salt, &j)
            }
            encrypt(&l, &r)
            p[i] = l
            p[i + 1] = r
            i += 2
        }
        i = 0
        while i < 1024 {
            if let salt {
                l ^= Self.nextWord(salt, &j)
                r ^= Self.nextWord(salt, &j)
            }
            encrypt(&l, &r)
            s[i] = l
            s[i + 1] = r
            i += 2
        }
    }
}

/// bcrypt_pbkdf wie in OpenSSH (für verschlüsselte Schlüssel im Format "openssh-key-v1").
enum BcryptPBKDF {
    private static let magic = Array("OxychromaticBlowfishSwatDynamite".utf8)

    private static func hash(sha2pass: [UInt8], sha2salt: [UInt8]) -> [UInt8] {
        var cipher = Blowfish()
        cipher.expand(key: sha2pass, salt: sha2salt)
        for _ in 0..<64 {
            cipher.expand(key: sha2salt, salt: nil)
            cipher.expand(key: sha2pass, salt: nil)
        }
        var out = magic
        var offset = 0
        while offset < 32 {
            var l = bigEndianWord(out, offset)
            var r = bigEndianWord(out, offset + 4)
            for _ in 0..<64 { cipher.encrypt(&l, &r) }
            // Little-Endian-Ausgabe pro 32-Bit-Wort (entspricht dem Byte-Tausch in OpenSSH).
            out[offset] = UInt8(truncatingIfNeeded: l)
            out[offset + 1] = UInt8(truncatingIfNeeded: l >> 8)
            out[offset + 2] = UInt8(truncatingIfNeeded: l >> 16)
            out[offset + 3] = UInt8(truncatingIfNeeded: l >> 24)
            out[offset + 4] = UInt8(truncatingIfNeeded: r)
            out[offset + 5] = UInt8(truncatingIfNeeded: r >> 8)
            out[offset + 6] = UInt8(truncatingIfNeeded: r >> 16)
            out[offset + 7] = UInt8(truncatingIfNeeded: r >> 24)
            offset += 8
        }
        return out
    }

    private static func bigEndianWord(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        let b0: UInt32 = UInt32(bytes[offset]) << 24
        let b1: UInt32 = UInt32(bytes[offset + 1]) << 16
        let b2: UInt32 = UInt32(bytes[offset + 2]) << 8
        let b3 = UInt32(bytes[offset + 3])
        return b0 | b1 | b2 | b3
    }

    static func deriveKey(password: [UInt8], salt: [UInt8], rounds: Int, keyLength: Int) throws -> [UInt8] {
        guard rounds >= 1, !password.isEmpty, !salt.isEmpty, keyLength <= 1024 else {
            throw GitError(String(localized: "Ungültige Parameter für die Schlüsselableitung."))
        }
        let blockSize = 32
        let blocks = (keyLength + blockSize - 1) / blockSize
        var key = [UInt8](repeating: 0, count: blocks * blockSize)
        let sha2pass = Array(SHA512.hash(data: password))

        for block in 1...blocks {
            var saltInput = salt
            let blockNumber = UInt32(block)
            saltInput.append(UInt8(truncatingIfNeeded: blockNumber >> 24))
            saltInput.append(UInt8(truncatingIfNeeded: blockNumber >> 16))
            saltInput.append(UInt8(truncatingIfNeeded: blockNumber >> 8))
            saltInput.append(UInt8(truncatingIfNeeded: blockNumber))
            var temp = hash(sha2pass: sha2pass, sha2salt: Array(SHA512.hash(data: saltInput)))
            var out = temp
            if rounds > 1 {
                for _ in 2...rounds {
                    temp = hash(sha2pass: sha2pass, sha2salt: Array(SHA512.hash(data: temp)))
                    for j in 0..<out.count { out[j] ^= temp[j] }
                }
            }
            for (index, value) in out.enumerated() {
                key[index * blocks + (block - 1)] = value
            }
        }
        return Array(key.prefix(keyLength))
    }
}
