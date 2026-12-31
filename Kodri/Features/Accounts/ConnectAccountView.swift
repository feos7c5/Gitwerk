import AuthenticationServices
import SwiftUI

/// Konto bei einem Dienst verbinden – erscheint als Karte von unten.
/// Im Browser anmelden (empfohlen) oder einen Zugangsschlüssel einfügen; „Verbinden“ steht oben rechts.
/// SSH ist ein eigenes Thema und liegt unter „Konten → SSH-Schlüssel“.
struct ConnectAccountView: View {
    let target: ConnectTarget
    var onDone: () -> Void = {}

    @Environment(\.credentialStore) private var credentials
    @Environment(\.appSettings) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    @State private var host = ""
    @State private var customClientID = ""
    @State private var showAdvanced = false
    @State private var pastedToken = ""
    @State private var deviceCode: DeviceCode?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var task: Task<Void, Never>?

    private var provider: AccountProvider { target.provider }
    private var kind: OAuthKind { provider.defaultKind }

    private var normalizedHost: String {
        CredentialStore.normalizeHost(target.isOwnServer ? host : provider.defaultHost ?? host)
    }

    private var builtInClientID: String? {
        OAuthDefaults.builtInClientID(for: kind, host: normalizedHost)
    }

    private var effectiveClientID: String {
        let custom = customClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? (builtInClientID ?? "") : custom
    }

    /// Browser-Anmeldung möglich (eingebaute oder eigene OAuth-App vorhanden)?
    private var browserAvailable: Bool { !effectiveClientID.isEmpty && !normalizedHost.isEmpty }

    private var displayName: String {
        target.isOwnServer ? (normalizedHost.isEmpty ? String(localized: "deinem Server") : normalizedHost) : provider.title
    }

