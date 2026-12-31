import Foundation
import FoundationModels

/// KI-Funktionen mit Apples On-Device-Modell (Apple Intelligence). Nichts verlässt das Gerät.
enum AIAssistant {
    /// Maximale Länge der Eingabe (das Modell hat ein begrenztes Kontextfenster).
    private static let maxInput = 7000

    static var isAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    /// Verständlicher Grund, warum die KI gerade nicht verfügbar ist.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return String(localized: "Dieses Gerät unterstützt Apple Intelligence nicht.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Bitte Apple Intelligence in den Einstellungen aktivieren.")
        case .unavailable(.modelNotReady):
            return String(localized: "Das KI-Modell wird noch geladen. Bitte später erneut versuchen.")
        case .unavailable:
            return String(localized: "Die KI ist auf diesem Gerät gerade nicht verfügbar.")
        }
    }

    /// Sprache der App, damit das Modell auch so antwortet.
    fileprivate static var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: "de").localizedString(forLanguageCode: code) ?? "Englisch"
    }

    private static func ask(instructions: String, prompt: String) async throws -> String {
        guard isAvailable else { throw GitError(unavailableReason ?? String(localized: "KI nicht verfügbar.")) }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt)
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func clip(_ text: String) -> String {
        text.count > maxInput ? String(text.prefix(maxInput)) + "\n… (gekürzt)" : text
    }

    // MARK: Anwendungsfälle

    /// Schlägt eine Commit-Nachricht vor (Zusammenfassung + optional Beschreibung).
    static func commitMessage(for diffs: [FileDiff]) async throws -> String {
        try await ask(
            instructions: """
            Du schreibst Git-Commit-Nachrichten auf \(language). Erste Zeile: höchstens 60 Zeichen, Imperativ, \
            ohne Punkt am Ende (z. B. „Login-Fehler bei leerem Passwort beheben“). Falls hilfreich, nach einer \
            Leerzeile zwei bis drei kurze Stichpunkte mit „- “. Antworte nur mit der Nachricht.
            """,
            prompt: "Änderungen:\n" + clip(DiffText.render(diffs)))
    }

    /// Erklärt Änderungen in einfacher Sprache.
    static func explain(diffs: [FileDiff], title: String?) async throws -> String {
        try await ask(
            instructions: """
            Du erklärst Code-Änderungen auf \(language) für Menschen ohne Programmierkenntnisse. \
            Beginne mit einem Satz, was sich insgesamt ändert. Danach höchstens fünf kurze Stichpunkte. \
            Keine Fachbegriffe ohne Erklärung, kein Code.
            """,
            prompt: (title.map { "Titel: \($0)\n" } ?? "") + "Änderungen:\n" + clip(DiffText.render(diffs)))
    }

    /// Schlägt eine Zusammenführung zweier widersprüchlicher Fassungen vor.
    static func resolveConflict(fileName: String, ours: [String], theirs: [String], base: [String]?) async throws -> String {
        let prompt = """
        Datei: \(fileName)
        \(base.map { "Ursprüngliche Fassung:\n" + $0.joined(separator: "\n") + "\n" } ?? "")
        Fassung A (unsere):
        \(ours.joined(separator: "\n"))

        Fassung B (ihre):
        \(theirs.joined(separator: "\n"))
        """
        var result = try await ask(
            instructions: """
            Du löst Git-Merge-Konflikte. Führe beide Fassungen sinnvoll zu einer zusammen, sodass die Absichten \
            beider Seiten erhalten bleiben. Antworte ausschließlich mit dem zusammengeführten Text – ohne Erklärung, \
            ohne Konfliktmarker, ohne Markdown-Codeblock.
            """,
            prompt: clip(prompt))
        if result.hasPrefix("```") {
            result = result.split(separator: "\n").dropFirst().joined(separator: "\n")
            if result.hasSuffix("```") { result = String(result.dropLast(3)) }
        }
        return result.trimmingCharacters(in: .newlines)
    }

    /// Fasst einen Pull Request zusammen.
    static func summarizePullRequest(title: String, body: String, diffs: [FileDiff]) async throws -> String {
        try await ask(
            instructions: """
            Du fasst Pull Requests auf \(language) zusammen: ein Satz zum Zweck, dann bis zu fünf Stichpunkte zu den \
            wichtigsten Änderungen und – falls erkennbar – ein Stichpunkt „Achtung:“ zu möglichen Risiken.
            """,
            prompt: "Titel: \(title)\nBeschreibung: \(body)\n\nÄnderungen:\n" + clip(DiffText.render(diffs)))
    }
}

