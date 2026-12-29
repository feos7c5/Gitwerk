import SwiftUI
import libgit2

struct SettingsView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.credentialStore) private var credentials
    @AppStorage("liveActivities") private var liveActivities = true

    var body: some View {
        NavigationStack {
            Form {
                accountsSection
                gitSection
                editorSection
                integrationSection
                Section("Hilfe") {
                    NavigationLink {
                        HelpView()
                    } label: {
                        Label("Hilfe & Begriffe", systemImage: "questionmark.circle")
                    }
                }
                appearanceSection
                infoSection
            }
            .navigationTitle("Einstellungen")
        }
    }

    private var signingStatus: String { settings.signCommits ? "signiert" : "" }

    private var accountsSummary: String {
        let count = credentials.accounts.count
        if count == 0 { return "keins" }
        return count == 1 ? "1 Konto" : "\(count) Konten"
    }

    private var accountsSection: some View {
        Section {
            NavigationLink {
                AccountsView()
            } label: {
                LabeledContent {
                    Text(accountsSummary)
                } label: {
                    Label("Konten", systemImage: "person.crop.circle")
                }
            }
            NavigationLink {
                SecuritySettingsView()
            } label: {
                LabeledContent {
                    Text(signingStatus)
                } label: {
                    Label("Sicherheit", systemImage: "lock.shield.fill")
                }
            }
        } footer: {
            Text("Anmeldung bei GitHub, GitLab, Codeberg und eigenen Servern, SSH-Schlüssel und dein Name für Commits.")
        }
    }

    @ViewBuilder
    private var gitSection: some View {
        @Bindable var settings = settings
        Section("Git") {
            TextField("Standard-Branch", text: $settings.defaultBranch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Beim Öffnen automatisch fetchen", isOn: $settings.fetchOnOpen)
            Toggle("Nach Commit standardmäßig pushen", isOn: $settings.pushAfterCommit)
            Toggle("Pull per Rebase statt Merge", isOn: $settings.pullWithRebase)
            Toggle("Submodule beim Klonen laden", isOn: $settings.cloneSubmodules)
            Toggle(isOn: $settings.autoSnapshots) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Offene Änderungen automatisch sichern")
                    Text("Vor riskanten Schritten und beim Verlassen der App")
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $settings.backgroundFetch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Im Hintergrund nach Neuem suchen")
                    Text("Meldet neue Commits auf dem Server per Mitteilung")
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: settings.backgroundFetch) { _, isOn in
                if isOn {
                    Task { _ = await Notifier.requestAuthorization() }
                }
                BackgroundRefresh.schedule()
            }
        }
    }

    @ViewBuilder
    private var editorSection: some View {
        @Bindable var settings = settings
        let fontSizeLabel = "\(Int(settings.editorFontSize)) pt"
        Section("Editor") {
            LabeledContent("Schriftgröße") {
                Stepper(fontSizeLabel, value: $settings.editorFontSize, in: 10...24)
            }
            Toggle("Syntaxfarben", isOn: $settings.syntaxColors)
            Toggle("Zeilen umbrechen", isOn: $settings.wrapLines)
            Toggle("Versteckte Dateien zeigen", isOn: $settings.showHiddenFiles)
        }
    }

    private var integrationSection: some View {
        Section {
            Label("Kurzbefehle: Fetch, Pull, Push, Commit, Status, Datei lesen/schreiben", systemImage: "square.2.layers.3d")
            Label("Widgets: Home-Bildschirm, Sperrbildschirm und Kontrollzentrum", systemImage: "rectangle.3.group")
            LabeledContent("Widget-Verbindung", value: widgetConnection)
            Label("Dateien-App: eigener Speicherort „Gitwerk“", systemImage: "folder.badge.gearshape")
            Toggle(isOn: $liveActivities) {
                Label("Live-Aktivitäten & Dynamic Island", systemImage: "platter.filled.top.iphone")
            }
        } header: {
            Text("Integration")
        } footer: {
            Text("Kurzbefehle findest du unter „Gitwerk“. Klonen, Fetch, Pull und Push erscheinen als Live-Aktivität auf dem Sperrbildschirm und in der Dynamic Island. In der Dateien-App erscheint „Gitwerk“ als eigener Speicherort – andere Apps können Dateien dort öffnen und bearbeiten.")
        }
    }

    /// Ob App und Widget Daten austauschen können – hängt davon ab, wie die App signiert wurde.
    private var widgetConnection: String {
        switch SharedContainer.access {
        case .appGroup: "App Group"
        case .keychain: "Schlüsselbund"
        case .none: "nicht möglich"
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        @Bindable var settings = settings
        Section {
            Picker("Erscheinungsbild", selection: $settings.appearance) {
                ForEach(AppSettings.Appearance.allCases) { appearance in
                    Label(appearance.label, systemImage: appearance.systemImage).tag(appearance)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            AccentPicker(selection: $settings.accent)
            if UIApplication.shared.supportsAlternateIcons {
                NavigationLink {
                    AppIconView()
                } label: {
                    Label("App-Icon", systemImage: "app")
                }
            }
            Toggle(isOn: $settings.projectColors) {
                Label("Jedes Projekt in eigener Farbe", systemImage: "paintpalette")
            }
        } header: {
            Text("Darstellung")
        } footer: {
            Text("„System“ folgt automatisch der Einstellung deines Geräts – auch wenn es abends von selbst auf Dunkel wechselt. Mit eigenen Projektfarben erkennst du sofort, in welchem Projekt du gerade bist.")
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var infoSection: some View {
        Section {
            LabeledContent("Version", value: appVersion)
            LabeledContent("libgit2", value: libgit2Version)
            NavigationLink {
                LicensesView()
            } label: {
                Text("Lizenzen")
            }
        } header: {
            Text("Info")
        }
    }

    private var libgit2Version: String {
        var major: Int32 = 0, minor: Int32 = 0, patch: Int32 = 0
        _ = git_libgit2_version(&major, &minor, &patch)
        return "\(major).\(minor).\(patch)"
    }
}

/// Farbkreise zur Wahl der Akzentfarbe.
private struct AccentPicker: View {
    @Binding var selection: AccentTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Akzentfarbe")
            HStack(spacing: 14) {
                ForEach(AccentTheme.allCases) { theme in
                    swatch(theme)
                }
            }
        }
    }

    private func swatch(_ theme: AccentTheme) -> some View {
        let isSelected = theme == selection
        return Button {
            selection = theme
        } label: {
            Circle()
                .fill(theme.color.gradient)
                .frame(width: 30, height: 30)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(3)
                .overlay {
                    Circle().stroke(isSelected ? theme.color : Color.clear, lineWidth: 2)
                }
        }
        // Mehrere Knöpfe in einer Zeile: ohne eigenen Stil würde ein Tipp alle auslösen.
        .buttonStyle(.plain)
        .accessibilityLabel(theme.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
