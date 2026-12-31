#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation
import UIKit

/// Startet und aktualisiert Live-Aktivitäten (Sperrbildschirm und Dynamic Island) für Git-Vorgänge
/// und hält die App im Hintergrund kurz aktiv, damit Vorgänge zu Ende laufen.
///
/// Eine Live-Aktivität gehört dem System und überlebt die App. Damit keine liegen bleibt:
/// - Die Hintergrundzeit endet erst, wenn das System das Ende der Aktivität bekommen hat.
/// - Läuft die Hintergrundzeit ab, wird die Aktivität beendet, bevor iOS die App anhält.
/// - Beim Start und beim Öffnen räumt `endLeftovers()` alles weg, wozu kein Vorgang mehr läuft.
/// - Wird die App hart beendet, markiert iOS die Aktivität nach `staleAfter` als unterbrochen.
@MainActor
final class LiveActivityHandle {
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let operation: String
    private let repository: String
    private let symbol: String

    #if !targetEnvironment(macCatalyst)
    private static let staleAfter: TimeInterval = 90
    private static var runningIDs: Set<String> = []

    private var activity: Activity<GitOperationAttributes>?
    private var state: GitOperationAttributes.ContentState
    private var lastUpdate = Date.distantPast
    private var heartbeat: Task<Void, Never>?
    /// Die Hintergrundzeit war zu Ende, der Vorgang läuft nach dem Öffnen der App weiter.
    private var isInterrupted = false
    #endif

    init(operation: String, repository: String, symbol: String) {
        self.operation = operation
        self.repository = repository
        self.symbol = symbol
        #if !targetEnvironment(macCatalyst)
        state = GitOperationAttributes.ContentState(phase: String(localized: "\(operation) läuft …"), detail: repository,
                                                    progress: nil, isFinished: false, isError: false)
        #endif
        start()
    }

    /// Beendet Live-Aktivitäten, zu denen kein Vorgang mehr läuft (App wurde zwischendurch beendet).
    static func endLeftovers() {
        #if !targetEnvironment(macCatalyst)
        let leftovers = Activity<GitOperationAttributes>.activities.filter {
            ($0.activityState == .active || $0.activityState == .stale) && !runningIDs.contains($0.id)
        }
        guard !leftovers.isEmpty else { return }
        Task {
            for activity in leftovers { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }

    /// Fortschritt melden (gedrosselt, damit das System nicht überlastet wird).
    func update(_ stats: TransferStats) {
        #if !targetEnvironment(macCatalyst)
        guard Date().timeIntervalSince(lastUpdate) > 1 else { return }
        guard stats.totalObjects > 0 else { return push(detail: repository, progress: nil) }
        push(detail: "\(stats.receivedObjects)/\(stats.totalObjects) Objekte · " +
                ByteCountFormatter.string(fromByteCount: Int64(stats.receivedBytes), countStyle: .file),
             progress: stats.fraction)
        #endif
    }

    /// Freier Text mit optionalem Fortschritt (z. B. „2/5: website“).
    func update(detail: String, progress: Double?) {
        #if !targetEnvironment(macCatalyst)
        push(detail: detail, progress: progress)
        #endif
    }

    func finish(message: String, isError: Bool) {
        #if !targetEnvironment(macCatalyst)
        isInterrupted = false
        end(phase: isError ? String(localized: "\(operation) fehlgeschlagen") : String(localized: "\(operation) fertig"), detail: message,
            progress: isError ? nil : 1, isError: isError, visibleFor: isError ? 30 : 8)
        #else
        endBackgroundTask()
        #endif
    }

    private func start() {
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Kodri \(operation)") { [weak self] in
                MainActor.assumeIsolated { self?.backgroundTimeExpired() }
            }
        }
        #if !targetEnvironment(macCatalyst)
        guard (UserDefaults.standard.object(forKey: "liveActivities") as? Bool) ?? true,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = GitOperationAttributes(repository: repository, operation: operation, symbol: symbol)
        guard let started = try? Activity.request(attributes: attributes, content: runningContent(), pushType: nil) else { return }
        activity = started
        Self.runningIDs.insert(started.id)
        // Lebenszeichen: Bleibt es aus, weil die App nicht mehr läuft, zeigt iOS „Unterbrochen“ an.
        heartbeat = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self, let activity = self.activity else { return }
                await activity.update(self.runningContent())
            }
        }
        #endif
    }

    private func backgroundTimeExpired() {
        #if !targetEnvironment(macCatalyst)
        isInterrupted = true
        end(phase: String(localized: "\(operation) unterbrochen"), detail: String(localized: "Öffne Kodri, dann geht es weiter."),
            progress: nil, isError: true, visibleFor: 60)
        #else
        endBackgroundTask()
        #endif
    }

    #if !targetEnvironment(macCatalyst)
    private func runningContent() -> ActivityContent<GitOperationAttributes.ContentState> {
        ActivityContent(state: state, staleDate: .now.addingTimeInterval(Self.staleAfter))
    }

    private func push(detail: String, progress: Double?) {
        state.detail = detail
        state.progress = progress
        lastUpdate = Date()
        if isInterrupted, UIApplication.shared.applicationState == .active {
            isInterrupted = false
            start()
            return
        }
        guard let activity else { return }
        let content = runningContent()
        Task { await activity.update(content) }
    }

    private func end(phase: String, detail: String, progress: Double?, isError: Bool, visibleFor seconds: TimeInterval) {
        heartbeat?.cancel()
        heartbeat = nil
        guard let activity else { return endBackgroundTask() }
        self.activity = nil
        let finalState = GitOperationAttributes.ContentState(phase: phase, detail: detail, progress: progress,
                                                        isFinished: true, isError: isError)
        let task = backgroundTask
        backgroundTask = .invalid
        Task {
            await activity.end(ActivityContent(state: finalState, staleDate: nil),
                               dismissalPolicy: .after(.now.addingTimeInterval(seconds)))
            Self.runningIDs.remove(activity.id)
            // Erst jetzt darf iOS die App anhalten. Früher käme das Ende nie an und die Anzeige bliebe stehen.
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }
    #endif

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    static func symbol(for operation: String) -> String {
        if operation.hasPrefix("Push") || operation.hasPrefix("Force") { return "arrow.up.circle.fill" }
        if operation.hasPrefix("Pull") { return "arrow.down.circle.fill" }
        if operation.hasPrefix("Submodule") { return "square.stack.3d.down.right.fill" }
        return "arrow.triangle.2.circlepath.circle.fill"
    }
}
