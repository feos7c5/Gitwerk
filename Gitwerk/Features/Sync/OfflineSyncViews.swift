import SwiftUI

/// Repository offline weitergeben: als Datei (AirDrop, Nachrichten, Dateien) oder direkt an ein Gerät in der Nähe.
struct ShareRepositoryView: View {
    let repositoryURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var archive: URL?
    @State private var exportProgress: Double?
    @State private var error: String?
    private var nearby: NearbySync { NearbySync.shared }

    var body: some View {
        NavigationStack {
            withLifecycle(listContent)
        }
    }

    private var listContent: some View {
        List {
            fileSection
            nearbySection
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
        }
    }

    private func archiveSize(_ archive: URL) -> String {
        let size = (try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private var fileSection: some View {
        Section {
            if let archive {
                ShareLink(item: archive) {
                    Label("Datei teilen (AirDrop, Nachrichten, Dateien …)", systemImage: "square.and.arrow.up")
                }
                LabeledContent("Größe", value: archiveSize(archive))
            } else if let exportProgress {
                ProgressView("Wird verpackt …", value: exportProgress)
            } else {
                Button {
                    Task { await export() }
                } label: {
                    Label("Als Datei verpacken", systemImage: "shippingbox")
                }
            }
        } header: {
            Text("Als Datei")
        } footer: {
            Text("Die Datei enthält das komplette Repository mit allen Commits und Branches. Auf einem anderen Gerät einfach mit Gitwerk öffnen. Gibt es das Repository dort schon, werden die Stände zusammengeführt.")
        }
    }

    private var nearbySection: some View {
        Section {
            if nearby.peers.isEmpty {
                HStack {
                    ProgressView()
                    Text("Suche Geräte …").foregroundStyle(.secondary).padding(.leading, 6)
                }
            }
            ForEach(nearby.peers) { peer in
                Button {
                    nearby.send(repository: repositoryURL, to: peer)
                } label: {
                    Label(peer.name, systemImage: "iphone.gen3.radiowaves.left.and.right")
                }
                .disabled(isBusy)
            }
            phaseView
        } header: {
            Text("An Gerät in der Nähe")
        } footer: {
            Text("Auf dem anderen Gerät Gitwerk öffnen und unter Repositories → „…“ → „Von Gerät in der Nähe empfangen“ tippen. Die Übertragung läuft verschlüsselt direkt zwischen den Geräten – ohne Internet.")
        }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .navigationTitle("Offline teilen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", role: .close) { dismiss() }
                }
            }
            .onAppear {
                nearby.reset()
                nearby.startBrowsing()
            }
            .onDisappear {
                nearby.stopBrowsing()
                if let archive { try? FileManager.default.removeItem(at: archive) }
            }
    }

    private var isBusy: Bool {
        switch nearby.phase {
        case .connecting, .sending: true
        default: false
        }
    }

    @ViewBuilder
    private var phaseView: some View {
        NearbyPhaseView(phase: nearby.phase)
    }

    private func export() async {
        exportProgress = 0
        let source = repositoryURL
        do {
            archive = try await Task.detached(priority: .userInitiated) {
                try RepositoryArchive.export(repository: source) { value in
                    Task { @MainActor in exportProgress = value }
                }
            }.value
        } catch {
            self.error = error.localizedDescription
        }
        exportProgress = nil
    }
}

/// Empfangsbereitschaft für Repositories von Geräten in der Nähe.
struct ReceiveNearbyView: View {
    @Environment(\.dismiss) private var dismiss
    private var nearby: NearbySync { NearbySync.shared }

    private var invitationShown: Binding<Bool> {
        Binding(get: { NearbySync.shared.invitation != nil },
                set: { if !$0 { NearbySync.shared.invitation = nil } })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .symbolEffect(.variableColor.iterative, isActive: nearby.isReceiving)
                Text("Bereit zum Empfangen")
                    .font(.title2.weight(.semibold))
                Text("Auf dem anderen Gerät ein Repository öffnen, „…“ → „Offline teilen“ wählen und dieses Gerät antippen.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                NearbyPhaseView(phase: nearby.phase)
                    .padding()
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    .padding(.horizontal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Empfangen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", role: .close) { dismiss() }
                }
            }
            .onAppear {
                nearby.reset()
                nearby.startReceiving()
            }
            .onDisappear { nearby.stopReceiving() }
            .alert("Repository empfangen?", isPresented: invitationShown,
                   presenting: nearby.invitation) { invitation in
                Button("Annehmen") { invitation.respond(true); nearby.invitation = nil }
                Button("Ablehnen", role: .cancel) { invitation.respond(false); nearby.invitation = nil }
            } message: { invitation in
                Text("„\(invitation.peer.displayName)“ möchte „\(invitation.repository)“ senden.")
            }
        }
    }
}

struct NearbyPhaseView: View {
    let phase: NearbySync.Phase

    var body: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .connecting(let name):
            Label("Warte auf \(name) …", systemImage: "hourglass")
        case .sending(let name, let value):
            ProgressView("Sende „\(name)“ …", value: value)
        case .receiving(let name, let value):
            ProgressView("Empfange „\(name)“ …", value: value)
        case .done(let message):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}