    var body: some View {
        Form {
            if target.isOwnServer { serverSection }
            if let errorMessage { errorSection(errorMessage) }
            if let deviceCode { deviceCodeSection(deviceCode) }
            if browserAvailable {
                browserSection
            }
            tokenSection
            advancedSection
        }
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isWorking && deviceCode == nil {
                    ProgressView()
                } else if showsConnectButton {
                    Button("Verbinden", role: .confirm) {
                        Task { await saveToken() }
                    }
                    .disabled(!canSaveToken)
                }
            }
        }
        .disabled(isWorking && deviceCode == nil)
        .onAppear {
            if host.isEmpty { host = target.host ?? "" }
            reloadCustomClientID()
        }
        .onChange(of: host) { _, _ in reloadCustomClientID() }
        .onDisappear { task?.cancel() }
    }

    // MARK: Abschnitte

    private var serverSection: some View {
        Section {
            TextField("git.example.com", text: $host)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Server")
        }
    }

    private func errorSection(_ message: String) -> some View {
        Section {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.deleted)
        }
    }

    /// Die eine Hauptaktion dieses Bildschirms.
    private var browserSection: some View {
        Section {
            Button {
                startBrowserLogin()
            } label: {
                HStack(spacing: 8) {
                    if isWorking { ProgressView() }
                    Label("Im Browser anmelden", systemImage: "safari")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(isWorking)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private func deviceCodeSection(_ code: DeviceCode) -> some View {
        Section("Code bei GitHub eingeben") {
            Text(code.userCode)
                .font(.largeTitle.monospaced().weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .textSelection(.enabled)
            Button("Code kopieren & GitHub öffnen", systemImage: "safari") {
                UIPasteboard.general.string = code.userCode
                openURL(code.verificationURL)
            }
            HStack {
                ProgressView()
                Text("Warte auf Bestätigung …").foregroundStyle(.secondary)
            }
        }
    }

    /// „Verbinden“ oben rechts – sobald ein Schlüssel eingefügt ist (oder es keinen Browser-Weg gibt).
    private var showsConnectButton: Bool {
        !browserAvailable || !trimmedToken.isEmpty
    }

    private var trimmedToken: String {
        pastedToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSaveToken: Bool {
        !trimmedToken.isEmpty && !isWorking && !normalizedHost.isEmpty
    }

    private var tokenSection: some View {
        Section {
            HStack {
                SecureField("Zugangsschlüssel", text: $pastedToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .submitLabel(.done)
                    .onSubmit { if canSaveToken { Task { await saveToken() } } }
                if pastedToken.isEmpty && UIPasteboard.general.hasStrings {
                    Button("Einfügen", systemImage: "doc.on.clipboard") {
                        pastedToken = UIPasteboard.general.string ?? ""
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            Button("Schlüssel bei \(displayName) erstellen", systemImage: "arrow.up.right.square") {
                if let url = OAuthDefaults.tokenCreationURL(for: kind, host: normalizedHost) { openURL(url) }
            }
            .disabled(normalizedHost.isEmpty)
        } header: {
            Text(browserAvailable ? String(localized: "Oder mit Zugangsschlüssel") : String(localized: "Zugangsschlüssel"))
        } footer: {
            if let hint = OAuthDefaults.tokenHint(for: kind) { Text(hint) }
        }
    }

    /// Mit einer eigenen OAuth-App klappt die Anmeldung im Browser auch auf anderen Servern.
    @ViewBuilder
    private var advancedSection: some View {
        if kind == .gitlab || kind == .gitea || (kind == .github && !target.isOwnServer), builtInClientID == nil {
            Section {
                DisclosureGroup("Erweitert", isExpanded: $showAdvanced) {
                    TextField("OAuth-Client-ID", text: $customClientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    if kind != .github { LabeledContent("Redirect-URI") { Text(OAuthService.redirectURI).font(.code).textSelection(.enabled) } }
                }
            }
        }
    }

    // MARK: Ablauf

    private func reloadCustomClientID() {
        customClientID = OAuthService.customClientID(for: kind, host: normalizedHost)
        if !customClientID.isEmpty { showAdvanced = true }
    }

    private func startBrowserLogin() {
        let host = normalizedHost
        let kind = self.kind
        let clientID = effectiveClientID
        OAuthService.setClientID(customClientID, for: kind, host: host)
        errorMessage = nil
        isWorking = true

        task = Task {
            defer { isWorking = false }
            do {
                let token: OAuthToken
                if kind == .github && !OAuthService.supportsBrowserLogin(kind: kind, clientID: clientID) {
                    let code = try await OAuthService.githubDeviceCode(clientID: clientID)
                    deviceCode = code
                    UIPasteboard.general.string = code.userCode
                    openURL(code.verificationURL)
                    token = try await OAuthService.githubPoll(clientID: clientID, code: code)
                } else {
                    let request = try OAuthService.makeAuthorizationRequest(kind: kind, host: host, clientID: clientID)
                    let callback = try await webAuthenticationSession.authenticate(
                        using: request.url,
                        callbackURLScheme: OAuthService.callbackScheme,
                        preferredBrowserSession: .shared)
                    token = try await OAuthService.exchange(kind: kind, host: host, clientID: clientID,
                                                            callback: callback, request: request)
                }
                let profile = try await AccountProfile.load(kinds: [kind], host: host, token: token.accessToken)
                if target.isOwnServer { ForgeRepo.setKind(kind.forge, forHost: host) }
                credentials.saveOAuth(kind: kind, host: host, login: profile.login, token: token)
                profile.fillIdentityIfEmpty(settings)
                deviceCode = nil
                onDone()
            } catch is CancellationError {
                deviceCode = nil
            } catch let authError as ASWebAuthenticationSessionError where authError.code == .canceledLogin {
                deviceCode = nil
            } catch {
                errorMessage = error.localizedDescription
                deviceCode = nil
            }
        }
    }

    /// Prüft den eingefügten Schlüssel beim Dienst und speichert ihn mit dem echten Benutzernamen.
    private func saveToken() async {
        let token = pastedToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = normalizedHost
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let profile = try await AccountProfile.load(kinds: provider.possibleKinds, host: host, token: token)
            if target.isOwnServer { ForgeRepo.setKind(profile.kind.forge, forHost: host) }
            let account = HostAccount(host: host, username: profile.login, oauthKind: nil)
            credentials.save(account: account, token: token)
            profile.fillIdentityIfEmpty(settings)
            onDone()
        } catch is URLError {
            errorMessage = String(localized: "\(host) ist nicht erreichbar.")
        } catch {
            errorMessage = String(localized: "Der Schlüssel wurde nicht akzeptiert.")
        }
    }
}

/// Rundes Kürzel-Symbol eines Dienstes, für alle gleich in Grau.
struct ProviderBadge: View {
    let provider: AccountProvider
    var size: CGFloat = 32

    var body: some View {
        Text(provider.initial)
            .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .background(Color.primary.opacity(0.15), in: .circle)
            .accessibilityHidden(true)
    }
}

/// Karte „Konto verbinden“, die von unten hochfährt: Dienst wählen, dann anmelden.
/// Mit `host` (z. B. aus einer Klon-Adresse) geht es direkt zum passenden Dienst.
struct OAuthLoginView: View {
    var host: String? = nil

    var body: some View {
        if let host, !host.isEmpty {
            let name = CredentialStore.normalizeHost(host)
            let provider = AccountProvider.detect(host: name)
            ConnectSheet(target: ConnectTarget(provider: provider, isOwnServer: name != provider.defaultHost, host: name))
        } else {
            ProviderPickerView()
        }
    }
}

/// Liste der Dienste zum Verbinden.
struct ProviderPickerView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(AccountProvider.allCases) { provider in
                NavigationLink {
                    if provider.defaultHost != nil, provider.ownServerTitle != nil {
                        ProviderServerPicker(provider: provider) { dismiss() }
                    } else {
                        ConnectAccountView(target: ConnectTarget(provider: provider, isOwnServer: provider.defaultHost == nil)) { dismiss() }
                    }
                } label: {
                    ProviderRow(provider: provider)
                }
            }
            .navigationTitle("Konto verbinden")
            .navigationBarTitleDisplayMode(.inline)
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

/// GitHub.com oder Enterprise, GitLab.com oder eigener Server.
private struct ProviderServerPicker: View {
    let provider: AccountProvider
    let onDone: () -> Void

    var body: some View {
        List {
            NavigationLink {
                ConnectAccountView(target: ConnectTarget(provider: provider), onDone: onDone)
            } label: {
                Label(provider.cloudTitle, systemImage: "globe")
            }
            NavigationLink {
                ConnectAccountView(target: ConnectTarget(provider: provider, isOwnServer: true), onDone: onDone)
            } label: {
                Label(provider.ownServerTitle ?? "", systemImage: "server.rack")
            }
        }
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ProviderRow: View {
    let provider: AccountProvider

    var body: some View {
        HStack(spacing: 12) {
            ProviderBadge(provider: provider)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.title)
                if let subtitle = provider.subtitle {
                    Text(subtitle)
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
