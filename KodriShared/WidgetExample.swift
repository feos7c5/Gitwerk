import Foundation

extension WidgetSnapshot {
    /// Beispieldaten für die Widget-Galerie und die Vorschaubilder im Build.
    static var example: WidgetSnapshot {
        func repository(_ name: String, _ monogram: String, _ color: ColorPair, branch: String, changes: Int, ahead: Int, behind: Int,
                        hours: Double, seed: Int, _ messages: [String]) -> Repository {
            let counts = (0..<Activity.length).map { day -> Int in
                let noise = (day &* 7919 &+ seed &* 104_729) % 97
                return day > Activity.length - 6 ? 1 + noise % 5 : noise < 38 ? 0 : noise % 6
            }
            let commits = messages.enumerated().map { index, message in
                Commit(id: "\(name)\(index)", summary: message, author: index % 3 == 2 ? "Mia" : "Alex",
                       date: .now.addingTimeInterval(-3600 * (hours + Double(index) * 9)))
            }
            return Repository(name: name, monogram: monogram, color: color, branch: branch, changes: changes, ahead: ahead, behind: behind,
                              commits: commits,
                              activity: Activity(lastDay: day(.now), all: counts, mine: counts,
                                                 added: counts.suffix(Activity.lineDays).map { $0 * 41 },
                                                 removed: counts.suffix(Activity.lineDays).map { $0 * 13 }))
        }
        let blue = ColorPair(light: 0x0969DA, dark: 0x4493F8)
        return WidgetSnapshot(updated: .now, accent: blue, repositories: [
            repository("weather-app", "WA", blue, branch: "main", changes: 3, ahead: 1, behind: 0, hours: 1.5, seed: 1,
                       ["feat(map): rain radar", "fix(ui): map in landscape", "docs: shorten readme", "ci: new runner"]),
            repository("website", "WE", ColorPair(light: 0xBF3989, dark: 0xF778BA), branch: "develop", changes: 0, ahead: 0, behind: 2, hours: 5, seed: 2,
                       ["style: new start page", "fix: contact form", "feat: dark mode"]),
            repository("recipes", "RE", ColorPair(light: 0x1A7F37, dark: 0x3FB950), branch: "main", changes: 12, ahead: 0, behind: 0, hours: 26, seed: 5,
                       ["feat: shopping list", "refactor: database"]),
            repository("notes", "NO", ColorPair(light: 0xBC4C00, dark: 0xF0883E), branch: "main", changes: 0, ahead: 0, behind: 0, hours: 70, seed: 9,
                       ["feat: search", "fix: crash on launch"]),
        ], items: [
            Item(kind: .pull, repository: "weather-app", number: 42, title: "Rain radar for Europe", author: "mia", date: .now, isDraft: false),
            Item(kind: .issue, repository: "website", number: 17, title: "Form submits twice", author: "tom", date: .now, isDraft: false),
            Item(kind: .pull, repository: "recipes", number: 8, title: "Share shopping list", author: "alex", date: .now, isDraft: true),
            Item(kind: .issue, repository: "weather-app", number: 39, title: "Temperature in Fahrenheit", author: "sam", date: .now, isDraft: false),
        ])
    }
}
