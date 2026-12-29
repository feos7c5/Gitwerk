import SwiftUI

/// Worüber Gezweig Bescheid sagt, insgesamt und je Projekt.
struct NotificationSettingsView: View {
    @Environment(\.appSettings) private var settings
    @Environment(\.repositoryStore) private var store
    @State private var isDenied = false
    /// Die Schalter lesen direkt aus den Einstellungen; das hier löst das Neuzeichnen aus.
    @State private var revision = 0

    var body: some View {
        @Bindable var settings = settings
        List {
            Section {
                Toggle("Mitteilungen", isOn: $settings.backgroundFetch)
            } footer: {
                Text("Gezweig fragt die Server im Hintergrund selbst ab. Wann das passiert, entscheidet iOS. Eine Mitteilung kann deshalb Minuten bis Stunden später kommen. Auf der Apple Watch erscheinen sie automatisch.")
            }
            if isDenied {
                Section {
                    Button("Mitteilungen in iOS erlauben", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            if settings.backgroundFetch {
                Section("Bescheid sagen bei") {
                    ForEach(NotificationKind.allCases) { kind in
                        Toggle(isOn: binding({ ProjectNotifications.isOn(kind) }) { ProjectNotifications.set(kind, on: $0) }) {
                            Label(kind.label, systemImage: kind.systemImage)
                        }
                    }
                }
                if !store.repositories.isEmpty {
                    Section("Projekte") {
                        ForEach(store.repositories) { repository in
                            Toggle(repository.name, isOn: binding({ !ProjectNotifications.isMuted(repository.name) }) {
                                ProjectNotifications.setMuted(repository.name, !$0)
                            })
                        }
                    }
                }
            }
        }
        .navigationTitle("Mitteilungen")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.backgroundFetch) { _, isOn in
            BackgroundRefresh.schedule()
            if isOn { Task { isDenied = await !Notifier.requestAuthorization() } }
        }
        .task { if settings.backgroundFetch { isDenied = await !Notifier.requestAuthorization() } }
    }

    private func binding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: { _ = revision; return get() }, set: { set($0); revision += 1 })
    }
}
