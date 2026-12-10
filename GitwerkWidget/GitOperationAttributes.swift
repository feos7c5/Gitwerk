// Live-Aktivitäten, Dynamic Island und Kontrollzentrum gibt es nur auf iPhone und iPad.
#if !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// Live-Aktivität für laufende Git-Vorgänge (Klonen, Fetch, Pull, Push …).
/// Identische Definition liegt im App-Target (Gitwerk/LiveActivity/GitOperationAttributes.swift).
struct GitOperationAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        var detail: String
        var progress: Double?
        var isFinished: Bool
        var isError: Bool
    }

    var repository: String
    var operation: String
    var symbol: String
}
#endif
