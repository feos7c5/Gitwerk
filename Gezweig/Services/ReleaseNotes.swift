import Foundation

/// Versionsnummern nach dem Muster 1.2.3, mit oder ohne „v“.
enum SemanticVersion {
    static func parse(_ tag: String) -> [Int]? {
        let core = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        let numbers = parts.compactMap { $0 }
        return numbers.count == 2 ? numbers + [0] : numbers
    }

    static func latest(in tags: [String]) -> String? {
        tags.compactMap { tag in parse(tag).map { (tag, $0) } }
            .max { $0.1.lexicographicallyPrecedes($1.1) }?.0
    }

    /// Bruch → große Stelle, neue Funktion → mittlere, sonst die kleine. Vor 1.0 rückt alles eine Stelle nach hinten.
    static func next(after tag: String?, commits: [CommitInfo]) -> String {
        guard let tag, var numbers = parse(tag) else { return "v1.0.0" }
        let entries = commits.map(ReleaseNotes.Entry.init)
        var position = entries.contains(where: \.isBreaking) ? 0 : entries.contains { $0.type == "feat" } ? 1 : 2
        if numbers[0] == 0, position < 2 { position += 1 }
        numbers[position] += 1
        for index in numbers.indices where index > position { numbers[index] = 0 }
        return (tag.hasPrefix("v") ? "v" : "") + numbers.map(String.init).joined(separator: ".")
    }
}

/// Notizen aus Commits im Format „feat(bereich): Text“.
enum ReleaseNotes {
    struct Entry {
        var type = ""
        var text: String
        var isBreaking: Bool

        init(_ commit: CommitInfo) {
            text = commit.summary
            isBreaking = commit.message.contains("BREAKING CHANGE")
            guard let colon = commit.summary.range(of: ": ") else { return }
            var head = commit.summary[..<colon.lowerBound]
            if head.hasSuffix("!") {
                head = head.dropLast()
                isBreaking = true
            }
            let name = head.prefix { $0 != "(" }
            guard !name.isEmpty, name.count <= 10, name.allSatisfy({ $0.isLetter && $0.isLowercase }) else { return }
            type = String(name)
            text = String(commit.summary[colon.upperBound...])
        }
    }

    static func text(for commits: [CommitInfo]) -> String {
        let entries = commits.filter { !$0.summary.hasPrefix("Merge ") }.map(Entry.init)
        let internalTypes: Set<String> = ["chore", "ci", "test", "build", "style", "refactor", "docs"]
        func section(_ title: String, _ items: [Entry]) -> String? {
            items.isEmpty ? nil : "## \(title)\n" + items.map { "- \($0.text)" }.joined(separator: "\n")
        }
        return [
            section("Breaking changes", entries.filter(\.isBreaking)),
            section("Features", entries.filter { !$0.isBreaking && $0.type == "feat" }),
            section("Fixes", entries.filter { !$0.isBreaking && $0.type == "fix" }),
            section("Other changes", entries.filter { !$0.isBreaking && !["feat", "fix"].contains($0.type) && !internalTypes.contains($0.type) }),
        ].compactMap { $0 }.joined(separator: "\n\n")
    }
}
