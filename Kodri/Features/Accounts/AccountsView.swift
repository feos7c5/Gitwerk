import SwiftUI

/// „Konten“: Anbieter mit ihrem Status, SSH-Schlüssel und Commit-Autor.
struct AccountsView: View {
    @Environment(\.credentialStore) private var credentials
    @Environment(\.appSettings) private var settings
    @State private var target: ConnectTarget?

    var body: some View {
        List {
            Section { ForEach(AccountProvider.allCases) { providerRow($0) } }
            sshSection
            authorSection
            devicesSection
        }
        .navigationTitle("Konten")
        .sheet(item: $target) { ConnectSheet(target: $0) }
        .task { await credentials.check() }
        .refreshable { await credentials.check() }
    }

    // MARK: Abschnitte

    /// Mit Konto oder mehreren Möglichkeiten öffnet sich die Seite des Anbieters, sonst gleich die Anmeldung.
    @ViewBuilder
    private func providerRow(_ provider: AccountProvider) -> some View {
        let accounts = credentials.accounts(of: provider)
        if accounts.isEmpty, provider.defaultHost == nil || provider.ownServerTitle == nil {
            Button {
                target = ConnectTarget(provider: provider, isOwnServer: provider.defaultHost == nil)
            } label: {
                rowContent(provider, accounts)
            }
        } else {
            NavigationLink {
                ProviderAccountsView(provider: provider)
            } label: {
                rowContent(provider, accounts)
            }
        }
    }

    private func rowContent(_ provider: AccountProvider, _ accounts: [HostAccount]) -> some View {
        HStack {
            ProviderRow(provider: provider)
            Spacer()
            if accounts.contains(where: credentials.needsLogin) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.modified)
                    .accessibilityLabel("Anmeldung abgelaufen")
            }
            Group {
                switch accounts.count {
                case 0: Text("Verbinden")
                case 1: Text(accounts[0].username)
                default: Text("\(accounts.count) Konten")
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)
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
        }
    }

    /// Ob Konten und Schlüssel über den iCloud-Schlüsselbund auf andere Geräte gehen.
    private var devicesSection: some View {
        let isSynced = Keychain.isSynced
        return Section {
            HStack {
                Label(isSynced == false ? String(localized: "Nur auf diesem Gerät") : String(localized: "iCloud-Schlüsselbund"),
                      systemImage: isSynced == false ? "iphone" : "icloud")
                Spacer()
                if let isSynced {
                    Image(systemName: isSynced ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(isSynced ? Theme.added : Theme.modified)
                }
            }
        } header: {
            Text("Andere Geräte")
        }
    }

}
