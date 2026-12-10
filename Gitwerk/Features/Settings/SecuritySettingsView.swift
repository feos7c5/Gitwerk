import SwiftUI

/// Sicherheit: Face ID vor dem Push, Geheimnis-Scanner und signierte Commits.
struct SecuritySettingsView: View {
    @Environment(\.appSettings) private var settings
    @State private var keys: [SSHKeyRecord] = []

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.confirmPush) {
                    Label("Push mit \(DeviceAuth.biometryName) bestätigen", systemImage: "faceid")
                }
            } footer: {
                Text("Bevor etwas auf den Server hochgeladen wird, fragt Gitwerk nach \(DeviceAuth.biometryName). So pusht niemand versehentlich – auch nicht, wenn jemand anderes dein entsperrtes Gerät in der Hand hat.")
            }

            Section {
                Toggle(isOn: $settings.scanSecrets) {
                    Label("Vor Commit und Push nach Geheimnissen suchen", systemImage: "exclamationmark.lock")
                }
            } footer: {
                Text("Erkennt z. B. Zugangsschlüssel von AWS, GitHub, GitLab, Slack, Stripe und Google sowie private Schlüssel und Passwörter in Konfigurationsdateien. Du wirst gewarnt, bevor so etwas den Server erreicht.")
            }

            signingSection
        }
        .navigationTitle("Sicherheit")
        .onAppear {
            keys = SSHKeyStore.all()
            if settings.signingKeyID.isEmpty || !keys.contains(where: { $0.id.uuidString == settings.signingKeyID }) {
                settings.signingKeyID = keys.first?.id.uuidString ?? ""
            }
            if keys.isEmpty { settings.signCommits = false }
        }
    }

    @ViewBuilder
    private var signingSection: some View {
        @Bindable var settings = settings
        Section {
            Toggle(isOn: $settings.signCommits) {
                Label("Commits signieren", systemImage: "checkmark.seal")
            }
            .disabled(keys.isEmpty)
            if settings.signCommits && !keys.isEmpty {
                Picker("Schlüssel", selection: $settings.signingKeyID) {
                    ForEach(keys) { key in
                        Text("\(key.type.label) · \(key.comment)").tag(key.id.uuidString)
                    }
                }
            }
            if keys.isEmpty {
                NavigationLink {
                    SSHKeysView()
                } label: {
                    Label("Zuerst einen SSH-Schlüssel anlegen", systemImage: "key.horizontal")
                }
            }
        } header: {
            Text("Signierte Commits")
        } footer: {
            Text("""
            Signierte Commits beweisen, dass sie wirklich von dir stammen. Damit der Server sie als „Verified“ anzeigt, trage den öffentlichen Schlüssel dort zusätzlich als **Signaturschlüssel** ein:
            • GitHub: Settings → SSH and GPG keys → New SSH key → Key type „Signing Key“
            • GitLab: Preferences → SSH Keys → Usage type „Signing“
            • Codeberg/Forgejo: Einstellungen → SSH-/GPG-Schlüssel (Schlüssel verifizieren)
            Mit einem Secure-Enclave-Schlüssel fragt Gitwerk bei jedem Commit nach \(DeviceAuth.biometryName).
            """)
        }
    }
}
