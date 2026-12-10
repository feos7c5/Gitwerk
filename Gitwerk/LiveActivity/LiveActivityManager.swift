#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation
import UIKit

/// Startet und aktualisiert Live-Aktivitäten (Sperrbildschirm und Dynamic Island) für Git-Vorgänge
/// und hält die App im Hintergrund kurz aktiv, damit Vorgänge zu Ende laufen.
@MainActor
final class LiveActivityHandle {
    #if !targetEnvironment(macCatalyst)
    private var activity: Activity<GitOperationAttributes>?
    #endif
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var lastUpdate = Date.distantPast
    private let operation: String

    init(operation: String, repository: String, symbol: String) {
        self.operation = operation
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Gitwerk \(operation)") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        #if !targetEnvironment(macCatalyst)
        guard (UserDefaults.standard.object(forKey: "liveActivities") as? Bool) ?? true,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = GitOperationAttributes(repository: repository, operation: operation, symbol: symbol)
        let state = GitOperationAttributes.ContentState(phase: "\(operation) läuft …", detail: repository,
                                                        progress: nil, isFinished: false, isError: false)
        activity = try? Activity.request(attributes: attributes,
                                         content: ActivityContent(state: state, staleDate: nil),
                                         pushType: nil)
        #endif
    }

    /// Fortschritt melden (gedrosselt, damit das System nicht überlastet wird).
    func update(_ stats: TransferStats) {
        #if !targetEnvironment(macCatalyst)
        guard let activity, Date().timeIntervalSince(lastUpdate) > 1 else { return }
        lastUpdate = Date()
        let detail: String
        if stats.totalObjects > 0 {
            detail = "\(stats.receivedObjects)/\(stats.totalObjects) Objekte · " +
                ByteCountFormatter.string(fromByteCount: Int64(stats.receivedBytes), countStyle: .file)
        } else {
            detail = activity.attributes.repository
        }
        let state = GitOperationAttributes.ContentState(phase: "\(operation) läuft …", detail: detail,
                                                        progress: stats.totalObjects > 0 ? stats.fraction : nil,
                                                        isFinished: false, isError: false)
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        #endif
    }

    /// Freier Text mit optionalem Fortschritt (z. B. „2/5: website“).
    func update(detail: String, progress: Double?) {
        #if !targetEnvironment(macCatalyst)
        guard let activity else { return }
        lastUpdate = Date()
        let state = GitOperationAttributes.ContentState(phase: "\(operation) läuft …", detail: detail, progress: progress,
                                                        isFinished: false, isError: false)
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        #endif
    }

    func finish(message: String, isError: Bool) {
        #if !targetEnvironment(macCatalyst)
        if let activity {
            let state = GitOperationAttributes.ContentState(phase: isError ? "\(operation) fehlgeschlagen" : "\(operation) fertig",
                                                            detail: message, progress: isError ? nil : 1,
                                                            isFinished: true, isError: isError)
            Task {
                await activity.end(ActivityContent(state: state, staleDate: nil),
                                   dismissalPolicy: .after(.now.addingTimeInterval(isError ? 30 : 8)))
            }
        }
        activity = nil
        #endif
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    static func symbol(for operation: String) -> String {
        if operation.hasPrefix("Push") || operation.hasPrefix("Force") { return "arrow.up.circle.fill" }
        if operation.hasPrefix("Pull") { return "arrow.down.circle.fill" }
        if operation.hasPrefix("Klon") { return "square.and.arrow.down.fill" }
        if operation.hasPrefix("Submodul") { return "square.stack.3d.down.right.fill" }
        return "arrow.triangle.2.circlepath.circle.fill"
    }
}
