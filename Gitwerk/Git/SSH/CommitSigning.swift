import CryptoKit
import Foundation
import libgit2
import Security

/// Signierte Commits mit SSH-Schlüsseln (Format „SSHSIG“, wie `git commit -S` mit gpg.format=ssh).
/// GitHub, GitLab und Forgejo zeigen solche Commits als „Verified“ an, wenn der Schlüssel als Signaturschlüssel hinterlegt ist.
enum CommitSigning {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "signCommits") }

    static var keyID: UUID? {
        UserDefaults.standard.string(forKey: "signingKeyID").flatMap(UUID.init(uuidString:))
    }

    /// Der aktive Signaturschlüssel oder nil, wenn nicht signiert werden soll.
    static func activeKey() -> SSHKeyRecord? {
        guard isEnabled else { return nil }
        let keys = SSHKeyStore.all()
        if let keyID, let key = keys.first(where: { $0.id == keyID }) { return key }
        return keys.first
    }

    /// Erzeugt die ASCII-geschützte SSH-Signatur für den Commit-Inhalt.
    static func armoredSignature(for content: Data, key: SSHKeyRecord) throws -> String {
        guard let publicKey = key.publicKeyBlob else { throw GitError("Öffentlicher Schlüssel fehlt.") }
        let namespace = "git"
        let hashAlgorithm = "sha512"
        let digest = Data(SHA512.hash(data: content))

        var signedData = Data("SSHSIG".utf8)
        signedData += sshString(Data(namespace.utf8))
        signedData += sshString(Data())
        signedData += sshString(Data(hashAlgorithm.utf8))
        signedData += sshString(digest)

        let (algorithm, signature) = try sign(signedData, key: key)
        let signatureBlob = sshString(Data(algorithm.utf8)) + sshString(signature)

        var blob = Data("SSHSIG".utf8)
        blob += uint32(1)
        blob += sshString(publicKey)
        blob += sshString(Data(namespace.utf8))
        blob += sshString(Data())
        blob += sshString(Data(hashAlgorithm.utf8))
        blob += sshString(signatureBlob)

        let base64 = blob.base64EncodedString()
        var lines: [String] = []
        var index = base64.startIndex
        while index < base64.endIndex {
            let end = base64.index(index, offsetBy: 70, limitedBy: base64.endIndex) ?? base64.endIndex
            lines.append(String(base64[index..<end]))
            index = end
        }
        return "-----BEGIN SSH SIGNATURE-----\n" + lines.joined(separator: "\n") + "\n-----END SSH SIGNATURE-----"
    }

    private static func sign(_ data: Data, key: SSHKeyRecord) throws -> (String, Data) {
        switch key.type {
        case .ed25519:
            let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: key.rawPrivateKey)
            return ("ssh-ed25519", try privateKey.signature(for: data))
        case .ecdsaP256:
            let signature = try P256.Signing.PrivateKey(rawRepresentation: key.rawPrivateKey).signature(for: data)
            return ("ecdsa-sha2-nistp256", ecdsaBlob(signature.rawRepresentation))
        case .ecdsaP384:
            let signature = try P384.Signing.PrivateKey(rawRepresentation: key.rawPrivateKey).signature(for: data)
            return ("ecdsa-sha2-nistp384", ecdsaBlob(signature.rawRepresentation))
        case .ecdsaP521:
            let signature = try P521.Signing.PrivateKey(rawRepresentation: key.rawPrivateKey).signature(for: data)
            return ("ecdsa-sha2-nistp521", ecdsaBlob(signature.rawRepresentation))
        case .secureEnclave:
            let signature = try key.secureEnclaveKey(reason: "Commit signieren").signature(for: data)
            return ("ecdsa-sha2-nistp256", ecdsaBlob(signature.rawRepresentation))
        case .rsa:
            let rsa = try GitwerkRSAPrivateKey(pkcs1: key.rawPrivateKey)
            var error: Unmanaged<CFError>?
            guard let signature = SecKeyCreateSignature(rsa.secKey, .rsaSignatureMessagePKCS1v15SHA512,
                                                        data as CFData, &error) as Data? else {
                throw GitError("RSA-Signatur fehlgeschlagen.")
            }
            return ("rsa-sha2-512", signature)
        }
    }

    /// r und s als mpints (SSH-Format für ECDSA-Signaturen).
    private static func ecdsaBlob(_ raw: Data) -> Data {
        let half = raw.count / 2
        return mpint(raw.prefix(half)) + mpint(raw.suffix(half))
    }

    private static func mpint(_ magnitude: Data) -> Data {
        var bytes = [UInt8](magnitude)
        while bytes.count > 1 && bytes.first == 0 { bytes.removeFirst() }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return sshString(Data(bytes))
    }

    private static func uint32(_ value: UInt32) -> Data {
        var bytes = Data(count: 4)
        bytes[0] = UInt8(truncatingIfNeeded: value >> 24)
        bytes[1] = UInt8(truncatingIfNeeded: value >> 16)
        bytes[2] = UInt8(truncatingIfNeeded: value >> 8)
        bytes[3] = UInt8(truncatingIfNeeded: value)
        return bytes
    }

    private static func sshString(_ data: Data) -> Data {
        uint32(UInt32(data.count)) + data
    }
}

