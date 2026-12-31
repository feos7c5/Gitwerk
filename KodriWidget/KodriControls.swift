// Live-Aktivitäten, Dynamic Island und Kontrollzentrum gibt es nur auf iPhone und iPad.
#if !targetEnvironment(macCatalyst)
import AppIntents
import SwiftUI
import WidgetKit

/// Kontrollzentrum: Alle Repositories fetchen (öffnet Kodri und startet den Vorgang mit Live-Aktivität).
struct FetchAllControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "de.kodri.control.fetchAll") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "kodri://fetch-all")!)) {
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
        StaticControlConfiguration(kind: "de.kodri.control.open") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "kodri://open")!)) {
                Label("Kodri", systemImage: "arrow.triangle.branch")
            }
        }
        .displayName(String(localized: "Kodri öffnen"))
    }
}
#endif
