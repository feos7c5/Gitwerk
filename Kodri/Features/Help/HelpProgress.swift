import SwiftUI

/// Abgehakte Schritte, gespeichert als „anleitung:nummer“ mit Komma getrennt.
struct HelpProgress: Equatable {
    static let key = "help.progress"
    private var entries: Set<String>

    init(_ text: String) { entries = Set(text.split(separator: ",").map(String.init)) }

    var text: String { entries.sorted().joined(separator: ",") }

    func isDone(_ index: Int, in guide: HelpGuide, facts: Set<HelpCheck>) -> Bool {
        entries.contains("\(guide.id):\(index)") || (guide.steps[index].check.map(facts.contains) ?? false)
    }

    func count(in guide: HelpGuide, facts: Set<HelpCheck>) -> Int {
        guide.steps.indices.filter { isDone($0, in: guide, facts: facts) }.count
    }

    func hasEntries(_ guide: HelpGuide) -> Bool { entries.contains { $0.hasPrefix("\(guide.id):") } }

    func toggled(_ index: Int, in guide: HelpGuide) -> HelpProgress {
        var next = self
        let entry = "\(guide.id):\(index)"
        if next.entries.remove(entry) == nil { next.entries.insert(entry) }
        return next
    }

    func cleared(_ guide: HelpGuide) -> HelpProgress {
        var next = self
        next.entries = entries.filter { !$0.hasPrefix("\(guide.id):") }
        return next
    }
}

extension HelpCheck {
    /// Was schon eingerichtet ist.
    @MainActor
    static var current: Set<HelpCheck> {
        let settings = AppSettings.shared
        var facts: Set<HelpCheck> = []
        if !CredentialStore.shared.accounts.isEmpty { facts.insert(.account) }
        if !RepositoryStore.shared.repositories.isEmpty { facts.insert(.project) }
        if settings.identity.isValid { facts.insert(.identity) }
        if SSHKeyStore.load() != nil { facts.insert(.sshKey) }
        if settings.signCommits { facts.insert(.signing) }
        if settings.confirmPush { facts.insert(.confirmPush) }
        if settings.scanSecrets { facts.insert(.scanner) }
        return facts
    }
}

/// Verlinkt bekannte Begriffe in Hilfetexten.
enum HelpLinks {
    private static let scheme = "kodri-help"

    static func topic(for url: URL) -> HelpTopic? {
        url.scheme == scheme ? HelpTopic(rawValue: url.lastPathComponent) : nil
    }

    /// Jeder Begriff wird nur beim ersten Mal verlinkt, längere Wörter gehen vor („Pull Request“ vor „Pull“).
    static func linked(_ text: String, excluding excluded: HelpTopic?) -> AttributedString {
        var result = AttributedString(text)
        let words = HelpTopic.allCases.flatMap { topic in topic.linkWords.map { (word: $0, topic: topic) } }
            .sorted { $0.word.count > $1.word.count }
        var used: Set<HelpTopic> = []
        var taken: [Range<String.Index>] = []
        for (word, topic) in words where !used.contains(topic) {
            var search = text.startIndex..<text.endIndex
            while let match = text.range(of: word, range: search) {
                search = match.upperBound..<text.endIndex
                guard isWholeWord(match, in: text), !taken.contains(where: { $0.overlaps(match) }) else { continue }
                taken.append(match)
                // Das eigene Thema belegt seine Stelle, bekommt aber keinen Link.
                guard topic != excluded else { continue }
                if let range = Range(match, in: result) {
                    result[range].link = URL(string: "\(scheme)://topic/\(topic.rawValue)")
                    result[range].underlineStyle = .single
                }
                used.insert(topic)
                break
            }
        }
        return result
    }

    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "-" }
        if range.lowerBound > text.startIndex, isPart(text[text.index(before: range.lowerBound)]) { return false }
        return range.upperBound == text.endIndex || !isPart(text[range.upperBound])
    }
}