extension AIAssistant {
    /// Schlägt Titel (erste Zeile) und Beschreibung für einen neuen Pull Request vor.
    static func describePullRequest(commits: [CommitInfo], diffs: [FileDiff]) async throws -> String {
        let log = commits.prefix(30).map { "- " + $0.summary }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
            Du schreibst Pull-Request-Texte auf \(language). Erste Zeile: Titel, höchstens 70 Zeichen, ohne Punkt. \
            Danach eine Leerzeile, dann ein Abschnitt „## Was ändert sich?“ mit Stichpunkten und – falls sinnvoll – \
            „## Wie testen?“ mit kurzen Schritten. Antworte nur mit dem Text.
            """)
        guard isAvailable else { throw GitError(unavailableReason ?? String(localized: "KI nicht verfügbar.")) }
        var input = "Commits:\n" + log + "\n\nÄnderungen:\n" + DiffText.render(diffs)
        if input.count > 7000 { input = String(input.prefix(7000)) + "\n… (gekürzt)" }
        return try await session.respond(to: input).content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Fasst zusammen, was andere seit dem letzten Pull geändert haben.
    static func summarizeIncoming(commits: [CommitInfo], diffs: [FileDiff]) async throws -> String {
        guard isAvailable else { throw GitError(unavailableReason ?? String(localized: "KI nicht verfügbar.")) }
        let session = LanguageModelSession(instructions: """
            Du erklärst einem Entwickler auf \(language), was sich in seinem Projekt geändert hat. Ein Satz zum Überblick, dann \
            höchstens fünf Stichpunkte mit dem Wichtigsten, bei jedem den Namen der Person. Keine Einleitung.
            """)
        let log = commits.prefix(40).map { "- \($0.authorName): \($0.summary)" }.joined(separator: "\n")
        var input = "Commits:\n" + log + "\n\nÄnderungen:\n" + DiffText.render(diffs)
        if input.count > 7000 { input = String(input.prefix(7000)) + "\n… (gekürzt)" }
        return try await session.respond(to: input).content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Erklärt, warum ein CI-Job fehlgeschlagen sein könnte – anhand der Änderungen.
    static func explainFailure(checkNames: [String], diffs: [FileDiff]) async throws -> String {
        guard isAvailable else { throw GitError(unavailableReason ?? String(localized: "KI nicht verfügbar.")) }
        let session = LanguageModelSession(instructions: """
            Du hilfst auf \(language) bei fehlgeschlagenen automatischen Prüfungen (CI). Nenne in einfacher Sprache die \
            wahrscheinlichsten Ursachen anhand der Änderungen und was man prüfen sollte. Höchstens fünf Stichpunkte.
            """)
        var input = "Fehlgeschlagene Prüfungen: " + checkNames.joined(separator: ", ") + "\n\nÄnderungen:\n" + DiffText.render(diffs)
        if input.count > 7000 { input = String(input.prefix(7000)) + "\n… (gekürzt)" }
        return try await session.respond(to: input).content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Wandelt Diffs in kompakten Text für die KI um.
enum DiffText {
    static func render(_ diffs: [FileDiff]) -> String {
        var output = ""
        for diff in diffs {
            output += "--- \(diff.displayPath) (\(diff.kind.label), +\(diff.additions) −\(diff.deletions))\n"
            if diff.isBinary { output += "(Binärdatei)\n"; continue }
            for hunk in diff.hunks {
                for line in hunk.lines where line.kind != .noNewline {
                    switch line.kind {
                    case .addition: output += "+" + line.content + "\n"
                    case .deletion: output += "-" + line.content + "\n"
                    default: output += " " + line.content + "\n"
                    }
                }
            }
            if output.count > 12_000 { break }
        }
        return output
    }
}
