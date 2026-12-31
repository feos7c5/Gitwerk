import SwiftUI
import UIKit

// MARK: - Farbpalette

extension Color {
    /// Farbe aus Hex-Werten, die sich automatisch an Hell/Dunkel anpasst.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

/// Zentrale Farben von Kodri – angelehnt an die bewährten Git-Farben (Grün = neu, Rot = gelöscht …),
/// in Hell und Dunkel jeweils mit ausreichend Kontrast.
enum Theme {
    // Git-Bedeutungen
    static let added = Color(light: 0x1A7F37, dark: 0x3FB950)
    static let deleted = Color(light: 0xCF222E, dark: 0xF85149)
    static let modified = Color(light: 0x9A6700, dark: 0xD29922)
    static let renamed = Color(light: 0x0969DA, dark: 0x58A6FF)
    static let untracked = Color(light: 0x1B7C83, dark: 0x39C5CF)
    static let conflicted = Color(light: 0xBF3989, dark: 0xF778BA)
    static let typeChange = Color(light: 0x8250DF, dark: 0xA371F7)

    // Flächen
    /// Hintergrund der Seitenleiste (iPad/Mac) – leicht abgesetzt vom Inhalt.
    static let sidebar = Color(light: 0xF6F8FA, dark: 0x151B23)
    /// Ruhiger Hintergrund für leere Seiten und Platzhalter.
    static let canvas = Color(light: 0xFFFFFF, dark: 0x0D1117)
}

// MARK: - Akzentfarben

/// Wählbare Akzentfarbe der App (Einstellungen → Darstellung).
enum AccentTheme: String, CaseIterable, Identifiable {
    case ocean, violet, emerald, coral, magenta, graphite
    var id: String { rawValue }

    var label: String {
        switch self {
        case .ocean: String(localized: "Ozean")
        case .violet: String(localized: "Violett")
        case .emerald: String(localized: "Smaragd")
        case .coral: String(localized: "Koralle")
        case .magenta: "Magenta"
        case .graphite: String(localized: "Graphit")
        }
    }

    /// Hex-Werte für Hell und Dunkel.
    var hex: (light: UInt32, dark: UInt32) {
        switch self {
        case .ocean: (0x0969DA, 0x4493F8)
        case .violet: (0x6E40C9, 0xA371F7)
        case .emerald: (0x1A7F37, 0x3FB950)
        case .coral: (0xC4432B, 0xFF7B5C)
        case .magenta: (0xBF3989, 0xF778BA)
        case .graphite: (0x57606A, 0x9198A1)
        }
    }

    var color: Color { Color(light: hex.light, dark: hex.dark) }

    /// Die in den Einstellungen gewählte Akzentfarbe.
    static var current: AccentTheme {
        AccentTheme(rawValue: UserDefaults.standard.string(forKey: "accent") ?? "") ?? .ocean
    }
}

extension Theme {
    /// Akzentfarbe für Hervorhebungen (Markierungen, ausgewählte Elemente, HEAD).
    /// Bewusst nicht `Color.accentColor`: Die ist wie die Tönung auf Textfarbe gestellt, damit
    /// Schaltflächen nicht blau sind – weiße Schrift darauf wäre unlesbar.
    static let accent = Color(uiColor: UIColor { traits in
        let hex = AccentTheme.current.hex
        return UIColor(hex: traits.userInterfaceStyle == .dark ? hex.dark : hex.light)
    })
}

// MARK: - Projektfarben

/// Jedes Projekt bekommt automatisch eine eigene, gleichbleibende Farbe –
/// so erkennt man auf einen Blick, in welchem Projekt (oder Fenster) man gerade ist.
enum ProjectColor {
    private static let palette: [ColorPair] = [
        ColorPair(light: 0x0969DA, dark: 0x4493F8), // Blau
        ColorPair(light: 0x8250DF, dark: 0xA371F7), // Violett
        ColorPair(light: 0x1A7F37, dark: 0x3FB950), // Grün
        ColorPair(light: 0xBC4C00, dark: 0xF0883E), // Orange
        ColorPair(light: 0xBF3989, dark: 0xF778BA), // Pink
        ColorPair(light: 0x1B7C83, dark: 0x39C5CF), // Türkis
        ColorPair(light: 0x9A6700, dark: 0xD29922), // Gold
        ColorPair(light: 0xCF222E, dark: 0xFF7B72), // Rot
    ]

    static func color(for name: String) -> Color {
        let pair = pair(for: name)
        return Color(light: pair.light, dark: pair.dark)
    }

    static func pair(for name: String) -> ColorPair {
        palette[index(for: name)]
    }

    /// Stabiler Hash (FNV-1a) – `hashValue` ändert sich bei jedem Start.
    private static func index(for name: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in name.lowercased().utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(palette.count))
    }

    /// Ein bis zwei Buchstaben für das Projekt-Symbol, z. B. „my-app“ → „MA“.
    static func monogram(for name: String) -> String {
        let separators = CharacterSet(charactersIn: " -_.")
        let parts = name.components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.count >= 2, let first = parts[0].first, let second = parts[1].first {
            return String([first, second]).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}

/// Farbiges Projekt-Symbol mit Initialen.
struct ProjectMonogram: View {
    let name: String
    var size: CGFloat = 32

    var body: some View {
        let color = ProjectColor.color(for: name)
        Text(ProjectColor.monogram(for: name))
            .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Wie in Apples eigenen Apps (und Quill): Schaltflächen in Listen in Textfarbe statt Blau,
    /// Schalter grün. Farbige Hervorhebungen nutzen `Theme.accent`.
    func kodriStyle() -> some View {
        tint(.primary)
            .toggleStyle(KodriSwitchStyle())
    }
}

/// Schalter immer grün – unabhängig von der Textfarbe-Tönung.
struct KodriSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(.green)
    }
}

// MARK: - Schriftgrößen

/// Einheitliche Schriftgrößen für die ganze App (alle mit Dynamic Type).
/// Zeilentitel in Listen bekommen keine eigene Schrift (Standard: `.body`).
extension Font {
    /// Zweite Zeile in Listen: Server, Pfad, Branch, Datum.
    static let rowDetail = Font.caption
    /// Dritte, unwichtige Zeile.
    static let rowMeta = Font.caption2
    /// Kleine Zähler und Markierungen („3“, „Haupt-Ziel“).
    static let badge = Font.caption2.weight(.semibold)
    /// Code, Diffs, Commit-IDs, Pfade.
    static let code = Font.caption.monospaced()
    /// Titel in Detailansichten, z. B. Commit-Nachricht oder Pull-Request-Titel.
    static let detailTitle = Font.headline
    /// Fließtext in Hinweisen und Karten.
    static let note = Font.subheadline
}
