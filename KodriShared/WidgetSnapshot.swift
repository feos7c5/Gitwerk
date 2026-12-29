import SwiftUI

/// Alles, was die Widgets anzeigen. Die App schreibt es, das Widget liest es nur.
struct WidgetSnapshot: Codable, Equatable {
    static let fileName = "widget-snapshot.json"

    var updated: Date
    var accent: ColorPair
    var repositories: [Repository]
    /// Offene Pull Requests und Issues, neueste zuerst.
    var items: [Item]
    /// Verbundene Accounts mit ihren Beiträgen je Tag.
    var accounts: [Account]?

    struct Repository: Codable, Equatable, Identifiable {
        var id: String { name }
        var name: String
        var monogram: String
        var color: ColorPair
        var branch: String
        var changes: Int
        var ahead: Int
        var behind: Int
        var commits: [Commit]
        var activity: Activity
        /// Kennung des Accounts, über den das Projekt läuft.
        var account: String?
    }

    struct Account: Codable, Equatable, Hashable, Identifiable {
        /// „server/name“
        var id: String
        var name: String
        /// z. B. „GitHub“
        var service: String
        /// Beiträge je Tag, der letzte Eintrag gehört zu `lastDay`.
        var days: [Int]
        var lastDay: Int
    }

    struct Commit: Codable, Equatable, Identifiable {
        var id: String
        var summary: String
        var author: String
        var date: Date
    }

    /// Commits je Tag. Der letzte Eintrag gehört zu `lastDay`, der davor zum Vortag und so weiter.
    struct Activity: Codable, Equatable {
        static let length = 26 * 7
        /// So viele Tage zurück werden auch geänderte Zeilen gezählt.
        static let lineDays = 30

        var lastDay: Int
        var all: [Int]
        var mine: [Int]
        var added: [Int]
        var removed: [Int]

        static let empty = Activity(lastDay: 0, all: [], mine: [], added: [], removed: [])

        func value(_ values: [Int], on day: Int) -> Int {
            let index = values.count - 1 - (lastDay - day)
            return values.indices.contains(index) ? values[index] : 0
        }
    }

    struct Item: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case pull, issue }
        var id: String { "\(repository)-\(kind.rawValue)-\(number)" }
        var kind: Kind
        var repository: String
        var number: Int
        var title: String
        var author: String
        var date: Date?
        var isDraft: Bool
    }

    /// Fortlaufende Nummer eines Kalendertages in der Zeitzone des Geräts.
    static func day(_ date: Date, calendar: Calendar = .current) -> Int {
        let reference = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        return calendar.dateComponents([.day], from: reference, to: calendar.startOfDay(for: date)).day ?? 0
    }

    // MARK: Ablage

    enum Loaded {
        case ready(WidgetSnapshot)
        /// Speicher vorhanden, aber die App hat noch nichts hineingeschrieben.
        case neverWritten
        /// Die Signatur erlaubt keinen gemeinsamen Speicher.
        case noAccess
    }

    static func load() -> Loaded {
        if let data = SharedContainer.read(name: fileName),
           let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) { return .ready(snapshot) }
        return SharedContainer.access == .none ? .noAccess : .neverWritten
    }

    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return SharedContainer.write(data, name: Self.fileName)
    }

    // MARK: Links in die App

    /// gitwerk://repo/<Name>?section=changes|history|team
    static func link(repository: String, section: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "gitwerk"
        components.host = "repo"
        components.path = "/" + repository
        if let section { components.queryItems = [URLQueryItem(name: "section", value: section)] }
        return components.url ?? URL(string: "gitwerk://open")!
    }
}

/// Farbe für Hell und Dunkel.
struct ColorPair: Codable, Equatable, Hashable {
    var light: UInt32
    var dark: UInt32

    var color: Color {
        #if canImport(UIKit)
        let pair = self
        return Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #else
        // Nur für die Vorschaubilder im Build (ci/widget-preview).
        let hex = ColorPair.previewIsDark ? dark : light
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        #endif
    }

    #if !canImport(UIKit)
    nonisolated(unsafe) static var previewIsDark = false
    #endif
}
