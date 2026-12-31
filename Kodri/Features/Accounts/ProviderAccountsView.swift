import SwiftUI

/// Was gerade verbunden werden soll: der Dienst im Internet oder ein eigener Server.
struct ConnectTarget: Identifiable, Hashable {
    let provider: AccountProvider
    var isOwnServer = false
    var host: String?
    var id: String { "\(provider.rawValue)-\(isOwnServer)-\(host ?? "")" }
}

/// Alle Konten eines Anbieters: Status, Abmelden und weitere hinzufügen.
struct ProviderAccountsView: View {
    let provider: AccountProvider
    @Environment(\.credentialStore) private var credentials
    @State private var pendingRemoval: HostAccount?
    @State private var target: ConnectTarget?

    private var accounts: [HostAccount] { credentials.accounts(of: provider) }

    var body: some View {
        List {
            ForEach(accounts) { accountSection($0) }
            Section(accounts.isEmpty ? String(localized: "Konto hinzufügen") : String(localized: "Weiteres Konto hinzufügen")) {
                ConnectTargetRows(provider: provider) { target = $0 }
            }
        }
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $target) { ConnectSheet(target: $0) }
        .alert("Abmelden?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { account in
            Button("Abbrechen", role: .cancel) {}
            Button("Abmelden", role: .destructive) { credentials.delete(account) }
        } message: { account in
            Text("\(account.username) auf \(account.host). Deine Projekte bleiben erhalten.")
        }
    }

    private func accountSection(_ account: HostAccount) -> some View {
        let needsLogin = credentials.needsLogin(account)
        return Section {
            LabeledContent("Benutzer", value: account.username)
            LabeledContent("Server", value: account.host)
            LabeledContent("Anmeldung", value: account.isOAuth ? String(localized: "Browser") : String(localized: "Zugangsschlüssel"))
            LabeledContent("Status") {
                Label(needsLogin ? String(localized: "Abgelaufen") : String(localized: "Verbunden"),
                      systemImage: needsLogin ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(needsLogin ? Theme.modified : Theme.added)
            }
            if needsLogin {
                Button("Neu anmelden", systemImage: "arrow.clockwise") {
                    target = ConnectTarget(provider: provider, isOwnServer: account.host != provider.defaultHost, host: account.host)
                }
            }
            Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { pendingRemoval = account }
        }
    }
}

/// Auswahl zwischen dem Dienst im Internet und einem eigenen Server.
struct ConnectTargetRows: View {
    let provider: AccountProvider
    let onSelect: (ConnectTarget) -> Void

    var body: some View {
        if provider.defaultHost != nil {
            Button(provider.cloudTitle, systemImage: "globe") { onSelect(ConnectTarget(provider: provider)) }
        }
        if let title = provider.ownServerTitle {
            Button(title, systemImage: "server.rack") { onSelect(ConnectTarget(provider: provider, isOwnServer: true)) }
        }
    }
}

/// Karte von unten mit der Anmeldung.
struct ConnectSheet: View {
    let target: ConnectTarget
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ConnectAccountView(target: target) { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen", role: .cancel) { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

extension CredentialStore {
    func accounts(of provider: AccountProvider) -> [HostAccount] {
        accounts.filter { AccountProvider.detect(host: $0.host) == provider }
    }
}
