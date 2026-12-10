import Foundation
import WidgetKit

/// Teilt eine Zusammenfassung der Repositories mit dem Widget (über die App Group).
enum WidgetBridge {
    static let appGroup = "group.de.gitwerk.app"
    static let fileName = "widget-repositories.json"

    /// Muss zum Gegenstück im Widget-Target passen.
    struct Entry: Codable {
        let name: String
        let branch: String
        let changes: Int
        let ahead: Int
        let behind: Int
        let updated: Date
    }

    static func publish(_ repositories: [RepositorySummary]) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return }
        let entries = repositories.map {
            Entry(name: $0.name, branch: $0.head.displayName, changes: $0.changeCount,
                  ahead: $0.head.ahead, behind: $0.head.behind, updated: .now)
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: container.appendingPathComponent(fileName), options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Deep-Link für ein Repository: gitwerk://repo/<Name>
    static func deepLink(for name: String) -> URL? {
        var components = URLComponents()
        components.scheme = "gitwerk"
        components.host = "repo"
        components.path = "/" + name
        return components.url
    }
}
