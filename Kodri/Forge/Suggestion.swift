import Foundation

/// Änderungsvorschlag in einem Review-Kommentar (```` ```suggestion ````).
struct Suggestion: Hashable, Sendable {
    let lines: [String]
    /// GitLab gibt den Bereich relativ zur kommentierten Zeile an („-1+2“).
    let above: Int
    let below: Int

    /// Der erste Vorschlag im Text. Ein leerer Vorschlag bedeutet: Zeilen löschen.
    static func parse(_ text: String) -> Suggestion? {
        let all = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let start = all.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```suggestion") }) else { return nil }
        let opening = all[start].trimmingCharacters(in: .whitespaces)
        let rest = all[(start + 1)...]
        guard let end = rest.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "```" }) else { return nil }
        var above = 0, below = 0
        if let colon = opening.firstIndex(of: ":") {
            let range = opening[opening.index(after: colon)...]
            let parts = range.dropFirst().split(separator: "+")
            if range.hasPrefix("-"), parts.count == 2, let first = Int(parts[0]), let second = Int(parts[1]) {
                above = first
                below = second
            }
        }
        return Suggestion(lines: Array(all[(start + 1)..<end]), above: above, below: below)
    }

    /// Ersetzt die Zeilen `first...last` (ab 1). `expected` ist die Zeile, auf die sich der Kommentar bezieht:
    /// Steht dort inzwischen etwas anderes, wird nichts geändert.
    func apply(to text: String, first: Int, last: Int, expected: String?) throws -> String {
        // Über Unicode-Zeichen teilen: „\\r\\n“ gilt in Swift sonst als ein einziges Zeichen.
        var all = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let from = first - above, to = last + below
        guard from >= 1, from <= to, to <= all.count else { throw GitError(String(localized: "Die Stelle gibt es in der Datei nicht mehr.")) }
        func clean(_ line: String) -> String { line.hasSuffix("\r") ? String(line.dropLast()) : line }
        if let expected, clean(all[last - 1]) != clean(expected) {
            throw GitError(String(localized: "Die Datei wurde inzwischen geändert. Bitte von Hand übernehmen."))
        }
        let ending = all[last - 1].hasSuffix("\r") ? "\r" : ""
        all.replaceSubrange((from - 1)...(to - 1), with: lines.map { $0 + ending })
        return all.joined(separator: "\n")
    }
}
