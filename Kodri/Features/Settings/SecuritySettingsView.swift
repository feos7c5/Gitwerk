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
            }

            Section {
                Toggle(isOn: $settings.scanSecrets) {
                    Label("Vor Commit und Push nach Geheimnissen suchen", systemImage: "exclamationmark.lock")
                }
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
            Text("Den öffentlichen Schlüssel beim Anbieter zusätzlich als Signaturschlüssel eintragen.")
        }
    }
}
