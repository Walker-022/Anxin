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
    @Published var schedule = MorningSchedule(saved: UserDefaults.standard.object(forKey: "morningMinutes") as? Int)
    var enabled: Bool { schedule.scheduled != nil }
    private let center = UNUserNotificationCenter.current()
    private var revision = UUID()

    func check() async {
        guard !busy else { return }
        let token = UUID()
        revision = token
        let status = await center.notificationSettings().authorizationStatus
        let requests = await center.pendingNotificationRequests()
        guard revision == token else { return }
        blocked = status == .denied
        let request = requests.first { $0.identifier == "morning" && $0.trigger?.repeats == true }
        let at = (request?.trigger as? UNCalendarNotificationTrigger)?.dateComponents
        schedule.reconcile(hour: at?.hour, minute: at?.minute)
    }

    func set(_ value: Bool) async {
        guard !busy else { return }
        revision = UUID()
        let minutes = schedule.draft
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
                schedule.reconcile(hour: at.hour, minute: at.minute)
                UserDefaults.standard.set(minutes, forKey: "morningMinutes")
            } catch {
                failure = "提醒未能保存。请检查系统通知权限后重试。"
                return
            }
        } else {
            schedule.reconcile(hour: nil, minute: nil)
            center.removePendingNotificationRequests(withIdentifiers: ["morning"])
            center.removeDeliveredNotifications(withIdentifiers: ["morning"])
        }
        UserDefaults.standard.removeObject(forKey: "morningEnabled")
    }
}
