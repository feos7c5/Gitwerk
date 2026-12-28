#if os(iOS) && !targetEnvironment(macCatalyst)
import AppIntents

/// Fetch-Knopf in den Widgets. Als `LiveActivityIntent` läuft er im Prozess der App (auch im Hintergrund):
/// Nur sie kennt die Projekte und Konten.
struct FetchAllIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Alle Projekte fetchen"
    static let isDiscoverable = false

    /// Setzt die App beim Start; im Widget bleibt es leer.
    @MainActor static var handler: (() async -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.handler?()
        return .result()
    }
}
#endif
