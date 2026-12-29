// Live-Aktivitäten, Dynamic Island und Kontrollzentrum gibt es nur auf iPhone und iPad.
#if !targetEnvironment(macCatalyst)
import AppIntents
import SwiftUI
import WidgetKit

/// Kontrollzentrum: Alle Repositories fetchen (öffnet Kodri und startet den Vorgang mit Live-Aktivität).
struct FetchAllControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "de.gitwerk.control.fetchAll") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "gitwerk://fetch-all")!)) {
                Label("Alle fetchen", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Alle Repositories fetchen")
        .description("Holt neue Commits für alle Repositories in Kodri.")
    }
}

/// Kontrollzentrum: Kodri öffnen.
struct OpenKodriControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "de.gitwerk.control.open") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "gitwerk://open")!)) {
                Label("Kodri", systemImage: "arrow.triangle.branch")
            }
        }
        .displayName("Kodri öffnen")
    }
}
#endif
