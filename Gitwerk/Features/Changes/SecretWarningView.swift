import SwiftUI

/// Warnt vor möglichen Passwörtern, Tokens oder privaten Schlüsseln in Änderungen.
struct SecretWarningView: View {
    let findings: [SecretFinding]
    /// „Commit“ oder „Push“ – für die Beschriftung.
    let actionTitle: String
    let onProceed: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "exclamationmark.lock.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.orange)
                        Text("Mögliche Geheimnisse gefunden")
                            .font(.title3.weight(.semibold))
                        Text("In deinen Änderungen sieht etwas aus wie ein Passwort, ein Zugangsschlüssel oder ein privater Schlüssel. Einmal hochgeladen, kann es jeder mit Zugriff auf das Repository lesen – auch, wenn du es später wieder löschst.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

                Section("Fundstellen (\(findings.count))") {
                    ForEach(findings) { finding in
                        findingRow(finding)
                    }
                }

                Section("So behebst du es") {
                    Label("Das Geheimnis aus der Datei entfernen und z. B. in eine Datei schreiben, die in .gitignore steht.", systemImage: "1.circle")
                    if findings.contains(where: { $0.commit != nil }) {
                        Label("Den betroffenen Commit ändern („Letzten Commit ändern“ oder „Rückgängig-Verlauf“).", systemImage: "2.circle")
                    } else {
                        Label("Die Datei danach erneut stagen.", systemImage: "2.circle")
                    }
                    Label("War es ein echtes Passwort, es beim Anbieter vorsichtshalber ändern.", systemImage: "3.circle")
                }
                .font(.subheadline)
            }
            .navigationTitle("Achtung")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
        }
    }

    private func location(of finding: SecretFinding) -> String {
        if let line = finding.line { return "\(finding.path):\(line)" }
        return finding.path
    }

    private func findingRow(_ finding: SecretFinding) -> some View {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label(finding.kind, systemImage: "key.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                if let commit = finding.commit {
                                    SHAChip(sha: commit)
                                }
                            }
                            Text(location(of: finding))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(finding.preview)
                                .font(.caption.monospaced())
                                .lineLimit(2)
                        }
    }

    private var actionBar: some View {
                VStack(spacing: 10) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Abbrechen und prüfen").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    Button(role: .destructive) {
                        dismiss()
                        onProceed()
                    } label: {
                        Text("Trotzdem \(actionTitle) – ist kein Geheimnis").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                .padding()
    }
}
