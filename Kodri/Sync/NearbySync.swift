import Foundation
import MultipeerConnectivity
import Observation
import UIKit

/// Repositories direkt zwischen Geräten in der Nähe austauschen – per WLAN/Bluetooth, ohne Internet und ohne Server.
@MainActor
@Observable
final class NearbySync: NSObject {
    static let shared = NearbySync()
    static let serviceType = "kodri"

    struct Peer: Identifiable, Hashable {
        let id: MCPeerID
        var name: String { id.displayName }
    }

    struct Invitation: Identifiable {
        let id = UUID()
        let peer: MCPeerID
        let repository: String
        let respond: (Bool) -> Void
    }

    enum Phase: Equatable {
        case idle
        case connecting(String)
        case sending(String, Double)
        case receiving(String, Double)
        case done(String)
        case failed(String)
    }

    private(set) var peers: [Peer] = []
    private(set) var isBrowsing = false
    private(set) var isReceiving = false
    private(set) var phase: Phase = .idle
    var invitation: Invitation?

    @ObservationIgnored private lazy var myPeer: MCPeerID = MCPeerID(displayName: UIDevice.current.name)
    @ObservationIgnored private lazy var session: MCSession = {
        let session = MCSession(peer: myPeer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        return session
    }()
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var pendingSend: (peer: MCPeerID, repository: URL)?
    @ObservationIgnored private var progressObservation: NSKeyValueObservation?
    @ObservationIgnored weak var store: RepositoryStore?

    // MARK: Senden

    func startBrowsing() {
        guard browser == nil else { return }
        peers = []
        let browser = MCNearbyServiceBrowser(peer: myPeer, serviceType: Self.serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
        isBrowsing = true
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser = nil
        isBrowsing = false
    }

    /// Lädt `peer` ein und sendet das Repository, sobald die Verbindung steht.
    func send(repository: URL, to peer: Peer) {
        pendingSend = (peer.id, repository)
        phase = .connecting(peer.name)
        let context = Data(repository.lastPathComponent.utf8)
        browser?.invitePeer(peer.id, to: session, withContext: context, timeout: 60)
    }

    private func transmit(to peer: MCPeerID, repository: URL) {
        let name = repository.lastPathComponent
        phase = .sending(name, 0)
        Task.detached(priority: .userInitiated) {
            do {
                let archive = try RepositoryArchive.export(repository: repository) { value in
                    Task { @MainActor in NearbySync.shared.phase = .sending(name, value * 0.3) }
                }
                await MainActor.run { NearbySync.shared.startResource(archive, name: name, to: peer) }
            } catch {
                await MainActor.run { NearbySync.shared.phase = .failed(error.localizedDescription) }
            }
        }
    }

    private func startResource(_ archive: URL, name: String, to peer: MCPeerID) {
        let progress = session.sendResource(at: archive, withName: name + ".tar", toPeer: peer) { error in
            Task { @MainActor in
                let sync = NearbySync.shared
                sync.progressObservation = nil
                if let error {
                    sync.phase = .failed(error.localizedDescription)
                } else {
                    sync.phase = .done(String(localized: "„\(name)“ wurde gesendet."))
                }
                try? FileManager.default.removeItem(at: archive)
            }
        }
        progressObservation = progress?.observe(\.fractionCompleted) { progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in NearbySync.shared.phase = .sending(name, 0.3 + value * 0.7) }
        }
    }

    // MARK: Empfangen

    func startReceiving() {
        guard advertiser == nil else { return }
        let advertiser = MCNearbyServiceAdvertiser(peer: myPeer, discoveryInfo: ["app": "kodri"], serviceType: Self.serviceType)
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
        isReceiving = true
    }

    func stopReceiving() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        isReceiving = false
    }

    func reset() {
        phase = .idle
    }

    private func importReceived(_ url: URL, from peer: MCPeerID) {
        guard let store else {
            phase = .failed(String(localized: "Empfang nicht möglich."))
            return
        }
        // Das System löscht die Datei nach dem Callback – vorher sichern.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tar")
        do {
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        let nameParts: [String] = peer.displayName.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let remoteName: String = "nearby-" + nameParts.joined(separator: "-")
        Task {
            do {
                let message = try await store.importArchive(copy, remoteName: remoteName)
                phase = .done(message)
            } catch {
                phase = .failed(error.localizedDescription)
            }
            try? FileManager.default.removeItem(at: copy)
        }
    }
}

// MARK: - Delegates

extension NearbySync: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            if !self.peers.contains(where: { $0.id == peerID }) { self.peers.append(Peer(id: peerID)) }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in self.peers.removeAll { $0.id == peerID } }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in
            self.phase = .failed(String(localized: "Suche nicht möglich: \(error.localizedDescription). Ist „Lokales Netzwerk“ für Kodri erlaubt?"))
        }
    }
}

extension NearbySync: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let name = context.map { String(decoding: $0, as: UTF8.self) } ?? "Repository"
        Task { @MainActor in
            self.invitation = Invitation(peer: peerID, repository: name) { accept in
                invitationHandler(accept, accept ? self.session : nil)
                if accept { self.phase = .receiving(name, 0) }
            }
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in
            self.phase = .failed(String(localized: "Empfang nicht möglich: \(error.localizedDescription). Ist „Lokales Netzwerk“ für Kodri erlaubt?"))
        }
    }
}

extension NearbySync: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                if let pending = self.pendingSend, pending.peer == peerID {
                    self.pendingSend = nil
                    self.transmit(to: peerID, repository: pending.repository)
                }
            case .notConnected:
                if case .connecting = self.phase {
                    self.phase = .failed(String(localized: "\(peerID.displayName) hat nicht angenommen oder ist nicht mehr erreichbar."))
                    self.pendingSend = nil
                }
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String,
                             fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {
        let name = (resourceName as NSString).deletingPathExtension
        let observation = progress.observe(\.fractionCompleted) { progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in NearbySync.shared.phase = .receiving(name, value) }
        }
        Task { @MainActor in self.progressObservation = observation }
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        // Datei sofort kopieren, da sie nach Rückkehr aus dem Callback gelöscht werden kann
        var copy: URL?
        if let localURL, error == nil {
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("rx-" + UUID().uuidString + ".tar")
            if (try? FileManager.default.copyItem(at: localURL, to: target)) != nil { copy = target }
        }
        Task { @MainActor in
            self.progressObservation = nil
            if let error {
                self.phase = .failed(error.localizedDescription)
            } else if let copy {
                self.importReceived(copy, from: peerID)
            } else {
                self.phase = .failed(String(localized: "Die Datei konnte nicht gespeichert werden."))
            }
        }
    }
}
