import Foundation
import UserNotifications

/// Lokale Mitteilungen (Hintergrund-Fetch, CI-Ergebnisse).
enum Notifier {
    /// Fragt einmalig nach der Erlaubnis für Mitteilungen.
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
    }

    /// Zeigt eine Mitteilung. `link` in `info` öffnet beim Antippen z. B. `gitwerk://repo/<Name>`.
    static func post(title: String, subtitle: String = "", body: String, info: [String: String] = [:], category: String? = nil,
                     identifier: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.threadIdentifier = subtitle
        content.body = body
        content.sound = .default
        content.userInfo = info
        if let category { content.categoryIdentifier = category }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// Öffnet beim Antippen einer Mitteilung den hinterlegten Link und zeigt Mitteilungen auch im Vordergrund.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    var openURL: ((URL) -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == ProjectNotifications.rerunAction {
            await ProjectNotifications.rerun(info: info)
            return
        }
        guard let link = info["link"] as? String,
              let url = URL(string: link) else { return }
        await MainActor.run { openURL?(url) }
    }
}
