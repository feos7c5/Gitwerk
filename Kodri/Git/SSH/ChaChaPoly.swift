import Foundation

/// ChaCha20 in der ursprünglichen Variante (64-Bit-Zähler, 64-Bit-Nonce) und Poly1305,
/// wie von OpenSSH für "chacha20-poly1305@openssh.com" verwendet.
enum ChaCha20 {
    @inline(__always)
    private static func rotl(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value << count) | (value >> (32 - count))
    }

    @inline(__always)
    private static func quarterRound(_ s: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        s[a] = s[a] &+ s[b]; s[d] = rotl(s[d] ^ s[a], 16)
        s[c] = s[c] &+ s[d]; s[b] = rotl(s[b] ^ s[c], 12)
        s[a] = s[a] &+ s[b]; s[d] = rotl(s[d] ^ s[a], 8)
        s[c] = s[c] &+ s[d]; s[b] = rotl(s[b] ^ s[c], 7)
    }

    private static func littleEndianWords(_ bytes: [UInt8]) -> [UInt32] {
        var words: [UInt32] = []
        words.reserveCapacity(bytes.count / 4)
        var index = 0
        while index + 3 < bytes.count {
            let b0 = UInt32(bytes[index])
            let b1: UInt32 = UInt32(bytes[index + 1]) << 8
            let b2: UInt32 = UInt32(bytes[index + 2]) << 16
            let b3: UInt32 = UInt32(bytes[index + 3]) << 24
            words.append(b0 | b1 | b2 | b3)
            index += 4
        }
        return words
    }

    private static func block(key: [UInt32], counter: UInt64, nonce: [UInt32]) -> [UInt8] {
        var state: [UInt32] = [0x6170_7865, 0x3320_646e, 0x7962_2d32, 0x6b20_6574]
        state.append(contentsOf: key)
        state.append(UInt32(truncatingIfNeeded: counter))
        state.append(UInt32(truncatingIfNeeded: counter >> 32))
        state.append(contentsOf: nonce)
        var working = state
        for _ in 0..<10 {
            quarterRound(&working, 0, 4, 8, 12); quarterRound(&working, 1, 5, 9, 13)
            quarterRound(&working, 2, 6, 10, 14); quarterRound(&working, 3, 7, 11, 15)
            quarterRound(&working, 0, 5, 10, 15); quarterRound(&working, 1, 6, 11, 12)
            quarterRound(&working, 2, 7, 8, 13); quarterRound(&working, 3, 4, 9, 14)
        }
        var output = [UInt8]()
        output.reserveCapacity(64)
        for index in 0..<16 {
            let word = working[index] &+ state[index]
            output.append(UInt8(truncatingIfNeeded: word))
            output.append(UInt8(truncatingIfNeeded: word >> 8))
            output.append(UInt8(truncatingIfNeeded: word >> 16))
            output.append(UInt8(truncatingIfNeeded: word >> 24))
        }
        return output
    }

    /// Ver-/Entschlüsselt `data` (XOR mit dem Schlüsselstrom ab `counter`).
    static func crypt(key: [UInt8], nonce: [UInt8], counter: UInt64, data: [UInt8]) -> [UInt8] {
        let keyWords = littleEndianWords(key)
        let nonceWords = littleEndianWords(nonce)
        var output = [UInt8](repeating: 0, count: data.count)
        var offset = 0
        var blockCounter = counter
        while offset < data.count {
            let stream = block(key: keyWords, counter: blockCounter, nonce: nonceWords)
            let length = min(64, data.count - offset)
            for index in 0..<length {
                output[offset + index] = data[offset + index] ^ stream[index]
            }
            offset += 64
            blockCounter &+= 1
        }
        return output
    }
}

