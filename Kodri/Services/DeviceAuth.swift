import Foundation
import LocalAuthentication

/// Bestätigung mit Face ID, Touch ID oder Gerätecode.
enum DeviceAuth {
    /// Name der verfügbaren Biometrie für Texte in der Oberfläche.
    static var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Gerätecode")
        }
    }

    /// Fragt nach Face ID/Touch ID (mit Code als Ausweichmöglichkeit). Ohne Schutz am Gerät gilt die Prüfung als bestanden.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
