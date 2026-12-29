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
    /// Schlüssel ist die Versionsnummer. 1.0.0 ist die erste Version, da gibt es noch nichts Neues zu zeigen.
    static let releases: [String: [WhatsNewItem]] = [:]

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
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
                    Text("Weiter").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .buttonBorderShape(.capsule)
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
                    .fontWeight(.semibold)
            }
            .buttonStyle(.bordered)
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
                .background(Color(uiColor: .tertiarySystemFill), in: .circle)
                .accessibilityHidden(true)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.text)
                    .font(.note)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
