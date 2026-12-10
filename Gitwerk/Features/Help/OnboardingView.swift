import SwiftUI

// MARK: - Neuigkeiten je Version

struct WhatsNewItem: Identifiable {
    let id = UUID()
    let symbol: String
    let title: String
    let text: String
}

/// Neuigkeiten, die nach einem Update einmalig angezeigt werden.
/// Für jede neue Version einfach einen Eintrag ergänzen.
enum WhatsNew {
    static let releases: [String: [WhatsNewItem]] = [
        "4.2": [
            WhatsNewItem(symbol: "sidebar.left",
                         title: "Alle Projekte auf einen Blick",
                         text: "Auf iPad und Mac stehen links jetzt alle Projekte – mit Branch, Änderungen und ↑↓. Einstellungen, Suche und Hilfe sitzen unten in der Seitenleiste."),
            WhatsNewItem(symbol: "arrow.triangle.2.circlepath",
                         title: "Ein Knopf zum Synchronisieren",
                         text: "Oben im Projekt zeigt ein Knopf immer den nächsten Schritt: Pull, wenn es Neues gibt – Push, wenn deine Commits warten – sonst Fetch. Daneben wechselst du den Branch."),
            WhatsNewItem(symbol: "point.3.connected.trianglepath.dotted",
                         title: "Sync-Ziele pro Projekt",
                         text: "Jedes Projekt synchronisiert, wohin du willst: GitHub & Co., eigener Server per SSH oder ein Ordner in iCloud Drive, auf dem USB-Stick oder NAS. Weitere Ziele werden auf Wunsch bei jedem Push als Backup mitgesichert."),
            WhatsNewItem(symbol: "folder",
                         title: "Projekte liegen, wo du willst",
                         text: "Beim Klonen und Anlegen wählst du den Speicherort: in Gitwerk oder in einem eigenen Ordner (Dokumente, iCloud Drive, USB-Stick). Vorhandene Ordner öffnest du direkt – auch ohne Git, Gitwerk richtet es dann ein."),
            WhatsNewItem(symbol: "paintpalette",
                         title: "Neue Farben",
                         text: "Klarere Farben für Neu, Geändert und Gelöscht. Jedes Projekt hat jetzt seine eigene Farbe, und unter Einstellungen → Darstellung wählst du deine Akzentfarbe."),
        ],
        "4.1": [
            WhatsNewItem(symbol: "person.crop.circle.badge.checkmark",
                         title: "Konten an einem Ort",
                         text: "Einstellungen → Konten: GitHub, GitLab, Codeberg und eigene Server – im Browser anmelden, SSH-Schlüssel und dein Name für Commits."),
            WhatsNewItem(symbol: "safari",
                         title: "Anmelden mit einem Tipp",
                         text: "Im Browser „Autorisieren“ tippen – fertig. Name und E-Mail werden automatisch übernommen."),
            WhatsNewItem(symbol: "hand.point.up.left",
                         title: "Tipps direkt in der App",
                         text: "Beim ersten Öffnen zeigt Gitwerk mit Pfeilen, was wo ist. Unter Hilfe kannst du die Tipps jederzeit wieder einschalten."),
            WhatsNewItem(symbol: "macbook.and.iphone",
                         title: "Auch für den Mac",
                         text: "Gitwerk läuft jetzt auf iPhone, iPad und Mac – mit Menüleiste, Tastaturkürzeln und mehreren Fenstern."),
            WhatsNewItem(symbol: "circle.lefthalf.filled",
                         title: "Hell und Dunkel",
                         text: "Folgt automatisch deinem Gerät – oder fest einstellbar unter Einstellungen → Darstellung."),
        ],
    ]

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    /// Neuigkeiten für die laufende Version, falls vorhanden.
    static var currentItems: [WhatsNewItem]? { releases[currentVersion] }
}

/// Blatt „Neu in Gitwerk …“ – erscheint einmalig nach einem Update (nicht bei der Erstinstallation).
struct WhatsNewView: View {
    let version: String
    let items: [WhatsNewItem]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(items) { item in
                        WhatsNewRow(item: item)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                Button {
                    dismiss()
                } label: {
                    Text("Weiter").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .frame(maxWidth: 520)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Schließen")
            .padding(16)
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 84, height: 84)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.2)), in: .circle)
            Text("Neu in Gitwerk \(version)")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
        }
    }
}

private struct WhatsNewRow: View {
    let item: WhatsNewItem

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: item.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline)
                Text(item.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