enum Poly1305 {
    private static func le32(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        let b0 = UInt64(bytes[offset])
        let b1: UInt64 = UInt64(bytes[offset + 1]) << 8
        let b2: UInt64 = UInt64(bytes[offset + 2]) << 16
        let b3: UInt64 = UInt64(bytes[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    /// Berechnet den 16-Byte-Tag (Implementierung mit 26-Bit-Limbs).
    static func tag(key: [UInt8], message: [UInt8]) -> [UInt8] {
        let t0 = le32(key, 0), t1 = le32(key, 4), t2 = le32(key, 8), t3 = le32(key, 12)
        let r0: UInt64 = t0 & 0x3ffffff
        let r1: UInt64 = ((t0 >> 26) | (t1 << 6)) & 0x3ffff03
        let r2: UInt64 = ((t1 >> 20) | (t2 << 12)) & 0x3ffc0ff
        let r3: UInt64 = ((t2 >> 14) | (t3 << 18)) & 0x3f03fff
        let r4: UInt64 = (t3 >> 8) & 0x00fffff
        let s1: UInt64 = r1 * 5, s2: UInt64 = r2 * 5, s3: UInt64 = r3 * 5, s4: UInt64 = r4 * 5
        var h0: UInt64 = 0, h1: UInt64 = 0, h2: UInt64 = 0, h3: UInt64 = 0, h4: UInt64 = 0

        var offset = 0
        while offset < message.count {
            var block = Array(message[offset..<min(offset + 16, message.count)])
            var hibit: UInt64 = 1 << 24
            if block.count < 16 {
                block.append(1)
                block += [UInt8](repeating: 0, count: 16 - block.count)
                hibit = 0
            }
            let m0 = le32(block, 0), m1 = le32(block, 4), m2 = le32(block, 8), m3 = le32(block, 12)
            h0 += m0 & 0x3ffffff
            h1 += ((m0 >> 26) | (m1 << 6)) & 0x3ffffff
            h2 += ((m1 >> 20) | (m2 << 12)) & 0x3ffffff
            h3 += ((m2 >> 14) | (m3 << 18)) & 0x3ffffff
            h4 += (m3 >> 8) | hibit

            let d0: UInt64 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1
            var d1: UInt64 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2
            var d2: UInt64 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3
            var d3: UInt64 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4
            var d4: UInt64 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0

            var carry = d0 >> 26; h0 = d0 & 0x3ffffff
            d1 += carry; carry = d1 >> 26; h1 = d1 & 0x3ffffff
            d2 += carry; carry = d2 >> 26; h2 = d2 & 0x3ffffff
            d3 += carry; carry = d3 >> 26; h3 = d3 & 0x3ffffff
            d4 += carry; carry = d4 >> 26; h4 = d4 & 0x3ffffff
            h0 += carry * 5; carry = h0 >> 26; h0 &= 0x3ffffff
            h1 += carry
            offset += 16
        }

        var carry = h1 >> 26; h1 &= 0x3ffffff
        h2 += carry; carry = h2 >> 26; h2 &= 0x3ffffff
        h3 += carry; carry = h3 >> 26; h3 &= 0x3ffffff
        h4 += carry; carry = h4 >> 26; h4 &= 0x3ffffff
        h0 += carry * 5; carry = h0 >> 26; h0 &= 0x3ffffff
        h1 += carry

        var g0 = h0 + 5; carry = g0 >> 26; g0 &= 0x3ffffff
        var g1 = h1 + carry; carry = g1 >> 26; g1 &= 0x3ffffff
        var g2 = h2 + carry; carry = g2 >> 26; g2 &= 0x3ffffff
        var g3 = h3 + carry; carry = g3 >> 26; g3 &= 0x3ffffff
        let g4 = Int64(h4 + carry) - (1 << 26)
        if g4 >= 0 {
            h0 = g0; h1 = g1; h2 = g2; h3 = g3; h4 = UInt64(g4) & 0x3ffffff
        }

        let mask: UInt64 = 0xffff_ffff
        var w0 = (h0 | (h1 << 26)) & mask
        var w1 = ((h1 >> 6) | (h2 << 20)) & mask
        var w2 = ((h2 >> 12) | (h3 << 14)) & mask
        var w3 = ((h3 >> 18) | (h4 << 8)) & mask

        var f = w0 + le32(key, 16); w0 = f & mask
        f = w1 + le32(key, 20) + (f >> 32); w1 = f & mask
        f = w2 + le32(key, 24) + (f >> 32); w2 = f & mask
        f = w3 + le32(key, 28) + (f >> 32); w3 = f & mask

        var out = [UInt8]()
        for word in [w0, w1, w2, w3] {
            out.append(UInt8(truncatingIfNeeded: word))
            out.append(UInt8(truncatingIfNeeded: word >> 8))
            out.append(UInt8(truncatingIfNeeded: word >> 16))
            out.append(UInt8(truncatingIfNeeded: word >> 24))
        }
        return out
    }
}

enum OpenSSHChaChaPoly {
    /// Entschlüsselt den privaten Teil eines OpenSSH-Schlüssels (Sequenznummer 0, keine AAD).
    static func decrypt(keyMaterial: [UInt8], ciphertext: [UInt8], tag: [UInt8]) throws -> [UInt8] {
        guard keyMaterial.count >= 64, tag.count == 16 else { throw SSHKeyError.malformed(String(localized: "ChaCha20-Schlüssel")) }
        let mainKey = Array(keyMaterial.prefix(32))
        let nonce = [UInt8](repeating: 0, count: 8)
        let polyKey = Array(ChaCha20.crypt(key: mainKey, nonce: nonce, counter: 0, data: [UInt8](repeating: 0, count: 32)))
        let expected = Poly1305.tag(key: polyKey, message: ciphertext)
        var difference: UInt8 = 0
        for (a, b) in zip(expected, tag) { difference |= a ^ b }
        guard difference == 0 else { throw SSHKeyError.wrongPassphrase }
        return ChaCha20.crypt(key: mainKey, nonce: nonce, counter: 1, data: ciphertext)
    }
}
