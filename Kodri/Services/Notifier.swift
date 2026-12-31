import Foundation
import UIKit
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

    /// Fragt einmal von selbst, sobald es etwas gibt, worüber Kodri Bescheid sagen kann: nach dem ersten Konto oder Projekt.
    @MainActor
    static func askOnce() async {
        let key = "notifications.asked"
        guard BackgroundRefresh.isEnabled, !UserDefaults.standard.bool(forKey: key) else { return }
        // Erst das Blatt zuklappen lassen, aus dem Konto oder Projekt kommen.
        try? await Task.sleep(for: .seconds(1))
        guard UIApplication.shared.applicationState == .active, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        _ = await requestAuthorization()
    }

    /// Zeigt eine Mitteilung. `link` in `info` öffnet beim Antippen z. B. `kodri://repo/<Name>`.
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
