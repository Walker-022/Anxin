import UserNotifications
import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == "morning" else { return }
        await MainActor.run { UserDefaults.standard.set(true, forKey: "openBrief") }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@MainActor
final class Reminder: ObservableObject {
    @Published var busy = false
    @Published var blocked = false
    @Published var failure: String?
    @Published var minutes = UserDefaults.standard.object(forKey: "morningMinutes") as? Int ?? 480
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "morningEnabled")
    private let center = UNUserNotificationCenter.current()

    func check() async {
        let status = await center.notificationSettings().authorizationStatus
        blocked = status == .denied
    }

    func set(_ value: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        failure = nil
        if value {
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    blocked = true
                    return
                }
                blocked = false
                let content = UNMutableNotificationContent()
                content.title = "安心 · 每日晨报"
                content.body = "早安，点开看看今天的安排。"
                content.sound = .default
                let at = DateComponents(hour: minutes / 60, minute: minutes % 60)
                let trigger = UNCalendarNotificationTrigger(dateMatching: at, repeats: true)
                try await center.add(UNNotificationRequest(identifier: "morning", content: content, trigger: trigger))
                UserDefaults.standard.set(minutes, forKey: "morningMinutes")
            } catch {
                failure = "提醒未能保存。请检查系统通知权限后重试。"
                return
            }
        } else {
            center.removePendingNotificationRequests(withIdentifiers: ["morning"])
            center.removeDeliveredNotifications(withIdentifiers: ["morning"])
        }
        enabled = value
        UserDefaults.standard.set(value, forKey: "morningEnabled")
    }
}
