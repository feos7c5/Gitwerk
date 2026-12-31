import Foundation
import libgit2

/// Ein gefundenes mögliches Geheimnis.
struct SecretFinding: Identifiable, Hashable, Sendable {
    let id = UUID()
    let path: String
    let line: Int?
    let kind: String
    /// Ausschnitt mit unkenntlich gemachtem Geheimnis.
    let preview: String
    /// Commit, in dem der Fund steckt (nil = gestagte Änderungen).
    let commit: String?
}

/// Sucht in hinzugefügten Zeilen nach Zugangsdaten, Tokens und privaten Schlüsseln.
enum SecretScanner {
    private struct Rule {
        let kind: String
        let regex: NSRegularExpression
        /// Trifft auch auf Platzhalter wie „changeme“ zu.
        let isLoose: Bool
    }

    private static let rules: [Rule] = {
        let strict: [(String, String)] = [
            (String(localized: "AWS-Zugangsschlüssel"), #"\b(AKIA|ASIA)[0-9A-Z]{16}\b"#),
            ("GitHub-Token", #"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b"#),
            ("GitHub-Token", #"\bgithub_pat_[A-Za-z0-9_]{50,}\b"#),
            ("GitLab-Token", #"\bglpat-[A-Za-z0-9_\-]{20,}\b"#),
            ("Slack-Token", #"\bxox[abprs]-[A-Za-z0-9-]{10,}\b"#),
            ("Slack-Webhook", #"https://hooks\.slack\.com/services/[A-Za-z0-9/]+"#),
            (String(localized: "Stripe-Schlüssel"), #"\b(sk|rk)_live_[A-Za-z0-9]{20,}\b"#),
            (String(localized: "Google-API-Schlüssel"), #"\bAIza[0-9A-Za-z_\-]{35}\b"#),
            (String(localized: "OpenAI-Schlüssel"), #"\bsk-(proj-)?[A-Za-z0-9_\-]{32,}\b"#),
            (String(localized: "Anthropic-Schlüssel"), #"\bsk-ant-[A-Za-z0-9_\-]{32,}\b"#),
            (String(localized: "Privater Schlüssel"), #"-----BEGIN ((RSA|EC|DSA|OPENSSH|PGP|ENCRYPTED) )?PRIVATE KEY( BLOCK)?-----"#),
            ("JSON Web Token", #"\beyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#),
        ]
        let loose: [(String, String)] = [
            (String(localized: "Passwort in URL"), #"[a-zA-Z][a-zA-Z0-9+.\-]*://[^/\s:@]+:[^/\s:@]{4,}@[^\s]+"#),
            (String(localized: "Passwort"), #"(?i)\b(password|passwd|passwort|secret|api[_-]?key|access[_-]?token)\b\s*[:=]\s*["']?[^\s"'#]{8,}"#),
        ]
        func rules(_ definitions: [(String, String)], isLoose: Bool) -> [Rule] {
            definitions.compactMap { kind, pattern in
                (try? NSRegularExpression(pattern: pattern)).map { Rule(kind: kind, regex: $0, isLoose: isLoose) }
            }
        }
        return rules(strict, isLoose: false) + rules(loose, isLoose: true)
    }()

    /// Alle Regeln in einem Durchgang. Erst wenn hier etwas passt, werden sie einzeln geprüft.
    private static let anyRule = try? NSRegularExpression(pattern: rules.map { "(?:\($0.regex.pattern))" }.joined(separator: "|"))

    /// Dateien, bei denen Platzhalter üblich sind und die nicht geprüft werden.
    private static func isIgnored(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".lock") || lower.hasSuffix("package-lock.json") || lower.hasSuffix(".min.js")
            || lower.hasSuffix(".svg") || lower.contains("/test/fixtures/")
    }

    /// Platzhalter wie „changeme“ oder „${TOKEN}“ sind keine echten Geheimnisse.
    private static func looksLikePlaceholder(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["example", "changeme", "placeholder", "your_", "<your", "${", "{{", "xxxxxxxx", "dummy", "process.env", "os.environ"]
            .contains { lower.contains($0) }
    }

    /// Prüft eine einzelne Zeile.
    static func scan(line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        guard anyRule?.firstMatch(in: line, range: range) != nil else { return nil }
        return rules.first { rule in
            guard let match = rule.regex.firstMatch(in: line, range: range), let found = Range(match.range, in: line) else { return false }
            return !rule.isLoose || !looksLikePlaceholder(String(line[found]))
        }?.kind
    }

    /// Prüft die hinzugefügten Zeilen einer Liste von Diffs.
    static func scan(_ diffs: [FileDiff], commit: String? = nil) -> [SecretFinding] {
        var findings: [SecretFinding] = []
        for diff in diffs where !diff.isBinary && !isIgnored(diff.newPath) {
            for hunk in diff.hunks {
                for line in hunk.lines where line.kind == .addition {
                    guard line.content.count < 2000, let kind = scan(line: line.content) else { continue }
                    findings.append(SecretFinding(path: diff.newPath, line: line.newLineNumber, kind: kind,
                                                  preview: mask(line.content), commit: commit))
                    if findings.count >= 50 { return findings }
                }
            }
        }
        return findings
    }

    /// Macht lange Zeichenfolgen unkenntlich, damit das Geheimnis nicht angezeigt wird.
    static func mask(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let short = trimmed.count > 120 ? String(trimmed.prefix(120)) + "…" : trimmed
        var output = ""
        var token = ""
        func flush() {
            if token.count >= 12 {
                output += String(token.prefix(4))
                output += String(repeating: "•", count: 6)
                output += String(token.suffix(2))
            } else {
                output += token
            }
            token = ""
        }
        for character in short {
            if character.isLetter || character.isNumber || character == "_" || character == "-" {
                token.append(character)
            } else {
                flush()
                output.append(character)
            }
        }
        flush()
        return output
    }
}

extension GitRepository {
    /// Commits, die auf keinem Remote-Branch liegen (also mit dem nächsten Push neu hochgeladen würden).
    func outgoingCommitIDs(limit: Int = 50) throws -> [String] {
        var result: [String] = []
        try walk(from: { walker in
            try Self.fromHead(walker)
            _ = git_revwalk_hide_glob(walker, "refs/remotes/*")
        }, visit: { commit in
            result.append(git_commit_id(commit).pointee.hexString)
            return result.count < limit
        })
        return result
    }
}