extension GitRepository {
    /// Erstellt ein Commit-Objekt – signiert, falls aktiviert – und verschiebt optional HEAD.
    func createCommitObject(author: UnsafePointer<git_signature>, committer: UnsafePointer<git_signature>,
                            message: String, tree: OpaquePointer, parents: [OpaquePointer?],
                            updateHead: Bool, reflogMessage: String) throws -> git_oid {
        var parentPointers = parents
        var oid = git_oid()
        guard let key = CommitSigning.activeKey() else {
            if updateHead {
                try gitCheck(git_commit_create(&oid, pointer, "HEAD", author, committer, nil, message,
                                               tree, parentPointers.count, &parentPointers), "Commit erstellen")
            } else {
                try gitCheck(git_commit_create(&oid, pointer, nil, author, committer, nil, message,
                                               tree, parentPointers.count, &parentPointers), "Commit erstellen")
            }
            return oid
        }

        var buffer = git_buf()
        try gitCheck(git_commit_create_buffer(&buffer, pointer, author, committer, nil, message, tree,
                                              parentPointers.count, &parentPointers), "Commit vorbereiten")
        defer { git_buf_dispose(&buffer) }
        guard let content = buffer.ptr else { throw GitError("Commit-Inhalt fehlt.") }
        let signature = try CommitSigning.armoredSignature(for: Data(bytes: content, count: buffer.size), key: key)
        try gitCheck(git_commit_create_with_signature(&oid, pointer, content, signature, "gpgsig"), "Signierter Commit")
        if updateHead {
            try moveHead(to: &oid, reflogMessage: reflogMessage)
        }
        return oid
    }

    /// Setzt HEAD bzw. den aktuellen Branch auf `oid` (auch beim ersten Commit).
    func moveHead(to oid: inout git_oid, reflogMessage: String) throws {
        if isHeadUnborn {
            let branch = "refs/heads/" + (symbolicHeadBranch() ?? "main")
            var ref: OpaquePointer?
            try gitCheck(git_reference_create(&ref, pointer, branch, &oid, 1, reflogMessage), "Branch")
            git_reference_free(ref)
        } else if git_repository_head_detached(pointer) == 1 {
            try gitCheck(git_repository_set_head_detached(pointer, &oid), "HEAD")
        } else {
            var head: OpaquePointer?
            try gitCheck(git_repository_head(&head, pointer), "HEAD")
            defer { git_reference_free(head) }
            var updated: OpaquePointer?
            try gitCheck(git_reference_set_target(&updated, head, &oid, reflogMessage), "HEAD")
            git_reference_free(updated)
        }
    }
}
