import SwiftUI
import WidgetKit

// Bausteine aller Widgets. Diese Datei und WidgetViews.swift hängen nur von WidgetSnapshot ab,
// damit der Build daraus Vorschaubilder erzeugen kann (ci/widget-preview).

enum WidgetPalette {
    static let added = ColorPair(light: 0x1A7F37, dark: 0x3FB950)
    static let removed = ColorPair(light: 0xCF222E, dark: 0xF85149)
    static let changed = ColorPair(light: 0xBC4C00, dark: 0xF0883E)
    static let pull = ColorPair(light: 0x8250DF, dark: 0xA371F7)
}

extension WidgetFamily {
    var isSmall: Bool { self == .systemSmall }
    var isLarge: Bool { self == .systemLarge || self == .systemExtraLarge }
}

/// Kopfzeile: Titel links, rechts optional der Fetch-Knopf.
struct WidgetHeader: View {
    let title: String
    let symbol: String
    var tint: Color
    var showsFetch = true

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .widgetAccentable()
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if showsFetch { FetchButton() }
        }
    }
}

struct FetchButton: View {
    var body: some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        Button(intent: FetchAllIntent()) { icon }
            .buttonStyle(.plain)
            .accessibilityLabel("Alle Projekte fetchen")
        #else
        icon
        #endif
    }

    private var icon: some View {
        Image(systemName: "arrow.clockwise")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .background(.primary.opacity(0.08), in: .circle)
    }
}

/// Farbiges Quadrat mit den Initialen des Projekts – wie in der App.
struct RepositoryBadge: View {
    let repository: WidgetSnapshot.Repository
    var size: CGFloat = 28

    var body: some View {
        Text(repository.monogram)
            .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(repository.color.color.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .widgetAccentable()
    }
}

/// „↑2“ oder „↓1“
struct SyncCount: View {
    let symbol: String
    let count: Int

    var body: some View {
        if count > 0 {
            HStack(spacing: 1) {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                Text("\(count)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// Anzahl der Änderungen oder ein Häkchen.
struct ChangeCount: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WidgetPalette.changed.color)
                .padding(.horizontal, 8)
                .frame(minWidth: 26, minHeight: 20)
                .background(WidgetPalette.changed.color.opacity(0.16), in: .capsule)
        } else {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(WidgetPalette.added.color)
                .frame(minWidth: 26, minHeight: 20)
        }
    }
}

/// Hinweis statt Inhalt.
struct WidgetMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Zahlen für das Statistik-Widget und den Sperrbildschirm.
struct WidgetStats {
    let counts: DayCounts
    let added: Int
    let removed: Int

    init(_ repositories: [WidgetSnapshot.Repository], onlyMine: Bool, account: WidgetSnapshot.Account? = nil, today: Int = WidgetSnapshot.day(.now)) {
        counts = account.map { DayCounts($0, today: today) } ?? DayCounts(repositories, onlyMine: onlyMine, today: today)
        var added = 0, removed = 0
        for repository in repositories {
            for day in (today - 6)...today {
                added += repository.activity.value(repository.activity.added, on: day)
                removed += repository.activity.value(repository.activity.removed, on: day)
            }
        }
        self.added = added
        self.removed = removed
    }
}

extension Date {
    /// „vor 2 Std.“
    var widgetRelative: String {
        let seconds = Date.now.timeIntervalSince(self)
        if seconds < 60 { return "gerade eben" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: .now)
    }
}

extension Int {
    /// 1234 -> „1,2k“
    var compact: String {
        if self < 1000 { return "\(self)" }
        let thousands = Double(self) / 1000
        return thousands < 10 ? String(format: "%.1fk", thousands).replacingOccurrences(of: ".", with: ",") : "\(Int(thousands))k"
    }
}
