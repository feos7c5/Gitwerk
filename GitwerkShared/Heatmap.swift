import SwiftUI
import WidgetKit

/// Commit-Kästchen: eine Spalte je Woche, ganz rechts die laufende.
struct Heatmap: View {
    let counts: DayCounts
    let color: Color
    var spacing: CGFloat = 3
    var today = WidgetSnapshot.day(.now)
    var weekday = Heatmap.weekdayIndex(.now)

    var body: some View {
        GeometryReader { proxy in
            let cell = max((proxy.size.height - 6 * spacing) / 7, 1)
            let weeks = min(max(Int((proxy.size.width + spacing) / (cell + spacing)), 1), WidgetSnapshot.Activity.length / 7)
            // Rest gleichmäßig verteilen, damit die Fläche ganz gefüllt ist.
            let gap = weeks > 1 ? (proxy.size.width - CGFloat(weeks) * cell) / CGFloat(weeks - 1) : 0
            let step = cell + min(gap, spacing * 1.8)
            let peak = max(counts.recent(days: weeks * 7).max() ?? 0, 1)
            Canvas { context, size in
                let left = size.width - (CGFloat(weeks - 1) * step + cell)
                for week in 0..<weeks {
                    for row in 0..<7 {
                        let day = today - weekday + row - (weeks - 1 - week) * 7
                        guard day <= today else { continue }
                        let count = counts[day]
                        let frame = CGRect(x: left + CGFloat(week) * step, y: CGFloat(row) * (cell + spacing), width: cell, height: cell)
                        let shape = Path(roundedRect: frame, cornerRadius: cell * 0.26, style: .continuous)
                        if count == 0 {
                            context.fill(shape, with: .color(.primary.opacity(0.08)))
                        } else {
                            let share = Double(count) / Double(peak)
                            context.fill(shape, with: .color(color.opacity(share > 0.75 ? 1 : share > 0.5 ? 0.78 : share > 0.25 ? 0.56 : 0.36)))
                        }
                    }
                }
            }
        }
        .widgetAccentable()
    }

    /// 0 = erster Tag der Woche nach Einstellung des Geräts.
    static func weekdayIndex(_ date: Date, calendar: Calendar = .current) -> Int {
        (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
    }
}

/// Commits je Tag, zusammengezählt über ein oder mehrere Projekte.
struct DayCounts {
    private var values: [Int: Int] = [:]
    let today: Int

    init(_ repositories: [WidgetSnapshot.Repository], onlyMine: Bool, today: Int = WidgetSnapshot.day(.now)) {
        self.today = today
        for repository in repositories {
            let activity = repository.activity
            let source = onlyMine ? activity.mine : activity.all
            for (index, count) in source.enumerated() where count > 0 {
                values[activity.lastDay - (source.count - 1 - index), default: 0] += count
            }
        }
    }

    /// Beiträge eines Accounts; der letzte Wert gehört zu `lastDay`.
    init(_ account: WidgetSnapshot.Account, today: Int = WidgetSnapshot.day(.now)) {
        self.today = today
        for (index, count) in account.days.enumerated() where count > 0 {
            values[account.lastDay - (account.days.count - 1 - index)] = count
        }
    }

    subscript(day: Int) -> Int { values[day] ?? 0 }

    /// Die letzten Tage, heute zuletzt.
    func recent(days: Int) -> [Int] { (0..<days).map { self[today - (days - 1 - $0)] } }
    func sum(days: Int) -> Int { recent(days: days).reduce(0, +) }

    /// Tage in Folge mit mindestens einem Commit. Heute ohne Commit unterbricht die Serie noch nicht.
    var streak: Int {
        var day = self[today] > 0 ? today : today - 1
        var length = 0
        while self[day] > 0 { length += 1; day -= 1 }
        return length
    }
}
