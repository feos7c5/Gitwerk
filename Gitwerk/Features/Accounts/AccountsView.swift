import SwiftUI

/// „Konten“: alles rund um Anmeldung an einem Ort, klar getrennt.
/// - Verbundene Konten (GitHub, GitLab, Codeberg, eigene Server) – per Browser oder Zugangsschlüssel
/// - Konto verbinden
/// - SSH-Schlüssel (nur für Adressen wie git@github.com:…)
/// - Commit-Autor (wird bei der Anmeldung automatisch ausgefüllt)
struct AccountsView: View {
    @Environment(\.credentialStore) private var credentials
    @Environment(\.appSettings) private var settings
    @State private var pendingRemoval: HostAccount?
    @State private var connecting: AccountProvider?

    var body: some View {
        List {
            connectedSection
            connectSection
            sshSection
            authorSection
            devicesSection
        }
        .navigationTitle("Konten")
        .sheet(item: $connecting) { provider in
            OAuthLoginView(provider: provider)
        }
        .alert("Abmelden?", isPresented: removalBinding,
               presenting: pendingRemoval) { account in
            Button("Abbrechen", role: .cancel) {}
            Button("Von \(account.host) abmelden", role: .destructive) { credentials.delete(account) }
        } message: { account in
            Text("Gitwerk vergisst die Anmeldung für \(account.username) auf \(account.host). Deine Projekte bleiben erhalten.")
        }
    }

    private var removalBinding: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }

    // MARK: Abschnitte

    @ViewBuilder
    private var connectedSection: some View {
        if !credentials.accounts.isEmpty {
            Section("Verbunden") {
                ForEach(credentials.accounts) { account in
                    ConnectedAccountRow(account: account, hasSecret: credentials.hasToken(account))
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                pendingRemoval = account
                            }
                            .tint(.red)
                        }
                        .contextMenu {
                            Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                pendingRemoval = account
                            }
                        }
                }
            }
        }
    }

    private var connectSection: some View {
        Section {
            ForEach(AccountProvider.allCases) { provider in
                Button {
                    connecting = provider
                } label: {
                    ProviderRow(provider: provider)
                }
            }
        } header: {
            Text("Konto verbinden")
        } footer: {
            Text("Für öffentliche Projekte brauchst du kein Konto. Mit einem Konto lädst du private Projekte und lädst Änderungen hoch.")
        }
    }

    private var sshKeyCount: Int { SSHKeyStore.all().count }

    private var sshSection: some View {
        Section {
            NavigationLink {
                SSHKeysView()
            } label: {
                LabeledContent {
                    Text(sshKeyCount == 0 ? "keiner" : "\(sshKeyCount)")
                } label: {
                    Label("SSH-Schlüssel", systemImage: "key.horizontal")
                }
            }
        } header: {
            Text("SSH")
        } footer: {
            Text("Nur nötig, wenn du Adressen wie git@github.com:name/projekt.git verwendest. Für https://-Adressen reicht ein verbundenes Konto.")
        }
    }

    @ViewBuilder
    private var authorSection: some View {
        @Bindable var settings = settings
        Section {
            TextField("Name", text: $settings.authorName)
                .textContentType(.name)
            TextField("E-Mail", text: $settings.authorEmail)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Commit-Autor")
        } footer: {
            Text("So erscheinst du in der Versionsgeschichte. Wird beim Verbinden eines Kontos automatisch ausgefüllt.")
        }
    }

    /// Ob Konten und Schlüssel über den iCloud-Schlüsselbund auf andere Geräte gehen.
    private var devicesSection: some View {
        let state = Keychain.syncDescription
        return Section {
            HStack {
                Label(state.ok == false ? "Nur auf diesem Gerät" : "iCloud-Schlüsselbund",
                      systemImage: state.ok == false ? "iphone" : "icloud")
                Spacer()
                if let ok = state.ok {
                    Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(ok ? Theme.added : Theme.modified)
                }
            }
        } header: {
            Text("Andere Geräte")
        } footer: {
            Text(state.text)
        }
    }

}

private struct ConnectedAccountRow: View {
    let account: HostAccount
    let hasSecret: Bool

    private var provider: AccountProvider { AccountProvider.detect(host: account.host) }
    private var method: String { account.isOAuth ? "Browser-Anmeldung" : "Zugangsschlüssel" }

    var body: some View {
        HStack(spacing: 12) {
            ProviderBadge(provider: provider)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.username.isEmpty ? account.host : account.username)
                    .lineLimit(1)
                Text("\(account.host) · \(method)")
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if hasSecret {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.added)
                    .accessibilityLabel("Verbunden")
            } else {
                Label("Neu anmelden", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.modified)
            }
        }
    }
}
