import SwiftUI

/// Führt etwas aus, wenn man aus dem Hintergrund in die App zurückkommt, zum Beispiel den Stand vom Server neu holen.
private struct ReturnToApp: ViewModifier {
    let action: () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if phase == .background { wasInBackground = true }
            guard phase == .active, wasInBackground else { return }
            wasInBackground = false
            Task { await action() }
        }
    }
}

extension View {
    func onReturnToApp(_ action: @escaping () async -> Void) -> some View { modifier(ReturnToApp(action: action)) }
}
